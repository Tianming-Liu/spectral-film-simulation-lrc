#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
project=$(cd "$(dirname "$0")/.." && pwd -P)
name=SpektraLRBridge.lrplugin
source_dir="$project/$name"
modules="$HOME/Library/Application Support/Adobe/Lightroom/Modules"
destination="$modules/$name"
mode=copy
dry=false
force=false
for arg in "$@"; do
    case "$arg" in
        --copy|--link|--check|--uninstall) mode=${arg#--} ;;
        --force) force=true ;;
        --dry-run) dry=true ;;
        *) echo "Unknown argument: $arg" >&2; exit 2 ;;
    esac
done
owned() {
    [[ -f "$1/Info.lua" ]] && grep -Eq "LrToolkitIdentifier[[:space:]]*=[[:space:]]*['\"]com\\.spektralab\\.lrbridge['\"]" "$1/Info.lua"
}
luac_bin=$(command -v luac || true)
if [[ -z "$luac_bin" && -x "$project/.build/lua-5.1.5/bin/luac" ]]; then
    luac_bin="$project/.build/lua-5.1.5/bin/luac"
fi
verify() {
    owned "$1" || { echo "Invalid plug-in identity: $1" >&2; return 1; }
    local file
    for file in Info MetadataDef MetadataTagset PluginInfoProvider Prefs Json SessionCore RequestStore LightroomAdapter SessionBridge DevelopRaw ReEdit; do
        [[ -f "$1/$file.lua" ]] || { echo "Missing $file.lua" >&2; return 1; }
        if [[ -n "$luac_bin" ]]; then "$luac_bin" -p "$1/$file.lua" || return 1; fi
    done
}
if [[ $mode == check ]]; then verify "$destination"; echo "Verified $destination"; exit; fi
if [[ -e "$destination" || -L "$destination" ]]; then
    if ! owned "$destination" && ! $force; then echo "Unrecognized destination: $destination" >&2; exit 1; fi
fi
if [[ $mode != uninstall ]]; then verify "$source_dir"; fi
echo "$mode → $destination"
if $dry; then exit; fi
if [[ $mode == uninstall ]]; then
    rm -rf -- "$destination"
    exit
fi
mkdir -p "$modules"
staging=$(mktemp -d "$modules/.spektralr-install.XXXXXX")
backup="$staging/previous"
cleanup() {
    if [[ -e "$backup" || -L "$backup" ]]; then
        if [[ -e "$destination" || -L "$destination" ]] || ! /bin/mv "$backup" "$destination"; then
            echo "Previous installation preserved at $backup" >&2
            return
        fi
    fi
    rm -rf -- "$staging"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [[ $mode == copy ]]; then /usr/bin/ditto "$source_dir" "$staging/$name"
else ln -s "$source_dir" "$staging/$name"; fi
verify "$staging/$name"
# Darwin's atomic swap also handles a directory being replaced by a symlink.
# On failure the installed plug-in remains intact.
if [[ -e "$destination" || -L "$destination" ]]; then
    dev_dir=$(xcode-select -p 2>/dev/null || true)
    if [[ -n "$dev_dir" && -x "$dev_dir/usr/bin/python3" ]]; then
        "$dev_dir/usr/bin/python3" -c '
import ctypes, os, sys
lib = ctypes.CDLL(None, use_errno=True)
if lib.renamex_np(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 2):
    raise OSError(ctypes.get_errno(), "Cannot atomically exchange plug-in")
' "$staging/$name" "$destination"
    else
        /bin/mv "$destination" "$backup"
        /bin/mv "$staging/$name" "$destination"
        if ! verify "$destination"; then
            /bin/mv "$destination" "$staging/rejected"
            exit 1
        fi
        rm -rf -- "$backup"
    fi
else
    /bin/mv "$staging/$name" "$destination"
fi
verify "$destination"
if pgrep -x 'Adobe Lightroom Classic' >/dev/null 2>&1; then
    echo '请在 Lightroom Classic 插件管理器中重新载入插件，或重启 Lightroom Classic。'
fi
