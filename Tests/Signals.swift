import Foundation

@main
struct SignalTests {
    static func main() {
        let rate = 48_000.0
        let count = 4_096
        // A delayed 10 ms tone burst in a longer silent buffer. No device input.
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
        precondition(silence.level < -110 && overload.clipped)
        precondition(Cue.estimate(silence, heading: 0) == nil)
        precondition(Cue.estimate(centered, heading: 0) == nil)
        precondition(Cue.estimate(overload, heading: 0) == nil)
        let mono = burst.withUnsafeBufferPointer {
            Frame.analyze(left: $0.baseAddress!, right: nil, count: count, stride: 1, rate: rate)!
        }
        precondition(mono.balance == 0 && Cue.estimate(mono, heading: 90) == nil)
        var gate = StereoGate()
        for _ in 0..<10 { precondition(!gate.onset(silence)) }
        precondition(gate.ready && gate.onset(right))
        var steady = StereoGate()
        for _ in 0..<32 { precondition(!steady.onset(left)) }
        print("PASS synthetic 10 ms stereo burst, noise gate, mirrored levels, mono, overload, silence and balanced rejection")

        let cue = Cue.estimate(right, heading: 0)!
        let other = Cue.estimate(left, heading: 0)!
        precondition(cue.bearings.count == 2 && cue.bearings[0] < 90 && cue.bearings[1] > 90)
        precondition(other.bearings.allSatisfy { $0 < 0 })
        precondition(wrap(-181) == 179 && wrap(180) == -180 && wrap(725) == 5)
        var heading = Heading()
        for i in 0...30 {
            let ok = heading.update(time: Double(i) / 30, gravity: .init(0, -1, 0),
                                    rate: .init(0, -Double.pi / 2, 0))
            precondition(ok)
        }
        precondition(abs(heading.angle - 90) < 1e-7)
        let turned = cue.relative(to: heading.angle)
        precondition(abs(turned[0] + 18) < 1e-7 && abs(turned[1] - 18) < 1e-7)
        precondition(!heading.update(time: 4, gravity: .zero, rate: .zero))
        for h in -720...720 {
            let a = Double(h)
            let local = cue.relative(to: a)
            precondition(abs(wrap(a + local[0] - cue.bearings[0])) < 1e-7)
        }
        print("PASS two-way ambiguity, clockwise rotation, motion gap and 1,441 wraparound checks")

        var sweep = Sweep()
        var uniform = Sweep()
        let ordinary = Frame(level: -32, balance: 0, duration: 0.1, clipped: false)
        let strong = Frame(level: -22, balance: 0, duration: 0.1, clipped: false)
        for i in 0..<12 {
            precondition(sweep.peak == nil)
            for _ in 0..<3 {
                sweep.add(i == 9 ? strong : ordinary, heading: Double(i * 30))
                uniform.add(ordinary, heading: Double(i * 30))
            }
        }
        precondition(sweep.complete && sweep.peak == -90)
        precondition(uniform.complete && uniform.peak == nil)
        print("PASS incomplete, constant-level and directional 12-sector sweeps")
    }
}
