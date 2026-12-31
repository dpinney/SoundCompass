import Foundation

@main
struct SignalTests {
    static func main() {
        TimingTests.run()
        audio()
        calibration()
        turns()
        pairs()
        sweeps()
        maps()
    }

    static func audio() {
        let rate = 48_000.0
        let count = 4_096
        let burst: [Float] = (0..<count).map { i in
            guard (1200..<1680).contains(i) else { return 0 }
            return Float(0.35 * sin(2 * Double.pi * 2000 * Double(i) / rate))
        }
        let quiet = burst.map { $0 * 0.25 }
        func analyze(_ left: [Float], _ right: [Float]) -> Frame {
            left.withUnsafeBufferPointer { a in
                right.withUnsafeBufferPointer { b in
                    Frame.analyze(left: a.baseAddress!, right: b.baseAddress!,
                                  count: count, stride: 1, rate: rate)!
                }
            }
        }
        var tail = [Float](repeating: 0, count: count)
        tail[count - 2] = 0.5
        precondition(analyze(tail, tail).level > -60)
        let right = analyze(quiet, burst)
        let left = analyze(burst, quiet)
        let centered = analyze(burst, burst)
        let silence = analyze([Float](repeating: 0, count: count), [Float](repeating: 0, count: count))
        let overload = analyze(burst.map { $0 * 4 }, quiet)
        precondition(abs(right.balance - 12.0412) < 0.01 && abs(right.balance + left.balance) < 1e-8)
        precondition(abs(right.tone! - 2000) < 2 && right.steadyLevel! < right.level - 6)
        precondition(silence.level < -110 && overload.clipped)
        precondition(Cue.estimate(silence, heading: 0) == nil)
        precondition(Cue.estimate(centered, heading: 0) == nil)
        let missingChannel = analyze([Float](repeating: 0, count: count), burst)
        precondition(Cue.estimate(missingChannel, heading: 0) == nil)
        precondition(Cue.estimate(overload, heading: 0) == nil)
        var offWindow = burst
        offWindow[100] = -0.999
        precondition(analyze(offWindow, quiet).clipped)
        let mono = burst.withUnsafeBufferPointer {
            Frame.analyze(left: $0.baseAddress!, right: nil, count: count, stride: 1, rate: rate)!
        }
        precondition(mono.balance == 0 && Cue.estimate(mono, heading: 90) == nil)
        let dc = [Float](repeating: 0.25, count: count)
        let dcResult = analyze(dc, dc)
        precondition(dcResult.level < -110 && dcResult.steadyLevel! < -110)
        var bad = burst
        bad[0] = .nan
        bad.withUnsafeBufferPointer { samples in
            let pointer = samples.baseAddress!
            precondition(Frame.analyze(left: pointer, right: nil, count: count, stride: 1, rate: rate) == nil)
            precondition(Frame.analyze(left: pointer, right: nil, count: 0, stride: 1, rate: rate) == nil)
            precondition(Frame.analyze(left: pointer, right: nil, count: count, stride: 0, rate: rate) == nil)
            precondition(Frame.analyze(left: pointer, right: nil, count: count, stride: 1, rate: .infinity) == nil)
        }
        let interleaved = zip(burst, quiet).flatMap { [$0.0, $0.1] }
        let strided = interleaved.withUnsafeBufferPointer { p in
            Frame.analyze(left: p.baseAddress!, right: p.baseAddress! + 1, count: count, stride: 2, rate: rate)!
        }
        precondition(strided.balance == left.balance && strided.tone == left.tone)
        let hum = (0..<4410).map { Float(0.1 * sin(2 * Double.pi * 60 * Double($0) / 44100)) }
        let low = hum.withUnsafeBufferPointer {
            Frame.analyze(left: $0.baseAddress!, right: nil, count: hum.count, stride: 1, rate: 44100)!
        }
        precondition(abs(low.steadyLevel! + 23.0103) < 0.001 && low.tone == nil)
        print("PASS 10 ms chirp, pitch, 60 Hz hum, 44.1/48 kHz, mirrored channels, tails, DC, mono, clipping and malformed input")
    }

    static func calibration() {
        var gate = StereoGate()
        let loud = Practice.chirp(0)
        for i in 0..<12 {
            precondition(!gate.onset(i == 3 ? loud : Practice.quiet))
        }
        precondition(gate.ready && gate.threshold == -47)
        precondition(gate.onset(loud))
        for _ in 0..<32 { precondition(!gate.onset(loud)) }
        for _ in 0..<4 { precondition(!gate.onset(Practice.quiet)) }
        precondition(gate.onset(loud))
        var steady = StereoGate()
        for _ in 0..<32 { precondition(!steady.onset(loud)) }
        let faint = Frame(level: -49, balance: 5, duration: 0.1, clipped: false)
        for sensitivity in Sensitivity.allCases {
            var trial = StereoGate(sensitivity: sensitivity)
            for _ in 0..<12 { precondition(!trial.onset(Practice.quiet)) }
            precondition(trial.onset(faint) == (sensitivity == .high))
        }
        print("PASS room calibration, three thresholds, startup outlier, sustained-event rejection and quiet rearm")
    }

