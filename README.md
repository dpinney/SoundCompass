# Sound Compass

Find a hard-to-place beep or steady hum with an iPhone. A short sound can leave two possible directions on a dial. The markers turn with you to help you check the same part of the room. No audio is saved or transmitted.

## Try it

1. Hold the iPhone upright in portrait with the screen facing you. Keep the microphones uncovered. Choose **Short sound**, tap **Start listening** and allow the microphone. Wait for the background check to finish.
2. Hold still for a chirp. A clear left/right imbalance on a sudden sound holds two orange sectors. A sound on the left can be ahead-left or behind-left. A centered, faint or clipped sound may produce no cue. For an ongoing sound, try **Mark now** while it is audible.
3. Turn in place without tilting the phone. The previous sectors stay aligned relative to the room. For a repeating chirp, remember the first pair, turn a quarter turn and tap **Listen again**. Check the area common to both readings.
4. For a steady hum, select **Steady hum** before starting. Turn slowly through a full circle until all twelve marks are filled. The app shows the loudest heading only if it stands out. The same sweep mode is used when the rear stereo input cannot be verified.
5. **Stop microphone** releases the input and clears the dial. Sending the app to the background also stops listening.

## How to interpret the display

- **Short sound** uses the rear built-in data source, a stereo polar pattern and fixed portrait input orientation where supported. The app checks the selected pattern and negotiated two-channel format. It compares channel powers in short windows from the same audio buffer. A level rise over background triggers the first usable cue. No hand sweep is needed for that cue.
- **The two sectors are a heuristic.** Processed stereo channels provide no calibrated microphone geometry. A stronger channel suggests a side. Three broad display positions represent increasing imbalance. Their angles are not measured physical azimuths. Reflections, cases, handling noise, microphone processing and the sound's frequency may change the cue. The device test below is required before relying on this behavior.
- **Motion** uses Core Motion rotation rate projected onto gravity to integrate short turns. The display is relative to the starting direction. It has no north reference. Drift and audio callback latency can introduce error, especially while turning rapidly.
- **Sweep** compares time-weighted levels across twelve angular bins. A peak must exceed the median bin by at least 3 dB. A varying source or reflection can create a false peak. Sweep cannot locate a single transient.
- **Live level** is a digital input reading in dBFS, not a calibrated sound pressure measurement.

## Privacy

Microphone permission is requested after tapping Start. Audio samples are reduced to scalar measurements inside the input callback. There is no recording file, network client, analytics, account or background audio mode. The only active inputs are the built-in microphone and device motion.

## Build and offline tests

The project targets iPhone on iOS 17 or later. The tests compile only the Foundation analysis code, use generated sample arrays and require Swift and Python 3. No microphone, speaker or live motion input is used.

```sh
bash Scripts/test.sh
xcodebuild -project SoundCompass.xcodeproj -scheme SoundCompass \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath ../SoundBuild -archivePath ../SoundCompass.xcarchive \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION=42 archive
```

For installation configure a development team and provision the bundle identifier in Xcode.

## Physical iPhone acceptance test

Use a stationary, controlled source playing short, comfortable-volume chirps in a quiet room. Record the iPhone model, iOS version, case and active mode. Keep the phone upright at a fixed point and avoid covering any microphone.

1. Verify no microphone indicator at launch, a helpful message on denial, and the visible mic state after granting access. Confirm **Short sound** reports stereo on a supported device. A forced sweep does not count as a stereo pass.
2. Place the source two meters away. Test five separated single chirps at each of four positions, 45° and 135° left and right. Rearm between trials. Require the correct side on at least 16 of 20 trials, counting missed cues as failures. Record centered false triggers separately. Keep the two-way ambiguity visible.
3. After a held chirp, rotate 90° clockwise and then back. Compare the marker with a stationary room reference. Require opposite dial motion and return within one 30° dial interval after 30 seconds.
4. Select **Steady hum**. Perform three slow 360° turns around a stationary continuous sound. Require a repeatable peak within one bin of the source in at least two turns. A uniform level should yield no confident peak.
5. Stop, background, interrupt and change audio routes separately. Confirm the system microphone indicator clears when stopped and a new session starts without old markers.

These are proposed pass criteria. Synthetic tests cannot establish physical channel mapping, room accuracy or motion drift.

## Apple references

[Built-in stereo capture](https://developer.apple.com/documentation/avfaudio/capturing-stereo-audio-from-built-in-microphones) · [Device motion](https://developer.apple.com/documentation/coremotion/cmdevicemotion) · [Vertical reference frame](https://developer.apple.com/documentation/coremotion/cmattitudereferenceframe/xarbitraryzvertical)
