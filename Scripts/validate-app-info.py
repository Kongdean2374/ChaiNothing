#!/usr/bin/env python3
"""Validate compiled Info.plist, not merely the Xcode project settings."""
import plistlib, sys
from pathlib import Path
PHONE = {"UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"}
PAD = PHONE | {"UIInterfaceOrientationPortraitUpsideDown"}
def validate(info):
    if info.get("CFBundleIdentifier") != "cc.chaihome.nothing":
        raise ValueError("Unexpected bundle identifier")
    if set(info.get("UIDeviceFamily", [])) != {1, 2}:
        raise ValueError("Expected iPhone and iPad support")
    for key, required in [("UISupportedInterfaceOrientations", PAD), ("UISupportedInterfaceOrientations~iphone", PHONE), ("UISupportedInterfaceOrientations~ipad", PAD)]:
        # Xcode may capitalize the idiom suffix; accept either actual plist spelling.
        # A device-specific key overrides the unqualified key.
        lookup = {k.lower(): v for k,v in info.items()}
        values = lookup.get(key.lower(), info.get("UISupportedInterfaceOrientations"))
        if not isinstance(values, list) or not required.issubset(values):
            raise ValueError("Missing supported orientations: " + key)
    if info.get("UIRequiresFullScreen") is True:
        raise ValueError("Do not disable iPad multitasking to bypass orientation requirements")
    if info.get("SKIncludeConsumableInAppPurchaseHistory") is not True:
        raise ValueError("Expected StoreKit purchase history to include finished consumables")
def validate_bundle(app):
    for language in ("zh-Hant", "en"):
        for name in ("Localizable.strings", "privacy.md", "terms.md"):
            resource = app / (language + ".lproj") / name
            if not resource.is_file() or not resource.stat().st_size:
                raise ValueError("Missing native language resource: " + language + "/" + name)
def main():
    path = Path(sys.argv[1])
    validate(plistlib.loads(path.read_bytes()))
    validate_bundle(path.parent)
    print("Compiled device orientations, StoreKit history and native language resources verified")
if __name__ == "__main__":
    main()