    static func turns() {
        precondition(wrap(-181) == 179 && wrap(180) == -180 && wrap(725) == 5)
        let cue = Cue.estimate(Frame(level: -20, balance: 12, duration: 0.1, clipped: false), heading: 0)!
        let other = Cue.estimate(Frame(level: -20, balance: -12, duration: 0.1, clipped: false), heading: 0)!
        precondition(cue.bearings.count == 2 && cue.bearings[0] < 90 && cue.bearings[1] > 90)
        precondition(other.bearings.allSatisfy { $0 < 0 })
        let vertical = SIMD3(0.0, -1.0, 0.0)
        var heading = Heading()
        func set(_ angle: Double, _ time: Double, _ height: Double = 1) -> Bool {
            let rad = (angle + 137) * .pi / 180
            let down = SIMD2(0.0, -height)
            let rear = SIMD2(cos(rad) * height, -sin(rad) * height)
            let projection = Heading.projectedRear(gravity: down, row: -rear, column: -down)
            precondition(projection == rear)
            precondition(Heading.projectedRear(gravity: down, row: -down, column: -rear) == rear)
            return heading.update(time: time, gravity: vertical * height, rate: .init(0, -.pi / 2, 0),
                                  rear: projection)
        }
        for i in 0...30 {
            precondition(set(Double(i * 3), Double(i) / 30))
        }
        precondition(abs(heading.angle - 90) < 1e-7 && abs(heading.speed - 90) < 1e-7)
        let turned = cue.relative(to: heading.angle)
        precondition(abs(turned[0] + 18) < 1e-7 && abs(turned[1] - 18) < 1e-7)
        precondition(set(90, 1.1, 0.85) && heading.upright)
        precondition(set(94, 1.2, 0.2) && !heading.upright)
        precondition(set(94, 1.3, 0.85) && !heading.upright)
        precondition(set(97, 1.4) && heading.upright && abs(heading.angle - 97) < 1e-7)
        precondition(!set(110, 4) && heading.angle == 0)
        for h in -720...720 {
            let a = Double(h)
            let local = cue.relative(to: a)
            precondition(abs(wrap(a + local[0] - cue.bearings[0])) < 1e-7)
            precondition(set(110 + a, 4.1 + Double(h + 720) * 0.015))
            precondition(abs(wrap(heading.angle - a)) < 1e-7)
        }
        precondition(!heading.update(time: .nan, gravity: vertical, rate: .zero, rear: .zero))
        print("PASS relative rear-axis projection, tilt hysteresis, interrupted motion and 1,441 wraparound headings")
    }

    static func pairs() {
        var search = PairSearch()
        func quiet(_ angle: Double) {
            for _ in 0..<12 { search.hear(Practice.quiet, heading: angle, still: true) }
        }
        quiet(0)
        search.hear(Practice.chirp(0), heading: 0, still: false)
        precondition(search.first == nil)
        quiet(0)
        search.hear(Practice.chirp(0), heading: 0, still: true)
        let first = search.first!
        precondition(first.bearings == [50, 130])
        precondition(!search.canRead(at: 54) && !search.canRead(at: -126))
        precondition(search.canRead(at: -55) && search.canRead(at: 125))
        search.mark(Practice.chirp(20), heading: 20)
        precondition(search.second == nil)
        let mismatch = Frame(level: -17, balance: -7, duration: 0.1, clipped: false, tone: 1000)
        search.mark(mismatch, heading: 90)
        precondition(search.feedback != nil && search.first == first && search.second == nil)
        search.mark(Practice.quiet, heading: 90)
        precondition(search.feedback != nil && search.first == first)
        quiet(90)
        search.hear(Practice.chirp(90), heading: 90, still: true)
        precondition(search.result == 45 && search.second != nil && search.bearings == [45])
        search.mark(mismatch, heading: -90)
        precondition(search.result == 45)
        let broad = Frame(level: -17, balance: 14, duration: 0.1, clipped: false)
        let a = Cue.estimate(broad, heading: 0)!
        let b = Cue.estimate(broad, heading: 90)!
        precondition(a.agrees(with: b) == nil)
        for origin in -180...179 {
            let start = Double(origin)
            for direction in [-90.0, 90.0] {
                let first = Cue.estimate(Practice.chirp(0), heading: start)!
                let repeatCue = Cue.estimate(Practice.chirp(direction), heading: wrap(start + direction))!
                precondition(abs(wrap(first.agrees(with: repeatCue)! - start - 45)) < 1e-8)
            }
        }
        print("PASS 720 turn-and-repeat cases, motion suppression, dissimilar tones, conflicting readings and retained first cue")
    }

