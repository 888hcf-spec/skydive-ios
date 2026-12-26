#!/usr/bin/env python3
"""Verify standalone unsigned IPA variants and write checksums/build metadata.

Unlike Scripts/verify-release.py (which pins the upstream cell-use demo
identity), this checks the Skydive standalone variants produced by
Scripts/build-standalone-ipa.sh:

  embedded  full app: GlideTunnel.appex + SkydiveActivity.appex.
            Needs a paid Apple Developer Program team to sign, because the
            packet-tunnel-provider entitlement is not available to free
            personal teams.
  external  no app extensions. Signable with a free Apple ID / personal
            team (e.g. via an on-device signer); routes through the separate
            LocalDevVPN app and has no Live Activity extension.

Both archives must be genuinely unsigned: no _CodeSignature, no embedded
provisioning profile. Signing is a separate, user-side step.
"""
import argparse
import hashlib
import json
import plistlib
import struct
import subprocess
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--embedded", type=Path, required=True)
parser.add_argument("--external", type=Path, required=True)
parser.add_argument("--output", type=Path, required=True, help="Directory for SHA256SUMS/build-info.json")
parser.add_argument("--ci-run", default="", help="URL of the build workflow run, if any")
args = parser.parse_args()

PREFIX = "Payload/CellUseDemo.app/"


def check(path: Path, variant: str) -> dict:
    if not path.is_file():
        raise SystemExit(f"{variant} IPA not found: {path}")
    with zipfile.ZipFile(path) as archive:
        if archive.testzip() is not None:
            raise SystemExit(f"{variant}: archive integrity check failed")
        names = archive.namelist()
        if any("_CodeSignature/" in n or n.endswith("embedded.mobileprovision") for n in names):
            raise SystemExit(f"{variant}: archive must be genuinely unsigned")
        if not any(n == PREFIX + "Info.plist" for n in names):
            raise SystemExit(f"{variant}: missing {PREFIX}Info.plist")
        info = plistlib.loads(archive.read(PREFIX + "Info.plist"))
        bundle_id = info["CFBundleIdentifier"]
        assert info["CFBundleDisplayName"] == "Skydive", info["CFBundleDisplayName"]
        assert info["BGTaskSchedulerPermittedIdentifiers"] == [bundle_id + ".probe.*"], (
            "Background-task wildcard must match the bundle ID; if a signing "
            "tool rewrites the ID, run Scripts/configure-background-identifier.py"
        )
        executable = archive.read(PREFIX + info["CFBundleExecutable"])
        assert struct.unpack_from("<II", executable) == (0xFEEDFACF, 0x0100000C), (
            f"{variant}: expected arm64 Mach-O executable"
        )
        for name in ["LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.md", "DeviceHub-MIT.txt"]:
            assert archive.read(PREFIX + name), f"{variant}: missing attribution {name}"
        assert any(n.startswith(PREFIX + "Licenses/") for n in names), (
            f"{variant}: missing transitive licenses"
        )
        appexes = sorted(
            {n[len(PREFIX + "PlugIns/"):].split("/")[0]
             for n in names if n.startswith(PREFIX + "PlugIns/")}
        )
        if variant == "embedded":
            assert "GlideTunnel.appex" in appexes, f"embedded: GlideTunnel.appex missing ({appexes})"
            assert "SkydiveActivity.appex" in appexes, f"embedded: SkydiveActivity.appex missing ({appexes})"
        else:
            assert appexes == [], f"external: expected no app extensions, found {appexes}"
    return {
        "variant": variant,
        "artifact": path.name,
        "bytes": path.stat().st_size,
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "bundleID": bundle_id,
        "appVersion": info["CFBundleShortVersionString"],
        "appBuild": info["CFBundleVersion"],
        "minimumOSVersion": info.get("MinimumOSVersion"),
        "architecture": "arm64",
        "signing": "unsigned",
        "appExtensions": appexes,
    }


variants = [check(args.embedded, "embedded"), check(args.external, "external")]
assert variants[0]["bundleID"] == variants[1]["bundleID"], "Variant bundle IDs differ"
revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip()
dependency = json.loads((root / "dependencies.json").read_text())["deviceHub"]
metadata = {
    "app": "Skydive",
    "sourceRevision": revision,
    "ciRun": args.ci_run,
    "deviceHubRevision": dependency["revision"],
    "nativePatchSHA256": dependency["probePatch"]["sha256"],
    "variants": variants,
}
args.output.mkdir(parents=True, exist_ok=True)
(args.output / "build-info.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
lines = [f"{v['sha256']}  {v['artifact']}" for v in variants]
lines.append(
    f"{hashlib.sha256((args.output / 'build-info.json').read_bytes()).hexdigest()}  build-info.json"
)
(args.output / "SHA256SUMS").write_text("\n".join(lines) + "\n", encoding="utf-8")
print(json.dumps(metadata, indent=2))
