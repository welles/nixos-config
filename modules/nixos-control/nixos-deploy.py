"""Diff, switch and boot of this host for the control center.

Runs as root in the units nixos-control-{diff,switch,boot} and does what
`nixos-diff`, `nh os switch` and `nh os boot` do, but records every step as
structured data instead of only printing it: the phases, the build and
download progress from Nix's internal-json log, the package changes between
the running and the new system, the unit changes of the activation and (for
diff) the recommendation for switch or boot. The state goes to
/run/nixos-control/run-ACTION.json while the run goes on; `nixos-control
result ACTION` returns it. A readable log still goes to the journal.

  nixos-deploy diff|switch|boot INSTALLABLE

INSTALLABLE is the system's toplevel, e.g.
github:owner/repo#nixosConfigurations.host.config.system.build.toplevel
"""

import json
import os
import re
import signal
import subprocess
import sys
import threading
import time

STATE_DIR = "/run/nixos-control"
PROFILE = "/nix/var/nix/profiles/system"
CURRENT = "/run/current-system"
BOOTED = "/run/booted-system"
NIX_FLAGS = ["--extra-experimental-features", "nix-command flakes"]
# Shortest interval between two writes of the state file
WRITE_INTERVAL = 0.5
# Longest lists in the state file (built and fetched paths, packages)
LIST_LIMIT = 5000
TEXT_LIMIT = 20000
RUNNING_LIMIT = 12
SIZE_BATCH = 1000
# Units whose restart interrupts the desktop session, the network, SSH or containers
CRITICAL = re.compile(r"^(display-manager|NetworkManager|sshd|systemd-logind|wpa_supplicant|iwd|tailscaled|docker)\.service$")
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07|\r")
STORE_PATH = re.compile(r"^/nix/store/[0-9a-z]{32}-(.+)$")
# Output names a store path may end with ("gcc-14.2.0-lib")
OUTPUT = re.compile(r"(.*)-([a-z]+|lib32|lib64)")
ACTIONS = ("diff", "switch", "boot")
PHASES = {
    "diff": ("evaluate", "build", "compare", "check"),
    "switch": ("evaluate", "build", "compare", "activate"),
    "boot": ("evaluate", "build", "compare", "bootloader"),
}

# Activity and result types of Nix's internal-json log (libutil/logging.hh)
ACT_COPY_PATH = 100
ACT_FILE_TRANSFER = 101
ACT_REALISE = 102
ACT_COPY_PATHS = 103
ACT_BUILDS = 104
ACT_BUILD = 105
ACT_SUBSTITUTE = 108
REALISING = {ACT_COPY_PATH, ACT_REALISE, ACT_COPY_PATHS, ACT_BUILDS, ACT_BUILD, ACT_SUBSTITUTE}
RES_BUILD_LOG_LINE = 101
RES_SET_PHASE = 104
RES_PROGRESS = 105
RES_SET_EXPECTED = 106
RES_POST_BUILD_LOG_LINE = 107

# printMissing's headers before the lists of paths to build and to fetch
PLAN_BUILD = re.compile(r"^(?:this derivation|these (\d+) derivations) will be built:$")
PLAN_FETCH = re.compile(r"^(?:this path|these (\d+) paths) will be fetched \(([\d.]+) (\w+) download, ([\d.]+) (\w+) unpacked\):$")
UNITS_PREFIX = {"KiB": 1024, "MiB": 1024 ** 2, "GiB": 1024 ** 3, "TiB": 1024 ** 4}
FAILED_DRV = re.compile(r"(?:builder for|Cannot build|build of) '(/nix/store/[^']+\.drv)")

# switch-to-configuration's reports (pkgs/by-name/sw/switch-to-configuration-ng)
UNIT_LIST = re.compile(r"^(would )?(NOT )?(stopping|stop|restarting|restart|reloading|reload|starting|start)(?: \(post-activation\))? the following (changed |user )?units: (.*)$")
NEW_UNITS = re.compile(r"^the following new units were started: (.*)$")
FAILED_UNITS = re.compile(r"^warning: the following (user )?units failed: (.*)$")
VERBS = {"stop": "stop", "restart": "restart", "reload": "reload", "start": "start"}