    static func sweeps() {
        var directional = Sweep(), uniform = Sweep(), tied = Sweep(), practice = Sweep(), weak = Sweep()
        func value(_ level: Double) -> Frame { Frame(level: level, balance: 0, duration: 0.1, clipped: false) }
        for i in 0..<12 {
            precondition(directional.peak == nil)
            let angle = Double(i * 30)
            for j in 0..<4 {
                directional.add(value(i == 9 ? -22 : j == 0 ? -8 : -32), heading: angle)
                uniform.add(value(-34), heading: angle)
                tied.add(value(i == 3 || i == 7 ? -22 : -35), heading: angle)
                weak.add(value(i == 3 ? -65 : -70), heading: angle)
                if i == 0 { practice.add(Practice.hum(0), heading: 0) }
            }
        }
        for i in 1...72 {
            let angle = wrap(Double(i * 5))
            practice.add(Practice.hum(angle), heading: angle)
        }
        precondition(practice.complete && practice.peak == -120)
        precondition(directional.complete && directional.peak == -90 && directional.contrast == 10)
        precondition(uniform.complete && uniform.peak == nil && tied.peak == nil && weak.peak == nil)
        var partial = Sweep()
        for _ in 0..<16 {
            partial.add(value(-95), heading: 0)
            partial.add(Frame(level: -9, balance: 0, duration: 0.1, clipped: true), heading: 60)
        }
        precondition(partial.covered.isEmpty && partial.nextTurn(from: -6) == 6)
        partial.add(value(-22), heading: 0)
        precondition(partial.progress[0] > 0 && partial.progress[0] < 1 && partial.peak == nil)
        print("PASS partial and complete sweeps, demo, transient rejection, clipping, silence, weak, flat and competing peaks")
    }
}

