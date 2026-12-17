"""Write or verify the Sparkle appcast for a signed Meet Recorder DMG."""

import argparse
import base64
from pathlib import Path
import plistlib
import subprocess
import xml.etree.ElementTree as ET


NAMESPACE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NAMESPACE)
SPARKLE = "{" + NAMESPACE + "}"
FIELDS = {
    "version": "CFBundleVersion",
    "shortVersionString": "CFBundleShortVersionString",
    "minimumSystemVersion": "LSMinimumSystemVersion",
}


def release_url(info, dmg):
    version = info["CFBundleShortVersionString"]
    if dmg.name != f"Meet-Recorder-{version}.dmg":
        raise ValueError("DMG filename does not match the bundle version")
    feed = info["SUFeedURL"]
    suffix = "/releases/latest/download/appcast.xml"
    if not feed.startswith("https://github.com/") or not feed.endswith(suffix):
        raise ValueError("expected a GitHub latest-release feed URL")
    return f"{feed.removesuffix(suffix)}/releases/download/v{version}/{dmg.name}"


def create(feed, dmg, info, sign_update):
    url = release_url(info, dmg)
    signature = subprocess.check_output([*sign_update, "-p", dmg], text=True).strip()
    root = ET.Element("rss", version="2.0")
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = "Meet Recorder"
    ET.SubElement(channel, "link").text = info["SUFeedURL"]
    ET.SubElement(channel, "description").text = "Meet Recorder updates"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Meet Recorder {info['CFBundleShortVersionString']}"
    for tag, key in FIELDS.items():
        ET.SubElement(item, SPARKLE + tag).text = info[key]
    ET.SubElement(item, "enclosure", {
        "url": url,
        "length": str(dmg.stat().st_size),
        "type": "application/octet-stream",
        SPARKLE + "edSignature": signature,
    })
    ET.indent(root)
    ET.ElementTree(root).write(feed, encoding="utf-8", xml_declaration=True)


def verify(feed, dmg, info, sign_update):
    root = ET.parse(feed).getroot()
    items = root.findall("./channel/item")
    if root.tag != "rss" or len(items) != 1 or root.findtext("./channel/link") != info["SUFeedURL"]:
        raise ValueError("expected an RSS feed with one release and the bundle's feed URL")
    item = items[0]
    for tag, key in FIELDS.items():
        if item.findtext(SPARKLE + tag) != info[key]:
            raise ValueError(f"{tag} does not match the bundle")
    enclosures = item.findall("enclosure")
    if len(enclosures) != 1:
        raise ValueError("expected one enclosure")
    enclosure = enclosures[0]
    if (enclosure.get("url") != release_url(info, dmg)
            or enclosure.get("length") != str(dmg.stat().st_size)
            or enclosure.get("type") != "application/octet-stream"):
        raise ValueError("enclosure URL, length or type does not match the DMG")
    signature = enclosure.attrib.get(SPARKLE + "edSignature", "")
    if len(base64.b64decode(signature, validate=True)) != 64:
        raise ValueError("invalid EdDSA signature in enclosure")
    subprocess.run([*sign_update, "--verify", dmg, signature], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["create", "verify"])
    parser.add_argument("plist", type=Path)
    parser.add_argument("dmg", type=Path)
    parser.add_argument("feed", type=Path)
    parser.add_argument("sign_update", type=Path)
    parser.add_argument("account")
    args = parser.parse_args()

    with args.plist.open("rb") as source:
        info = plistlib.load(source)
    signer = [args.sign_update, "--account", args.account]
    if args.command == "create":
        create(args.feed, args.dmg, info, signer)
    verify(args.feed, args.dmg, info, signer)


if __name__ == "__main__":
    main()