class Failure(Exception):
    pass


class Stopped(Exception):
    pass


def log(text):
    print(text, flush=True)


def plain(text):
    return ANSI.sub("", text)


def store_name(path):
    m = STORE_PATH.match(path)
    name = m.group(1) if m else os.path.basename(path)
    return name[:-len(".drv")] if name.endswith(".drv") else name


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return None


def capture(cmd, timeout=600):
    result = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    if result.returncode != 0:
        raise Failure(f"{' '.join(cmd[:3])} ist fehlgeschlagen:\n{plain(result.stderr).strip()}"[:TEXT_LIMIT])
    return result.stdout


def size_of(value, unit):
    return int(float(value) * UNITS_PREFIX.get(unit, 1))


class Run:
    """The state file of this run"""

    def __init__(self, action):
        self.path = f"{STATE_DIR}/run-{action}.json"
        self.last_write = 0.0
        # Writes skipped by the throttle are done by flush() once the
        # interval passed, also when the child prints nothing more
        self.lock = threading.RLock()
        self.pending = None
        self.data = {
            "version": 1,
            "action": action,
            "invocation": os.environ.get("INVOCATION_ID"),
            "started": time.time(),
            "finished": None,
            "status": "running",
            "phases": [{"id": p, "status": "pending", "started": None, "finished": None} for p in PHASES[action]],
            "progress": None,
            "build": None,
            "system": None,
            "packages": None,
            "activation": None,
            "recommendation": None,
            "generation": None,
            "warnings": [],
            "error": None,
        }
        os.makedirs(STATE_DIR, mode=0o755, exist_ok=True)
        self.save()
        threading.Thread(target=self.flush, daemon=True).start()

    def flush(self):
        while True:
            time.sleep(WRITE_INTERVAL)
            with self.lock:
                if self.pending is not None:
                    self.save(self.pending)

    def phase(self, pid):
        now = time.time()
        for p in self.data["phases"]:
            if p["status"] == "running":
                p["status"], p["finished"] = "done", now
        for p in self.data["phases"]:
            if p["id"] == pid:
                p["status"], p["started"] = "running", now
        log(f"=== {pid} ===")
        self.save()

    def skip(self, pid):
        for p in self.data["phases"]:
            if p["id"] == pid:
                p["status"] = "skipped"

    def finish(self, status, error=None):
        now = time.time()
        for p in self.data["phases"]:
            if p["status"] == "running":
                p["status"], p["finished"] = ("done" if status == "succeeded" else "failed"), now
        self.data.update(status=status, finished=now)
        if error:
            self.data["error"] = error[:TEXT_LIMIT]
        self.save()

    def save(self, update=None, force=True):
        with self.lock:
            if not force and time.monotonic() - self.last_write < WRITE_INTERVAL:
                self.pending = update or (lambda: None)
                return
            self.pending = None
            if update:
                update()
            self.write()

    def write(self):
        tmp = f"{self.path}.tmp"
        # Only for root, like the journal it mirrors
        with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
            os.fchmod(f.fileno(), 0o600)
            json.dump(self.data, f)
        os.replace(tmp, self.path)
        self.last_write = time.monotonic()


