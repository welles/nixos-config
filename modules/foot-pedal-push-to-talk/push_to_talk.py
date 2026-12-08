#!/usr/bin/env python3
"""Push-to-talk with a USB foot pedal, with a tray icon to switch modes.

Usage: foot-pedal-push-to-talk VENDOR PRODUCT SOURCE PACTL

The pedal's input devices are grabbed exclusively, so the key it sends never
reaches the focused window. In push-to-talk mode SOURCE is muted except while
any key or button of the pedal is held; in open mode it stays unmuted.
Without the pedal plugged in, the mic stays unmuted. SIGUSR1 switches the
mode (see push-to-talk-toggle).

SOURCE may be @DEFAULT_SOURCE@; the default is then followed when it
changes, and a mute left on the previous default is lifted. It must be a
real (ALSA, Bluetooth) source: PipeWire passes the signal of a virtual source
such as EasyEffects' straight through to its readers and ignores its mute,
so virtual sources are refused.
"""

import signal

# Installed before anything slow, so a toggle sent right after the start
# never hits SIGUSR1's default action (terminate); handled once Qt runs
pending_toggles = []
signal.signal(signal.SIGUSR1, lambda *_: pending_toggles.append(True))

import errno  # noqa: E402
import json  # noqa: E402
import os  # noqa: E402
import re  # noqa: E402
import select  # noqa: E402
import socket  # noqa: E402
import subprocess  # noqa: E402
import sys  # noqa: E402
import time  # noqa: E402

import evdev  # noqa: E402
from PyQt6.QtCore import (  # noqa: E402
    QProcess, QProcessEnvironment, QThread, QTimer, pyqtSignal,
)
from PyQt6.QtGui import QAction, QActionGroup, QIcon  # noqa: E402
from PyQt6.QtWidgets import QApplication, QMenu, QSystemTrayIcon  # noqa: E402

vendor, product, source, pactl = sys.argv[1:5]
vendor, product = int(vendor, 16), int(product, 16)

# While the mic should be muted, the mute is set again at this interval, in
# case something else unmuted it. Unmuting only happens on a change (pedal,
# mode, unplug), so a mute the user sets themselves is left alone.
RESYNC_MS = 5000
# How often the pedal thread looks for (re)appearing input devices
SCAN_SECONDS = 1.0
PACTL_TIMEOUT = 1.0
# Failed pactl writes are retried this often at this interval before the
# next resync takes over
RETRY_MS = 300
RETRIES = 3

PUSH_TO_TALK = "ptt"
OPEN = "open"

# pactl subscribe runs with LC_ALL=C, its messages are translated otherwise.
# A source (not a source-output, i.e. a recording stream) appeared, e.g. the
# mic was plugged in again:
NEW_SOURCE = re.compile(r"^Event 'new' on source #\d+$")
# Server settings changed, e.g. the default source:
SERVER_CHANGE = re.compile(r"^Event 'change' on server #\d+$")
DEFAULT_SOURCE = "@DEFAULT_SOURCE@"

# Directories from systemd (unset when run by hand: nothing is kept):
#   $RUNTIME_DIRECTORY/mode   the selected mode; kept across crash
#                             restarts, reset at logout
#   $STATE_DIRECTORY/muted    sources this tray muted and still has to
#                             unmute, one per line. WirePlumber stores a
#                             source's mute across reboots, so this record
#                             is persistent too: a mute left by a crash,
#                             a power loss or a failed ExecStopPost is
#                             lifted at the next start. ExecStopPost
#                             unmutes exactly these, so a mute the user set
#                             is kept.
RUNTIME_DIR = os.environ.get("RUNTIME_DIRECTORY")
STATE_DIR = os.environ.get("STATE_DIRECTORY")


def log(message):
    print(message, flush=True)


def read_file(directory, name):
    if not directory:
        return ""
    try:
        with open(os.path.join(directory, name)) as f:
            return f.read()
    except OSError:
        return ""


def write_file(directory, name, text):
    """Replaces the file durably (survives a power loss); False on error."""
    if not directory:
        return True
    path = os.path.join(directory, name)
    try:
        with open(path + ".new", "w") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(path + ".new", path)
        directory_fd = os.open(directory, os.O_RDONLY)
        try:
            os.fsync(directory_fd)
        finally:
            os.close(directory_fd)
    except OSError as error:
        log(f"cannot write {path}: {error}")
        return False
    return True


