"""Write scripts/dmg.DS_Store, the Finder window of the release DMG. release.sh copies the committed file.

Run it again only when the volume name, the app name or the layout changes (see docs/developer/releasing.md).
"""

from datetime import datetime, timezone
from pathlib import Path

from ds_store import DSStore
from mac_alias import ALIAS_EJECTABLE_DISK, ALIAS_KIND_FILE, Alias, TargetInfo, VolumeInfo

VOLUME = "Meet Recorder"
FOLDER, PICTURE = ".background", "background.tiff"
NO_ID = 0xFFFFFFFF
DATE = datetime(2026, 1, 1, tzinfo=timezone.utc)

# Every build has new dates and file IDs, so the alias leaves them out and macOS finds the picture by volume name and path.
background = Alias(
    volume=VolumeInfo(VOLUME, DATE, b"H+", ALIAS_EJECTABLE_DISK, 0, b"\0\0", posix_path=f"/Volumes/{VOLUME}"),
    target=TargetInfo(ALIAS_KIND_FILE, PICTURE, NO_ID, NO_ID, DATE, b"\0" * 4, b"\0" * 4, folder_name=FOLDER,
                      carbon_path=f"{VOLUME}:{FOLDER}:\0{PICTURE}", posix_path=f"/{FOLDER}/{PICTURE}"),
)

output = Path(__file__).with_name("dmg.DS_Store")
output.unlink(missing_ok=True)
with DSStore.open(str(output), "w+") as store:
    # No pBBk bookmark: with one, Finder shows no background from macOS 26.2 on.
    store["."]["vSrn"] = ("long", 1)
    store["."]["bwsp"] = {
        # The 660×392 background plus the title bar. The origin is the bottom left of the screen.
        "WindowBounds": "{{300, 240}, {660, 420}}",
        "ShowSidebar": False, "ContainerShowSidebar": False, "ShowToolbar": False, "ShowTabView": False,
        "ShowStatusBar": False,
    }
    store["."]["icvp"] = {
        "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 128.0, "textSize": 13.0, "labelOnBottom": True,
        "showIconPreview": True, "showItemInfo": False, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "backgroundType": 2, "backgroundImageAlias": background.to_bytes(),
        # Without the color keys Finder ignores the whole record, even with a picture.
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
    }
    # The centers icon.swift draws the background around.
    store[f"{VOLUME}.app"]["Iloc"] = (170, 148)
    store["Applications"]["Iloc"] = (490, 148)
print(f"Wrote {output}")