class Progress:
    """Build and download progress from Nix's internal-json log, counted like
    Nix's own progress bar (libmain/progress-bar.cc)"""

    def __init__(self):
        self.acts = {}
        self.types = {}
        self.realising = False
        self.eval_text = None
        self.plan = None
        self.planned_builds = []
        self.fetch_plan = None
        self.built = []
        self.fetched = []
        self.failed_drvs = set()
        # Events so far, and the event of the first error: builds that stop
        # after it were cancelled, not finished
        self.events = 0
        self.first_error = None
        self.errors = []
        self.warnings = []

    def totals(self, kind):
        return self.types.setdefault(kind, {"done": 0, "expected": 0, "failed": 0})

    @staticmethod
    def counted(act):
        # Downloads of the flake and its inputs during evaluation are no part of the build
        return not (act["type"] == ACT_FILE_TRANSFER and not act["parent"])

    def handle(self, event):
        self.events += 1
        action = event.get("action")
        if action == "start":
            self.start(event)
        elif action == "stop":
            self.stop(event.get("id"))
        elif action == "result":
            self.result(event)
        elif action == "msg":
            self.message(event.get("level", 3), event.get("msg", ""))

    def start(self, event):
        kind = event.get("type", 0)
        fields = event.get("fields") or []
        act = {"type": kind, "parent": event.get("parent", 0), "text": event.get("text", ""), "fields": fields,
               "done": 0, "expected": 0, "running": 0, "failed": 0, "expectedByType": {},
               "started": time.time(), "phase": None, "line": None}
        self.acts[event.get("id")] = act
        if kind in REALISING:
            self.realising = True
        elif not self.realising and act["text"] and event.get("level", 9) <= 4:
            self.eval_text = plain(act["text"])
        if kind == ACT_BUILD and fields:
            log(f"building {store_name(fields[0])}")
        elif kind == ACT_COPY_PATH and fields:
            log(f"copying {store_name(fields[0])}")

    def stop(self, aid):
        act = self.acts.pop(aid, None)
        if act is None:
            return
        if self.counted(act):
            totals = self.totals(act["type"])
            totals["done"] += act["done"]
            totals["failed"] += act["failed"]
        for kind, expected in act["expectedByType"].items():
            self.totals(kind)["expected"] -= expected
        if act["type"] == ACT_BUILD and act["fields"] and act["fields"][0] not in self.failed_drvs:
            if len(self.built) < LIST_LIMIT:
                self.built.append({"name": store_name(act["fields"][0]), "seconds": round(time.time() - act["started"], 1),
                                   "drv": act["fields"][0], "event": self.events})
        elif act["type"] == ACT_COPY_PATH and act["fields"] and len(self.fetched) < LIST_LIMIT:
            self.fetched.append({"name": store_name(act["fields"][0]), "size": act["expected"] or act["done"]})

    def result(self, event):
        act = self.acts.get(event.get("id"))
        fields = event.get("fields") or []
        if act is None:
            return
        kind = event.get("type")
        if kind == RES_PROGRESS and len(fields) >= 4:
            act["done"], act["expected"], act["running"], act["failed"] = fields[:4]
        elif kind == RES_SET_EXPECTED and len(fields) >= 2:
            sub, expected = int(fields[0]), fields[1]
            totals = self.totals(sub)
            totals["expected"] += expected - act["expectedByType"].get(sub, 0)
            act["expectedByType"][sub] = expected
        elif kind == RES_SET_PHASE and fields:
            act["phase"] = fields[0]
        elif kind in (RES_BUILD_LOG_LINE, RES_POST_BUILD_LOG_LINE) and fields:
            line = plain(str(fields[0])).rstrip()
            act["line"] = line[-300:]
            if act["fields"]:
                log(f"{store_name(act['fields'][0])}> {line}")

    def message(self, level, msg):
        text = plain(msg)
        if level <= 3:
            log(msg)
        m = PLAN_BUILD.match(text)
        if m:
            self.plan = "build"
            return
        m = PLAN_FETCH.match(text)
        if m:
            self.plan = "fetch"
            self.fetch_plan = {"count": int(m.group(1) or 1), "download": size_of(m.group(2), m.group(3)),
                               "unpacked": size_of(m.group(4), m.group(5))}
            return
        if self.plan and text.startswith("  /nix/store/"):
            if self.plan == "build" and len(self.planned_builds) < LIST_LIMIT:
                self.planned_builds.append(store_name(text.strip()))
            return
        self.plan = None
        if level == 0:
            self.errors.append(text)
            if self.first_error is None:
                self.first_error = self.events
            self.failed_drvs.update(FAILED_DRV.findall(text))
        elif level == 1 and text.startswith("warning:") and len(self.warnings) < 50:
            self.warnings.append(text[len("warning:"):].strip())

    def finished_builds(self):
        """Builds that finished: not failed, and not stopped after the first
        error (Nix cancels the other builds then)"""
        return [{"name": b["name"], "seconds": b["seconds"]} for b in self.built
                if b["drv"] not in self.failed_drvs and (self.first_error is None or b["event"] < self.first_error)]

    def total(self, kind):
        totals = self.totals(kind)
        done, expected, running, failed = totals["done"], totals["done"], 0, totals["failed"]
        for act in self.acts.values():
            if act["type"] == kind and self.counted(act):
                done += act["done"]
                expected += act["expected"]
                running += act["running"]
                failed += act["failed"]
        return {"done": done, "expected": max(expected, totals["expected"]), "running": running, "failed": failed}

    def running(self):
        items = []
        for act in self.acts.values():
            if not act["fields"]:
                continue
            if act["type"] == ACT_BUILD:
                items.append({"kind": "build", "name": store_name(act["fields"][0]), "phase": act["phase"],
                              "line": act["line"], "started": act["started"]})
            elif act["type"] == ACT_COPY_PATH:
                items.append({"kind": "fetch", "name": store_name(act["fields"][0]), "done": act["done"],
                              "expected": act["expected"], "started": act["started"]})
        items.sort(key=lambda i: (i["kind"] != "build", i["started"]))
        return items

    def summary(self):
        running = self.running()
        return {
            "evaluating": not self.realising,
            "evalText": self.eval_text,
            "builds": self.total(ACT_BUILDS),
            "paths": self.total(ACT_COPY_PATHS),
            "download": self.total(ACT_FILE_TRANSFER),
            "unpacked": self.total(ACT_COPY_PATH),
            "fetchPlan": self.fetch_plan,
            "plannedBuilds": self.planned_builds[:200],
            "running": running[:RUNNING_LIMIT],
            "moreRunning": max(0, len(running) - RUNNING_LIMIT),
        }


