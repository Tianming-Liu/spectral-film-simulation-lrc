#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
project=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$project"
contract=false
case "${1:-}" in '') ;; --contract) contract=true ;; *) echo 'Usage: test_plugin.sh [--contract]' >&2; exit 2 ;; esac
build="$project/.build"
cache="$build/lua-5.1.5"
mkdir -p "$cache"
archive="$cache/lua-5.1.5.tar.gz"
if [[ ! -f "$archive" ]]; then
    curl --fail --location --silent --show-error https://www.lua.org/ftp/lua-5.1.5.tar.gz -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
echo "2640fc56a795f29d28ef15e13c34a47e223960b0240e8cb0a82d9b0738695333  $archive" | shasum -a 256 -c -
if [[ ! -x "$cache/bin/lua" || ! -x "$cache/bin/luac" ]]; then
    tar -xzf "$archive" -C "$cache"
    make -C "$cache/lua-5.1.5" posix
    make -C "$cache/lua-5.1.5" INSTALL_TOP="$cache" install
fi
export PATH="$cache/bin:$PATH"
lua -v 2>&1 | grep -F 'Lua 5.1.5'
luas=(SpektraLRBridge.lrplugin/*.lua tests/lua/*.lua)
for f in "${luas[@]}"; do luac -p "$f"; done
if grep -En 'table\.unpack|utf8\.|bit32\.|string\.(pack|unpack)\(|(^|[^[:alnum:]_])goto[[:space:]]+[[:alpha:]_]' "${luas[@]}"; then
    echo 'Unsupported Lua API or syntax' >&2; exit 1
fi
TZ=America/New_York lua tests/lua/run.lua
# Force an ASCII path for a manifest, independently of the test account's name.
work=$(mktemp -d /private/tmp/spk-lr-contract-XXXXXX)
trap 'rm -rf -- "$work"' EXIT
for name in valid valid-reedit wrong-result duplicate-key missing-revision bad-date bad-extension missing-overwrite; do mkdir "$work/$name"; done
nef="$build/m2/iss030e122639.NEF"
fixture="$work/nikon.NEF"
if $contract; then cp "$nef" "$fixture"; fi
lua tests/lua/run.lua --fixtures "$work" "$fixture"
valid_dir=$(cat "$work/valid-path")
mkdir -p "$build/m3/swift-cache"
swiftc -module-cache-path "$build/m3/swift-cache" -D SPK_LR_BRIDGE \
    SpektraLab/app/SpektraLab/Sources/Mac/LightroomBridge/LightroomSessionManifest.swift \
    scripts/manifest_check.swift -o "$build/m3/manifest_check"
"$build/m3/manifest_check" "$valid_dir/session.json" "$work"/*/session.json
(
    export HOME="$work/测试 User"
    export SPK_SHORTCUT_TEST=1 SPK_SHORTCUT_FIXTURE="$HOME/shortcuts.plist"
    dest="$HOME/Library/Application Support/Adobe/Lightroom/Modules/SpektraLRBridge.lrplugin"
    install=scripts/install_plugin.sh
    "$install" --dry-run
    [[ ! -e "$dest" ]]
    "$install" --copy
    "$install" --check
    touch "$dest/obsolete"
    "$install"
    [[ ! -e "$dest/obsolete" && ! -L "$dest" ]]
    # Simulate a Mac without an active developer directory. Fail verification
    # only at the destination to exercise rollback after both moves.
    local_tools="$work/no-clt"
    mkdir "$local_tools"
    printf '#!/bin/sh\nexit 1\n' > "$local_tools/xcode-select"
    cat > "$local_tools/luac" <<'SH'
#!/bin/sh
case "$2" in "$SPK_TEST_DEST"/*) exit 1;; esac
exec "$SPK_TEST_LUAC" "$@"
SH
    chmod +x "$local_tools/xcode-select" "$local_tools/luac"
    touch "$dest/previous"
    if SPK_TEST_DEST="$dest" SPK_TEST_LUAC="$cache/bin/luac" PATH="$local_tools:$PATH" "$install"; then
        echo 'Expected injected post-install check failure' >&2; exit 1
    fi
    [[ -f "$dest/previous" ]]
    SPK_TEST_DEST=/unused SPK_TEST_LUAC="$cache/bin/luac" PATH="$local_tools:$PATH" "$install"
    [[ ! -e "$dest/previous" ]]
    "$install" --link
    [[ -L "$dest" ]]
    "$install" --check
    "$install" --uninstall
    [[ ! -e "$dest" && ! -L "$dest" ]]
    mkdir "$dest"; touch "$dest/foreign"
    if "$install"; then echo 'Foreign plug-in was unexpectedly replaced' >&2; exit 1; fi
    [[ -f "$dest/foreign" ]]
    "$install" --force
    "$install" --check
    "$install" --uninstall
    PYTHONDONTWRITEBYTECODE=1 python3 tests/test_shortcuts.py
    echo 'Installer scenarios passed (isolated Unicode HOME)'
)
if $contract; then
    exe="$project/SpektraLab/app/SpektraLab/build/LRBridge/Build/Products/Debug-maccatalyst/SpektraLab LR Bridge.app/Contents/MacOS/SpektraLab LR Bridge"
    [[ -x "$exe" && -f "$nef" ]] || { echo 'Missing M2 Debug bridge or Nikon fixture' >&2; exit 1; }
    mkdir -p "$work/isolated-home" "$work/tmp"
    log="$build/m3/contract.log"
    python3 - "$exe" "$work" "$log" <<'PY'
import os
from pathlib import Path
import subprocess
import sys

exe, root, log = sys.argv[1], Path(sys.argv[2]), sys.argv[3]
env = dict(os.environ, CFFIXED_USER_HOME=str(root / "isolated-home"), HOME=str(root / "isolated-home"),
           TMPDIR=str(root / "tmp"))
with open(log, "wb") as stream:
    proc = subprocess.run([exe, "--lr-session", str(Path((root / "valid-path").read_text()) / "session.json"), "--lr-smoke-save"],
                          env=env, stdout=stream, stderr=subprocess.STDOUT, timeout=120)
print("Bridge process exit", proc.returncode, "log", log)
PY
    lua tests/lua/run.lua --bridge-result "$valid_dir"
fi
