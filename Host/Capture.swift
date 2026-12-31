import AVFAudio
import Combine
import CoreMotion
import Foundation

enum ListeningMode: String, CaseIterable {
    case map = "Sound map"
    case stereo = "Short sound"
    case sweep = "Steady hum"
}

// Keep callback processing isolated from SwiftUI. Neither channel pointers
// nor AVAudioPCMBuffer instances cross the audio callback boundary.
private enum Meter {
    // Tap time is the beginning of the audio buffer. Match its midpoint
    // to a Core Motion sample, never to the UI's later rendering time.
    private static func midpoint(_ when: AVAudioTime, _ frame: Frame) -> Double {
        let now = ProcessInfo.processInfo.systemUptime
        if when.isHostTimeValid {
            let capture = AVAudioTime.seconds(forHostTime: when.hostTime) + frame.duration / 2
            if capture.isFinite && abs(now - capture) < 0.8 { return capture }
        }
        return now - frame.duration / 2
    }

    static func install(on input: AVAudioInputNode, format: AVAudioFormat,
                        receive: @escaping @Sendable (Frame, Double) -> Void) throws {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            try input.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { pcm, when in
                pcm.withUnsafeAudioBufferList { list in
                    let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
                    guard !buffers.isEmpty, pcm.frameLength > 0,
                          let first = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                    let other = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
                    if let frame = Frame.analyze(left: first, right: other.map { UnsafePointer($0) },
                                               count: pcm.frameLength, stride: pcm.stride, rate: pcm.format.sampleRate) {
                        receive(frame, midpoint(when, frame))
                    }
                }
            }
            return
        }
        #endif
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { pcm, when in
            guard let data = pcm.floatChannelData else { return }
            let other = pcm.format.channelCount > 1 ? UnsafePointer(data[1]) : nil
            if let frame = Frame.analyze(left: data[0], right: other, count: Int(pcm.frameLength),
                                         stride: pcm.stride, rate: pcm.format.sampleRate) {
                receive(frame, midpoint(when, frame))
            }
        }
    }
}

@MainActor
final class Compass: ObservableObject {
    @Published var preference: ListeningMode = .map
    @Published var sensitivity: Sensitivity = .normal
    @Published var showingHelp = false
    @Published var reverseChannels = false
    @Published private(set) var active: ListeningMode?
    @Published private(set) var demo = false
    @Published private(set) var simulating = false
    @Published private(set) var frozen = false
    @Published private(set) var starting = false
    @Published private(set) var heading = 0.0
    @Published private(set) var upright = false
    @Published private(set) var moving = false
    @Published private(set) var current: Frame?
    @Published private(set) var trail = [Double]()
    @Published private(set) var search = PairSearch()
    @Published private(set) var sweep = Sweep()
    @Published private(set) var soundMap = SoundMap()
    @Published private(set) var directional = false
    private var pointing = PointingHistory()
    private var virtualTime = 0.0
    private var lastMapTime = -Double.infinity
    @Published private(set) var note: String?
    @Published private(set) var showSettings = false

    private lazy var motion = CMMotionManager()
    private var tracker = Heading()
    private var engine: AVAudioEngine?
    private var token = UUID()
    private var installed = false
    private var sessionActive = false
    private var session: AVAudioSession { AVAudioSession.sharedInstance() }
    private var watchdog: Task<Void, Never>?
    private var turn: Task<Void, Never>?
    private var motionCount = 0, audioCount = 0
    private var traceTime = 0.0, traceMax = -120.0
    private var freshFrame = false

    var listening: Bool { active != nil && !demo && !frozen }
    var inUse: Bool { active != nil || starting }
    var hasReading: Bool { search.first != nil || sweep.complete || !soundMap.covered.isEmpty }
    var fallback: Bool { active == .sweep && preference == .stereo }
    var markEnabled: Bool {
        listening && active == .stereo && upright && !moving && freshFrame
            && search.canRead(at: heading) && current?.clipped == false
    }
    var mappedLeader: Double? {
        soundMap.leader.map { wrap(SoundMap.bearing($0) - heading) }
    }
    var markers: [Double] {
        if active == .map { return mappedLeader.map { [$0] } ?? [] }
        let directions = active == .sweep ? sweep.peak.map { [$0] } ?? [] : search.bearings
        return directions.map { wrap($0 - heading) }
    }

