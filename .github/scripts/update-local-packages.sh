#!/usr/bin/env bash

set -euo pipefail

readonly EDEN_FILE="modules/packages/eden.nix"
readonly OCCT_FILE="modules/packages/occt.nix"
readonly KEEPER_FILE="modules/packages/keeper.nix"
readonly NUKE_FILE="modules/packages/nuke.nix"
readonly CHEATENGINE_FILE="modules/packages/cheat-engine.nix"
readonly CLAUDEDESKTOP_FILE="modules/packages/claude-desktop.nix"
readonly KASMVNC_FILE="modules/packages/kasmvnc.nix"

# name|file|PyPI project|distribution filename (@VERSION@ is substituted)
readonly PYPI_PACKAGES=(
	"Keeper Commander|modules/packages/keeper-commander/keepercommander.nix|keepercommander|keepercommander-@VERSION@.tar.gz"
	"Keeper KSM Core|modules/packages/keeper-commander/keeper-secrets-manager-core.nix|keeper-secrets-manager-core|keeper_secrets_manager_core-@VERSION@.tar.gz"
	"Keeper ML-KEM|modules/packages/keeper-commander/keeper-mlkem.nix|keeper-mlkem|keeper_mlkem-@VERSION@.tar.gz"
	"Keeper WebRTC|modules/packages/keeper-commander/keeper-pam-webrtc-rs.nix|keeper-pam-webrtc-rs|keeper_pam_webrtc_rs-@VERSION@-cp38-abi3-manylinux_2_28_x86_64.whl"
)

# name|file|download center id (https://www.dvdfab.cn/mlink/download.php?g=ID
# redirects to the current installer on one of DVDFab's mirrors)
readonly DVDFAB_PACKAGES=(
	"MusicFab|modules/packages/musicfab.nix|MusicFab_x64"
	"StreamFab|modules/packages/streamfab.nix|StreamFab_x64"
)

fail() {
	echo "error: $*" >&2
	exit 1
}

