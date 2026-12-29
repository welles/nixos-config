"""Remote control of this NixOS host for the control center.

Runs as root, called by the control center's helper: directly on the server,
through the QEMU guest agent in its VMs. Every command prints one JSON object.

  nixos-control status                 state of the host and of the units
  nixos-control start ACTION           diff, switch, boot, reboot, poweroff,
                                       reboot-delayed (in REBOOT_DELAY
                                       seconds), reboot-cancel (of a
                                       delayed reboot)
  nixos-control log ACTION [CURSOR]    journal of the action's last run
  nixos-control result ACTION [SINCE]  structured state of the action's last
                                       run (nixos-deploy's state file); with
                                       the start time of a run the caller
                                       already has, without its final lists
  nixos-control container-log NAME [CURSOR]
                                       newest log lines of a Docker container,
                                       or those after the cursor of an
                                       earlier call
"""

import calendar
import http.client
import json
import os
import re
import socket
import subprocess
import sys
import time
from urllib.parse import quote

# The guest agent starts commands with an almost empty PATH
os.environ["PATH"] = "/run/current-system/sw/bin:/run/wrappers/bin:" + os.environ.get("PATH", "")

ACTIONS = ("diff", "switch", "boot")
POWER = ("reboot", "poweroff")
# A reboot scheduled through logind (systemctl reboot --when=), e.g. to warn
# Jellyfin's viewers first; logind keeps it in SCHEDULED_SHUTDOWN
SCHEDULE = ("reboot-delayed", "reboot-cancel")
REBOOT_DELAY = 60
SCHEDULED_SHUTDOWN = "/run/systemd/shutdown/scheduled"
LOG_LIMIT = 2000
# nixos-deploy's state file of the action's last run
RUN_STATE = "/run/nixos-control/run-{}.json"
DOCKER_SOCKET = "/var/run/docker.sock"
CONTAINER_NAME = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_.-]*")
# Container log: messages of the first call, most messages of a later one,
# most characters of a line and of an answer (the page is often a phone)
CONTAINER_LOG_FIRST = 500
CONTAINER_LOG_LIMIT = 2000
CONTAINER_LINE_LIMIT = 4000
CONTAINER_LOG_CHARS = 1000000
# Container ID, a time (nanoseconds) and how many of the container's messages
# since then were already returned. Docker may log stdout and stderr slightly
# out of order, but filters by time and only appends: the messages since a
# fixed time always start with those already returned. The time lies this much
# before the newest message, so that late ones are not missed. The number is
# bounded (4 digits), as it decides how much of the log Docker returns.
CONTAINER_CURSOR = re.compile(r"([0-9a-f]{12}):([0-9]{1,19}):([0-9]{1,4})")
CONTAINER_LOG_OVERLAP = 10 * 1000 * 1000
# Stacks of modules/stacks: expected compose projects and their services
STACKS = "/etc/docker-compose/stacks.json"
# A stack whose unit runs for less than this still starts (pulls images)
STACK_START_GRACE = 15 * 60
# Containers' cgroups (cgroup v2): systemd driver, cgroupfs driver
CGROUP_PATHS = ("/sys/fs/cgroup/system.slice/docker-{}.scope", "/sys/fs/cgroup/docker/{}")
# CPU time of the containers at the previous status call, to compute CPU usage
CPU_SAMPLES = "/run/nixos-control/cpu-samples.json"
# Shortest interval for a CPU measurement; without a usable sample measure that long
CPU_MIN_INTERVAL = 1.0
# Samples older than this are useless (nobody watched the page)
CPU_MAX_AGE = 60
# Samples kept per container, so that callers polling in step (several open
# pages) still find one old enough
CPU_SAMPLES_KEPT = 8


def run(cmd, timeout=10):
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return result.stdout if result.returncode == 0 else None


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return None


def unit(action):
    return f"nixos-control-{action}.service"


def timestamp(value):
    # systemctl show --timestamp=unix: "@1700000000" or empty
    if value and value.startswith("@"):
        return int(value[1:])
    return None