extension SignalTests {
    static func maps() {
        func value(_ level: Double, duration: Double = 0.1) -> Frame {
            Frame(level: level, balance: 0, duration: duration, clipped: false)
        }
        struct Trial {
            var field = SoundMap()
            var time = 0.0
            mutating func hear(_ frame: Frame, _ angle: Double) {
                time += frame.duration
                field.add(frame, heading: angle, time: time)
            }
            mutating func visit(_ angle: Double, _ level: Double) {
                for _ in 0..<4 {
                    hear(Frame(level: level, balance: 0, duration: 0.1, clipped: false), angle)
                }
            }
        }

        // Every possible label must rotate with the room across the seam.
        for turn in -720...720 {
            for i in 0..<SoundMap.count {
                let bearing = SoundMap.bearing(i)
                let local = wrap(bearing - Double(turn))
                precondition(SoundMap.index(local + Double(turn)) == i)
                precondition((-180..<180).contains(bearing))
            }
        }
        precondition(SoundMap.index(-7.5) == 0 && SoundMap.index(7.5) == 1)
        precondition(SoundMap.index(-179) == SoundMap.index(181))

        var demo = Trial()
        for i in 0..<24 {
            let heading = SoundMap.bearing(i)
            for _ in 0..<4 { demo.hear(Practice.map(heading), heading) }
        }
        precondition(demo.field.covered.count == 24 && demo.field.progress.allSatisfy { $0 == 1 })
        precondition(demo.field.peaks == [4,16] && demo.field.leader == 4)
        precondition(demo.field.levels[4] == -32 && demo.field.levels[16] == -39)
        precondition(demo.field.ages[23] == 0 && demo.field.ages[0]! > 9)
        precondition(wrap(SoundMap.bearing(demo.field.leader!) - 90) == -30)

        // Variable callback sizes, forward and backward sweeps across north.
        for dt in [1024.0 / 48000, 4096.0 / 44100, 0.1] {
            for direction in [-1.0, 1.0] {
                for offset in stride(from: -180, to: 180, by: 15) {
                    var trial = Trial()
                    for _ in 0..<Int(15.6 / dt) {
                        let h = wrap(direction * 24 * trial.time - 7)
                        let level = Practice.map(h - Double(offset)).level
                        let frame = Frame(level: -1, balance: 0, duration: dt, clipped: false, steadyLevel: level)
                        trial.hear(frame, h)
                    }
                    let expected = [60.0, -120.0].map { SoundMap.index($0 + Double(offset)) }
                    precondition(trial.field.covered.count == 24 && trial.field.peaks == expected)
                    precondition(trial.field.leader == expected[0])
                }
            }
        }
        print("PASS 24 room sectors, rotation and 144 bidirectional two-lobe scans with varied buffer lengths")

        var partial = Trial()
        partial.hear(value(-46), -60)
        precondition(partial.field.covered.isEmpty && partial.field.progress[20] > 0)
        partial.time += 0.4
        partial.field.advance(to: partial.time)
        precondition(partial.field.progress[20] == 0)
        for i in -4...0 { partial.visit(Double(i * 15), i == 0 ? -26 : -45) }
        precondition(partial.field.leader == nil)
        partial.visit(15, -44)
        precondition(partial.field.leader == 0 && partial.field.contrast == 19)
        partial.visit(165, -21)
        precondition(partial.field.leader == nil) // No neighbors at 165° yet.
        partial.visit(150, -40)
        partial.visit(180, -43)
        precondition(partial.field.leader == 11 && partial.field.peaks == [11, 0])
        partial.visit(165, -25)
        precondition(partial.field.leader == nil && partial.field.peaks == [11, 0])
        partial.visit(165, -26)
        precondition(partial.field.leader == nil && Set(partial.field.peaks) == [0, 11])
        partial.visit(165, -44)
        precondition(partial.field.leader == 0 && partial.field.peaks == [0])
        partial.visit(0, -115)
        precondition(partial.field.leader == nil && partial.field.levels[0] == nil)

        var flat = Trial(), spikes = Trial(), weak = Trial(), silence = Trial()
        for i in 0..<24 {
            let h = SoundMap.bearing(i)
            flat.visit(h, -38)
            weak.visit(h, i == 8 ? -64 : -71)
            silence.visit(h, -120)
            if i == 8 { spikes.hear(value(-3), h) }
            spikes.visit(h, -48)
        }
        for t in [flat, spikes, weak, silence] {
            precondition(t.field.peaks.isEmpty && t.field.leader == nil)
        }
        precondition(silence.field.covered.isEmpty && spikes.field.contrast == 0)
        let old = demo.field.levels
        demo.field.add(value(-16), heading: 30, time: -10)
        demo.field.add(value(-16), heading: .infinity, time: demo.time)
        demo.field.add(value(.nan), heading: 60, time: demo.time)
        demo.field.add(value(-5, duration: .infinity), heading: 60, time: demo.time)
        for _ in 0..<8 { demo.hear(Frame(level: -3, balance: 0, duration: 0.1, clipped: true), 60) }
        precondition(demo.field.levels == old)
        demo.field.advance(to: 47.1)
        precondition(demo.field.levels[4] == nil && demo.field.ages[4] == nil && demo.field.leader == nil)
        demo.field.advance(to: 48.2) // +60° lobe and its loud shoulders have all expired.
        precondition(demo.field.leader == 16)
        demo.field.advance(to: 55)
        precondition(demo.field.covered.isEmpty && demo.field.leader == nil && demo.field.contrast == nil)
        print("PASS partial coverage, changed winner, unmeasured flanks, ties, weak and flat maps, knocks, stale readings and expiry")
    }
}

enum TimingTests {
    static func run() {
        var h = PointingHistory()
        func expect(_ time: Double, _ angle: Double) {
            guard let value = h.facing(at: time) else { preconditionFailure("Missing pose") }
            precondition(abs(wrap(value - angle)) < 1e-7)
        }
        precondition(h.facing(at: 0) == nil)
        h.record(time: 10, heading: 179, eligible: true)
        h.record(time: 10.08, heading: -179, eligible: true)
        expect(10, 179)
        expect(10.04, 180)
        expect(10.06, -179.5)
        expect(10.10, -179)
        precondition(h.facing(at: 9.99) == nil && h.facing(at: 10.201) == nil)
        h.record(time: 10.16, heading: 179, eligible: true)
        expect(10.12, 180)
        precondition(h.facing(at: 10.03) == nil)
        h.record(time: 10.18, heading: 175, eligible: false)
        precondition(h.facing(at: 10.19) == nil)
        h.record(time: 10.20, heading: 165, eligible: true)
        precondition(h.facing(at: 10.19) == nil)
        h.record(time: 10.40, heading: 160, eligible: true)
        precondition(h.facing(at: 10.30) == nil)
        h.record(time: 1, heading: 365, eligible: true)
        expect(1, 5)
        h.record(time: 1, heading: -2, eligible: true)
        expect(1, -2)
        h.record(time: 1.02, heading: .nan, eligible: true)
        precondition(h.facing(at: 1.01) == nil && h.facing(at: .nan) == nil)
        for i in 0...1000 {
            let t = 100_000.0 + Double(i) / 30
            h.record(time: t, heading: Double(i), eligible: true)
            if i >= 3 { expect(t - 0.075, Double(i) - 2.25) }
        }
        print("PASS timed heading, both wrap directions, tilt and speed veto, stale data, gaps and clock resets")
    }
}
