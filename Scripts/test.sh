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
privacy = loads(Path("Host/PrivacyInfo.xcprivacy").read_bytes())
assert not any(privacy[k] for k in ("NSPrivacyTracking", "NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes"))
project = Path("SoundCompass.xcodeproj/project.pbxproj").read_text()
assert "org.pinney.SoundCompass" in project and "CODE_SIGN_ENTITLEMENTS" not in project
code = Path("Host/Capture.swift").read_text()
assert ".builtInMic" in code and "selectedPolarPattern == .stereo" in code
assert "setPreferredInputOrientation(.portrait)" in code and "removeTap" in code
assert "MARKETING_VERSION = 1.0;" in project
assert "inputNumberOfChannels == 2" in code
view = Path("Host/SoundCompass.swift").read_text()
for event in ("next == .background", "interruptionNotification", "routeChangeNotification",
              "mediaServicesWereResetNotification", "mediaServicesWereLostNotification"):
    assert event in view
demo = code[code.index("func practice()"):code.index("private func releaseAudio()")]
for api in ("requestRecordPermission", "startDeviceMotionUpdates", "setActive(true)", "AVAudioEngine("):
    assert api not in demo
for path in list(Path("Host").glob("*.swift")) + list(Path("Core").glob("*.swift")):
    assert str(path) in project
    for api in ("AVAudioFile", "AVAudioRecorder", "URLSession", "import Network", "FileManager"):
        assert api not in path.read_text()
print("PASS static project, permission, foreground and privacy checks")
PY
