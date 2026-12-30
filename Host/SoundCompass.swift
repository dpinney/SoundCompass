import AVFAudio
import SwiftUI

@main
struct SoundCompassApp: App {
    var body: some Scene { WindowGroup { CompassView() } }
}

struct CompassView: View {
    @StateObject private var model = Compass()
    @Environment(\.scenePhase) private var phase

    private var markers: [Double] {
        if let cue = model.cue { return cue.relative(to: model.heading.angle) }
        if let peak = model.sweep.peak { return [wrap(peak - model.heading.angle)] }
        return []
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sound Compass").font(.title2.bold())
                Spacer()
                Label(model.listening ? "Mic on" : "Mic off",
                      systemImage: model.listening ? "mic.fill" : "mic.slash")
                    .font(.subheadline.bold()).foregroundStyle(model.listening ? Color.orange : .secondary)
            }
            .padding()
            ScrollView {
                VStack(spacing: 16) {
                    if let mode = model.active {
                        let stereoStatus = model.cue == nil ? "Stereo · listening for a change" : "Stereo · direction held"
                        Label(mode == .stereo ? stereoStatus : "Sweep · \(model.sweep.covered.count) of 12",
                              systemImage: mode == .stereo ? "waveform" : "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                    } else {
                        Picker("Sound type", selection: $model.preference) {
                            ForEach(ListeningMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented).disabled(model.starting)
                    }
                    Dial(markers: markers, heading: model.heading.angle,
                         covered: model.sweep.covered, live: model.listening)
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 320)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Sound markers")
                        .accessibilityValue(markers.isEmpty ? "No direction yet" : markers.map(side).joined(separator: " or "))
                    Text(model.instruction)
                        .font(.headline).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.listening { meter }
                    if let note = model.note {
                        Text(note).font(.subheadline).foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                    }
                    guide
                }
                .padding(.horizontal, 20).padding(.bottom, 15)
            }
            controls.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Color(red: 0.065, green: 0.05, blue: 0.125).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Color(red: 0.7, green: 0.59, blue: 1))
        .onChange(of: phase) { _, next in
            if next == .background && (model.listening || model.starting) {
                model.stop("Listening stopped in the background.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            if let kind = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               kind == AVAudioSession.InterruptionType.began.rawValue, model.listening {
                model.stop("Audio interrupted. Start again when ready.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            model.checkRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)) { _ in
            if model.listening { model.stop("Audio service restarted. Start again.") }
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if model.listening {
                HStack {
                    if model.active == .stereo && model.cue == nil {
                        Button("Mark now", systemImage: "scope") { model.mark() }
                            .disabled(!model.upright || model.current == nil)
                    }
                    Button(model.active == .stereo ? "Listen again" : "Reset sweep", systemImage: "arrow.clockwise") {
                        model.reset()
                    }
                }
                .buttonStyle(.bordered)
            }
            Button {
                if model.listening || model.starting { model.stop() } else { model.start() }
            } label: {
                Label(model.listening ? "Stop microphone" : model.starting ? "Cancel" : "Start listening",
                      systemImage: model.listening || model.starting ? "stop.fill" : "mic.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.listening || model.starting ? Color.red : Color.indigo)
        }
    }

    private var meter: some View {
        VStack(spacing: 6) {
            let db = model.current?.level ?? -90
            HStack {
                Text("Live level")
                Spacer()
                Text("\(Int(max(-90, db).rounded())) dBFS").monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
            ProgressView(value: min(1, max(0, (db + 90) / 90)))
                .accessibilityLabel("Microphone level")
        }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 8) {
            if (model.active ?? model.preference) == .stereo {
                Text("A sudden stereo imbalance holds two orange sectors. One sound cannot reliably distinguish front from back. Turn a quarter turn and listen again to narrow the search.")
            } else {
                Text("Sweep compares loudness as you rotate. A brighter mark shows a sampled direction. A steady sound is essential. Reflections can move the apparent peak.")
            }
            Text("Only a rough cue. No audio is saved or sent.")
        }
        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func side(_ degrees: Double) -> String {
        if abs(degrees) < 25 { return "ahead" }
        if abs(degrees) > 155 { return "behind" }
        return (abs(degrees) < 90 ? "front " : "back ") + (degrees < 0 ? "left" : "right")
    }
}

struct Dial: View {
    let markers: [Double]
    let heading: Double
    let covered: [Int]
    let live: Bool

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [.indigo.opacity(0.34), .indigo.opacity(0.09)],
                                         center: .center, startRadius: 10, endRadius: 160))
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) * 0.49
                func point(_ angle: Double, _ distance: Double) -> CGPoint {
                    let rad = angle * .pi / 180
                    return CGPoint(x: center.x + sin(rad) * distance * radius,
                                   y: center.y - cos(rad) * distance * radius)
                }
                for i in 1...3 {
                    let r = radius * CGFloat(i) / 3
                    let box = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
                    context.stroke(Path(ellipseIn: box), with: .color(.white.opacity(0.16)), lineWidth: 1)
                }
                for i in 0..<60 {
                    let angle = Double(i * 6) - heading
                    let major = i.isMultiple(of: 5)
                    let sampled = major && covered.contains(i / 5)
                    var line = Path()
                    line.move(to: point(angle, major ? 0.89 : 0.95))
                    line.addLine(to: point(angle, 0.99))
                    context.stroke(line, with: .color(sampled ? .mint : .white.opacity(major ? 0.62 : 0.23)),
                                   style: StrokeStyle(lineWidth: major ? 4 : 1, lineCap: .round))
                }
                for bearing in markers {
                    var wedge = Path()
                    wedge.move(to: center)
                    wedge.addArc(center: center, radius: radius * 0.88,
                                 startAngle: .degrees(bearing - 106), endAngle: .degrees(bearing - 74),
                                 clockwise: false)
                    wedge.closeSubpath()
                    context.fill(wedge, with: .color(.orange.opacity(0.26)))
                    var edge = Path()
                    edge.addArc(center: center, radius: radius * 0.88,
                                startAngle: .degrees(bearing - 106), endAngle: .degrees(bearing - 74),
                                clockwise: false)
                    context.stroke(edge, with: .color(.orange), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                }
                for (name, angle) in [("Ahead", 0.0), ("R", 90.0), ("Behind", 180.0), ("L", 270.0)] {
                    context.draw(Text(name).font(.caption.bold()).foregroundColor(.white), at: point(angle, 0.71))
                }
            }
            Image(systemName: "location.north.fill")
                .font(.system(size: 35, weight: .bold))
                .foregroundStyle(live ? Color.mint : Color.secondary)
        }
    }
}
