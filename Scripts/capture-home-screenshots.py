#!/usr/bin/env python3
"""Capture unmodified real app home screenshots from fresh CI simulators.
Not IAP review screenshots; never fabricate product prices or purchases.
"""
from pathlib import Path
import json, subprocess, time, struct, tempfile

app = Path("screenshot-build/Build/Products/Release-iphonesimulator/ChaiNothing.app").resolve()
assert app.is_dir(), "Missing simulator app"
bundle = "cc.chaihome.nothing"
out = Path("screenshot-output")
out.mkdir(exist_ok=True)
def sim(*args, **kw):
    return subprocess.run(["xcrun", "simctl", *args], check=True, **kw)
devices = json.loads(subprocess.check_output(["xcrun","simctl","list","devices","available","-j"]))["devices"]
pool = [d for runtime, values in devices.items() if "iOS" in runtime for d in values if d.get("isAvailable")]
phone_names = ("iPhone 18 Pro Max", "iPhone 17 Pro Max", "iPhone 16 Pro Max", "iPhone 16 Plus",
               "iPhone 15 Pro Max", "iPhone 15 Plus", "iPhone 14 Pro Max", "iPhone Air")
pad_names = ("iPad Pro 13-inch (M5)", "iPad Pro 13-inch (M4)", "iPad Air 13-inch (M4)", "iPad Air 13-inch (M3)", "iPad Air 13-inch (M2)", "iPad Pro (12.9-inch) (6th generation)")
def select(names):
    for name in names:
        matches = [d for d in pool if d["name"] == name]
        if matches:
            return matches[-1]
    raise RuntimeError("No supported simulator installed: " + ", ".join(names))
targets = [("iphone", select(phone_names), {(1260,2736),(1290,2796),(1320,2868)}),
           ("ipad", select(pad_names), {(2048,2732),(2064,2752)})]
manifest = []
with tempfile.TemporaryDirectory() as tmp:
    for family, device, accepted in targets:
        udid = device["udid"]
        try:
            if device["state"] != "Booted":
                sim("boot", udid)
            sim("bootstatus", udid, "-b")
            sim("status_bar", udid, "override", "--time", "9:41", "--batteryState", "discharging", "--batteryLevel", "100")
            for language, locale in (("zh-Hant","zh_TW"),("en","en_US")):
                subprocess.run(["xcrun","simctl","uninstall",udid,bundle], capture_output=True)
                sim("install", udid, str(app))
                sim("launch", "--terminate-running-process", udid, bundle, "-AppleLanguages", f"({language})", "-AppleLocale", locale)
                time.sleep(5)
                raw = Path(tmp) / f"{family}-{language}.png"
                sim("io", udid, "screenshot", str(raw))
                with raw.open("rb") as f:
                    header = f.read(24)
                if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
                    raise RuntimeError("Invalid screenshot")
                width, height = struct.unpack(">II",header[16:24])
                if (width,height) not in accepted:
                    raise RuntimeError(f"Unsupported screenshot dimensions {width}x{height}: {device['name']}")
                dest = out / f"{family}-{language}-home.jpg"
                subprocess.run(["sips","-s","format","jpeg","-s","formatOptions","best",str(raw),"--out",str(dest)],check=True)
                if not dest.is_file() or not dest.stat().st_size:
                    raise RuntimeError("JPEG conversion failed")
                manifest.append({"file":dest.name,"simulator":device["name"],"language_requested":language,"size":[width,height]})
                print(f"Captured {dest.name} {width}x{height}")
        finally:
            subprocess.run(["xcrun","simctl","status_bar",udid,"clear"],capture_output=True)
            subprocess.run(["xcrun","simctl","shutdown",udid],capture_output=True)
(out/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n",encoding="utf-8")
print("Review visual appearance and localization manually before uploading. No screenshots submitted to Apple.")
