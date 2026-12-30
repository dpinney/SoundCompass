import Foundation

@main
struct SignalTests {
    static func main() {
        audio()
        calibration()
        turns()
        pairs()
        sweeps()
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
