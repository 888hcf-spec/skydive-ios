#!/usr/bin/env python3
"""Package a compiled .app preserving modes. This is not a signed installable IPA.

Defaults preserve the original behaviour (Debug build ->
.build/cell-use-demo-unsigned.ipa). The standalone-IPA build passes explicit
--app/--output values and may strip app extensions:

  --strip-appex GlideTunnel.appex   remove PlugIns/GlideTunnel.appex

Stripping the packet-tunnel extension produces the external-tunnel variant
that a free Apple ID / personal signing team can sign: the
packet-tunnel-provider entitlement requires a paid Apple Developer Program
team, so a free-signed copy could never start the embedded provider. That
variant routes through the separate LocalDevVPN app instead; see
Docs/standalone-ipa.md. Any _CodeSignature directory or embedded provisioning
profile is always dropped so the archive stays genuinely unsigned.
"""
import argparse
import stat
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument(
    "--app",
    type=Path,
    default=root / ".build/DerivedData/Build/Products/Debug-iphoneos/CellUseDemo.app",
    help="Compiled CellUseDemo.app to package",
)
parser.add_argument(
    "--output",
    type=Path,
    default=root / ".build/cell-use-demo-unsigned.ipa",
    help="Unsigned IPA to write",
)
parser.add_argument(
    "--strip-appex",
    action="append",
    default=[],
    metavar="NAME.appex",
    help="App extension under PlugIns/ to omit (repeatable)",
)
args = parser.parse_args()

app = args.app if args.app.is_absolute() else root / args.app
output = args.output if args.output.is_absolute() else root / args.output
if not app.is_dir() or not (app / "CellUseDemo").is_file():
    raise SystemExit("Compiled CellUseDemo.app not found; run the macOS build first.")
for name in args.strip_appex:
    if not name.endswith(".appex") or "/" in name:
        raise SystemExit(f"Invalid --strip-appex value: {name}")
# DeviceHub used dlopen, so checking only linked frameworks misses regressions.
# Xcode may put the app code in a debug dylib instead of the main executable.
for binary in [app / "CellUseDemo", *app.glob("*.dylib")]:
    data = binary.read_bytes()
    if b"AVConference.framework/" in data or b"DHAVConferenceReceiver" in data:
        raise SystemExit(f"Unexpected private AVConference receiver in {binary.name}")


def excluded(relative: Path) -> bool:
    parts = relative.parts
    if "_CodeSignature" in parts or relative.name == "embedded.mobileprovision":
        return True
    return len(parts) >= 2 and parts[0] == "PlugIns" and parts[1] in args.strip_appex


output.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
    for path in sorted(app.rglob("*")):
        relative = path.relative_to(app)
        if excluded(relative):
            continue
        name = "Payload/CellUseDemo.app/" + relative.as_posix()
        if path.is_symlink():
            info = zipfile.ZipInfo(name)
            info.create_system = 3
            info.external_attr = (stat.S_IFLNK | 0o777) << 16
            archive.writestr(info, str(path.readlink()))
        elif path.is_file():
            archive.write(path, name)
stripped = ", ".join(args.strip_appex) if args.strip_appex else "none"
print(
    f"Unsigned archive created: {output.name} (stripped appex: {stripped}). "
    "Signing and developer-image readiness are separate steps."
)
