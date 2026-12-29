# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

# Private mount points only. Keep older systems supported.
snegir_modern_disk() {
    (( $(sw_vers -productVersion | cut -d. -f1) >= 27 ))
}

snegir_mount() {
    local image="$1" point="$2" mode="$3"
    local -a flags
    flags=()
    if snegir_modern_disk; then
        [[ "$mode" != read ]] || flags=(--readOnly --mountOptions noexec,nosuid,nodev)
        diskutil image attach --nobrowse --mountPoint "$point" "${flags[@]}" "$image" >/dev/null
    else
        [[ "$mode" != read ]] || flags=(-readonly)
        hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$point" "${flags[@]}" "$image"
    fi
}

snegir_eject() {
    local point="$1"
    [[ -d "$point" && "$(stat -f %d "$point")" != "$(stat -f %d "${point:h}")" ]] || return 1
    if snegir_modern_disk; then
        diskutil eject "$point" >/dev/null
    else
        hdiutil detach -quiet "$point"
    fi
}

snegir_compress() {
    if snegir_modern_disk; then
        diskutil image create from --format UDZO "$1" "$2" >/dev/null
    else
        hdiutil convert -quiet "$1" -format UDZO -imagekey zlib-level=9 -o "$2"
    fi
}