read_single_value() {
	local file=$1
	local attribute=$2
	local -a values

	mapfile -t values < <(
		sed -nE "s/^[[:space:]]*${attribute} = \"([^\"]+)\";$/\\1/p" "$file"
	)

	[[ ${#values[@]} -eq 1 ]] ||
		fail "expected exactly one ${attribute} in ${file}, found ${#values[@]}"
	printf '%s\n' "${values[0]}"
}

read_first_hash() {
	local file=$1
	local -a values

	mapfile -t values < <(
		sed -nE 's/^[[:space:]]*hash = "([^"]+)";$/\1/p' "$file"
	)

	[[ ${#values[@]} -ge 1 ]] || fail "could not find a source hash in ${file}"
	printf '%s\n' "${values[0]}"
}

prefetch_hash() {
	local url=$1

	echo "Prefetching ${url}" >&2
	nix store prefetch-file --json --name package-source "$url" | jq -er '.hash'
}

# The DVDFab installers must stay out of the Nix store, which the workflow's
# Cachix step pushes to the public cache, so hash them outside of it.
download_hash() {
	local url=$1
	local file

	echo "Downloading ${url}" >&2
	file=$(mktemp)
	curl -fsSL -o "$file" "$url" || {
		rm -f -- "$file"
		fail "could not download ${url}"
	}
	local sha256 hash
	sha256=$(sha256sum "$file" | cut -d' ' -f1)
	rm -f -- "$file"
	hash=$(nix hash convert --hash-algo sha256 --to sri "$sha256") && [[ -n $hash ]] ||
		fail "could not hash ${url}"
	printf '%s\n' "$hash"
}

# The path of a DVDFab installer URL without the mirror host, e.g.
# download/70_2003_cc69dde7/MusicFab_x64_2003.exe. Mirrors are named d217,
# dr, ..., so accept any subdomain of dvdfab.cn.
dvdfab_path() {
	[[ $1 =~ ^https://[a-z0-9-]+\.dvdfab\.cn/(download/[^/]+/[^/]+\.exe)$ ]] ||
		fail "unexpected DVDFab installer URL: $1"
	printf '%s\n' "${BASH_REMATCH[1]}"
}

replace_once() {
	local file=$1
	local old=$2
	local new=$3
	local output="${file}.updated"
	local count=0
	local line

	: >"$output"
	while IFS= read -r line || [[ -n $line ]]; do
		if [[ $line == *"$old"* ]]; then
			line=${line/"$old"/"$new"}
			((count += 1))
		fi
		printf '%s\n' "$line" >>"$output"
	done <"$file"

	[[ $count -eq 1 ]] || {
		rm -f -- "$output"
		fail "expected exactly one occurrence of '${old}' in ${file}, found ${count}"
	}
	mv -- "$output" "$file"
}

pypi_names=()
pypi_files=()
pypi_projects=()
pypi_filenames=()
for entry in "${PYPI_PACKAGES[@]}"; do
	IFS='|' read -r name file project filename <<<"$entry"
	pypi_names+=("$name")
	pypi_files+=("$file")
	pypi_projects+=("$project")
	pypi_filenames+=("$filename")
done

dvdfab_names=()
dvdfab_files=()
dvdfab_ids=()
for entry in "${DVDFAB_PACKAGES[@]}"; do
	IFS='|' read -r name file id <<<"$entry"
	dvdfab_names+=("$name")
	dvdfab_files+=("$file")
	dvdfab_ids+=("$id")
done

for file in "$EDEN_FILE" "$OCCT_FILE" "$KEEPER_FILE" "$NUKE_FILE" "$CHEATENGINE_FILE" "$CLAUDEDESKTOP_FILE" "$KASMVNC_FILE" "${pypi_files[@]}" "${dvdfab_files[@]}"; do
	[[ -f $file ]] || fail "run this script from the repository root (${file} not found)"
done

eden_current_version=$(read_single_value "$EDEN_FILE" version)
eden_current_hash=$(read_first_hash "$EDEN_FILE")
occt_current_version=$(read_single_value "$OCCT_FILE" version)
occt_current_hash=$(read_first_hash "$OCCT_FILE")
keeper_current_version=$(read_single_value "$KEEPER_FILE" version)
keeper_current_hash=$(read_first_hash "$KEEPER_FILE")
nuke_current_version=$(read_single_value "$NUKE_FILE" version)
nuke_current_hash=$(read_single_value "$NUKE_FILE" nugetHash)
cheatengine_current_version=$(read_single_value "$CHEATENGINE_FILE" version)
cheatengine_current_hash=$(read_first_hash "$CHEATENGINE_FILE")
claudedesktop_current_version=$(read_single_value "$CLAUDEDESKTOP_FILE" version)
claudedesktop_current_hash=$(read_first_hash "$CLAUDEDESKTOP_FILE")
kasmvnc_current_version=$(read_single_value "$KASMVNC_FILE" version)
kasmvnc_current_hash=$(read_first_hash "$KASMVNC_FILE")

pypi_current_versions=()
pypi_current_hashes=()
for i in "${!pypi_files[@]}"; do
	pypi_current_versions+=("$(read_single_value "${pypi_files[i]}" version)")
	pypi_current_hashes+=("$(read_first_hash "${pypi_files[i]}")")
done

dvdfab_current_urls=()
dvdfab_current_hashes=()
for i in "${!dvdfab_files[@]}"; do
	dvdfab_current_urls+=("$(read_single_value "${dvdfab_files[i]}" url)")
	dvdfab_path "${dvdfab_current_urls[i]}" >/dev/null
	dvdfab_current_hashes+=("$(read_first_hash "${dvdfab_files[i]}")")
done

echo "Discovering current stable releases"

eden_releases=$(curl -fsSL \
	'https://git.eden-emu.dev/api/v1/repos/eden-emu/eden/releases?limit=20')
eden_release=$(
	jq -cer \
		'[.[] | select((.draft | not) and (.prerelease | not))] | first // error("no stable Eden release found")' \
		<<<"$eden_releases"
)
eden_tag=$(jq -er '.tag_name' <<<"$eden_release")
[[ $eden_tag == v* ]] || fail "unexpected Eden tag: ${eden_tag}"
eden_version=${eden_tag#v}
eden_asset="Eden-Linux-v${eden_version}-amd64-gcc-standard.AppImage"
eden_asset_count=$(
	jq -er --arg asset "$eden_asset" \
		'[.assets[] | select(.name == $asset)] | length' <<<"$eden_release"
)
[[ $eden_asset_count -eq 1 ]] ||
	fail "expected one Eden asset named ${eden_asset}, found ${eden_asset_count}"
eden_url="https://git.eden-emu.dev/eden-emu/eden/releases/download/v${eden_version}/${eden_asset}"

occt_html=$(curl -fsSL 'https://www.ocbase.com/download')
readonly OCCT_MARKER='<script id="__NEXT_DATA__" type="application/json">'
[[ $occt_html == *"$OCCT_MARKER"* ]] || fail 'OCCT release metadata was not found'
occt_json=${occt_html#*"$OCCT_MARKER"}
[[ $occt_json == *'</script>'* ]] || fail 'OCCT release metadata was not terminated'
occt_json=${occt_json%%'</script>'*}
occt_version=$(
	jq -er \
		'[.props.pageProps.occtReleasesLinux[] | select(.edition == "Personal") | .stable.release.version.versionStr] | if length == 1 then .[0] else error("expected one stable Personal Linux release") end' \
		<<<"$occt_json"
)
occt_url="https://www.ocbase.com/download-bin/edition:Personal/os:Linux/version:${occt_version}"

keeper_metadata=$(curl -fsSL \
	'https://download.keepersecurity.com/desktop_electron/Linux/repo/deb/dists/stable/main/binary-amd64/Packages')
mapfile -t keeper_versions < <(
	awk '
    BEGIN { RS = ""; FS = "\n" }
    {
      package = ""
      version = ""
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^Package: /) {
          package = substr($i, 10)
        } else if ($i ~ /^Version: /) {
          version = substr($i, 10)
        }
      }
      if (package == "keeperpasswordmanager" && version != "") {
        print version
      }
    }
  ' <<<"$keeper_metadata"
)
[[ ${#keeper_versions[@]} -eq 1 && -n ${keeper_versions[0]} ]] ||
	fail "expected one Keeper package version, found ${#keeper_versions[@]}"
keeper_version=${keeper_versions[0]}
keeper_url="https://download.keepersecurity.com/desktop_electron/Linux/repo/deb/keeperpasswordmanager_${keeper_version}_amd64.deb"

nuke_versions=$(curl -fsSL \
	'https://api.nuget.org/v3-flatcontainer/nuke.globaltool/index.json')
nuke_version=$(
	jq -er \
		'[.versions[] | select(contains("-") | not)] | last // error("no stable NUKE version found")' \
		<<<"$nuke_versions"
)
nuke_url="https://www.nuget.org/api/v2/package/nuke.globaltool/${nuke_version}"

# The download page links the Linux zip with the version digits concatenated
# (7.7.1 -> CheatEngineLinux771.zip). The file name is authoritative, but the
# digits alone are ambiguous, so take major.minor from the link text and the
# rest from the file name. The link text is not always bumped with the file
# (it still said 7.7.1 when the zip was CheatEngineLinux773.zip, a 7.7.3
# build), so only major.minor has to agree.
cheatengine_html=$(curl -fsSL 'https://www.cheatengine.org/downloads.php')
readonly CHEATENGINE_LINK_PATTERN='https://cheatengine\.org/download/CheatEngineLinux([0-9]+)\.zip'
readonly CHEATENGINE_TEXT_PATTERN='Download Cheat Engine ([0-9]+)\.([0-9]+)(\.[0-9]+)* For Linux'
[[ $cheatengine_html =~ $CHEATENGINE_LINK_PATTERN ]] ||
	fail 'Cheat Engine Linux download link was not found'
cheatengine_url_version=${BASH_REMATCH[1]}
[[ $cheatengine_html =~ $CHEATENGINE_TEXT_PATTERN ]] ||
	fail 'Cheat Engine Linux version was not found'
cheatengine_major_minor="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
cheatengine_patch=${cheatengine_url_version#"$cheatengine_major_minor"}
[[ $cheatengine_patch != "$cheatengine_url_version" ]] ||
	fail "Cheat Engine version ${BASH_REMATCH[1]}.${BASH_REMATCH[2]} does not match download CheatEngineLinux${cheatengine_url_version}.zip"
cheatengine_version="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}${cheatengine_patch:+.$cheatengine_patch}"
cheatengine_url="https://cheatengine.org/download/CheatEngineLinux${cheatengine_url_version}.zip"

# The apt index lists every published version, not in version order.
claudedesktop_metadata=$(curl -fsSL \
	'https://downloads.claude.ai/claude-desktop/apt/stable/dists/stable/main/binary-amd64/Packages')
claudedesktop_version=$(
	awk '
    BEGIN { RS = ""; FS = "\n" }
    {
      package = ""
      version = ""
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^Package: /) {
          package = substr($i, 10)
        } else if ($i ~ /^Version: /) {
          version = substr($i, 10)
        }
      }
      if (package == "claude-desktop" && version != "") {
        print version
      }
    }
  ' <<<"$claudedesktop_metadata" | sort -V | tail -n 1
)
[[ -n $claudedesktop_version ]] || fail 'no Claude Desktop package version found'
claudedesktop_url="https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/claude-desktop/claude-desktop_${claudedesktop_version}_amd64.deb"

# GitHub's latest release excludes drafts and pre-releases.
kasmvnc_release=$(curl -fsSL \
	'https://api.github.com/repos/kasmtech/KasmVNC/releases/latest')
kasmvnc_tag=$(jq -er '.tag_name' <<<"$kasmvnc_release")
[[ $kasmvnc_tag == v* ]] || fail "unexpected KasmVNC tag: ${kasmvnc_tag}"
kasmvnc_version=${kasmvnc_tag#v}
kasmvnc_asset="kasmvncserver_debian_trixie_${kasmvnc_version}_amd64.deb"
kasmvnc_asset_count=$(
	jq -er --arg asset "$kasmvnc_asset" \
		'[.assets[] | select(.name == $asset)] | length' <<<"$kasmvnc_release"
)
[[ $kasmvnc_asset_count -eq 1 ]] ||
	fail "expected one KasmVNC asset named ${kasmvnc_asset}, found ${kasmvnc_asset_count}"
kasmvnc_url="https://github.com/kasmtech/KasmVNC/releases/download/v${kasmvnc_version}/${kasmvnc_asset}"

pypi_versions=()
pypi_urls=()
for i in "${!pypi_projects[@]}"; do
	pypi_metadata=$(curl -fsSL "https://pypi.org/pypi/${pypi_projects[i]}/json")
	pypi_version=$(jq -er '.info.version' <<<"$pypi_metadata")
	pypi_filename=${pypi_filenames[i]//@VERSION@/$pypi_version}
	pypi_url=$(
		jq -er --arg filename "$pypi_filename" \
			'[.urls[] | select(.filename == $filename) | .url] | if length == 1 then .[0] else error("expected one matching distribution") end' \
			<<<"$pypi_metadata"
	) || fail "could not find ${pypi_filename} on PyPI"
	pypi_versions+=("$pypi_version")
	pypi_urls+=("$pypi_url")
done

# The download center answers with a redirect to a random mirror, so only a
# changed path (not host) means a new installer.
dvdfab_urls=()
for i in "${!dvdfab_ids[@]}"; do
	dvdfab_url=$(curl -fsS -o /dev/null -w '%{redirect_url}' \
		"https://www.dvdfab.cn/mlink/download.php?g=${dvdfab_ids[i]}")
	dvdfab_path "$dvdfab_url" >/dev/null
	dvdfab_urls+=("$dvdfab_url")
done

eden_hash=$eden_current_hash
occt_hash=$occt_current_hash
keeper_hash=$keeper_current_hash
nuke_hash=$nuke_current_hash
cheatengine_hash=$cheatengine_current_hash
claudedesktop_hash=$claudedesktop_current_hash
kasmvnc_hash=$kasmvnc_current_hash
pypi_hashes=("${pypi_current_hashes[@]}")
dvdfab_hashes=("${dvdfab_current_hashes[@]}")
dvdfab_changed=()
changed=false

if [[ $eden_version != "$eden_current_version" ]]; then
	eden_hash=$(prefetch_hash "$eden_url")
	changed=true
fi
if [[ $occt_version != "$occt_current_version" ]]; then
	occt_hash=$(prefetch_hash "$occt_url")
	changed=true
fi
if [[ $keeper_version != "$keeper_current_version" ]]; then
	keeper_hash=$(prefetch_hash "$keeper_url")
	changed=true
fi
if [[ $nuke_version != "$nuke_current_version" ]]; then
	nuke_hash=$(prefetch_hash "$nuke_url")
	changed=true
fi
if [[ $cheatengine_version != "$cheatengine_current_version" ]]; then
	cheatengine_hash=$(prefetch_hash "$cheatengine_url")
	changed=true
fi
if [[ $claudedesktop_version != "$claudedesktop_current_version" ]]; then
	claudedesktop_hash=$(prefetch_hash "$claudedesktop_url")
	changed=true
fi
if [[ $kasmvnc_version != "$kasmvnc_current_version" ]]; then
	kasmvnc_hash=$(prefetch_hash "$kasmvnc_url")
	changed=true
fi
for i in "${!pypi_files[@]}"; do
	if [[ ${pypi_versions[i]} != "${pypi_current_versions[i]}" ]]; then
		pypi_hashes[i]=$(prefetch_hash "${pypi_urls[i]}")
		changed=true
	fi
done

for i in "${!dvdfab_files[@]}"; do
	if [[ $(dvdfab_path "${dvdfab_urls[i]}") != "$(dvdfab_path "${dvdfab_current_urls[i]}")" ]]; then
		dvdfab_hashes[i]=$(download_hash "${dvdfab_urls[i]}")
		dvdfab_changed[i]=true
		changed=true
	else
		dvdfab_changed[i]=false
	fi
done

printf 'Eden:  %s -> %s\n' "$eden_current_version" "$eden_version"
printf 'OCCT:   %s -> %s\n' "$occt_current_version" "$occt_version"
printf 'Keeper: %s -> %s\n' "$keeper_current_version" "$keeper_version"
printf 'NUKE:   %s -> %s\n' "$nuke_current_version" "$nuke_version"
printf 'Cheat Engine: %s -> %s\n' "$cheatengine_current_version" "$cheatengine_version"
printf 'Claude Desktop: %s -> %s\n' "$claudedesktop_current_version" "$claudedesktop_version"
printf 'KasmVNC: %s -> %s\n' "$kasmvnc_current_version" "$kasmvnc_version"
for i in "${!pypi_names[@]}"; do
	printf '%s: %s -> %s\n' "${pypi_names[i]}" "${pypi_current_versions[i]}" "${pypi_versions[i]}"
done

for i in "${!dvdfab_names[@]}"; do
	printf '%s: %s -> %s\n' "${dvdfab_names[i]}" \
		"$(basename "${dvdfab_current_urls[i]}")" "$(basename "${dvdfab_urls[i]}")"
done

if [[ $changed == false ]]; then
	echo 'All local packages are up to date.'
	exit 0
fi

temporary_directory=$(mktemp -d)
trap 'rm -rf -- "$temporary_directory"' EXIT

cp -p -- "$EDEN_FILE" "$temporary_directory/eden.nix"
cp -p -- "$OCCT_FILE" "$temporary_directory/occt.nix"
cp -p -- "$KEEPER_FILE" "$temporary_directory/keeper.nix"
cp -p -- "$NUKE_FILE" "$temporary_directory/nuke.nix"
cp -p -- "$CHEATENGINE_FILE" "$temporary_directory/cheat-engine.nix"
cp -p -- "$CLAUDEDESKTOP_FILE" "$temporary_directory/claude-desktop.nix"
cp -p -- "$KASMVNC_FILE" "$temporary_directory/kasmvnc.nix"
for i in "${!pypi_files[@]}"; do
	cp -p -- "${pypi_files[i]}" "$temporary_directory/pypi-${i}.nix"
done
for i in "${!dvdfab_files[@]}"; do
	cp -p -- "${dvdfab_files[i]}" "$temporary_directory/dvdfab-${i}.nix"
done

if [[ $eden_version != "$eden_current_version" ]]; then
	replace_once "$temporary_directory/eden.nix" \
		"version = \"${eden_current_version}\";" "version = \"${eden_version}\";"
	replace_once "$temporary_directory/eden.nix" \
		"hash = \"${eden_current_hash}\";" "hash = \"${eden_hash}\";"
fi
if [[ $occt_version != "$occt_current_version" ]]; then
	replace_once "$temporary_directory/occt.nix" \
		"version = \"${occt_current_version}\";" "version = \"${occt_version}\";"
	replace_once "$temporary_directory/occt.nix" \
		"hash = \"${occt_current_hash}\";" "hash = \"${occt_hash}\";"
fi
if [[ $keeper_version != "$keeper_current_version" ]]; then
	replace_once "$temporary_directory/keeper.nix" \
		"version = \"${keeper_current_version}\";" "version = \"${keeper_version}\";"
	replace_once "$temporary_directory/keeper.nix" \
		"hash = \"${keeper_current_hash}\";" "hash = \"${keeper_hash}\";"
fi
if [[ $nuke_version != "$nuke_current_version" ]]; then
	replace_once "$temporary_directory/nuke.nix" \
		"version = \"${nuke_current_version}\";" "version = \"${nuke_version}\";"
	replace_once "$temporary_directory/nuke.nix" \
		"nugetHash = \"${nuke_current_hash}\";" "nugetHash = \"${nuke_hash}\";"
fi
if [[ $cheatengine_version != "$cheatengine_current_version" ]]; then
	replace_once "$temporary_directory/cheat-engine.nix" \
		"version = \"${cheatengine_current_version}\";" "version = \"${cheatengine_version}\";"
	replace_once "$temporary_directory/cheat-engine.nix" \
		"hash = \"${cheatengine_current_hash}\";" "hash = \"${cheatengine_hash}\";"
fi
if [[ $claudedesktop_version != "$claudedesktop_current_version" ]]; then
	replace_once "$temporary_directory/claude-desktop.nix" \
		"version = \"${claudedesktop_current_version}\";" "version = \"${claudedesktop_version}\";"
	replace_once "$temporary_directory/claude-desktop.nix" \
		"hash = \"${claudedesktop_current_hash}\";" "hash = \"${claudedesktop_hash}\";"
fi
if [[ $kasmvnc_version != "$kasmvnc_current_version" ]]; then
	replace_once "$temporary_directory/kasmvnc.nix" \
		"version = \"${kasmvnc_current_version}\";" "version = \"${kasmvnc_version}\";"
	replace_once "$temporary_directory/kasmvnc.nix" \
		"hash = \"${kasmvnc_current_hash}\";" "hash = \"${kasmvnc_hash}\";"
fi
for i in "${!pypi_files[@]}"; do
	if [[ ${pypi_versions[i]} != "${pypi_current_versions[i]}" ]]; then
		replace_once "$temporary_directory/pypi-${i}.nix" \
			"version = \"${pypi_current_versions[i]}\";" "version = \"${pypi_versions[i]}\";"
		replace_once "$temporary_directory/pypi-${i}.nix" \
			"hash = \"${pypi_current_hashes[i]}\";" "hash = \"${pypi_hashes[i]}\";"
	fi
done

for i in "${!dvdfab_files[@]}"; do
	if [[ ${dvdfab_changed[i]} == true ]]; then
		replace_once "$temporary_directory/dvdfab-${i}.nix" \
			"url = \"${dvdfab_current_urls[i]}\";" "url = \"${dvdfab_urls[i]}\";"
		replace_once "$temporary_directory/dvdfab-${i}.nix" \
			"hash = \"${dvdfab_current_hashes[i]}\";" "hash = \"${dvdfab_hashes[i]}\";"
	fi
done

cp -- "$temporary_directory/eden.nix" "$EDEN_FILE"
cp -- "$temporary_directory/occt.nix" "$OCCT_FILE"
cp -- "$temporary_directory/keeper.nix" "$KEEPER_FILE"
cp -- "$temporary_directory/nuke.nix" "$NUKE_FILE"
cp -- "$temporary_directory/cheat-engine.nix" "$CHEATENGINE_FILE"
cp -- "$temporary_directory/claude-desktop.nix" "$CLAUDEDESKTOP_FILE"
cp -- "$temporary_directory/kasmvnc.nix" "$KASMVNC_FILE"
for i in "${!pypi_files[@]}"; do
	cp -- "$temporary_directory/pypi-${i}.nix" "${pypi_files[i]}"
done
for i in "${!dvdfab_files[@]}"; do
	cp -- "$temporary_directory/dvdfab-${i}.nix" "${dvdfab_files[i]}"
done

echo 'Local package versions and hashes updated.'
