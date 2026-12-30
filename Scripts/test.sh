#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -module-cache-path "$tmp/modules" Core/Direction.swift Tests/Signals.swift -o "$tmp/signals"
"$tmp/signals"
python3 - <<'PY'
from pathlib import Path
from plistlib import loads
info = loads(Path("Host/Info.plist").read_bytes())
assert info["NSMicrophoneUsageDescription"] and info["NSMotionUsageDescription"]
assert info["ITSAppUsesNonExemptEncryption"] is False
assert info["CFBundleVersion"] == "$(CURRENT_PROJECT_VERSION)"
assert "UIBackgroundModes" not in info
assert info["UISupportedInterfaceOrientations"] == ["UIInterfaceOrientationPortrait"]
assert not loads(Path("Host/PrivacyInfo.xcprivacy").read_bytes())["NSPrivacyTracking"]
project = Path("SoundCompass.xcodeproj/project.pbxproj").read_text()
assert "org.pinney.SoundCompass" in project and "CODE_SIGN_ENTITLEMENTS" not in project
code = Path("Host/Capture.swift").read_text()
assert ".builtInMic" in code and "selectedPolarPattern == .stereo" in code
assert "setPreferredInputOrientation(.portrait)" in code and "removeTap" in code
for path in list(Path("Host").glob("*.swift")) + list(Path("Core").glob("*.swift")):
    for api in ("AVAudioFile", "AVAudioRecorder", "URLSession", "import Network", "FileManager"):
        assert api not in path.read_text()
print("PASS static project, permission, foreground and privacy checks")
PY
