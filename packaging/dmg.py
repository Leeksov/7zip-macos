"""Finder layout for the 7-Zip disk image. Consumed by dmgbuild on macOS."""
from pathlib import Path

app = Path(defines["app"])
art = Path(defines["art"])
format = "UDZO"
filesystem = "HFS+"
files = [str(app)]
symlinks = {"Applications": "/Applications"}
background = str(art / "background.png")
icon = str(app / "Contents" / "Resources" / "FM.icns")
window_rect = ((150, 140), (660, 396))
icon_locations = {"7-Zip.app": (158, 222), "Applications": (502, 222)}
icon_size = 108
text_size = 14