def build_line(run, progress, line, other, building):
    """One line of nix build's stderr; returns whether the build phase began"""
    if line.startswith("@nix "):
        try:
            progress.handle(json.loads(line[len("@nix "):]))
        except (ValueError, TypeError, AttributeError, IndexError):
            pass
    elif line.strip():
        log(line.rstrip())
        other.append(plain(line.rstrip()))
    if progress.realising and not building:
        building = True
        run.data["progress"] = progress.summary()
        run.phase("build")
    run.save(lambda: run.data.update(progress=progress.summary()), force=False)
    return building


def build(run, installable, out_link):
    """nix build with Nix's internal-json log; returns the new system's path"""
    progress = Progress()
    cmd = ["nix", "build", *NIX_FLAGS, installable, "--out-link", out_link, "--refresh",
           "--log-format", "internal-json", "-v"]
    log(" ".join(cmd))
    other = []
    with subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors="replace") as proc:
        building = False
        for line in proc.stderr:
            # The flush thread reads the progress: one line at a time under the lock
            with run.lock:
                building = build_line(run, progress, line, other, building)
        code = proc.wait()
    with run.lock:
        run.data["progress"] = progress.summary()
    run.data["warnings"] = progress.warnings
    run.data["build"] = {
        "built": progress.finished_builds(),
        "fetched": progress.fetched,
        "failed": sorted(store_name(d) for d in progress.failed_drvs),
        "download": progress.total(ACT_FILE_TRANSFER)["done"],
        "unpacked": progress.total(ACT_COPY_PATH)["done"],
    }
    if code != 0:
        text = "\n".join(progress.errors or other[-30:]) or f"nix build endete mit {code}"
        # Without any realisation the evaluation failed: that phase fails
        raise Failure(text)
    if not building:
        run.phase("build")
    new = os.path.realpath(out_link)
    if not os.path.isdir(new):
        raise Failure("nix build hat kein Ergebnis geliefert")
    return new


# --- packages ------------------------------------------------------------------

def drv_name(name):
    """Name and version like Nix's DrvName: the version starts at the first
    dash that is not followed by a letter"""
    for i, c in enumerate(name):
        if c == "-" and i + 1 < len(name) and not name[i + 1].isalpha():
            return name[:i], name[i + 1:]
    return name, ""


def package_of(path):
    name = store_name(path)
    m = OUTPUT.fullmatch(name)
    if m:
        pname, version = drv_name(m.group(1))
        # Only an output suffix if a version precedes it ("system-path" stays)
        if version:
            return pname, version
    return drv_name(name)


