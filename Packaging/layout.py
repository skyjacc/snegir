# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

"""One Finder window. No Finder automation or third-party packages needed."""
import json
import plistlib
from pathlib import Path
from struct import pack, unpack_from
import sys


def words(*values):
    return pack(">" + "I" * len(values), *values)


def record(name, key, data_type, value):
    text = name.encode("utf-16be")
    return words(len(text) // 2) + text + key + data_type + value


def blob(name, key, value):
    if isinstance(value, dict):
        value = plistlib.dumps(value, fmt=plistlib.FMT_BINARY)
    return record(name, key, b"blob", words(len(value)) + value)


def portable_alias(alias, name):
    # FSNewAlias records the temporary build path in tag 19. Keep the volume
    # and file IDs, but use the normal mount location on the receiving Mac.
    size, version = unpack_from(">HH", alias, 4)
    if version != 2 or size != len(alias):
        raise ValueError("Unexpected alias format")
    record = bytearray(alias[:150])
    cursor = 150
    while cursor + 4 <= size:
        tag, length = unpack_from(">hH", alias, cursor)
        cursor += 4
        value = alias[cursor:cursor + length]
        cursor += length + (length & 1)
        if tag == 19:
            value = ("/Volumes/" + name).encode("utf-8")
        record += pack(">hH", tag, len(value)) + value + bytes(len(value) & 1)
        if tag == -1:
            record[4:6] = pack(">H", len(record))
            return bytes(record)
    raise ValueError("Truncated alias")


def write_layout(root, alias, name):
    if not 100 <= len(alias) <= 2048:
        raise ValueError("Missing or oversized Finder alias")
    layout = json.loads(Path(__file__).with_name("Installer.json").read_text())
    # WindowBounds includes the title bar. Icon positions are relative to the content area.
    bounds = "{{180, 88}, {%d, %d}}" % (layout["width"], layout["height"] + 32)
    left, y = layout["inset"], layout["centerY"]
    right = layout["width"] - left
    window = {
        "ShowStatusBar": False, "ShowPathbar": False, "ShowSidebar": False,
        "ShowToolbar": False, "ShowTabView": False, "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False, "SidebarWidth": 180,
        "WindowBounds": bounds,
    }
    icons = {
        "iconSize": float(layout["iconSize"]), "arrangeBy": "none", "viewOptionsVersion": 1,
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "backgroundType": 2, "backgroundImageAlias": portable_alias(alias, name), "textSize": float(layout["labelSize"]),
        "showIconPreview": True, "showItemInfo": False, "labelOnBottom": True,
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "scrollPositionX": 0.0, "scrollPositionY": 0.0,
    }
    # Finder looks up the real filename even when the system localizes it.
    records = [
        blob(".", b"bwsp", window),
        record(".", b"icvl", b"type", b"icnv"),
        blob(".", b"icvp", icons),
        record(".", b"vSrn", b"long", words(1)),
        blob("Applications", b"Iloc", words(right, y, 0xffffffff, 0xffff0000)),
        blob("Snegir.app", b"Iloc", words(left, y, 0xffffffff, 0xffff0000)),
    ]
    # Bud1 offsets exclude the four-byte version. Blocks 0, 1 and 2 are
    # respectively the allocator, the DSDB header and a single leaf.
    image = bytearray(4 + 16384)

    def put(offset, data):
        start = 4 + offset
        image[start:start + len(data)] = data

    put(-4, words(1) + b"Bud1" + words(2048, 2048, 2048, 0x100c, 0x87, 0x200b, 0))
    put(32, words(2, 0, len(records), 1, 4096))
    put(2048, words(3, 0, 2048 | 11, 32 | 5, 8192 | 13))
    toc = words(1) + b"\x04DSDB" + words(1)
    # Exactly one unused buddy at each size except the reserved blocks.
    sizes = {6, 7, 8, 9, 10, 12, *range(14, 31)}
    free = b"".join(words(1, 1 << i) if i in sizes else words(0) for i in range(32))
    put(2048 + 8 + 256 * 4, toc + free)
    leaf = words(0, len(records)) + b"".join(records)
    if len(leaf) > 4096:
        raise ValueError("Finder layout no longer fits on one page")
    put(8192, leaf)
    (root / ".DS_Store").write_bytes(image)


if __name__ == "__main__":
    write_layout(Path(sys.argv[1]), sys.stdin.buffer.read(), sys.argv[2])
