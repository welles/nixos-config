#!/usr/bin/env python3
"""Push-to-talk with a USB foot pedal, with a tray icon to switch modes.

Usage: foot-pedal-push-to-talk VENDOR PRODUCT SOURCE PACTL

The pedal's input devices are grabbed exclusively, so the key it sends never
reaches the focused window. In push-to-talk mode SOURCE is muted except while
any key or button of the pedal is held; in open mode it stays unmuted.
Without the pedal plugged in, the mic stays unmuted. SIGUSR1 switches the
mode (see push-to-talk-toggle).
"""

import select
import signal
import subprocess
import sys
import time

import evdev
from PyQt6.QtCore import QThread, QTimer, pyqtSignal
from PyQt6.QtGui import QAction, QActionGroup, QIcon
from PyQt6.QtWidgets import QApplication, QMenu, QSystemTrayIcon

vendor, product, source, pactl = sys.argv[1:5]
vendor, product = int(vendor, 16), int(product, 16)

# EasyEffects recreates its source unmuted when it restarts; the mute state is
# set again at this interval so the mic never stays open by accident
RESYNC_MS = 5000

PUSH_TO_TALK = "ptt"
OPEN = "open"


class Pedal(QThread):
    """Reads the pedal and reports whether it is plugged in and held."""

    connected = pyqtSignal(bool)
    held = pyqtSignal(bool)

    def find(self):
        devices = []
        for path in evdev.list_devices():
            device = evdev.InputDevice(path)
            info = device.info
            keys = evdev.ecodes.EV_KEY in device.capabilities()
            if info.vendor == vendor and info.product == product and keys:
                devices.append(device)
            else:
                device.close()
        return devices

    def read(self, devices):
        for device in devices:
            device.grab()
        self.connected.emit(True)
        pressed = set()
        while True:
            ready, _, _ = select.select(devices, [], [])
            before = bool(pressed)
            for device in ready:
                for event in device.read():
                    if event.type != evdev.ecodes.EV_KEY:
                        continue
                    key = (device.path, event.code)
                    if event.value == 1:
                        pressed.add(key)
                    elif event.value == 0:
                        pressed.discard(key)
            if bool(pressed) != before:
                self.held.emit(bool(pressed))

    def run(self):
        while True:
            devices = self.find()
            if not devices:
                time.sleep(2)
                continue
            try:
                self.read(devices)
            except OSError:
                # Unplugged
                self.held.emit(False)
                self.connected.emit(False)
            finally:
                for device in devices:
                    device.close()


class Tray:
    def __init__(self, app):
        self.mode = PUSH_TO_TALK
        self.connected = False
        self.held = False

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

        self.pedal = Pedal()
        self.pedal.connected.connect(self.on_connected)
        self.pedal.held.connect(self.on_held)
        self.pedal.start()

        resync = QTimer(app)
        resync.timeout.connect(self.apply)
        resync.start(RESYNC_MS)
        self.resync = resync

        self.apply()
        self.icon.show()

    def on_connected(self, connected):
        self.connected = connected
        self.apply()

    def on_held(self, held):
        self.held = held
        self.apply()

    def on_activated(self, reason):
        if reason == QSystemTrayIcon.ActivationReason.Trigger:
            self.toggle()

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

    def apply(self):
        muted = self.mode == PUSH_TO_TALK and self.connected and not self.held
        subprocess.run(
            [pactl, "set-source-mute", source, "1" if muted else "0"],
            stderr=subprocess.DEVNULL,
        )

        self.mode_actions[self.mode].setChecked(True)
        if self.mode == OPEN:
            status = "Mikrofon dauerhaft an"
        elif not self.connected:
            status = "Fußpedal nicht verbunden – Mikrofon an"
        elif self.held:
            status = "Push-to-talk – sendet"
        else:
            status = "Push-to-talk – stumm"
        self.status.setText(status)
        self.icon.setToolTip(status)
        name = ("microphone-sensitivity-muted" if muted
                else "audio-input-microphone")
        self.icon.setIcon(QIcon.fromTheme(name))


def main():
    app = QApplication(sys.argv[:1])
    app.setApplicationName("Fußpedal Push-to-talk")
    app.setDesktopFileName("push-to-talk-toggle")
    app.setQuitOnLastWindowClosed(False)
    tray = Tray(app)

    # Python only runs signal handlers between bytecodes, so a short timer
    # gives the interpreter a chance while Qt's event loop waits
    signal.signal(signal.SIGUSR1,
                  lambda *_: QTimer.singleShot(0, lambda: tray.toggle(True)))
    wake = QTimer(app)
    wake.timeout.connect(lambda: None)
    wake.start(250)

    app.exec()


if __name__ == "__main__":
    main()