def closure(path):
    """{store path: NAR size} of the closure"""
    paths = capture(["nix-store", "--query", "--requisites", path]).split()
    sizes = []
    # In batches: a big closure as one argument list would exceed ARG_MAX
    for i in range(0, len(paths), SIZE_BATCH):
        sizes += capture(["nix-store", "--query", "--size", *paths[i:i + SIZE_BATCH]]).split()
    return {p: int(s) for p, s in zip(paths, sizes)}


def system_packages(system):
    """The packages of environment.systemPackages: the references of the system's sw"""
    sw = os.path.realpath(f"{system}/sw")
    if not STORE_PATH.match(sw) or not os.path.isdir(sw):
        return set()
    try:
        return {package_of(p)[0] for p in capture(["nix-store", "--query", "--references", sw]).split()}
    except Failure:
        return set()


def version_key(version):
    return [(0, int(p)) if p.isdigit() else (1, p) for p in re.findall(r"\d+|[A-Za-z]+", version)]


def group(paths):
    """{package name: {"versions": {version: size}, "paths": set, "size": int}}"""
    packages = {}
    for path, size in paths.items():
        name, version = package_of(path)
        p = packages.setdefault(name, {"versions": {}, "paths": set(), "size": 0})
        p["versions"][version] = p["versions"].get(version, 0) + size
        p["paths"].add(path)
        p["size"] += size
    return packages


def package_diff(old_system, new_system):
    old_closure, new_closure = closure(old_system), closure(new_system)
    old, new = group(old_closure), group(new_closure)
    selected = system_packages(old_system) | system_packages(new_system)
    changes = []
    rebuilt = 0
    for name in sorted(set(old) | set(new), key=str.lower):
        o, n = old.get(name), new.get(name)
        if o and n and o["paths"] == n["paths"]:
            continue
        ov = set(o["versions"]) if o else set()
        nv = set(n["versions"]) if n else set()
        entry = {
            "name": name,
            "old": sorted(ov - nv, key=version_key),
            "new": sorted(nv - ov, key=version_key),
            "delta": (n["size"] if n else 0) - (o["size"] if o else 0),
            "selected": name in selected,
        }
        if not o:
            entry["kind"] = "added"
            entry["new"] = sorted(nv, key=version_key)
        elif not n:
            entry["kind"] = "removed"
            entry["old"] = sorted(ov, key=version_key)
        elif ov != nv:
            entry["kind"] = "updated"
            if not entry["old"] or not entry["new"]:
                # Only a second version came or went: show both sets in full
                entry["old"], entry["new"] = sorted(ov, key=version_key), sorted(nv, key=version_key)
            else:
                a, b = version_key(entry["old"][-1]), version_key(entry["new"][-1])
                entry["direction"] = "up" if b > a else "down" if b < a else None
        else:
            entry["kind"] = "rebuilt"
            rebuilt += 1
        changes.append(entry)
    # Rebuilt packages (same version, other inputs) make up most of a nixpkgs
    # update; the list keeps the others first
    changes.sort(key=lambda e: e["kind"] == "rebuilt")
    return {
        "changes": changes[:LIST_LIMIT],
        "truncated": len(changes) > LIST_LIMIT,
        "counts": {k: sum(1 for e in changes if e["kind"] == k) for k in ("updated", "added", "removed", "rebuilt")},
        "oldSize": sum(old_closure.values()),
        "newSize": sum(new_closure.values()),
        "oldPaths": len(old_closure),
        "newPaths": len(new_closure),
    }


# --- activation ----------------------------------------------------------------

def empty_activation():
    lists = {k: [] for k in ("stop", "restart", "reload", "start", "skipped", "started", "failed")}
    return {**lists, "user": {k: [] for k in lists}, "systemd": False, "swapStop": [], "exitCode": None}


def parse_activation_line(activation, line):
    text = plain(line).strip()
    m = UNIT_LIST.match(text)
    if m:
        _, negated, verb, scope, units = m.groups()
        key = "skipped" if negated else next(v for k, v in VERBS.items() if verb.startswith(k))
        target = activation["user"] if scope == "user " else activation
        target[key].extend(u for u in units.split(", ") if u and u not in target[key])
        return
    m = NEW_UNITS.match(text)
    if m:
        activation["started"].extend(u for u in m.group(1).split(", ") if u)
        return
    m = FAILED_UNITS.match(text)
    if m:
        target = activation["user"] if m.group(1) else activation
        target["failed"].extend(u for u in m.group(2).split(", ") if u)
        return
    if text in ("would restart systemd", "restarting systemd..."):
        activation["systemd"] = True
    elif text.startswith(("would stop swap device: ", "stopping swap device: ")):
        activation["swapStop"].append(text.split(": ", 1)[1])


