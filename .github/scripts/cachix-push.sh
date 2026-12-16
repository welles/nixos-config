#!/usr/bin/env bash
# Push the runtime closure of built store paths to Cachix, without the large
# prebuilt binaries listed in EXCLUDE.
#
# Usage: cachix-push.sh CACHE PATH...
#
# The cache is on Cachix's free plan (5 GB, least recently used entries are
# evicted). Repackaged vendor binaries such as JetBrains IDEs or browsers fill
# it within a single run, although a host loses almost nothing by downloading
# them from the vendor itself. Cachix always pushes the whole closure of a
# path, so cachix-action's pushFilter cannot keep them out: they would still be
# pushed as dependencies of system-path. Paths whose closure contains an
# excluded package are therefore skipped too. These are mostly small (the
# system itself, system-path, wrappers), and the hosts build them in seconds.
set -euo pipefail

# Matched against the store path name (without hash), up to the version, so
# that e.g. vscode-extension-* or 1password-cli are not affected. Keep large
# packages here that are mostly downloaded and unpacked rather than compiled.
EXCLUDE='^(rider|intellij-idea|android-studio-unwrapped|chatgpt|chatgpt-primary-runtime|microsoft-edge|google-chrome|vscode|1password|keeper-password-manager|codex-primary-runtime-linux-x64|antigravity-cli|antigravity-ide|nvidia-x11)-[0-9]'

cache=$1
shift

# Callers run this with continue-on-error, so make a failure visible.
trap 'echo "::warning::Pushing to Cachix failed, the cache was not updated."' ERR

# Runs without secrets (Dependabot, forks) cannot push.
if [[ -z ${CACHIX_AUTH_TOKEN:-} ]]; then
	echo "::notice::No Cachix token, not pushing."
	exit 0
fi

nix path-info --json --json-format 1 --recursive "$@" |
	python3 -I -c '
import json, re, sys, urllib.request

exclude = re.compile(sys.argv[1])
info = json.load(sys.stdin)
if isinstance(info, list):  # older Nix: list of objects with a "path" field
    info = {entry["path"]: entry for entry in info}


def name(path):
    return path.rsplit("/", 1)[-1].split("-", 1)[1]


# A path is tainted if it is excluded or references a tainted path.
tainted = {}
for root in info:
    stack = [root]
    while stack:
        path = stack[-1]
        if path in tainted:
            stack.pop()
            continue
        refs = [r for r in info[path]["references"] if r != path and r in info]
        pending = [r for r in refs if r not in tainted]
        if pending:
            stack.extend(pending)
            continue
        tainted[path] = bool(exclude.search(name(path))) or any(tainted[r] for r in refs)
        stack.pop()

skipped = sorted(p for p, t in tainted.items() if t)
print(f"Skipping {len(skipped)} of {len(info)} paths:", file=sys.stderr)
for path in skipped:
    print(f"  {path}", file=sys.stderr)


def on_cache_nixos_org(path):
    store_hash = path.rsplit("/", 1)[-1][:32]
    url = f"https://cache.nixos.org/{store_hash}.narinfo"
    try:
        urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=10)
        return True
    except Exception:
        return False


# A large path that is not excluded and not on cache.nixos.org (which cachix
# skips) is most likely a vendor binary that was renamed or newly added
# (JetBrains IDEs are several GiB each).
for path, t in tainted.items():
    size = info[path].get("narSize") or 0
    if not t and size > 1024**3 and not on_cache_nixos_org(path):
        print(f"::warning::Pushing {name(path)} ({size / 1024**3:.1f} GiB); "
              "add it to EXCLUDE in .github/scripts/cachix-push.sh if it is "
              "a prebuilt vendor binary.", file=sys.stderr)
for path, t in tainted.items():
    if not t:
        print(path)
' "$EXCLUDE" >push-paths.txt

# Paths already in the cache or on cache.nixos.org are skipped by cachix.
cachix push "$cache" <push-paths.txt