def notify_ready():
    """Tells systemd (Type=notify) that the SIGUSR1 handler and tray run."""
    address = os.environ.get("NOTIFY_SOCKET")
    if not address:
        return
    if address.startswith("@"):
        address = "\0" + address[1:]
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sock:
        sock.sendto(b"READY=1", address)


class Pedal(QThread):
    """Reads the pedal and reports whether it is plugged in and held.

    The pedal has several input devices (keyboard, mouse, joystick) that
    appear one after another when it is plugged in, so the thread keeps
    rescanning and grabs each one as soon as it shows up.

    A device is only grabbed while none of its keys is held: a grab hides
    the release from the compositor, which would then keep the key pressed.
    Until then it is read without a grab ("waiting"), so a pedal held
    across a (re)start still counts as held.
    """

    # connected, held, busy: one signal, so a pedal held while it
    # connects is never seen as connected-but-released for a moment
    state = pyqtSignal(bool, bool, bool)

    def __init__(self):
        super().__init__()
        self.grabbed = {}  # path -> InputDevice
        self.waiting = {}  # path -> InputDevice, open but not grabbed
        self.pressed = set()  # (path, key code)
        self.busy = set()  # paths another program holds a grab on
        self.was_state = None
        self.reported = {}  # path -> last logged reason for not grabbing

    @staticmethod
    def is_pedal(path):
        # From sysfs, so other input devices are never opened
        ids = f"/sys/class/input/{os.path.basename(path)}/device/id"
        try:
            with open(f"{ids}/vendor") as f:
                device_vendor = int(f.read(), 16)
            with open(f"{ids}/product") as f:
                device_product = int(f.read(), 16)
        except (OSError, ValueError):
            return False
        return device_vendor == vendor and device_product == product

    def note(self, path, reason):
        if self.reported.get(path) != reason:
            log(f"{path}: {reason}")
            self.reported[path] = reason

    def sync_keys(self, path, device):
        self.pressed = {key for key in self.pressed if key[0] != path}
        for code in device.active_keys():
            self.pressed.add((path, code))

    def scan(self):
        for path in evdev.list_devices():
            known = path in self.grabbed or path in self.waiting
            if known or not self.is_pedal(path):
                continue
            try:
                device = evdev.InputDevice(path)
            except OSError:
                continue
            try:
                has_keys = evdev.ecodes.EV_KEY in device.capabilities()
            except OSError:
                has_keys = False
            if not has_keys:
                device.close()
                continue
            self.waiting[path] = device
        for path, device in list(self.waiting.items()):
            self.try_grab(path, device)

    def try_grab(self, path, device):
        try:
            self.sync_keys(path, device)
            if self.pressed_on(path) and path not in self.busy:
                self.note(path, "waiting for the key to be released")
                return
            device.grab()
            self.busy.discard(path)
            # A press between the check and the grab: let go again, or
            # the compositor misses that key's release
            self.sync_keys(path, device)
            if self.pressed_on(path):
                device.ungrab()
                self.note(path, "waiting for the key to be released")
                return
        except OSError as error:
            # E.g. grabbed by another program, which then also gets its
            # events; retried at the next scan. A vanished device fails its
            # next read and is dropped there.
            if error.errno == errno.EBUSY:
                self.busy.add(path)
            self.note(path, f"cannot grab: {error}")
            return
        self.busy.discard(path)
        del self.waiting[path]
        self.grabbed[path] = device
        self.note(path, f"grabbed ({device.name})")

    def pressed_on(self, path):
        return any(key[0] == path for key in self.pressed)

    def drop(self, path):
        device = self.grabbed.pop(path, None) or self.waiting.pop(path)
        try:
            device.close()
        except OSError:
            pass
        self.pressed = {key for key in self.pressed if key[0] != path}
        self.reported.pop(path, None)
        self.busy.discard(path)
        log(f"{path}: lost")

    def read(self, timeout):
        devices = [*self.grabbed.values(), *self.waiting.values()]
        if not devices:
            time.sleep(timeout)
            return
        ready, _, _ = select.select(devices, [], [], timeout)
        for device in ready:
            try:
                for event in device.read():
                    if (event.type == evdev.ecodes.EV_SYN
                            and event.code == evdev.ecodes.SYN_DROPPED):
                        # Events were lost; read the real key state
                        self.sync_keys(device.path, device)
                        continue
                    if event.type != evdev.ecodes.EV_KEY:
                        continue
                    key = (device.path, event.code)
                    if event.value == 1:
                        self.pressed.add(key)
                    elif event.value == 0:
                        self.pressed.discard(key)
                # Grabbed as soon as its key is up, not only at the next
                # scan, so a quick second press does not reach the window
                path = device.path
                if path in self.waiting and not self.pressed_on(path):
                    self.try_grab(path, device)
            except BlockingIOError:
                # Nothing to read after all
                continue
            except OSError:
                # Unplugged
                self.drop(device.path)

    def report(self):
        # A device another program grabbed sends us no events, and the
        # pedal's presses may arrive only there: while any device is busy
        # the pedal does not count as connected, so the mic stays open
        usable = set(self.grabbed) | (set(self.waiting) - self.busy)
        held = any(path in usable for path, _ in self.pressed)
        state = (bool(usable) and not self.busy, held, bool(self.busy))
        if state != self.was_state:
            self.was_state = state
            self.state.emit(*state)

    def run(self):
        next_scan = 0.0
        while True:
            try:
                now = time.monotonic()
                if now >= next_scan:
                    self.scan()
                    next_scan = now + SCAN_SECONDS
                self.report()
                self.read(max(0.0, next_scan - time.monotonic()))
                self.report()
            except Exception as error:  # noqa: BLE001
                # An exception would abort the whole process (PyQt6), so
                # log it and try again after a pause
                log(f"pedal error: {error!r}")
                time.sleep(SCAN_SECONDS)