def unit_state(action):
    out = run(["systemctl", "show", unit(action), "--timestamp=unix",
               "-p", "ActiveState,Result,ExecMainStartTimestamp,ExecMainExitTimestamp"]) or ""
    props = dict(line.split("=", 1) for line in out.splitlines() if "=" in line)
    started = timestamp(props.get("ExecMainStartTimestamp"))
    state = props.get("ActiveState", "unknown")
    # RemainAfterExit: "active" means the last run succeeded, "activating" that it runs
    if state == "activating":
        status = "running"
    elif state == "failed":
        status = "failed"
    elif state == "active":
        status = "succeeded"
    else:
        status = "never"
    return {
        "status": status,
        "started": started,
        "finished": timestamp(props.get("ExecMainExitTimestamp")) if status != "running" else None,
    }


def running_actions():
    return [a for a in ACTIONS if unit_state(a)["status"] == "running"]


def same_link(a, b, name):
    return os.path.realpath(os.path.join(a, name)) == os.path.realpath(os.path.join(b, name))


def reboot_reasons():
    booted, current = "/run/booted-system", "/run/current-system"
    reasons = []
    if not (os.path.isdir(booted) and os.path.isdir(current)):
        return reasons
    if not same_link(booted, current, "kernel"):
        reasons.append("neuer Kernel")
    if not same_link(booted, current, "initrd"):
        reasons.append("initrd geändert")
    if not same_link(booted, current, "kernel-modules"):
        reasons.append("Kernel-Module geändert")
    if read(f"{booted}/kernel-params") != read(f"{current}/kernel-params"):
        reasons.append("Kernel-Parameter geändert")
    if not same_link(booted, current, "systemd"):
        reasons.append("systemd aktualisiert")
    return reasons


def scheduled_shutdown():
    # USEC=..., WARN_WALL=..., MODE=reboot|poweroff|halt|...
    content = read(SCHEDULED_SHUTDOWN)
    if not content:
        return None
    fields = dict(line.split("=", 1) for line in content.splitlines() if "=" in line)
    try:
        at = int(fields["USEC"]) / 1000000
    except (KeyError, ValueError):
        return None
    # Seconds left, taken right here: the caller adds them to its own clock
    return {"mode": fields.get("MODE", "reboot"), "at": at, "left": max(0.0, at - time.time())}


def nixos():
    current = os.path.realpath("/run/current-system")
    generation = 0
    profiles = "/nix/var/nix/profiles"
    for name in os.listdir(profiles):
        if name.startswith("system-") and name.endswith("-link"):
            if os.path.realpath(os.path.join(profiles, name)) == current:
                generation = max(generation, int(name[len("system-"):-len("-link")]))
    try:
        if generation:
            since = int(os.lstat(f"{profiles}/system-{generation}-link").st_mtime)
        else:
            since = int(os.lstat("/run/current-system").st_mtime)
    except OSError:
        since = None
    # Activated with `boot`: active only since the reboot
    boot_time = int(time.time() - uptime())
    if since is not None and since < boot_time:
        since = boot_time
    revision, revision_time = None, None
    parts = (read(f"{current}/etc/nixos-configuration-revision") or "").split()
    if parts and parts[0] != "unknown":
        revision = parts[0]
        if len(parts) > 1 and parts[1] != "0":
            revision_time = int(parts[1])
    return {
        "version": read(f"{current}/nixos-version"),
        "generation": generation or None,
        "since": since,
        "revision": revision,
        "revisionTime": revision_time,
        "rebootReasons": reboot_reasons(),
    }


def uptime():
    return float((read("/proc/uptime") or "0").split()[0])


def memory():
    info = {}
    for line in (read("/proc/meminfo") or "").splitlines():
        key, _, value = line.partition(":")
        info[key] = int(value.split()[0]) * 1024
    return {"total": info.get("MemTotal"), "available": info.get("MemAvailable"), "arc": arc_size()}


# The ZFS ARC is not part of MemAvailable but shrinks under memory pressure;
# None on hosts without ZFS
def arc_size():
    for line in (read("/proc/spl/kstat/zfs/arcstats") or "").splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[0] == "size":
            return int(fields[2])
    return None


