#!/usr/bin/env python3
"""Push-to-talk with a USB foot pedal, with a tray icon to switch modes.

Usage: foot-pedal-push-to-talk VENDOR PRODUCT SOURCE PACTL

The pedal's input devices are grabbed exclusively, so the key it sends never
reaches the focused window. In push-to-talk mode SOURCE is muted except while
any key or button of the pedal is held; in open mode it stays unmuted.
Without the pedal plugged in, the mic stays unmuted. SIGUSR1 switches the
mode (see push-to-talk-toggle).
"""

import signal

# Installed before anything slow, so a toggle sent right after the start
# never hits SIGUSR1's default action (terminate); handled once Qt runs
pending_toggles = []
signal.signal(signal.SIGUSR1, lambda *_: pending_toggles.append(True))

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

PUSH_TO_TALK = "ptt"
OPEN = "open"

# A source (not a source-output, i.e. a recording stream) appeared; pactl
# runs with LC_ALL=C, its messages are translated otherwise
NEW_SOURCE = re.compile(r"^Event 'new' on source #\d+$")


def log(message):
    print(message, flush=True)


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
    """

    connected = pyqtSignal(bool)
    held = pyqtSignal(bool)

    def __init__(self):
        super().__init__()
        self.devices = {}  # path -> InputDevice
        self.pressed = set()  # (path, key code)
        self.was_connected = None
        self.was_held = False
        self.grab_failed = set()  # paths whose failure was logged already

    def scan(self):
        for path in evdev.list_devices():
            if path in self.devices:
                continue
            device = None
            try:
                device = evdev.InputDevice(path)
                info = device.info
                matches = (info.vendor == vendor and info.product == product
                           and evdev.ecodes.EV_KEY in device.capabilities())
                if not matches:
                    device.close()
                    continue
                device.grab()
                # A pedal held down while it is grabbed counts as held
                self.sync_keys(path, device)
            except OSError as error:
                # Gone again, or grabbed by another program; retried at
                # the next scan
                if device is not None:
                    if path not in self.grab_failed:
                        log(f"cannot grab {path}: {error}")
                        self.grab_failed.add(path)
                    try:
                        device.close()
                    except OSError:
                        pass
                continue
            self.grab_failed.discard(path)
            log(f"grabbed {path} ({device.name})")
            self.devices[path] = device

    def sync_keys(self, path, device):
        self.pressed = {key for key in self.pressed if key[0] != path}
        for code in device.active_keys():
            self.pressed.add((path, code))

    def drop(self, path):
        device = self.devices.pop(path)
        try:
            device.close()
        except OSError:
            pass
        self.pressed = {key for key in self.pressed if key[0] != path}
        log(f"lost {path}")

    def read(self, timeout):
        if not self.devices:
            time.sleep(timeout)
            return
        ready, _, _ = select.select(list(self.devices.values()), [], [],
                                    timeout)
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
            except OSError:
                # Unplugged
                self.drop(device.path)

    def report(self):
        connected = bool(self.devices)
        if connected != self.was_connected:
            self.was_connected = connected
            self.connected.emit(connected)
        held = bool(self.pressed)
        if held != self.was_held:
            self.was_held = held
            self.held.emit(held)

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
        self.mode = PUSH_TO_TALK
        self.connected = False
        self.held = False
        # Mute state last written to the source; None when unknown, e.g.
        # after pactl failed
        self.applied = None
        self.failed = False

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
        self.pedal.connected.connect(self.on_connected)
        self.pedal.held.connect(self.on_held)
        self.pedal.start()

        resync = QTimer(app)
        resync.timeout.connect(self.resync)
        resync.start(RESYNC_MS)
        self.resync_timer = resync

        # EasyEffects recreates its source unmuted when it restarts; mute
        # the new one right away instead of waiting for the next resync
        self.events = QProcess(app)
        self.events.setProgram(pactl)
        self.events.setArguments(["subscribe"])
        environment = QProcessEnvironment.systemEnvironment()
        environment.insert("LC_ALL", "C")
        self.events.setProcessEnvironment(environment)
        self.events.readyReadStandardOutput.connect(self.on_events)
        # finished: pactl exited (e.g. pipewire-pulse restarted);
        # errorOccurred also covers a failed start
        self.events.finished.connect(self.restart_events)
        self.events.errorOccurred.connect(self.restart_events)
        self.events.start()

    def on_connected(self, connected):
        self.connected = connected
        self.apply()

    def on_held(self, held):
        self.held = held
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
        new_source = False
        while self.events.canReadLine():
            line = bytes(self.events.readLine()).decode(errors="replace")
            new_source = new_source or bool(NEW_SOURCE.match(line.strip()))
        # Same rule as the resync: never unmute a source the user muted,
        # unless the last write failed
        if new_source and (self.wanted_muted() or self.applied is None):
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
        self.mode = mode
        self.apply()

    def wanted_muted(self):
        return self.mode == PUSH_TO_TALK and self.connected and not self.held

    def set_muted(self, muted):
        try:
            result = subprocess.run(
                [pactl, "set-source-mute", source, "1" if muted else "0"],
                stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                timeout=PACTL_TIMEOUT,
            )
            ok = result.returncode == 0
            error = result.stderr.decode(errors="replace").strip()
        except subprocess.TimeoutExpired:
            ok, error = False, "timed out"
        except OSError as exception:
            ok, error = False, str(exception)
        # Logged once per failure streak, e.g. while EasyEffects is closed
        if not ok and not self.failed:
            log(f"pactl failed: {error}")
        elif ok and self.failed:
            log("pactl works again")
        self.applied = muted if ok else None
        self.failed = not ok

    def resync(self):
        # Only the mute is enforced periodically; an unmute is retried
        # only when the last write failed
        if self.wanted_muted() or self.applied is None:
            self.applied = None
            self.apply()

    def apply(self):
        muted = self.wanted_muted()
        if muted != self.applied:
            self.set_muted(muted)
        self.update_icon(muted)

    def update_icon(self, muted):
        self.mode_actions[self.mode].setChecked(True)
        if self.failed:
            status = "Mikrofon-Quelle nicht erreichbar"
        elif self.mode == OPEN:
            status = "Mikrofon dauerhaft an"
        elif not self.connected:
            status = "Fußpedal nicht verbunden – Mikrofon an"
        elif self.held:
            status = "Push-to-talk – sendet"
        else:
            status = "Push-to-talk – stumm"
        self.status.setText(status)
        self.icon.setToolTip(status)
        if self.failed:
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