    func start() {
        guard !inUse else { return }
        guard motion.isDeviceMotionAvailable else {
            note = "Turn tracking is unavailable on this device. You can still try the demo."
            return
        }
        starting = true
        token = UUID()
        let id = token
        note = nil
        showSettings = false
        Task {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard id == token else { return }
            guard granted else {
                stop("Microphone access is off. Allow it in Settings or try the silent demo.")
                showSettings = true
                return
            }
            do { try begin(id) }
            catch { stop("Couldn’t start the microphone. End other audio sessions, unplug accessories and try again.") }
        }
    }

    private func begin(_ id: UUID) throws {
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        sessionActive = true
        guard let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else {
            stop("No built-in microphone is available. Disconnect audio accessories and try again.")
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
        if !requested, let source = back.first(where: { $0.supportedPolarPatterns?.contains(.cardioid) == true }) ?? back.first {
            if source.supportedPolarPatterns?.contains(.cardioid) == true {
                try? source.setPreferredPolarPattern(.cardioid)
            } else { try? source.setPreferredPolarPattern(nil) }
            try? mic.setPreferredDataSource(source)
            try? session.setPreferredInputNumberOfChannels(1)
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
            stop("Unsupported input format. Disconnect audio accessories and retry.")
            return
        }
        try Meter.install(on: input, format: format) { [weak self] frame, stamp in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token == id, self.listening else { return }
                self.audioCount += 1
                self.hear(frame, time: stamp)
            }
        }
        installed = true
        audio.prepare()
        try audio.start()
        active = preference == .map ? .map :
            (requested && format.channelCount == 2 && verifiedStereo ? .stereo : .sweep)
        directional = verifiedCardioid
        starting = false
        reset()
        motion.deviceMotionUpdateInterval = 1 / 30
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] sample, error in
            guard let self, self.token == id else { return }
            guard let sample, error == nil else {
                self.stop("Motion unavailable. Check Motion & Fitness access and retry.")
                self.showSettings = true
                return
            }
            self.motionCount += 1
            let g = sample.gravity, r = sample.rotationRate
            let m = sample.attitude.rotationMatrix
            let rear = Heading.projectedRear(gravity: .init(g.x, g.y), row: .init(m.m31, m.m32),
                                             column: .init(m.m13, m.m23))
            let valid = self.tracker.update(time: sample.timestamp, gravity: .init(g.x, g.y, g.z),
                                            rate: .init(r.x, r.y, r.z), rear: rear)
            if !valid {
                if self.frozen { self.stop("Motion paused. Start a new search."); return }
                self.reset()
                self.note = "Motion paused. Dial reset. Start the reading again."
            }
            self.heading = self.tracker.angle
            self.upright = self.tracker.upright
            self.moving = self.tracker.speed > (self.active == .stereo ? 14 : self.active == .map ? 40 : 55)
            if self.active == .map && !self.frozen {
                self.pointing.record(time: sample.timestamp, heading: self.heading,
                                     eligible: self.upright && !self.moving)
            }
            if !self.upright || self.moving {
                self.freshFrame = false
                if self.active == .stereo { self.search.pause() }
            }
        }
        watchInputs(id)
    }

    private func watchInputs(_ id: UUID) {
        watchdog = Task { [weak self] in
            var previousMotion = 0, previousAudio = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled, let self, self.token == id else { return }
                if self.motionCount == previousMotion {
                    self.stop("No motion updates. Check Motion & Fitness access and try again.")
                    self.showSettings = true
                    return
                }
                if self.listening && self.audioCount == previousAudio {
                    self.stop("No microphone input. Check the audio route and try again.")
                    return
                }
                previousMotion = self.motionCount
                previousAudio = self.audioCount
            }
        }
    }

    private var verifiedCardioid: Bool {
        let source = session.currentRoute.inputs.first?.selectedDataSource
        return source?.orientation == .back && source?.selectedPolarPattern == .cardioid
    }

    private var verifiedStereo: Bool {
        let source = session.currentRoute.inputs.first?.selectedDataSource
        return source?.orientation == .back && source?.selectedPolarPattern == .stereo
            && session.inputOrientation == .portrait && session.inputNumberOfChannels == 2
    }

    func checkRoute() {
        guard listening else { return }
        if session.currentRoute.inputs.first?.portType != .builtInMic
            || (active == .stereo && !verifiedStereo)
            || (active == .map && directional != verifiedCardioid)
            || engine?.isRunning != true {
            stop("The audio input changed. Check your audio route and start again.")
        }
    }

    private func hear(_ frame: Frame, time stamp: Double? = nil) {
        let reading = (reverseChannels && !demo && active == .stereo)
            ? Frame(level: frame.level, balance: -frame.balance, duration: frame.duration,
                    clipped: frame.clipped, steadyLevel: frame.steadyLevel, tone: frame.tone)
            : frame
        current = reading
        traceMax = max(traceMax, active != .stereo ? (frame.steadyLevel ?? frame.level) : frame.level)
        traceTime += frame.duration
        if traceTime >= 0.075 {
            trail.append(traceMax)
            if trail.count > 48 { trail.removeFirst() }
            traceTime = 0
            traceMax = -120
        }
        if active == .map {
            let at: Double
            let facing: Double?
            if demo {
                virtualTime += frame.duration
                at = virtualTime
                facing = heading
            } else {
                guard let stamp, stamp.isFinite, stamp > lastMapTime else { return }
                at = stamp
                facing = pointing.facing(at: stamp)
            }
            lastMapTime = at
            if let facing, upright && !moving {
                soundMap.add(frame, heading: facing, time: at)
            } else {
                soundMap.advance(to: at)
            }
            if hasReading { note = nil }
            return
        }
        guard upright else { return }
        freshFrame = !moving
        if active == .stereo {
            search.hear(reading, heading: heading, still: !moving)
        } else if !moving && !sweep.complete {
            sweep.add(reading, heading: heading)
        }
        if hasReading { note = nil }
    }

    func mark() {
        guard markEnabled, let current else { return }
        search.mark(current, heading: heading)
    }

    func reset() {
        turn?.cancel()
        simulating = false
        current = nil
        freshFrame = false
        trail = []
        traceMax = -120
        traceTime = 0
        search = PairSearch(sensitivity: sensitivity)
        sweep = Sweep()
        soundMap = SoundMap()
        pointing = PointingHistory()
        lastMapTime = -Double.infinity
        virtualTime = 0
        note = nil
        if demo {
            heading = 0
            if active == .map {
                for i in 0..<SoundMap.count {
                    heading = SoundMap.bearing(i)
                    for _ in 0..<4 { hear(Practice.map(heading)) }
                }
                practiceHeading(0)
            } else if active == .stereo { practiceBeep() }
            else { for _ in 0..<4 { hear(Practice.hum(0)) } }
        }
    }

    // No audio session, motion updates, speaker output or permissions in practice.
    func practice() {
        guard !inUse else { return }
        demo = true
        active = preference
        upright = true
        showSettings = false
        reset()
    }

    func practiceBeep() {
        guard demo, active == .stereo else { return }
        for _ in 0..<12 { hear(Practice.quiet) }
        hear(Practice.chirp(heading))
    }

    func practiceHeading(_ angle: Double) {
        guard demo, !simulating else { return }
        heading = angle
        if active == .map {
            // Rotate the virtual phone against a held map without changing it.
            current = Practice.map(angle)
        } else if active == .stereo { search.pause(); hear(Practice.quiet) }
        else { for _ in 0..<4 { hear(Practice.hum(angle)) } }
    }

    func practiceTurn(reduceMotion: Bool) {
        guard demo, !simulating else { return }
        let isMap = active == .map
        let isSweep = active == .sweep
        let start = heading
        let delta = isMap ? 90.0 : isSweep ? 360 : wrap(90 - start)
        let steps = isSweep ? 72 : 18
        let interval: UInt64 = isSweep ? 70_000_000 : 33_000_000
        simulating = true
        search.pause()
        turn = Task { [weak self] in
            for step in 1...steps {
                if !reduceMotion { try? await Task.sleep(nanoseconds: interval) }
                guard !Task.isCancelled, let self, self.demo else { return }
                self.heading = wrap(start + delta * Double(step) / Double(steps))
                if isMap { self.current = Practice.map(self.heading) }
                else { self.hear(isSweep ? Practice.hum(self.heading) : Practice.quiet) }
            }
            self?.simulating = false
        }
    }

    private func releaseAudio() {
        if installed { engine?.inputNode.removeTap(onBus: 0) }
        installed = false
        engine?.stop()
        engine = nil
        if sessionActive { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        sessionActive = false
    }

    // Keep an existing result aligned for a walk-through with the mic off.
    func finish() {
        guard listening, hasReading else { stop(); return }
        frozen = true
        releaseAudio()
        current = nil
        trail = []
    }

    func stop(_ message: String? = nil) {
        token = UUID()
        watchdog?.cancel()
        watchdog = nil
        if !demo && inUse { motion.stopDeviceMotionUpdates() }
        releaseAudio()
        starting = false
        active = nil
        directional = false
        demo = false
        frozen = false
        upright = false
        moving = false
        tracker = Heading()
        motionCount = 0
        audioCount = 0
        heading = 0
        showSettings = false
        reset()
        note = message
    }
}