# Active swap devices from /proc/swaps (sizes in KiB there). For zram, also
# the RAM its compressed pages really take (mem_used_total in mm_stat).
def swap():
    devices = []
    for line in (read("/proc/swaps") or "").splitlines()[1:]:
        # From the right: the name may contain spaces (" (deleted)" for an
        # unlinked swap file)
        fields = line.rsplit(None, 4)
        if len(fields) < 5:
            continue
        name, kind, size, used, priority = fields
        device = {"name": name, "type": kind, "size": int(size) * 1024, "used": int(used) * 1024, "priority": int(priority), "ram": None}
        if name.startswith("/dev/zram"):
            device["type"] = "zram"
            stat = (read(f"/sys/block/{os.path.basename(name)}/mm_stat") or "").split()
            if len(stat) >= 3:
                device["ram"] = int(stat[2])
        devices.append(device)
    return devices


def failed_units():
    out = run(["systemctl", "--failed", "--no-legend", "--plain"]) or ""
    return [line.split()[0] for line in out.splitlines() if line.strip()]


def zfs_pools():
    out = run(["zpool", "list", "-H", "-o", "name,size,alloc,cap,health"])
    if out is None:
        return None
    pools = []
    for line in out.splitlines():
        name, size, alloc, cap, health = line.split("\t")
        scan = None
        for status_line in (run(["zpool", "status", name]) or "").splitlines():
            status_line = status_line.strip()
            if status_line.startswith("scan:") and "in progress" in status_line:
                scan = status_line[len("scan:"):].strip()
        pools.append({"name": name, "size": size, "alloc": alloc, "cap": cap, "health": health, "scan": scan})
    return pools


def docker_containers():
    if not os.path.exists(DOCKER_SOCKET):
        return None
    fmt = '{{.ID}}\t{{.Label "com.docker.compose.project"}}\t{{.Label "com.docker.compose.service"}}\t{{.Names}}\t{{.State}}\t{{.Status}}'
    out = run(["docker", "ps", "-a", "--no-trunc", "--format", fmt])
    if out is None:
        return None
    containers = []
    for line in out.splitlines():
        cid, project, service, name, state, status = line.split("\t")
        containers.append({"id": cid, "project": project or None, "service": service or None, "name": name, "state": state, "status": status})
    add_resources(containers)
    return sorted(containers, key=lambda c: (c["project"] or "", c["name"]))


def cgroup_dir(cid):
    for pattern in CGROUP_PATHS:
        path = pattern.format(cid)
        if os.path.isdir(path):
            return path
    return None


def kv_file(path):
    """cpu.stat, memory.stat: "key value" per line"""
    fields = {}
    for line in (read(path) or "").splitlines():
        key, _, value = line.partition(" ")
        if value.isdigit():
            fields[key] = int(value)
    return fields


def cpu_usage(cgroup):
    """CPU time of the cgroup in microseconds"""
    return kv_file(f"{cgroup}/cpu.stat").get("usage_usec")


def memory_usage(cgroup):
    """Memory as docker stats counts it: without the inactive page cache"""
    current = read(f"{cgroup}/memory.current")
    if current is None or not current.isdigit():
        return None, None
    inactive = kv_file(f"{cgroup}/memory.stat").get("inactive_file", 0)
    limit = read(f"{cgroup}/memory.max")
    return max(0, int(current) - inactive), int(limit) if limit and limit.isdigit() else None


def block_io(cgroup):
    """Bytes read and written since the start: [read, written]"""
    stat = read(f"{cgroup}/io.stat")
    if stat is None:
        return None
    total = [0, 0]
    for line in stat.splitlines():
        for field in line.split()[1:]:
            key, _, value = field.partition("=")
            if not value.isdigit():
                continue
            if key == "rbytes":
                total[0] += int(value)
            elif key == "wbytes":
                total[1] += int(value)
    return total


def network_io(cgroup):
    """Bytes received and sent since the start of the container's network
    namespace: [received, sent], None for containers in the host's network"""
    pids = (read(f"{cgroup}/cgroup.procs") or "").split()
    if not pids:
        return None
    try:
        if os.readlink(f"/proc/{pids[0]}/ns/net") == os.readlink("/proc/1/ns/net"):
            return None
    except OSError:
        return None
    dev = read(f"/proc/{pids[0]}/net/dev")
    if dev is None:
        return None
    total = [0, 0]
    for line in dev.splitlines()[2:]:
        iface, _, data = line.partition(":")
        fields = data.split()
        if iface.strip() != "lo" and len(fields) >= 9 and fields[0].isdigit() and fields[8].isdigit():
            total[0] += int(fields[0])
            total[1] += int(fields[8])
    return total