def switch_to_configuration(run, system, mode):
    """Runs switch-to-configuration and records its unit changes as it goes"""
    activation = empty_activation()
    run.data["activation"] = activation
    output = []
    cmd = [f"{system}/bin/switch-to-configuration", mode]
    log(" ".join(cmd))
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace") as proc:
        for line in proc.stdout:
            if mode != "dry-activate":
                log(line.rstrip())
            output.append(plain(line.rstrip()))
            with run.lock:
                parse_activation_line(activation, line)
                run.save(force=False)
        activation["exitCode"] = proc.wait()
    if mode == "dry-activate":
        log("\n".join(output))
    run.save()
    return activation, output


# --- recommendation ------------------------------------------------------------

def same(a, b, name):
    return os.path.realpath(os.path.join(a, name)) == os.path.realpath(os.path.join(b, name))


def kernel_version(system):
    return store_name(os.path.dirname(os.path.realpath(f"{system}/kernel")))


def systemd_version(system):
    return store_name(os.path.realpath(f"{system}/systemd")).split("-", 1)[-1]


def has_nvidia(system):
    for root, _, files in os.walk(f"{system}/kernel-modules/lib/modules", followlinks=True):
        if any(f.startswith("nvidia.ko") for f in files):
            return True
    return False


def reboot_differs(system):
    """An earlier switch left kernel, initrd, parameters or modules different
    from the booted system"""
    unchanged = all(same(BOOTED, system, name) for name in ("kernel", "initrd", "kernel-modules"))
    return not unchanged or read(f"{BOOTED}/kernel-params") != read(f"{system}/kernel-params")


def recommend(new, dry=None, dry_failed=False):
    """What a switch to the new system would mean, as nixos-diff judges it:
    reasons for boot (switch would fail or break something), for a reboot
    (changes take effect only then) and notes"""
    boot, reboot, notes = [], [], []
    if not same(BOOTED, new, "kernel"):
        reboot.append({"text": f"Neuer Kernel ({kernel_version(new)})"})
    if not same(BOOTED, new, "initrd"):
        reboot.append({"text": "initrd geändert"})
    if read(f"{BOOTED}/kernel-params") != read(f"{new}/kernel-params"):
        reboot.append({"text": "Kernel-Parameter geändert"})
    # Modules changed for the same kernel: an out-of-tree driver was updated,
    # whose new userspace would not match the loaded module
    if same(BOOTED, new, "kernel") and not same(BOOTED, new, "kernel-modules"):
        if has_nvidia(new):
            boot.append({"text": "NVIDIA-Treiber geändert: der neue Userspace passt nicht zum geladenen Kernel-Modul"})
        else:
            boot.append({"text": "Kernel-Module für den laufenden Kernel geändert (Treiber-Update)"})
    # Changed switch inhibitors (e.g. the D-Bus implementation) make switch refuse
    try:
        with open(f"{CURRENT}/switch-inhibitors") as f:
            old_inhibitors = json.load(f)
        with open(f"{new}/switch-inhibitors") as f:
            new_inhibitors = json.load(f)
        for key, value in old_inhibitors.items():
            if key in new_inhibitors and new_inhibitors[key] != value:
                boot.append({"text": f"Switch-Inhibitor geändert, switch würde abbrechen: {key}: {value} → {new_inhibitors[key]}"})
    except (OSError, ValueError, AttributeError):
        pass
    for unit in ("dbus.service", "dbus-broker.service"):
        path = f"etc/systemd/system/{unit}"
        if os.path.exists(f"{new}/{path}") and not same(CURRENT, new, path):
            reboot.append({"text": f"{unit} geändert (wirkt erst nach einem Neustart)", "units": [unit]})
    if not same(CURRENT, new, "systemd"):
        reboot.append({"text": f"systemd aktualisiert: {systemd_version(CURRENT)} → {systemd_version(new)} (wird beim Switch neu ausgeführt, meist unproblematisch)"})

    if dry_failed:
        notes.append({"text": "dry-activate ist fehlgeschlagen, die Dienständerungen sind unbekannt"})
    elif dry is not None:
        skipped = dry["skipped"] + dry["user"]["skipped"]
        if skipped:
            notes.append({"text": "Nicht neu gestartet, die alte Version läuft bis zum Neustart oder neuen Login weiter", "units": skipped})
        touched = [u for u in dry["stop"] + dry["restart"] if CRITICAL.match(u)]
        if touched:
            notes.append({"text": "Switch würde stoppen oder neu starten (unterbricht Desktop-Sitzung, Netzwerk, SSH oder Container)", "units": touched})

    if boot:
        verdict = "boot"
    elif reboot:
        verdict = "boot-recommended"
    elif dry_failed:
        verdict = "unknown"
    elif notes:
        verdict = "switch-notes"
    else:
        verdict = "switch"
    return {"verdict": verdict, "boot": boot, "reboot": reboot, "notes": notes}