class Tray:
    def __init__(self, app):
        mode = read_file(RUNTIME_DIR, "mode").strip()
        self.mode = mode if mode in (PUSH_TO_TALK, OPEN) else PUSH_TO_TALK
        self.connected = False
        self.held = False
        self.busy = False
        # Mute state last written to the target; None when unknown, e.g.
        # after pactl failed. At the start the target is taken as it is,
        # so a mute the user set is not undone; a mute this tray left is
        # in self.owed and lifted below.
        self.applied = False
        self.failed = False
        self.retries = 0
        self.last_wanted = None
        self.owed = {
            line.strip()
            for line in read_file(STATE_DIR, "muted").splitlines()
            if line.strip()
        }
        # The record as last written, so it is only rewritten on a change
        self.saved = "".join(f"{name}\n" for name in sorted(self.owed))
        self.record_failed = False
        # Source the mute is written to: SOURCE, resolved; None while the
        # default source is unknown or unusable (virtual)
        self.target = None
        self.resolved = None
        self.problem = None
        self.set_target(self.resolve_target())
        self.settle_owed()

        self.icon = QSystemTrayIcon()
        self.icon.activated.connect(self.on_activated)

        menu = QMenu()
        self.status = menu.addAction("")
        self.status.setEnabled(False)
        menu.addSeparator()
        group = QActionGroup(menu)
        self.mode_actions = {}
        for mode, label in [
            (PUSH_TO_TALK, "Push-to-talk (Fußpedal)"),
            (OPEN, "Mikrofon dauerhaft an"),
        ]:
            action = QAction(label, group, checkable=True)
            action.triggered.connect(lambda _, m=mode: self.set_mode(m))
            menu.addAction(action)
            self.mode_actions[mode] = action
        self.menu = menu
        self.icon.setContextMenu(menu)

        self.apply()
        self.icon.show()

        self.pedal = Pedal()
        self.pedal.state.connect(self.on_pedal)
        self.pedal.start()

        resync = QTimer(app)
        resync.timeout.connect(self.resync)
        resync.start(RESYNC_MS)
        self.resync_timer = resync

        # A source that appears again (replug) may come back muted
        # (WirePlumber restores it) or unmuted, and the default source can
        # change; both are handled right away instead of at the next resync
        self.events = QProcess(app)
        self.events.setProgram(pactl)
        self.events.setArguments(["subscribe"])
        environment = QProcessEnvironment.systemEnvironment()
        environment.insert("LC_ALL", "C")
        self.events.setProcessEnvironment(environment)
        # Its errors go to the journal
        self.events.setProcessChannelMode(
            QProcess.ProcessChannelMode.ForwardedErrorChannel)
        self.events.readyReadStandardOutput.connect(self.on_events)
        # finished: pactl exited (e.g. pipewire-pulse restarted);
        # errorOccurred also covers a failed start
        self.events.finished.connect(self.restart_events)
        self.events.errorOccurred.connect(self.restart_events)
        self.events.start()

    # pactl

    def pactl(self, *args):
        """Runs pactl; returns (ok, stdout or error message)."""
        try:
            result = subprocess.run(
                [pactl, *args], capture_output=True, timeout=PACTL_TIMEOUT,
                env={**os.environ, "LC_ALL": "C"},
            )
        except subprocess.TimeoutExpired:
            return False, "timed out"
        except OSError as exception:
            return False, str(exception)
        if result.returncode != 0:
            return False, result.stderr.decode(errors="replace").strip()
        return True, result.stdout.decode(errors="replace").strip()

    def is_virtual(self, name):
        """True for a virtual source or monitor, whose mute does nothing;
        None when that cannot be told right now."""
        if name.endswith(".monitor"):
            return True
        ok, output = self.pactl("-f", "json", "list", "sources")
        if not ok:
            return None
        try:
            sources = json.loads(output)
        except ValueError:
            return None
        for entry in sources:
            if entry.get("name") == name:
                properties = entry.get("properties", {})
                return properties.get("node.virtual") == "true"
        return None

    # The sources this tray muted (self.owed)

    def save_owed(self):
        """Writes the record if it changed; False if that failed."""
        text = "".join(f"{name}\n" for name in sorted(self.owed))
        if text == self.saved:
            return True
        if not write_file(STATE_DIR, "muted", text):
            return False
        self.saved = text
        return True

    def settle_owed(self):
        """Lifts the mutes this tray left on sources it no longer mutes."""
        for name in sorted(self.owed):
            if name == self.target:
                if self.wanted_muted():
                    continue
                # Unmuted through apply(), which then updates the record
                self.applied = None
                continue
            ok, _ = self.pactl("set-source-mute", name, "0")
            if ok:
                log(f"lifted the mute left on {name}")
                self.owed.discard(name)
        self.save_owed()

    # Target

    def resolve_target(self):
        if source != DEFAULT_SOURCE:
            return source
        ok, name = self.pactl("get-default-source")
        # pipewire-pulse answers with the alias itself while there is no
        # source yet (e.g. right after login)
        if not ok or not name or name.startswith("@"):
            return None
        return name

    def set_target(self, name):
        virtual = self.is_virtual(name) if name else False
        # Remembered so a source is not checked again at every resync;
        # unless the check failed, then the next resync tries again (the
        # source is used meanwhile)
        self.resolved = name if virtual is not None else None
        if virtual:
            problem = f"{name} ist virtuell, Stummschalten wirkt nicht"
            name = None
        elif not name:
            problem = "kein Mikrofon gefunden"
        else:
            problem = None
        if problem != self.problem or name != self.target:
            log(problem or f"muting {name}")
        self.problem = problem
        self.target = name

    def follow_default(self):
        name = self.resolve_target()
        if name is None and self.target is not None:
            # Unknown for now (e.g. pipewire-pulse restarting); keep the
            # current target
            return
        if name == self.resolved:
            return
        self.set_target(name)
        # The new target is taken as it is: muted if push-to-talk wants
        # that, otherwise left alone (it may be muted by hand), unless
        # this tray muted it earlier. The previous target's mute, if any,
        # is lifted by settle_owed().
        self.applied = None if self.wanted_muted() else False
        self.settle_owed()
        self.apply()

    # Events

    def on_pedal(self, connected, held, busy):
        log(f"pedal: connected={connected} held={held} busy={busy}")
        self.connected = connected
        self.held = held
        self.busy = busy
        self.apply()

    def on_activated(self, reason):
        if reason == QSystemTrayIcon.ActivationReason.Trigger:
            self.toggle()

    def restart_events(self, *_):
        def start():
            if self.events.state() == QProcess.ProcessState.NotRunning:
                self.events.start()
        QTimer.singleShot(RESYNC_MS, start)

    def on_events(self):
        new_source = server_change = False
        while self.events.canReadLine():
            line = bytes(self.events.readLine()).decode(errors="replace")
            line = line.strip()
            new_source = new_source or bool(NEW_SOURCE.match(line))
            server_change = server_change or bool(SERVER_CHANGE.match(line))
        if server_change or new_source:
            self.follow_default()
        if new_source:
            self.settle_owed()
            # Same rule as the resync: never unmute a source the user
            # muted, unless the last write failed
            if self.wanted_muted() or self.applied is None:
                self.applied = None
                self.apply()

    def toggle(self, notify=False):
        self.set_mode(OPEN if self.mode == PUSH_TO_TALK else PUSH_TO_TALK)
        if notify:
            self.icon.showMessage(
                "Mikrofon", self.mode_actions[self.mode].text(),
                self.icon.icon(), 2000,
            )

    def set_mode(self, mode):
        if mode != self.mode:
            log(f"mode: {mode}")
        self.mode = mode
        write_file(RUNTIME_DIR, "mode", f"{mode}\n")
        self.apply()

    # Mute

    def wanted_muted(self):
        return self.mode == PUSH_TO_TALK and self.connected and not self.held

    def set_muted(self, muted):
        if not muted:
            self.record_failed = False
        if muted:
            # Recorded before the write, so a mute whose pactl call was cut
            # short is lifted later too. Without the record nothing would
            # lift the mute after a crash, so then the mic stays open.
            new = self.target not in self.owed
            self.owed.add(self.target)
            if not self.save_owed():
                if new:
                    self.owed.discard(self.target)
                self.record_failed = True
                self.applied = None
                self.schedule_retry()
                return
            self.record_failed = False
        ok, error = self.pactl(
            "set-source-mute", self.target, "1" if muted else "0")
        if ok and not muted and self.target in self.owed:
            self.owed.discard(self.target)
            self.save_owed()
        # Logged once per failure streak, e.g. while the mic is unplugged
        if not ok and not self.failed:
            log(f"pactl failed: {error}")
        elif ok and self.failed:
            log("pactl works again")
        self.applied = muted if ok else None
        self.failed = not ok
        if ok:
            self.retries = 0
        else:
            self.schedule_retry()

    def schedule_retry(self):
        # Retried soon, so a release or press is not delayed until the
        # next resync
        if self.retries < RETRIES:
            self.retries += 1
            QTimer.singleShot(RETRY_MS, self.retry)

    def retry(self):
        if self.applied is None:
            self.apply()

    def resync(self):
        # Catches a default change the subscription missed (e.g. while
        # pactl subscribe was restarting), and mutes that could not be
        # lifted before
        self.follow_default()
        if self.owed - {self.target} or (
                self.target in self.owed and not self.wanted_muted()):
            self.settle_owed()
        # Catches a record write that failed earlier
        self.save_owed()
        # Only the mute is enforced periodically; an unmute is retried
        # only when the last write failed
        if self.wanted_muted() or self.applied is None:
            self.applied = None
            self.apply()

    def apply(self):
        muted = self.wanted_muted()
        if muted != self.last_wanted:
            # A new press, release or mode gets its own quick retries
            self.last_wanted = muted
            self.retries = 0
        if self.target is not None and muted != self.applied:
            self.set_muted(muted)
        if hasattr(self, "icon"):
            self.update_icon(muted)

    def update_icon(self, muted):
        self.mode_actions[self.mode].setChecked(True)
        if self.problem:
            status = f"Push-to-talk inaktiv: {self.problem}"
        elif self.record_failed:
            status = ("Push-to-talk inaktiv: Zustand nicht speicherbar"
                      " – Mikrofon an")
        elif self.failed:
            status = "Mikrofon-Quelle nicht erreichbar"
        elif self.mode == OPEN:
            status = "Mikrofon dauerhaft an"
        elif self.busy and not self.connected:
            status = "Fußpedal von anderem Programm belegt – Mikrofon an"
        elif not self.connected:
            status = "Fußpedal nicht verbunden – Mikrofon an"
        elif self.held:
            status = "Push-to-talk – sendet"
        else:
            status = "Push-to-talk – stumm"
        self.status.setText(status)
        self.icon.setToolTip(status)
        warning = (self.problem or self.failed or self.record_failed
                   or (self.busy and not self.connected))
        if warning:
            name = "dialog-warning"
        elif muted:
            name = "microphone-sensitivity-muted"
        else:
            name = "audio-input-microphone"
        self.icon.setIcon(QIcon.fromTheme(name))


def main():
    app = QApplication(sys.argv[:1])
    app.setApplicationName("Fußpedal Push-to-talk")
    app.setDesktopFileName("push-to-talk-toggle")
    app.setQuitOnLastWindowClosed(False)
    tray = Tray(app)

    # Python only runs signal handlers between bytecodes, so this timer
    # gives the interpreter a chance while Qt's event loop waits, and then
    # handles the toggles the handler queued
    def handle_toggles():
        while pending_toggles:
            pending_toggles.pop()
            tray.toggle(notify=True)

    wake = QTimer(app)
    wake.timeout.connect(handle_toggles)
    wake.start(250)

    notify_ready()
    app.exec()


if __name__ == "__main__":
    main()
