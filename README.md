# Sound Compass

Start in **Sound map** to compare the level in 24 directions while you turn. The amber needle follows the strongest clear area. It stays aligned to the room when you turn the phone. Open circles mark other local peaks. **Short sound** and **Steady hum** remain available for a repeating beep and a single guided sweep.

## Map a room

1. Tap **Start listening**. Hold the phone upright with the screen facing you and the rear camera pointed into the room. Keep the microphones clear. Stay in one spot.
2. Turn slowly over about 15 seconds. Taller bars mean louder readings. Blank sectors need a reading. Face a gap for half a second if you missed it. Partial maps compare only the areas you have checked.
3. Follow the amber needle until it points ahead. The central angle is the turn to the center of the measured sector, not a claim of one-degree accuracy. If two separated peaks are close in level, look for open circles instead of a single winner.
4. Turn back toward a direction to update it. Old bars fade and disappear after 45 seconds. **Hold map · Mic off** stops measuring and keeps the readings aligned while you turn. **Facing now** reports the level previously measured at that angle. **Clear result** ends motion tracking.
5. Repeat in the opposite direction. A moving sound, an echo or a volume change can create another peak. The bars are sequential estimates of level by orientation, not simultaneous measurements of individual sound sources. Use **Short sound** for a brief chirp.

## Try it without a microphone

Select **Sound map** and tap **Try silent demo**. The two simulated peaks start 60° right and 120° left. Tap **Turn 90° right**. The same peaks should now appear 30° left and 150° right at unchanged levels. Move the slider to compare the readings around the circle.

Select **Short sound** and tap **Try silent demo**. Two open markers show the first reading. Tap **Turn 90°**, then **Simulate another beep**. A solid marker shows where the readings overlap. Drag the virtual turn slider to inspect the room from different angles. The simulated source stays in place.

Select **Steady hum** for a separate demo. Tap **Run a sweep** or move the slider to fill individual marks. All three demos feed deterministic levels into the live analysis code. They request no permissions, start no sensors and play no sound.

## Find a real sound

1. Hold your iPhone upright in portrait with the screen facing you. Keep the microphones clear. Choose a mode and tap **Start listening**.
2. For a short sound, let the room check finish and wait for a beep. Hold still. A clear side leaves two orange sectors, one toward the front and one toward the back. If a sound is audible but has not triggered a reading, tap **Mark now** while you hear it.
3. Turn in place about 90° either way. Aim the pointer into a dashed arc. Hold still for the same beep. If the readings disagree, the first pair stays on screen. Try a slightly different angle. Use **Reset** to clear the pair and measure the background again.
4. For a steady hum, make one slow turn over about 12 seconds. Pause long enough to fill each of 12 marks. Larger bars indicate louder areas. If the result has no distinct peak, repeat from another spot. This mode also works when the rear stereo input cannot be verified.
5. **Stop microphone** releases the input. If you have a cue or a completed sweep, motion tracking keeps the dial aligned until you tap **Clear result** or leave the app. Stay in one spot while checking the dial. Walking changes the apparent direction.

The question mark opens the field guide. Choose **Quiet**, **Typical** or **Noisy** before starting to adjust the rise needed for an automatic beep. If a known source on your right consistently appears on the left, verify your grip and test the **Reverse left and right** switch. This only affects live short sounds. Settings last for the app process.

## How the readings work

- **Input.** Short sound requests a rear built-in source, stereo polar pattern and portrait orientation. The app verifies the selected pattern, orientation and two-channel input. Map and sweep request a rear cardioid pattern when supported. The map shows **Rear cardioid** only after checking the actual input. Otherwise it labels the results as an uncertain level sweep. Input must be noninterleaved Float32.
- **Live sound map.** Match each buffer midpoint to motion using monotonic timestamps, interpolate across angle wraparound and reject stale poses. Ignore tilt, overload and turns over 40°/s. Each 15° sector needs at least three buffers with a combined weight of 0.24 seconds. A rolling weighted median suppresses brief spikes. Revisiting a sector updates it, including quieter readings. Unmeasured sectors stay blank. Plotted dBFS values describe relative digital input, not calibrated sound pressure.
- **Peak selection.** With at least six measured sectors, consider local maxima with measured neighbors, above −62 dBFS and at least 3 dB above the measured median. Display up to three peaks separated by at least 60°. A competing reading within 1.5 dB at least 60° away prevents a single winner. Angle is relative to the session, independent of magnetic north.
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

1. Run all three demos before granting permission. Confirm there is no microphone indicator. Try denying access, the Settings link and a subsequent successful start. Verify that **Short sound** reports stereo on a supported device. Sweep fallback does not count as stereo.
2. Place the source two meters away. Try five separated chirps at each of four positions, 45° and 135° left and right. Reset between trials. Aim for the correct side on at least 16 of 20 trials, counting misses as failures. Record centered false triggers separately.
3. After each successful first cue, turn 90° and repeat. Check whether the indicated area includes the real source. Test dissimilar tones and a second source separately. Record wrong matches, no matches and correct matches independently.
4. Rotate 90° clockwise and back. Check that the marked area moves oppositely and returns within one 30° interval after 30 seconds. Repeat after **Stop microphone** and check that the microphone indicator clears while the marker stays aligned.
5. Perform three full sweeps around a continuous source. Aim for a peak within one bin in at least two sweeps. Check a uniform room for false positives.
6. Test backgrounding, route changes, interruption, VoiceOver, large text and Reduce Motion. Confirm stopped sessions release the input and new searches begin without old cues.

## Sound map acceptance test

1. In a quiet room, put a steady source at a marked position two meters away. Turn once clockwise and once counterclockwise, resetting between trials. Aim for 24 measured bars and a peak within two sectors of the mark on at least four of six scans. Compare the input mode across trials.
2. Hold the map. Turn 90° right and back. The bars and needle should move left and return within one sector. Confirm the mic indicator clears and the level readings stay unchanged.
3. Try two steady sources on opposite sides. Record whether both show local peaks. Reduce one source, revisit that area and verify that the reading changes. A near tie should suppress an unequivocal winner. Reflections can make the two sources indistinguishable.
4. In live mode leave a direction unvisited for 45 seconds. Verify its bar vanishes. Tilt the phone, spin too fast, then background the app. Expect paused sampling followed by a cleared session.

## Apple references

[Built-in stereo capture](https://developer.apple.com/documentation/avfaudio/capturing-stereo-audio-from-built-in-microphones) · [Device motion](https://developer.apple.com/documentation/coremotion/cmdevicemotion) · [Vertical reference frame](https://developer.apple.com/documentation/coremotion/cmattitudereferenceframe/xarbitraryzvertical)
