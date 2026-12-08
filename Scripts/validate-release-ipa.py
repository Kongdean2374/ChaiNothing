#!/usr/bin/env python3
"""Verify the exported IPA is the intended app before any upload."""
import pathlib, plistlib, subprocess, sys, tempfile, zipfile, runpy
directory, team, build = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
ipas = list(directory.glob("*.ipa"))
if len(ipas) != 1:
    raise SystemExit("Expected one signed IPA")
ipa = ipas[0]
with tempfile.TemporaryDirectory() as tmp:
    with zipfile.ZipFile(ipa) as z:
        # Xcode-generated archive, still reject unexpected path traversal.
        if any(p.startswith("/") or ".." in pathlib.PurePosixPath(p).parts for p in z.namelist()):
            raise SystemExit("Unexpected IPA path")
        z.extractall(tmp)
    apps = list(pathlib.Path(tmp, "Payload").glob("*.app"))
    if len(apps) != 1:
        raise SystemExit("Expected a single application")
    app = apps[0]
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != "cc.chaihome.nothing" or str(info.get("CFBundleVersion")) != build:
        raise SystemExit("Bundle identifier or build number mismatch")
    checks = runpy.run_path(str(pathlib.Path(__file__).with_name("validate-app-info.py")))
    checks["validate"](info)
    checks["validate_bundle"](app)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    ent = plistlib.loads(subprocess.check_output(["codesign", "-d", "--entitlements", ":-", str(app)], stderr=subprocess.DEVNULL))
    if ent.get("application-identifier") != team + ".cc.chaihome.nothing" or ent.get("com.apple.developer.team-identifier") != team:
        raise SystemExit("Unexpected signed app/team identity")
    if ent.get("get-task-allow") is True or ent.get("com.apple.developer.game-center") is not True:
        raise SystemExit("Unexpected debug entitlement or missing Game Center")
    if ent.get("com.apple.developer.devicecheck.appattest-environment") != "production":
        raise SystemExit("App Attest production entitlement missing")
    print("Signed IPA identity, build number and entitlements verified")
target = directory / "ChaiNothing.ipa"
if ipa != target:
    ipa.rename(target)
