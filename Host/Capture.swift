import AVFAudio
import Combine
import CoreMotion
import Foundation

enum ListeningMode: String, CaseIterable {
    case stereo = "Short sound"
    case sweep = "Steady hum"
}

// Keep callback processing isolated from SwiftUI. Neither channel pointers
// nor AVAudioPCMBuffer instances cross the audio callback boundary.
private enum Meter {
    static func install(on input: AVAudioInputNode, format: AVAudioFormat,
                        receive: @escaping @Sendable (Frame) -> Void) throws {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            try input.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { pcm, _ in
                pcm.withUnsafeAudioBufferList { list in
                    let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
                    guard !buffers.isEmpty, pcm.frameLength > 0,
                          let first = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                    let other = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
                    if let frame = Frame.analyze(left: first, right: other.map { UnsafePointer($0) },
                                               count: pcm.frameLength, stride: pcm.stride, rate: pcm.format.sampleRate) {
                        receive(frame)
                    }
                }
            }
            return
        }
        #endif
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { pcm, _ in
            guard let data = pcm.floatChannelData else { return }
            let other = pcm.format.channelCount > 1 ? UnsafePointer(data[1]) : nil
            if let frame = Frame.analyze(left: data[0], right: other, count: Int(pcm.frameLength),
                                         stride: pcm.stride, rate: pcm.format.sampleRate) {
                receive(frame)
            }
        }
    }
}

@MainActor
final class Compass: ObservableObject {
    @Published var preference: ListeningMode = .stereo
    @Published private(set) var active: ListeningMode?
    @Published private(set) var starting = false
    @Published private(set) var heading = Heading()
    @Published private(set) var upright = false
    @Published private(set) var current: Frame?
    @Published private(set) var cue: Cue?
    @Published private(set) var sweep = Sweep()
    @Published private(set) var note: String?
    @Published private(set) var gate = StereoGate()

    private let motion = CMMotionManager()
    private var engine: AVAudioEngine?
    private var token = UUID()
    private var installed = false
    private var sessionActive = false
    private let session = AVAudioSession.sharedInstance()
    var listening: Bool { active != nil }

    var instruction: String {
        if starting { return "Preparing the built-in microphone…" }
        guard let active else { return "Hold the phone upright in portrait. Face the screen toward you." }
        guard upright else { return "Hold the phone upright with the screen facing you." }
        if active == .sweep {
            if !sweep.complete { return "Slowly turn in place. Fill all 12 marks while the sound stays steady." }
            return sweep.peak == nil ? "No clear peak. Try another sweep." : "Loudest heading during the sweep"
        }
        if cue != nil { return "Two possible directions. Turn while keeping the phone upright." }
        if !gate.ready { return "Listening to the background…" }
        return "Wait for the beep. For a continuous sound, tap Mark now."
    }

    func start() {
        guard !starting, !listening else { return }
        guard motion.isDeviceMotionAvailable else {
            note = "This device cannot track turns."
            return
        }
        starting = true
        token = UUID()
        let id = token
        note = nil
        Task {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard id == token else { return }
            guard granted else {
                stop("Allow microphone access in Settings → Privacy & Security → Microphone.")
                return
            }
            do { try begin(id) }
            catch { stop("Microphone unavailable. Disconnect audio accessories and retry. \(error.localizedDescription)") }
        }
    }

    private func begin(_ id: UUID) throws {
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        sessionActive = true
        guard let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else {
            stop("No built-in microphone is available.")
            return
        }
        try session.setPreferredInput(mic)
        let back = (mic.dataSources ?? []).filter { $0.orientation == .back }
        var requested = false
        if preference == .stereo,
           let source = back.first(where: { $0.supportedPolarPatterns?.contains(.stereo) == true }) {
            do {
                try source.setPreferredPolarPattern(.stereo)
                try mic.setPreferredDataSource(source)
                try session.setPreferredInputOrientation(.portrait)
                if session.maximumInputNumberOfChannels >= 2 {
                    try? session.setPreferredInputNumberOfChannels(2)
                }
                requested = true
            } catch { requested = false }
        }
        if !requested, let source = back.first {
            if source.supportedPolarPatterns?.contains(.cardioid) == true {
                try? source.setPreferredPolarPattern(.cardioid)
            } else { try? source.setPreferredPolarPattern(nil) }
            try? mic.setPreferredDataSource(source)
        }

        guard session.currentRoute.inputs.first?.portType == .builtInMic else {
            stop("Switch to the iPhone microphone and try again.")
            return
        }
        let audio = AVAudioEngine()
        engine = audio
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0,
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            stop("Unsupported audio input format. Disconnect accessories and retry.")
            return
        }
        try Meter.install(on: input, format: format) { [weak self] frame in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token == id else { return }
                self.hear(frame)
            }
        }
        installed = true
        audio.prepare()
        try audio.start()
        let stereo = requested && format.channelCount == 2 && verifiedStereo
        active = stereo ? .stereo : .sweep
        starting = false
        if preference == .stereo && !stereo {
            note = "Back stereo unavailable. Sweep mode compares loudness over a full turn."
        }
        motion.deviceMotionUpdateInterval = 1 / 30
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] sample, error in
            guard let self, self.token == id else { return }
            guard let sample, error == nil else {
                self.stop("Motion unavailable. Check Motion & Fitness permission and retry.")
                return
            }
            let g = sample.gravity
            let r = sample.rotationRate
            let valid = self.heading.update(time: sample.timestamp,
                                            gravity: SIMD3(g.x, g.y, g.z), rate: SIMD3(r.x, r.y, r.z))
            if !valid {
                self.reset()
                self.note = "Motion paused. Markers reset."
            }
            self.upright = g.y < -0.85
        }
    }

    private var verifiedStereo: Bool {
        let source = session.currentRoute.inputs.first?.selectedDataSource
        return source?.orientation == .back && source?.selectedPolarPattern == .stereo
            && session.inputOrientation == .portrait
    }

    func checkRoute() {
        guard listening else { return }
        if session.currentRoute.inputs.first?.portType != .builtInMic
            || (active == .stereo && !verifiedStereo) || engine?.isRunning != true {
            stop("Audio input changed. Start again.")
        }
    }

    private func hear(_ frame: Frame) {
        current = frame
        guard upright else { return }
        if active == .stereo && cue == nil {
            if gate.onset(frame) { mark() }
        } else if active == .sweep && !sweep.complete {
            sweep.add(frame, heading: heading.angle)
        }
    }

    func mark() {
        guard active == .stereo, upright, let current else { return }
        guard let found = Cue.estimate(current, heading: heading.angle) else {
            note = current.clipped ? "Input overloaded. Move farther away." : "No clear side. Turn slightly and try again."
            return
        }
        cue = found
        note = nil
    }

    func reset() {
        cue = nil
        current = nil
        gate = StereoGate()
        sweep = Sweep()
        note = nil
    }

    func stop(_ message: String? = nil) {
        token = UUID()
        motion.stopDeviceMotionUpdates()
        if installed { engine?.inputNode.removeTap(onBus: 0) }
        installed = false
        engine?.stop()
        engine = nil
        if sessionActive { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        sessionActive = false
        starting = false
        active = nil
        upright = false
        heading = Heading()
        reset()
        note = message
    }
}