def cpu_samples(cgroups):
    """CPU time of each container now: {id: [monotonic time, usage_usec]}"""
    now = time.monotonic()
    samples = {}
    for cid, cgroup in cgroups.items():
        usage = cpu_usage(cgroup)
        if usage is not None:
            samples[cid] = [now, usage]
    return samples


def load_cpu_samples():
    """The stored samples: {id: [[monotonic time, usage_usec], ...]}, oldest
    first; nothing if the file is missing or not in this shape"""
    try:
        stored = json.loads(read(CPU_SAMPLES) or "{}")
        return {cid: [(float(t), int(usage)) for t, usage in samples] for cid, samples in stored.items()}
    except (ValueError, TypeError, AttributeError):
        return {}


def cpu_percent(cgroups):
    """CPU usage of each container since an earlier status call (or over a
    short measurement), in percent of one core like docker stats"""
    previous = load_cpu_samples()
    now = time.monotonic()
    # The newest sample at least CPU_MIN_INTERVAL old
    before = {}
    for cid, samples in previous.items():
        old = [s for s in samples if CPU_MIN_INTERVAL <= now - s[0] <= CPU_MAX_AGE]
        if old:
            before[cid] = old[-1]
    first = cpu_samples(cgroups)
    if any(cid not in before for cid in first):
        # Some containers lack a sample (first call, new container, nobody polled for a while)
        before = {**first, **before}
        time.sleep(CPU_MIN_INTERVAL)
    current = cpu_samples(cgroups)
    percent = {}
    for cid, (t, usage) in current.items():
        if cid in before:
            t0, usage0 = before[cid]
            if t > t0 and usage >= usage0:
                percent[cid] = round((usage - usage0) / ((t - t0) * 1e6) * 100, 2)
    stored = {}
    for cid, sample in current.items():
        samples = [s for s in previous.get(cid, []) if now - s[0] <= CPU_MAX_AGE] + [sample]
        stored[cid] = samples[-CPU_SAMPLES_KEPT:]
    try:
        os.makedirs(os.path.dirname(CPU_SAMPLES), exist_ok=True)
        tmp = f"{CPU_SAMPLES}.{os.getpid()}"
        with open(tmp, "w") as f:
            json.dump(stored, f)
        os.replace(tmp, CPU_SAMPLES)
    except OSError:
        pass
    return percent


def add_resources(containers):
    """CPU, memory, network and disk of the running containers, read from
    their cgroups; null where unknown"""
    cgroups = {}
    for c in containers:
        c.update({"cpu": None, "mem": None, "memLimit": None, "net": None, "block": None})
        if c["state"] in ("running", "restarting", "paused"):
            cgroup = cgroup_dir(c["id"])
            if cgroup:
                cgroups[c["id"]] = cgroup
    percent = cpu_percent(cgroups) if cgroups else {}
    for c in containers:
        cgroup = cgroups.get(c["id"])
        if not cgroup:
            continue
        c["mem"], c["memLimit"] = memory_usage(cgroup)
        c["cpu"] = percent.get(c["id"])
        c["block"] = block_io(cgroup)
        c["net"] = network_io(cgroup)


def unit_props(units, props):
    """systemctl show for several units at once: {unit: {prop: value}}"""
    out = run(["systemctl", "show", "--timestamp=unix", "-p", ",".join(["Id", *props]), *units]) or ""
    result = {}
    for block in out.split("\n\n"):
        fields = dict(line.split("=", 1) for line in block.splitlines() if "=" in line)
        if "Id" in fields:
            result[fields["Id"]] = fields
    return result


def service_state(container, oneshot):
    if container is False:
        return "unknown"
    if container is None:
        return "missing"
    state, status = container["state"], container["status"]
    if state == "running":
        if "(unhealthy)" in status:
            return "unhealthy"
        if "(health: starting)" in status:
            return "starting"
        return "running"
    if state == "restarting":
        return "restarting"
    if state == "created":
        return "starting"
    if oneshot and state == "exited" and status.startswith("Exited (0)"):
        return "done"
    return "stopped"


