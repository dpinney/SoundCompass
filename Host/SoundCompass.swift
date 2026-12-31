import AVFAudio
import Combine
import SwiftUI

@main
struct SoundCompassApp: App {
    var body: some Scene { WindowGroup { CompassView() } }
}

private struct Prompt {
    let title: String
    let detail: String
    init(_ title: String, _ detail: String) { self.title = title; self.detail = detail }
}

struct CompassView: View {
    @StateObject private var model = Compass()
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var inlineControls: Bool { typeSize >= .xxLarge }
    private var mode: ListeningMode { model.active ?? model.preference }
    private var mapMode: Bool { mode == .map }
    private var map: SoundMap { model.soundMap }
    private var sweepMode: Bool { mode == .sweep }
    private var pair: PairSearch { model.search }
    private var canCheck: Bool { pair.first?.canCheck(at: model.heading) == true }
    private var directions: String {
        let labels = model.markers.map(side)
        if labels.count == 2 && labels[0] == labels[1] { return "two areas " + labels[0] }
        return labels.joined(separator: " or ")
    }
    private var level: Double? {
        guard let frame = model.current else { return nil }
        return mode != .stereo ? frame.steadyLevel ?? frame.level : frame.level
    }

    var body: some View {
        GeometryReader { frame in
            let compact = frame.size.height < 710
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: compact ? 8 : (mapMode && model.inUse ? 10 : 15)) {
                        header
                        if model.active == nil { selector } else { status }
                        if let note = model.note { alert(note) }
                        if model.fallback && !model.frozen {
                            alert("Rear stereo unavailable. Use a continuous sound for this sweep.")
                        }
                        dial(in: frame.size)
                        readout
                        if model.demo { practiceControls }
                        if mapMode && model.inUse && (model.upright || model.listening) { mapReadings }
                        if !mapMode && (model.listening || model.demo) { meter }
                        if inlineControls { controls }
                    }
                    .frame(maxWidth: 510)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                if !inlineControls {
                    controls.frame(maxWidth: 510)
                        .padding(.horizontal, 20).padding(.vertical, compact ? 6 : 10)
                }
            }
        }
        .background(LinearGradient(colors: [Ink.bezel, Ink.base, Ink.base],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Ink.violet)
        #if targetEnvironment(simulator)
        .onAppear {
            // Exercise the shipping practice path with no mic or motion permissions.
            if !model.inUse, CommandLine.arguments.contains("-previewSoundMap") {
                model.preference = .map
                model.practice()
                let rotated = CommandLine.arguments.contains("-turnRight")
                if rotated { model.practiceHeading(90) }
                precondition(model.soundMap.covered.count == 24 && model.soundMap.peaks.count == 2)
                precondition(model.mappedLeader == (rotated ? -30 : 60) && !model.listening)
            }
        }
        #endif
        .sheet(isPresented: $model.showingHelp) { Guide(model: model) }
        .onChange(of: phase) { _, next in
            if next == .background && model.inUse {
                model.stop("Session cleared when the app left the foreground.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { notification in
            if let kind = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               kind == AVAudioSession.InterruptionType.began.rawValue, model.listening || model.starting {
                model.stop("Audio interrupted. Start again when ready.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { _ in
            model.checkRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange).receive(on: DispatchQueue.main)) { _ in
            model.checkRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: DispatchQueue.main)) { _ in
            if model.listening || model.starting { model.stop("Audio service restarted. Start again.") }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereLostNotification).receive(on: DispatchQueue.main)) { _ in
            if model.listening || model.starting { model.stop("Audio service unavailable. Try again later.") }
        }
        .onChange(of: model.markers.count) { _, count in
            if count > 0 && !mapMode { announce(count == 2 ? prompt.title + ". " + directions : prompt.title) }
        }
        .onChange(of: model.soundMap.covered.count == SoundMap.count) { _, full in
            if full && mapMode { announce("Full turn measured. " + mapDescription) }
        }
        .onChange(of: canCheck) { _, ready in
            if ready && !model.frozen && pair.result == nil { announce("Hold still for the next beep.") }
        }
        .onChange(of: model.sweep.complete) { _, done in
            if done && model.sweep.peak == nil { announce("Sweep complete. No distinct peak.") }
        }
        .onChange(of: model.note) { _, note in if let note { announce(note) } }
    }

    private func announce(_ message: String) {
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Sound Compass")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize && model.active == nil {
                Label("Mic off", systemImage: "mic.slash")
                    .font(.caption.bold())
                    .foregroundStyle(Ink.muted)
                    .fixedSize()
            }
            Button { model.showingHelp = true } label: {
                Image(systemName: "questionmark.circle").font(.title2)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Field guide and settings")
        }
        .padding(.top, 4)
    }

    private var selector: some View {
        let arrangement = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return arrangement {
            ForEach(ListeningMode.allCases, id: \.self) { option in
                let selected = option == model.preference
                Button { model.preference = option } label: {
                    Text(option.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(selected ? Ink.base : Ink.muted)
                        .padding(.horizontal, 2)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? Ink.violet : .clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .buttonStyle(.plain)
        .disabled(model.starting)
        .padding(4)
        .background(Ink.base.opacity(0.78), in: RoundedRectangle(cornerRadius: 16))
    }

    private var status: some View {
        let lead = model.demo ? "Demo · Mic off" : model.frozen ? "Held · Mic off" : mapMode ? "Map · Mic on" : sweepMode ? "Sweep · Mic on" : "Stereo · Mic on"
        let stage = mapMode ? "\(map.covered.count) of \(SoundMap.count)" : sweepMode ? "\(model.sweep.covered.count) of 12" :
            pair.result != nil ? "2 of 2 cues" : pair.first != nil ? "1 of 2 cues" : "First cue"
        return HStack {
            Label(lead, systemImage: model.demo ? "play.circle" : model.frozen ? "pause.circle" : "waveform")
            Spacer()
            Text(stage).monospacedDigit()
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(model.demo || model.frozen ? Ink.violet : Ink.live)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Ink.base.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func alert(_ message: String) -> some View {
        VStack(spacing: 2) {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.subheadline.weight(.medium)).foregroundStyle(Ink.reading)
            if model.showSettings {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dial(in size: CGSize) -> some View {
        let width = min(size.width - 40, max(198, size.height * (model.inUse ? (mapMode ? (model.demo ? 0.368 : 0.405) : 0.39) : 0.46)), 364)
        let info = mapMode ? mapDescription : directions.isEmpty ? "No direction yet" : "Possible area, " + directions
        return Dial(heading: model.heading, markers: model.markers, sweep: sweepMode ? model.sweep : nil,
                    first: model.frozen ? nil : pair.first?.firstHeading,
                    upright: model.active == nil || model.upright, level: level, description: info, map: mapMode ? map : nil)
            .frame(width: width, height: width)
    }

    private var prompt: Prompt {
        if model.starting { return Prompt("Preparing the microphone", "Allow access to compare the built-in microphone levels.") }
        guard model.active != nil else {
            if mapMode {
                return Prompt("Map the room", "Hold the phone upright, screen toward you. Turn slowly in place. Taller bars mean louder readings.")
            }
            return sweepMode
                ? Prompt("Trace a steady hum", "Hold your iPhone upright. Turn slowly in place to compare loudness in 12 directions.")
                : Prompt("Find a repeating beep", "Hold your iPhone upright, screen toward you. Stay still for a beep, then turn to check the next one.")
        }
        if !model.upright { return Prompt("Hold your iPhone upright", "Face the screen toward you. Keep the microphones clear.") }
        if mapMode { return mapPrompt }
        if model.frozen {
            return Prompt(directions.isEmpty ? "No distinct peak" : directions.capitalized,
                          "Microphone off. Turn in place to inspect the reading. Motion tracking is still on.")
        }
        if sweepMode { return sweepPrompt }
        if pair.result != nil {
            return Prompt("Likely " + directions, "Both readings point to this area. Check nearby surfaces for reflected sound.")
        }
        if model.current?.clipped == true { return Prompt("Input overloaded", "Move farther away and wait for another sound.") }
        if model.moving { return Prompt("Hold still to listen", "Turning and handling noise can mask a short beep.") }
        if !pair.gate.ready {
            return Prompt("Checking the room", "Hold still for a moment while the background level settles.")
        }
        if let feedback = pair.feedback { return Prompt("Try another beep", feedback) }
        guard let first = pair.first else {
            return Prompt("Listening for a beep", "Stay still. For an audible sound that didn’t trigger, tap Mark now while it’s sounding.")
        }
        if canCheck {
            return Prompt("Ready for the repeat", model.demo ? "Simulate the same beep again to compare the two readings." :
                            "Hold still for the same beep. The next clear side will be checked against your first cue.")
        }
        let delta = wrap(model.heading - first.firstHeading)
        let remaining = (delta < 0 ? -90.0 : 90.0) - delta
        let angle = Int(abs(remaining).rounded())
        let turn = remaining < 0 ? "left" : "right"
        let suggestion = abs(delta) < 10 ? "Turn 90° either way." : "Turn \(turn) about \(angle)°."
        return Prompt("First cue held", model.demo ? "Turn the virtual phone a quarter turn to test the two possible directions." :
                        suggestion + " Aim the pointer into a dashed arc, then hold still.")
    }

    private func bearingLabel(_ i: Int) -> String {
        let offset = wrap(SoundMap.bearing(i) - model.heading)
        let degrees = Int(abs(offset).rounded())
        if degrees <= 5 { return "Ahead" }
        if degrees >= 175 { return "Behind" }
        return "\(degrees)° " + (offset < 0 ? "left" : "right")
    }

    private var mapDescription: String {
        let peaks = map.peaks.compactMap { i -> String? in
            guard let v = map.levels[i] else { return nil }
            return (i == map.leader ? "Strongest, " : "Peak, ") + bearingLabel(i) + ", " + db(v)
        }
        return (["\(map.covered.count) of \(SoundMap.count) directions measured"] + peaks).joined(separator: ". ")
    }

    private var mapPrompt: Prompt {
        let count = map.covered.count
        let complete = count == SoundMap.count
        if model.demo {
            return Prompt("Two simulated peaks", "Turn the virtual phone. Amber marks the stronger peak and the circle marks the other.")
        }
        if !model.frozen {
            if model.moving { return Prompt("Slow down", "Take about 15 seconds for one turn. Fast turns are skipped.") }
            if model.current?.clipped == true { return Prompt("Input overloaded", "Step back, reset the map and try again.") }
            if let level, level <= -75 { return Prompt("Sound too faint", "Try a spot closer to the sound. Very quiet directions stay empty.") }
        }
        let title: String
        if let i = map.leader { title = "Loudest · " + bearingLabel(i) }
        else if map.peaks.count > 1 { title = "Several loud areas" }
        else if complete || model.frozen { title = "No clear direction" }
        else { title = count == 0 ? "Hold still for a moment" : "Turn slowly in place" }
        if model.frozen {
            return Prompt(title, "Mic off. Turn in place to compare the levels recorded at each angle.")
        }
        if !complete {
            if count >= 16, let turn = map.levels.indices.filter({ map.levels[$0] == nil })
                .map({ wrap(SoundMap.bearing($0) - model.heading) }).min(by: { abs($0) < abs($1) }) {
                let n = Int((abs(turn) / 5).rounded()) * 5
                let target = n < 10 ? "Hold here" : "Turn about \(n)° " + (turn < 0 ? "left" : "right")
                return Prompt(title, target + " to fill an empty sector. The needle compares measured areas only.")
            }
            return Prompt(title, "Turn once over about 15 seconds. Keep the phone upright. Empty sectors haven’t been measured.")
        }
        if map.leader == nil {
            return Prompt(title, "No single peak stands out. Revisit an area to update it, or hold the map to inspect it.")
        }
        return Prompt(title, "Amber points to the strongest reading. Revisit directions to update them. Older bars fade over 45 seconds.")
    }

    private var mapReadings: some View {
        VStack(spacing: 6) {
            if !model.frozen && !model.demo {
                HStack {
                    Text(model.directional ? "Rear cardioid" : "Level sweep · Direction uncertain")
                    Spacer()
                    Text(level.map(db) ?? "—")
                }
                .font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                .accessibilityElement(children: .combine)
            }
            if map.peaks.isEmpty && !model.frozen {
                LevelTrace(history: model.trail, threshold: nil)
            }
            if model.upright {
                ForEach(map.peaks, id: \.self) { i in
                    if let measured = map.levels[i] {
                        let isBest = i == map.leader
                        HStack {
                            Image(systemName: isBest ? "location.north.fill" : "circle")
                                .rotationEffect(.degrees(wrap(SoundMap.bearing(i) - model.heading)))
                                .frame(width: 19, height: 19)
                                .accessibilityHidden(true)
                            Text(bearingLabel(i))
                            Spacer()
                            Text(db(measured))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isBest ? Ink.reading : Ink.live)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(isBest ? "Strongest reading" : "Peak"), \(bearingLabel(i)), \(db(measured))")
                    }
                }
                if (model.frozen || model.demo) && !map.covered.isEmpty {
                    let ahead = map.levels[SoundMap.index(model.heading)]
                    HStack {
                        Text("Facing now")
                        Spacer()
                        Text(ahead.map(db) ?? "Unmeasured")
                    }.font(.caption).foregroundStyle(Ink.muted)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .monospacedDigit().padding(.vertical, 9).padding(.horizontal, 14)
        .background(Ink.bezel.opacity(0.82), in: RoundedRectangle(cornerRadius: 16))
    }

    private var sweepPrompt: Prompt {
        if model.sweep.complete {
            if model.sweep.peak != nil {
                let db = Int((model.sweep.contrast ?? 0).rounded())
                return Prompt("Loudest " + directions, "About \(db) dB above the middle reading. Repeat from another spot to check for echoes.")
            }
            return Prompt("No distinct peak", "The loudest area didn’t stand out. Reset and try again with a steady sound.")
        }
        if model.demo {
            return Prompt(model.simulating ? "Comparing levels" : "Try a full sweep",
                          "Follow the twelve marks as a simulated hum grows louder and softer.")
        }
        if model.current?.clipped == true { return Prompt("Input overloaded", "Move away from the source and reset the sweep.") }
        if model.moving { return Prompt("Slow down", "Take about 12 seconds for a full turn. Fast readings are skipped.") }
        if let level, level <= -75 { return Prompt("Sound too faint", "Move a little closer to the hum, then reset the sweep.") }
        let current = Sweep.index(model.heading)
        if model.sweep.levels[current] == nil {
            return Prompt("Hold for a moment", "Let this mark fill before moving to the next one.")
        }
        if model.sweep.covered.count >= 8, let delta = model.sweep.nextTurn(from: model.heading) {
            let side = delta < 0 ? "left" : "right"
            return Prompt("Turn \(side) about \(Int(abs(delta).rounded()))°", "Pause at the next open mark.")
        }
        return Prompt("Turn slowly in place", "Take about 12 seconds for a full turn. Keep the phone at the same height.")
    }

    private var readout: some View {
        let text = prompt
        return VStack(spacing: 7) {
            Text(text.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(!model.markers.isEmpty ? Ink.reading : .white)
                .accessibilityAddTraits(.isHeader)
            if model.markers.count == 2 && !model.frozen && model.upright {
                Text(directions.prefix(1).uppercased() + directions.dropFirst()).font(.subheadline.bold()).foregroundStyle(Ink.reading)
            }
            Text(text.detail)
                .font(.subheadline).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
        .accessibilityElement(children: .combine)
    }

    private var meter: some View {
        let trigger = !sweepMode && pair.gate.ready && pair.result == nil ? pair.gate.threshold : nil
        return VStack(spacing: 6) {
            HStack {
                Text(model.demo ? "Simulated level" : "Live level")
                Spacer()
                Text(level.map(db) ?? "—")
            }
            .font(.subheadline.bold())
            .accessibilityElement(children: .combine)
            LevelTrace(history: model.trail, threshold: trigger)
            if let first = pair.first {
                HStack {
                    Text("First  " + db(first.level))
                    Spacer()
                    if let second = pair.second { Text("Repeat  " + db(second.level)) }
                    else if let hz = first.tone { Text("Tone ≈ \(Int(hz.rounded())) Hz") }
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
            } else if let trigger {
                Text("Trigger  " + db(trigger) + (model.reverseChannels && !model.demo ? "  ·  L/R reversed" : ""))
                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .monospacedDigit()
        .foregroundStyle(Ink.muted)
        .padding(.vertical, 8).padding(.horizontal, 14)
        .background(Ink.bezel.opacity(0.8), in: RoundedRectangle(cornerRadius: 16))
    }

    private var practiceControls: some View {
        VStack(spacing: 2) {
            HStack {
                Image(systemName: "arrow.counterclockwise")
                Slider(value: Binding(get: { model.heading }, set: { model.practiceHeading($0) }),
                       in: -180...180, step: 5)
                    .accessibilityLabel("Virtual phone rotation")
                    .accessibilityValue("\(Int(model.heading)) degrees")
                    .disabled(model.simulating)
                Image(systemName: "arrow.clockwise")
            }
            .foregroundStyle(Ink.violet)
            Text("Virtual turn  \(Int(model.heading.rounded()))°")
                .font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            if model.demo {
                if model.simulating {
                    ProgressView(sweepMode ? "Sweeping" : "Turning").frame(minHeight: 53)
                } else { demoAction }
                action("End demo", "xmark.circle", nil) { model.stop() }
            } else if model.frozen {
                action("Clear result", "xmark.circle", Ink.violet) { model.stop() }
            } else if model.listening {
                HStack(spacing: 8) {
                    if mode == .stereo && pair.result == nil {
                        action("Mark now", "scope", nil) { model.mark() }
                            .disabled(!model.markEnabled).opacity(model.markEnabled ? 1 : 0.45)
                    }
                    action(mapMode ? "Reset map" : sweepMode ? "Reset sweep" : "Reset", "arrow.clockwise", nil) { model.reset() }
                }
                action(mapMode && model.hasReading ? "Hold map · Mic off" : "Stop microphone", "stop.fill", Ink.stop) { model.finish() }
                    .accessibilityHint(model.hasReading ? "Keep this result aligned using motion." : "End this search.")
            } else if model.starting {
                action("Cancel", "xmark", nil) { model.stop() }
            } else {
                action("Start listening", "mic.fill", Ink.violet) { model.start() }
                action("Try silent demo", "play.circle", nil) { model.practice() }
                Text("Audio stays on this iPhone. Nothing is saved.")
                    .foregroundStyle(Ink.muted).font(.footnote)
                    .multilineTextAlignment(.center)
            }
        }
    }

    @ViewBuilder private var demoAction: some View {
        if mapMode {
            action("Turn 90° right", "arrow.turn.up.right", Ink.violet) {
                model.practiceTurn(reduceMotion: reduceMotion)
            }
        } else if model.sweep.complete || pair.result != nil {
            action("Replay demo", "arrow.clockwise", Ink.violet) { model.reset() }
        } else if sweepMode {
            action("Run a sweep", "arrow.triangle.2.circlepath", Ink.violet) {
                model.practiceTurn(reduceMotion: reduceMotion)
            }
        } else if canCheck {
            action("Simulate another beep", "waveform", Ink.violet) { model.practiceBeep() }
        } else {
            action(model.heading == 0 ? "Turn 90°" : "Aim at 90°", "arrow.turn.up.right", Ink.violet) {
                model.practiceTurn(reduceMotion: reduceMotion)
            }
        }
    }

    private func action(_ title: String, _ icon: String, _ color: Color?,
                        run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: color == nil ? 46 : 53)
                .foregroundStyle(color == nil ? Ink.violet : Ink.base)
                .background(color ?? Ink.bezel, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func db(_ level: Double) -> String { "\(Int(max(-120, level).rounded())) dBFS" }

    private func side(_ angle: Double) -> String {
        switch Int((wrap(angle) / 45).rounded()) {
        case 0: return "ahead"
        case 1: return "ahead right"
        case -1: return "ahead left"
        case 2: return "to the right"
        case -2: return "to the left"
        case 3: return "behind right"
        case -3: return "behind left"
        default: return "behind"
        }
    }
}
