"""Web server of the control center.

Serves the page (index.html) and a small JSON API on 127.0.0.1; Cloudflare
Tunnel publishes it behind Cloudflare Access. Runs unprivileged and passes
every request on to the root helper (helper.py) through its socket.

Every request must carry Access's JWT (Cf-Access-Jwt-Assertion) of a person
(with an email; service tokens are refused), signed by the team's keys and
issued for this application (CONTROL_CENTER_ACCESS_AUDIENCE). Without an
audience every request is refused, so the JWT of another application of the
team can never be replayed here.
Requests that change something must be POSTs with the header
X-Control-Center, which a cross-site form cannot send.

  GET  /                                 the page
  GET  /manifest.webmanifest, /icon…     web app manifest and icons (no login)
  GET  /api/state                        status of all targets
  GET  /api/log?target=&action=&cursor=  journal of an action's last run
  GET  /api/result?target=&action=&since= structured state of an action's
                                         last run (phases, progress,
                                         packages, units, recommendation)
  GET  /api/container-log?target=&container=&cursor=
                                         newest log lines of a Docker
                                         container, or those after cursor
  GET  /api/jellyfin                     who plays something on Jellyfin
                                         right now (before reboot and
                                         power off)
  POST /api/action {target, action}      diff, switch, boot, reboot,
                                         poweroff, reboot-delayed,
                                         reboot-cancel, vm-start,
                                         vm-shutdown, vm-resume, vm-reboot,
                                         vm-destroy

Jellyfin (optional: CONTROL_CENTER_JELLYFIN_URL and the credential
jellyfin-api-key): the page asks who is watching before a reboot or power
off of the server. reboot-delayed schedules the reboot in a minute
(nixos-control) and sends every device that plays something a message;
reboot-cancel cancels it and tells these devices.
"""

import http.client
import json
import os
import socket
import sys
import threading
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlparse

import jwt

PORT = int(os.environ["CONTROL_CENTER_PORT"])
HELPER_SOCKET = os.environ["CONTROL_CENTER_HELPER_SOCKET"]
ROOT = os.environ["CONTROL_CENTER_ROOT"]
VMS = json.loads(os.environ.get("CONTROL_CENTER_VMS", "[]"))
TEAM_DOMAIN = os.environ["CONTROL_CENTER_ACCESS_TEAM_DOMAIN"]
AUDIENCE = os.environ.get("CONTROL_CENTER_ACCESS_AUDIENCE") or None

TARGETS = ["host", *VMS]
# Files of the page (path: file, content type). Manifest and icons are no
# secret and served without Access's JWT: phones fetch them for installing
# the app without the login cookie (bypass paths in cloudflare/apps.tf).
FILES = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/manifest.webmanifest": ("manifest.webmanifest", "application/manifest+json"),
    "/icon.svg": ("icon.svg", "image/svg+xml"),
    "/icon-rounded.svg": ("icon-rounded.svg", "image/svg+xml"),
    "/icon-192.png": ("icon-192.png", "image/png"),
    "/icon-512.png": ("icon-512.png", "image/png"),
    "/icon-maskable-512.png": ("icon-maskable-512.png", "image/png"),
    "/apple-touch-icon.png": ("apple-touch-icon.png", "image/png"),
    "/favicon.ico": ("icon-192.png", "image/png"),
}
PUBLIC = set(FILES) - {"/"}
ACTIONS = ("diff", "switch", "boot", "reboot", "poweroff", "reboot-delayed", "reboot-cancel")
VM_ACTIONS = ("vm-start", "vm-resume", "vm-shutdown", "vm-reboot", "vm-destroy")

jwks = jwt.PyJWKClient(f"https://{TEAM_DOMAIN}/cdn-cgi/access/certs", cache_keys=True, lifespan=3600)
pool = ThreadPoolExecutor(max_workers=8)

JELLYFIN_URL = (os.environ.get("CONTROL_CENTER_JELLYFIN_URL") or "").rstrip("/")
JELLYFIN_KEY_FILE = os.path.join(os.environ.get("CREDENTIALS_DIRECTORY", "/nonexistent"), "jellyfin-api-key")
# Sessions seen within this many seconds (Jellyfin's default list is longer)
JELLYFIN_ACTIVE_WITHIN = 600
JELLYFIN_TIMEOUT = 5
# How long clients show the message (a toast; without it a dialog to confirm)
JELLYFIN_MESSAGE_MS = 30000
REBOOT_MESSAGE = ("Server-Neustart", "Der Server wird in 1 Minute neu gestartet und ist danach in 1–2 Minuten wieder erreichbar.")
CANCEL_MESSAGE = ("Neustart abgebrochen", "Der Server wird doch nicht neu gestartet.")
# Sessions told about the scheduled reboot, to tell them of a cancel. The
# lock is held across scheduling and warning, and across cancelling and
# telling, so that a cancel waits until every warning is out (and then
# tells all of them).
notified = set()
notified_lock = threading.Lock()


