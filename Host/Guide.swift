import SwiftUI

struct Guide: View {
    @ObservedObject var model: Compass
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if model.listening {
                    Section {
                        Label("Microphone on", systemImage: "mic.fill").foregroundStyle(Ink.live)
                        Button("Stop microphone") { model.finish(); dismiss() }
                            .foregroundStyle(Ink.stop)
                    }
                }
                Section("Before you listen") {
                    step("iphone", "Hold the phone upright", "Face the screen toward you. Keep the rear camera aimed into the room and leave the microphones clear.")
                    step("figure.stand", "Stay in one spot", "Turn your whole body slowly. The white mark points ahead. The amber needle turns with the room.")
                }
                Section("Sound map") {
                    step("rotate.right", "Scan a full circle", "Keep your feet in one place. Take about 15 seconds to turn all the way around. Each of the 24 bars shows the sound level when you faced that way. Empty directions still need a reading.")
                    step("location.north.fill", "Follow the amber needle", "Taller bars are louder. Amber points to the strongest clear peak so far. Open circles mark other peaks. Close contenders can leave no single winner.")
                    step("clock", "Revisit or hold", "Face a direction again to update its level. Live readings fade and expire after 45 seconds. Hold map turns off the microphone. Turn to compare the readings without changing them.")
                    step("ear", "Check for changes", "The map compares readings taken at different times. Changes in volume and echoes can look like separate sources. Repeat in the opposite direction. Level sweep means the rear cardioid pattern was not confirmed, so treat direction with extra caution.")
                }
                Section("Short sound") {
                    step("waveform", "Give the room a moment", "Keep still while the app checks the background. Then wait for the beep. A sudden sound with a stronger left or right channel can leave two possible areas.")
                    step("arrow.turn.up.right", "Turn a quarter turn", "Keep the first cue. Turn left or right until the pointer is inside a dashed arc. Hold still for the same beep to repeat. Mark now uses the current sound even if it didn’t trigger automatically.")
                    step("scope", "Check both readings", "One solid sector means the two readings overlap. If they disagree, the first pair stays on the dial. Try a slightly different angle or reset to start fresh.")
                }
                Section("Steady hum") {
                    step("arrow.triangle.2.circlepath", "Fill all twelve marks", "Make a full turn over about 12 seconds. Pause at any unfilled marks. The thicker bars represent louder directions. A single bright sector marks a distinct loudest area.")
                    step("speaker.wave.2", "Keep the sound steady", "A changing source can spoil the comparison. Try a second sweep from another spot. If stereo isn’t available, you can still use this mode with a steady sound.")
                }
                Section {
                    Picker("Room noise", selection: $model.sensitivity) {
                        ForEach(Sensitivity.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.inUse)
                    Text("Trigger at about \(Int(model.sensitivity.rise)) dB above the background. Choose Quiet for faint beeps or Noisy for fewer false triggers. The dashed line shows the current threshold.")
                        .font(.subheadline)
                    Toggle("Reverse left and right", isOn: $model.reverseChannels)
                        .disabled(model.inUse)
                    Text("Check a known source to your right. Use this switch only if repeated beeps consistently appear on the left. It affects live short sounds only.")
                        .font(.subheadline)
                } header: {
                    Text("Short sound settings")
                } footer: {
                    Text(model.inUse ? "End the current session to change settings." : "These choices last until you quit the app.")
                }
                Section("Reading the dial") {
                    Text("Treat sectors as rough clues. Reflections, a case and your grip can change them. A repeated pitch helps compare beeps but cannot identify the source. Turning quickly or tracking for a long time adds error.")
                    Text("dBFS measures the digital input. Zero is the clipping limit. It cannot tell you how loud the room is in sound pressure units.")
                    Text("Stop microphone keeps an existing cue aligned using motion only. Clear result or leave the app to erase it. No sound is saved or sent. The demo uses simulated levels with the microphone and motion sensors off.")
                }
            }
            .navigationTitle("Field guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(Ink.violet)
        .preferredColorScheme(.dark)
    }

    private func step(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(Ink.violet)
            Text(detail).font(.subheadline).foregroundStyle(Ink.muted)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}