def stacks(containers):
    """The stacks the configuration expects (modules/stacks), also those
    Docker does not show right now, with the state of their unit and services."""
    manifest = read(STACKS)
    if manifest is None:
        return None
    expected = json.loads(manifest)
    units = unit_props([s["unit"] for s in expected], ["ActiveState", "SubState", "StateChangeTimestamp"])
    # docker ps failed (daemon busy or restarting): the containers are unknown, not missing
    known = containers is not None
    by_label = {(c["project"], c["service"]): c for c in containers or []}
    by_name = {c["name"]: c for c in containers or []}
    result = []
    for stack in expected:
        props = units.get(stack["unit"], {})
        active, sub = props.get("ActiveState", "unknown"), props.get("SubState", "")
        since = timestamp(props.get("StateChangeTimestamp"))
        services = []
        for svc in stack["services"]:
            container = (by_label.get((stack["project"], svc["service"])) or by_name.get(svc["container"])) if known else False
            services.append({
                "service": svc["service"],
                "container": container["name"] if container else svc["container"] or svc["service"],
                "state": service_state(container, svc["oneshot"]),
                "status": container["status"] if container else None,
                **{key: container[key] if container else None for key in ("cpu", "mem", "memLimit", "net", "block")},
            })
        states = {s["state"] for s in services}
        recent = since is not None and time.time() - since < STACK_START_GRACE
        if active == "deactivating":
            state = "stopping"
        elif active == "activating" or sub == "auto-restart":
            state = "starting"
        elif active == "failed":
            state = "failed"
        elif active != "active":
            state = "offline"
        elif not known:
            state = "unknown"
        elif "unhealthy" in states:
            state = "unhealthy"
        elif states <= {"running", "done"}:
            state = "running"
        elif states <= {"running", "done", "starting"}:
            # A container restarted (by Docker or by hand) and runs its healthcheck
            state = "starting"
        elif states & {"missing", "starting", "restarting", "stopped"} and recent:
            # docker compose up pulls the images first: no containers yet
            state = "starting"
        elif "restarting" in states:
            state = "restarting"
        else:
            state = "degraded"
        if active == "active" and not recent:
            # Derived from the containers: the unit's start says nothing about since when
            since = None
        result.append({"name": stack["name"], "project": stack["project"], "unit": stack["unit"],
                       "state": state, "since": since, "services": services})
    return result


def ups():
    out = run(["apcaccess", "-u"], timeout=3)
    if out is None:
        return None
    fields = {}
    for line in out.splitlines():
        key, _, value = line.partition(":")
        fields[key.strip()] = value.strip()
    return {
        "status": fields.get("STATUS"),
        "charge": fields.get("BCHARGE"),
        "timeLeft": fields.get("TIMELEFT"),
        "load": fields.get("LOADPCT"),
    }


def status():
    containers = docker_containers()
    return {
        "hostname": socket.gethostname(),
        "time": int(time.time()),
        "uptime": uptime(),
        "load": [float(x) for x in (read("/proc/loadavg") or "0 0 0").split()[:3]],
        "cpus": os.cpu_count(),
        "memory": memory(),
        "swap": swap(),
        "nixos": nixos(),
        "failedUnits": failed_units(),
        "zfs": zfs_pools(),
        "docker": containers,
        # This version has the command container-log
        "containerLogs": containers is not None,
        "stacks": stacks(containers),
        "ups": ups(),
        "actions": {a: unit_state(a) for a in ACTIONS},
        "scheduledShutdown": scheduled_shutdown(),
    }


def start(action):
    if action == "reboot-cancel":
        if scheduled_shutdown() is None:
            return {"ok": False, "error": "Es ist kein Neustart geplant"}
        cmd = ["systemctl", "reboot", "--when=cancel"]
        if run(cmd) is None:
            return {"ok": False, "error": f"{' '.join(cmd)} ist fehlgeschlagen"}
        return {"ok": True}
    busy = running_actions()
    if busy:
        return {"ok": False, "error": f"Es läuft bereits: {', '.join(busy)}"}
    if action in ("switch", "boot") and scheduled_shutdown() is not None:
        # The scheduled reboot would interrupt it (a diff changes nothing)
        return {"ok": False, "error": "Ein Neustart oder Herunterfahren ist geplant"}
    if action in ACTIONS:
        # restart: with RemainAfterExit, start would not run a succeeded unit again
        cmd = ["systemctl", "restart", "--no-block", unit(action)]
    elif action == "reboot-delayed":
        if scheduled_shutdown() is not None:
            return {"ok": False, "error": "Es ist bereits ein Neustart geplant"}
        cmd = ["systemctl", "reboot", f"--when=+{REBOOT_DELAY}s"]
    else:
        cmd = ["systemctl", "--no-block", action]
    if run(cmd) is None:
        return {"ok": False, "error": f"{' '.join(cmd)} ist fehlgeschlagen"}
    return {"ok": True}