class JellyfinError(Exception):
    pass


def jellyfin(method, path, body=None):
    if not JELLYFIN_URL:
        raise JellyfinError("Jellyfin ist für die Steuerzentrale nicht eingerichtet")
    try:
        with open(JELLYFIN_KEY_FILE) as f:
            key = f.read().strip()
    except OSError:
        raise JellyfinError("Der API-Schlüssel für Jellyfin fehlt")
    request = urllib.request.Request(
        JELLYFIN_URL + path,
        data=None if body is None else json.dumps(body).encode(),
        method=method,
        headers={"Authorization": f'MediaBrowser Token="{key}"', "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=JELLYFIN_TIMEOUT) as response:
            data = response.read()
    except urllib.error.HTTPError as e:
        raise JellyfinError(f"Jellyfin antwortet mit HTTP {e.code}")
    except (OSError, ValueError, http.client.HTTPException) as e:
        raise JellyfinError(f"Jellyfin nicht erreichbar: {getattr(e, 'reason', e)}")
    try:
        return json.loads(data) if data else None
    except ValueError:
        raise JellyfinError("Ungültige Antwort von Jellyfin")


def title(item):
    name = item.get("Name") or "?"
    if item.get("Type") == "Episode" and item.get("SeriesName"):
        season, episode = item.get("ParentIndexNumber"), item.get("IndexNumber")
        number = f"S{season:02d}E{episode:02d} " if isinstance(season, int) and isinstance(episode, int) else ""
        return f"{item['SeriesName']} – {number}{name}"
    return name


def playing():
    """Sessions that play something (also paused); raises JellyfinError."""
    sessions = jellyfin("GET", f"/Sessions?activeWithinSeconds={JELLYFIN_ACTIVE_WITHIN}")
    if not isinstance(sessions, list):
        raise JellyfinError("Ungültige Antwort von Jellyfin")
    return [{
        "id": s.get("Id"),
        "user": s.get("UserName") or "?",
        "device": s.get("DeviceName") or "?",
        "client": s.get("Client") or "",
        "title": title(s["NowPlayingItem"]),
        "paused": bool((s.get("PlayState") or {}).get("IsPaused")),
    } for s in sessions if isinstance(s, dict) and isinstance(s.get("NowPlayingItem"), dict) and s.get("Id")]


def jellyfin_state():
    if not JELLYFIN_URL:
        return {"configured": False, "reachable": False, "sessions": []}
    try:
        return {"reachable": True, "sessions": playing()}
    except JellyfinError as e:
        return {"reachable": False, "error": str(e), "sessions": []}


def send_message(session_id, message):
    header, text = message
    jellyfin("POST", f"/Sessions/{quote(session_id, safe='')}/Message",
             {"Header": header, "Text": text, "TimeoutMs": JELLYFIN_MESSAGE_MS})


def warn_viewers():
    """Tells every device that plays something about the reboot; returns a
    note for the page when not every one could be told. The reboot is
    already scheduled: never fails."""
    notified.clear()
    if not JELLYFIN_URL:
        return None
    try:
        sessions = playing()
    except Exception as e:  # noqa: BLE001 - the page must learn of the scheduled reboot
        return f"Die Zuschauer konnten nicht gewarnt werden: {e}"
    failed = []
    for s in sessions:
        try:
            send_message(s["id"], REBOOT_MESSAGE)
            notified.add(s["id"])
        except Exception as e:  # noqa: BLE001 - as above
            failed.append(f"{s['user']} ({s['device']}): {e}")
    if failed:
        return "Nicht gewarnt: " + "; ".join(failed)
    return None


def tell_cancelled():
    for session_id in notified:
        try:
            send_message(session_id, CANCEL_MESSAGE)
        except Exception as e:  # noqa: BLE001 - the cancel already happened
            # The session may have ended meanwhile
            print(f"Cancel message to Jellyfin session {session_id}: {e}", file=sys.stderr)
    notified.clear()


def helper(request, timeout=60):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(HELPER_SOCKET)
        s.sendall(json.dumps(request).encode() + b"\n")
        data = b""
        while chunk := s.recv(65536):
            data += chunk
    return json.loads(data)


def authenticated_email(token):
    if not token or AUDIENCE is None:
        return None
    try:
        key = jwks.get_signing_key_from_jwt(token)
        claims = jwt.decode(
            token,
            key.key,
            algorithms=["RS256"],
            issuer=f"https://{TEAM_DOMAIN}",
            audience=AUDIENCE,
            options={"require": ["exp", "iss", "aud"]},
        )
    except jwt.PyJWTError as e:
        print(f"JWT refused: {e}", file=sys.stderr)
        return None
    return claims.get("email")


def state():
    def one(target):
        try:
            result = helper({"target": target, "cmd": "status"})
        except (OSError, ValueError) as e:
            result = {"error": f"Helper nicht erreichbar oder Antwort ungültig: {e}"}
        name = socket.gethostname() if target == "host" else target
        return {"id": target, "kind": "host" if target == "host" else "vm", "name": name, **result}

    return {"targets": list(pool.map(one, TARGETS))}


class Handler(BaseHTTPRequestHandler):
    server_version = "control-center"

    def log_message(self, format, *args):
        # The page polls every second; log only what changes something
        if self.command == "POST":
            super().log_message(format, *args)

    def send(self, code, body, content_type="application/json", cache="no-store"):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", cache)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Content-Security-Policy", "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(body)

    def authorize(self):
        email = authenticated_email(self.headers.get("Cf-Access-Jwt-Assertion"))
        if email is None:
            error = "Keine gültige Cloudflare-Access-Anmeldung" if AUDIENCE else "controlCenterAccess.audience ist nicht gesetzt: alle Anfragen werden abgelehnt"
            self.send(403, {"ok": False, "error": error})
        return email

    def do_GET(self):
        self.guarded(self.get)

    def do_POST(self):
        self.guarded(self.post)

    def guarded(self, method):
        try:
            method()
        except (OSError, ValueError) as e:
            self.send(502, {"ok": False, "error": f"Helper nicht erreichbar oder Antwort ungültig: {e}"})

    def file(self, path):
        name, content_type = FILES[path]
        with open(os.path.join(ROOT, name), "rb") as f:
            self.send(200, f.read(), content_type, "no-store" if path == "/" else "public, max-age=86400")

    def get(self):
        url = urlparse(self.path)
        if url.path in PUBLIC:
            self.file(url.path)
            return
        if self.authorize() is None:
            return
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/":
            self.file("/")
        elif url.path == "/api/state":
            self.send(200, state())
        elif url.path == "/api/jellyfin":
            self.send(200, jellyfin_state())
        elif url.path == "/api/log" and query.get("target") in TARGETS and query.get("action") in ACTIONS[:3]:
            request = {"target": query["target"], "cmd": "log", "action": query["action"]}
            if query.get("cursor"):
                request["cursor"] = query["cursor"]
            self.send(200, helper(request))
        elif url.path == "/api/container-log" and query.get("target") in TARGETS and query.get("container"):
            request = {"target": query["target"], "cmd": "container-log", "container": query["container"]}
            if query.get("cursor"):
                request["cursor"] = query["cursor"]
            self.send(200, helper(request))
        elif url.path == "/api/result" and query.get("target") in TARGETS and query.get("action") in ACTIONS[:3]:
            request = {"target": query["target"], "cmd": "result", "action": query["action"]}
            try:
                request["since"] = float(query["since"])
            except (KeyError, ValueError):
                pass
            self.send(200, helper(request))
        else:
            self.send(404, {"ok": False, "error": "Nicht gefunden"})

    def post(self):
        email = self.authorize()
        if email is None:
            return
        if self.path != "/api/action" or self.headers.get("X-Control-Center") != "1":
            self.send(404, {"ok": False, "error": "Nicht gefunden"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(min(length, 4096)))
            target, action = body["target"], body["action"]
        except (ValueError, KeyError, TypeError):
            self.send(400, {"ok": False, "error": "Ungültige Anfrage"})
            return
        if target not in TARGETS or action not in (ACTIONS if target == "host" else ACTIONS[:3] + VM_ACTIONS):
            self.send(400, {"ok": False, "error": "Unbekanntes Ziel oder unbekannte Aktion"})
            return
        print(f"{email}: {action} on {target}", file=sys.stderr)
        if action.startswith("vm-"):
            request = {"target": target, "cmd": "vm", "action": action[len("vm-"):]}
        else:
            request = {"target": target, "cmd": "start", "action": action}
        if action in ("reboot-delayed", "reboot-cancel"):
            # warn_viewers and tell_cancelled run under the lock only
            with notified_lock:
                result = helper(request, timeout=180)
                if result.get("ok") and action == "reboot-delayed":
                    note = warn_viewers()
                    if note:
                        result["warning"] = note
                elif result.get("ok"):
                    tell_cancelled()
        else:
            result = helper(request, timeout=180)
        self.send(200, result)


def main():
    if AUDIENCE is None:
        print("CONTROL_CENTER_ACCESS_AUDIENCE not set: refusing every request until the audience of the Access application is configured", file=sys.stderr)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