# --- the run -------------------------------------------------------------------

def system_info(path):
    revision = (read(f"{path}/etc/nixos-configuration-revision") or "").split()
    return {
        "path": path,
        "version": read(f"{path}/nixos-version"),
        "revision": revision[0] if revision and revision[0] != "unknown" else None,
    }


def generation():
    m = re.fullmatch(r"system-(\d+)-link", os.readlink(PROFILE)) if os.path.islink(PROFILE) else None
    return int(m.group(1)) if m else None


def deploy(run, action, installable):
    out_link = f"{STATE_DIR}/result-{action}"
    run.phase("evaluate")
    try:
        new = build(run, installable, out_link)
        current = os.path.realpath(CURRENT)
        unchanged = new == current
        run.data["system"] = {"current": system_info(current), "new": system_info(new), "unchanged": unchanged}

        run.phase("compare")
        if not unchanged:
            # Only information: a failure must not stop a switch or boot
            try:
                run.data["packages"] = package_diff(current, new)
            except (Failure, OSError, subprocess.TimeoutExpired) as e:
                log(f"package diff failed: {e}")
                run.data["warnings"].append(f"Paketvergleich fehlgeschlagen: {str(e)[:500]}")

        if action == "diff":
            if unchanged:
                run.skip("check")
                run.data["recommendation"] = {"verdict": "none", "boot": [], "reboot": [], "notes": [],
                                              "rebootPending": reboot_differs(new)}
                return
            run.phase("check")
            dry, _ = switch_to_configuration(run, new, "dry-activate")
            run.data["recommendation"] = recommend(new, dry, dry["exitCode"] != 0)
            return

        # What the new system means for a reboot, judged before activating it
        run.data["recommendation"] = recommend(new) if not unchanged else None
        run.phase("activate" if action == "switch" else "bootloader")
        capture(["nix-env", "--profile", PROFILE, "--set", new])
        run.data["generation"] = generation()
        activation, output = switch_to_configuration(run, new, action)
        if activation["exitCode"] != 0:
            failed = activation["failed"] + activation["user"]["failed"]
            if failed:
                raise Failure(f"Folgende Units sind fehlgeschlagen: {', '.join(failed)}")
            raise Failure("\n".join(output[-30:]) or f"switch-to-configuration endete mit {activation['exitCode']}")
    finally:
        try:
            os.unlink(out_link)
        except OSError:
            pass


def stopped(signum, frame):
    raise Stopped()


def main(args):
    if len(args) != 2 or args[0] not in ACTIONS:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    action, installable = args
    signal.signal(signal.SIGTERM, stopped)
    run = Run(action)
    try:
        deploy(run, action, installable)
    except Failure as e:
        log(f"error: {e}")
        run.finish("failed", str(e))
        sys.exit(1)
    except Stopped:
        run.finish("failed", "Der Lauf wurde abgebrochen")
        sys.exit(1)
    except Exception as e:  # noqa: BLE001 - recorded for the page, then re-raised
        run.finish("failed", f"{type(e).__name__}: {e}")
        raise
    run.finish("succeeded")


if __name__ == "__main__":
    main(sys.argv[1:])
