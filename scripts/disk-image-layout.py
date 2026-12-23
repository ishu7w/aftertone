"""Writes the .DS_Store of the disk image: the size of its window, large icons and their places.

Finder keeps these in a small database file. Writing it here needs no Finder window and no permission.
"""
import plistlib
import struct
import sys

PAGE = 4096


def number(value):
    return struct.pack(">I", value)


def blob(data):
    return b"blob" + number(len(data)) + data


def settings(values):
    return blob(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))


def place(x, y):
    return blob(number(x) + number(y) + b"\xff" * 6 + b"\x00" * 2)


def record(name, code, value):
    return number(len(name)) + name.encode("utf-16-be") + code + value


window = {
    "WindowBounds": "{{400, 300}, {560, 360}}", "SidebarWidth": 0,
    "ContainerShowSidebar": False, "ShowPathbar": False, "ShowSidebar": False,
    "ShowStatusBar": False, "ShowTabView": False, "ShowToolbar": False,
}
icons = {
    "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 128.0, "textSize": 13.0, "gridSpacing": 100.0,
    "gridOffsetX": 0.0, "gridOffsetY": 0.0, "labelOnBottom": True, "showIconPreview": True, "showItemInfo": False,
    "backgroundType": 0, "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
}
# Finder expects the records in the order of their names.
records = [
    record(".", b"bwsp", settings(window)),
    record(".", b"icvp", settings(icons)),
    record(".", b"vSrn", b"long" + number(1)),
    record("Aftertone.app", b"Iloc", place(150, 150)),
    record("Applications", b"Iloc", place(410, 150)),
]
page = number(0) + number(len(records)) + b"".join(records)
assert len(page) <= PAGE

# Three blocks: the list of blocks at 2048, the head of the database at 32 and its only page at 4096.
# The low bits of an address give the size of the block as a power of two.
addresses = [2048 | 11, 32 | 5, PAGE | 12]
head = number(2) + number(0) + number(len(records)) + number(1) + number(PAGE)
blocks = number(len(addresses)) + number(0)
blocks += b"".join(number(address) for address in addresses + [0] * (256 - len(addresses)))
blocks += number(1) + b"\x04DSDB" + number(1)
for power in range(32):
    # Everything the three blocks leave over is free.
    free = [1 << power] if power in (6, 7, 8, 9, 10) or 13 <= power < 31 else []
    blocks += number(len(free)) + b"".join(number(start) for start in free)
assert len(blocks) <= 2048

file = bytearray(4 + 2 * PAGE)
for start, data in [(0, number(1) + b"Bud1" + number(2048) * 3), (4 + 32, head), (4 + 2048, blocks), (4 + PAGE, page)]:
    file[start:start + len(data)] = data
with open(sys.argv[1], "wb") as output:
    output.write(file)
