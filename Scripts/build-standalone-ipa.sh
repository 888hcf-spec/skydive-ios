#!/usr/bin/env bash
# standalone branch build trigger
# Build the standalone Skydive IPA variants on macOS with Xcode 27.
#
# Produces two genuinely unsigned archives in .build/:
#   Skydive-embedded-unsigned.ipa  full app incl. GlideTunnel packet-tunnel
#                                  extension; signing needs a paid Apple
#                                  Developer Program team (the
#                                  packet-tunnel-provider entitlement is not
#                                  available to free personal teams).
#   Skydive-external-unsigned.ipa  no app extensions; signable with a free
#                                  Apple ID / personal team and routes through
#                                  the separate LocalDevVPN app instead.
# plus SHA256SUMS and build-info.json. See Docs/standalone-ipa.md.
#
# Environment:
#   CONFIGURATION   Xcode configuration (default Release)
#   SKIP_TESTS=1    skip the Swift package tests after packaging
#   CI_RUN_URL      recorded in build-info.json when set
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "The iOS app build requires macOS and Xcode 27." >&2
  exit 1
fi
for tool in python3 git rustup cargo rg xcodegen xcodebuild; do
  command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 1; }
done
# Drain all output: grep -q can close the pipe before xcodebuild writes its
# build-number line, which makes xcodebuild crash under pipefail.
xcodebuild -version | grep -E '^Xcode 27(\.|$)' >/dev/null || { echo 'Select Xcode 27 with xcode-select.' >&2; exit 1; }

configuration="${CONFIGURATION:-Release}"
python3 Scripts/test-bootstrap.py
python3 Scripts/bootstrap.py
export RUSTUP_TOOLCHAIN=1.95.0
rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
rustup target add --toolchain "$RUSTUP_TOOLCHAIN" aarch64-apple-ios aarch64-apple-ios-sim
bash Scripts/build-glide-pairing.sh
xcodegen generate --spec project.yml
xcodebuild -resolvePackageDependencies -project CellUseDemo.xcodeproj -scheme CellUseDemo
# Compile the actual device target without importing any signing credentials.
# Entitlements are only embedded when signing, so the unsigned product carries
# no packet-tunnel entitlement; the signer's provisioning profile decides what
# the installed copy may use.
xcodebuild -project CellUseDemo.xcodeproj -scheme CellUseDemo \
  -skipMacroValidation \
  -configuration "$configuration" -destination 'generic/platform=iOS' \
  -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build
app=".build/DerivedData/Build/Products/${configuration}-iphoneos/CellUseDemo.app"
echo "Unsigned device app: $app"
python3 Scripts/package-unsigned.py \
  --app "$app" --output .build/Skydive-embedded-unsigned.ipa
# External variant: drop the packet-tunnel extension (unusable under free
# signing) and the Live Activity widget extension (keeps the archive a plain
# single-bundle app for on-device signers). The app detects the missing tunnel
# extension at runtime and switches to the LocalDevVPN route automatically.
python3 Scripts/package-unsigned.py \
  --app "$app" --output .build/Skydive-external-unsigned.ipa \
  --strip-appex GlideTunnel.appex --strip-appex SkydiveActivity.appex
python3 Scripts/verify-standalone-ipa.py \
  --embedded .build/Skydive-embedded-unsigned.ipa \
  --external .build/Skydive-external-unsigned.ipa \
  --output .build --ci-run "${CI_RUN_URL:-}"
echo 'Unsigned IPAs are in .build/. Sign with your own team before installing;'
echo 'the external variant is the free-Apple-ID / LocalDevVPN route.'
if [[ "${SKIP_TESTS:-}" != "1" ]]; then
  swift test
  swift test --package-path Runtime
fi

# build 78 speech trigger

# build 78 fix trigger

# build 78 fix2 trigger

# build 81 trigger

# build 83 trigger