def message(entry):
    # The journal's JSON gives messages with control characters (colours) as byte arrays
    value = entry.get("MESSAGE", "")
    if isinstance(value, list):
        return bytes(value).decode("utf-8", "replace")
    return value or ""


def log(action, cursor=None):
    cmd = ["journalctl", "-u", unit(action), "--invocation=0", "-o", "json", "--no-pager"]
    if cursor:
        cmd.append(f"--after-cursor={cursor}")
    lines = []
    more = False
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True) as proc:
        for raw in proc.stdout:
            if len(lines) >= LOG_LIMIT:
                more = True
                proc.kill()
                break
            try:
                entry = json.loads(raw)
            except ValueError:
                continue
            cursor = entry.get("__CURSOR", cursor)
            lines.append({
                "time": int(entry.get("__REALTIME_TIMESTAMP", "0")) // 1000000,
                "priority": int(entry.get("PRIORITY", "6")),
                "message": message(entry),
            })
    return {"lines": lines, "cursor": cursor, "more": more, "state": unit_state(action)}


def slim(data):
    """Without the lists that are final once the compare phase is done
    (packages, built and fetched paths): the page polls every second"""
    if not any(p.get("id") == "compare" and p.get("status") == "done" for p in data.get("phases", [])):
        return data
    if data.get("packages"):
        data["packages"] = {**data["packages"], "changes": None}
    if data.get("build"):
        data["build"] = {**data["build"], "built": None, "fetched": None}
    data["slim"] = True
    return data


def result(action, since=None):
    """nixos-deploy's state of the action's last run; null while a new run
    has not written its own yet (the file still belongs to an earlier one)"""
    state = unit_state(action)
    invocation = (run(["systemctl", "show", unit(action), "-p", "InvocationID", "--value"]) or "").strip()
    try:
        data = json.loads(read(RUN_STATE.format(action)) or "null")
    except ValueError:
        data = None
    if not isinstance(data, dict) or not invocation or data.get("invocation") != invocation.replace("-", ""):
        return {"state": state, "run": None}
    if data.get("status") == "running" and state["status"] in ("failed", "succeeded"):
        # The unit ended without the runner noticing (killed, crashed); not
        # when its state is unknown (systemctl timed out)
        data["status"] = "failed"
        data["error"] = data.get("error") or "Der Lauf wurde abgebrochen"
        data["finished"] = data.get("finished") or state["finished"]
        for phase in data.get("phases", []):
            if phase.get("status") == "running":
                phase["status"] = "failed"
                phase["finished"] = state["finished"]
    if since is not None and data.get("started") == since:
        data = slim(data)
    return {"state": state, "run": data}


class DockerConnection(http.client.HTTPConnection):
    def __init__(self):
        super().__init__("localhost", timeout=10)

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(DOCKER_SOCKET)


def docker_get(path):
    """Body of a GET to Docker's API; raises OSError with Docker's message"""
    conn = DockerConnection()
    try:
        conn.request("GET", path)
        response = conn.getresponse()
        body = response.read()
    except http.client.HTTPException as e:
        raise OSError(f"Ungültige Antwort von Docker: {e}")
    finally:
        conn.close()
    if response.status != 200:
        try:
            error = json.loads(body)["message"]
        except (ValueError, KeyError, TypeError):
            error = f"HTTP {response.status}"
        raise OSError(error)
    return body


