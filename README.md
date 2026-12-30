# Sound Compass

Sound Compass helps you check where to look for a repeating beep or a steady hum in a room. One stereo observation can suggest a side. A second observation after a turn can narrow the two possible areas. The dial shows a broad search area. It cannot measure distance or reliably identify the source.

## Try it without a microphone

Select **Short sound** and tap **Try silent demo**. Two open markers show the first reading. Tap **Turn 90°**, then **Simulate another beep**. A solid marker shows where the readings overlap. Drag the virtual turn slider to inspect the room from different angles. The simulated source stays in place.

Select **Steady hum** for a separate demo. Tap **Run a sweep** or move the slider to fill individual marks. Both demos feed deterministic levels into the live analysis code. They request no permissions, start no sensors and play no sound.

## Find a real sound

1. Hold your iPhone upright in portrait with the screen facing you. Keep the microphones clear. Choose a mode and tap **Start listening**.
2. For a short sound, let the room check finish and wait for a beep. Hold still. A clear side leaves two orange sectors, one toward the front and one toward the back. If a sound is audible but has not triggered a reading, tap **Mark now** while you hear it.
3. Turn in place about 90° either way. Aim the pointer into a dashed arc. Hold still for the same beep. If the readings disagree, the first pair stays on screen. Try a slightly different angle. Use **Reset** to clear the pair and measure the background again.
4. For a steady hum, make one slow turn over about 12 seconds. Pause long enough to fill each of 12 marks. Larger bars indicate louder areas. If the result has no distinct peak, repeat from another spot. This mode also works when the rear stereo input cannot be verified.
5. **Stop microphone** releases the input. If you have a cue or a completed sweep, motion tracking keeps the dial aligned until you tap **Clear result** or leave the app. Stay in one spot while checking the dial. Walking changes the apparent direction.

The question mark opens the field guide. Choose **Quiet**, **Typical** or **Noisy** before starting to adjust the rise needed for an automatic beep. If a known source on your right consistently appears on the left, verify your grip and test the **Reverse left and right** switch. This only affects live short sounds. Settings last for the app process.

## How the readings work

- **Input.** Short sound requests a rear built-in source, stereo polar pattern and portrait orientation. The app verifies the selected pattern, orientation and two-channel input. Sweep prefers a rear cardioid pattern when available. Input must be noninterleaved Float32.
- **Beep detection.** The tap compares DC-corrected channel power in approximately 12 ms windows. A median background check takes at least 0.8 seconds. The adaptive trigger sits 5, 8 or 13 dB above background with a minimum of −62 dBFS. A quiet interval rearms it after a burst. Clipped, nearly centered and extreme one-channel readings are rejected. The level display shows digital input in dBFS. It cannot measure sound pressure.
- **Checking a repeat.** Channel differences select illustrative 30°, 50° or 72° offsets, mirrored across front and back. The second cue must follow a 55°–125° turn. The closest pair of room-relative sectors must agree within 38° and beat the next pair by at least 16°. If both events have regular tone estimates, a frequency ratio above 1.22 rejects the match. A similar pitch cannot establish that both sounds came from one source. A single broad sector is a heuristic even when both readings agree.
- **Motion.** The dial projects the rear camera axis onto the horizontal plane of a gravity-aligned Core Motion frame. This avoids integrating callback timing and avoids the portrait Euler yaw singularity. It uses a relative starting direction. Tilt and fast motion suspend readings. A motion gap longer than half a second invalidates the alignment. Drift, delay, cases and reflections can all shift a cue.
- **Sweeps.** The whole-buffer level feeds a time-weighted median at each of twelve headings. A bin needs at least three frames and 0.32 seconds of accepted input. The loudest bin must exceed −62 dBFS and stand at least 3 dB above the median. A nonadjacent competitor within 1.5 dB prevents a result. A varying source, background noise or a reflection can still produce a misleading peak.

## Privacy

Microphone permission is requested only after **Start listening**. Audio buffers are reduced to scalar measurements in the input callback. There is no recording file, network client, account, analytics or background audio. A route failure, an interruption or loss of microphone input ends live capture. Leaving the foreground for the background clears the search.

## Build and offline tests

The target is iPhone on iOS 17 or later. Tests require Swift and Python 3. They generate synthetic samples and relative motion vectors locally. They use no microphone, speaker or motion input.

```sh
bash Scripts/test.sh
xcodebuild -project SoundCompass.xcodeproj -scheme SoundCompass \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath ../SoundBuild -archivePath ../SoundCompass.xcarchive \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION=42.1 archive
```

For installation, configure signing and provisioning in Xcode. The generic archive command above produces an unsigned device build.

## Physical iPhone acceptance test

Use a stationary source playing comfortable-volume chirps in a quiet room. Note the device model, iOS version, case, mode and room setting. Start with the default channel order. These are proposed checks, not measured results.

1. Run both demos before granting permission. Confirm there is no microphone indicator. Try denying access, the Settings link and a subsequent successful start. Verify that **Short sound** reports stereo on a supported device. Sweep fallback does not count as stereo.
2. Place the source two meters away. Try five separated chirps at each of four positions, 45° and 135° left and right. Reset between trials. Aim for the correct side on at least 16 of 20 trials, counting misses as failures. Record centered false triggers separately.
3. After each successful first cue, turn 90° and repeat. Check whether the indicated area includes the real source. Test dissimilar tones and a second source separately. Record wrong matches, no matches and correct matches independently.
4. Rotate 90° clockwise and back. Check that the marked area moves oppositely and returns within one 30° interval after 30 seconds. Repeat after **Stop microphone** and check that the microphone indicator clears while the marker stays aligned.
5. Perform three full sweeps around a continuous source. Aim for a peak within one bin in at least two sweeps. Check a uniform room for false positives.
6. Test backgrounding, route changes, interruption, VoiceOver, large text and Reduce Motion. Confirm stopped sessions release the input and new searches begin without old cues.

## Apple references

[Built-in stereo capture](https://developer.apple.com/documentation/avfaudio/capturing-stereo-audio-from-built-in-microphones) · [Device motion](https://developer.apple.com/documentation/coremotion/cmdevicemotion) · [Vertical reference frame](https://developer.apple.com/documentation/coremotion/cmattitudereferenceframe/xarbitraryzvertical)