def log_messages(body, tty):
    """Splits a log with timestamps into [time, text, complete]. Without a
    TTY every message is a frame: stream (1 byte), 3 zero bytes, length (4
    bytes), data. Parts of a very long line are messages of their own."""
    if tty:
        # Only at \n: progress bars contain bare \r
        chunks = re.findall(rb"[^\n]*\n|[^\n]+", body)
    else:
        chunks = []
        pos = 0
        while pos + 8 <= len(body):
            size = int.from_bytes(body[pos + 4:pos + 8], "big")
            chunks.append(body[pos + 8:pos + 8 + size])
            pos += 8 + size
    messages = []
    for chunk in chunks:
        # 2026-01-31T12:00:00.123456789Z message
        stamp, _, text = chunk.decode("utf-8", "replace").partition(" ")
        match = re.fullmatch(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d{1,9}))?Z", stamp)
        if not match:
            # TTY: the rest of a message that contains a line break itself
            if messages:
                messages[-1][1] += chunk.decode("utf-8", "replace")
            continue
        seconds = calendar.timegm(time.strptime(match[1], "%Y-%m-%dT%H:%M:%S"))
        messages.append([seconds * 10**9 + int((match[2] or "").ljust(9, "0")), text, text.endswith("\n")])
    return messages


def container_log(name, cursor=None):
    """The container's log through Docker's API (works with every log driver
    that can be read, and keeps the order of stdout and stderr). `skipped`:
    lines between the cursor and the first one returned are missing."""
    path = f"/containers/{quote(name, safe='')}"
    match = CONTAINER_CURSOR.fullmatch(cursor or "")
    try:
        info = json.loads(docker_get(f"{path}/json"))
        cid = info["Id"][:12]
        # A recreated container has a log of its own: nothing of it was returned
        seen = int(match[3]) if match and match[1] == cid else 0
        # One more than returned, to know whether messages are cut off
        limit = CONTAINER_LOG_LIMIT if match else CONTAINER_LOG_FIRST
        tail = seen + limit + 1
        query = f"stdout=1&stderr=1&timestamps=1&tail={tail}"
        if match:
            # Inclusive: starts with the messages the caller already has
            since = int(match[2])
            query += f"&since={since // 10**9}.{since % 10**9:09d}"
        messages = log_messages(docker_get(f"{path}/logs?{query}"), info["Config"]["Tty"])
    except (OSError, ValueError) as e:
        return {"ok": False, "error": f"Log nicht lesbar: {e}"}

    # A full answer: older messages may be missing, more than `limit` are new
    cut = len(messages) >= tail
    skipped = match is not None and cut
    if messages:
        since = max(m[0] for m in messages) - CONTAINER_LOG_OVERLAP
        if cut:
            # Only count from where the answer is complete (journald: microseconds)
            since = max(since, messages[0][0] + 1000)
        elif match:
            since = max(since, int(match[2]))
        cursor = f"{cid}:{since}:{sum(1 for m in messages if m[0] >= since)}"
    messages = messages[-limit:] if cut else messages[seen:]

    lines = []
    complete = True
    for stamp, text, ends in messages:
        if complete:
            lines.append({"time": stamp / 10**9, "message": ""})
        lines[-1]["message"] += text
        complete = ends
    total = 0
    for i in range(len(lines) - 1, -1, -1):
        text = lines[i]["message"].rstrip("\r\n")
        if len(text) > CONTAINER_LINE_LIMIT:
            text = text[:CONTAINER_LINE_LIMIT] + " … (gekürzt)"
        lines[i]["message"] = text
        total += len(text)
        if total > CONTAINER_LOG_CHARS:
            lines = lines[i + 1:]
            skipped = match is not None
            break
    state = info["State"]
    return {
        "lines": lines,
        "cursor": cursor,
        "skipped": skipped,
        "state": {"status": state.get("Status"), "exitCode": state.get("ExitCode"),
                  "health": (state.get("Health") or {}).get("Status")},
    }


def main(args):
    if args == ["status"]:
        return status()
    if len(args) == 2 and args[0] == "start" and args[1] in ACTIONS + POWER + SCHEDULE:
        return start(args[1])
    if len(args) in (2, 3) and args[0] == "log" and args[1] in ACTIONS:
        return log(args[1], args[2] if len(args) == 3 else None)
    if len(args) in (2, 3) and args[0] == "result" and args[1] in ACTIONS:
        try:
            since = float(args[2]) if len(args) == 3 else None
        except ValueError:
            since = None
        return result(args[1], since)
    if len(args) in (2, 3) and args[0] == "container-log" and CONTAINER_NAME.fullmatch(args[1]):
        return container_log(args[1], args[2] if len(args) == 3 else None)
    print(__doc__, file=sys.stderr)
    sys.exit(2)


if __name__ == "__main__":
    print(json.dumps(main(sys.argv[1:])))
