import Foundation

func wrap(_ degrees: Double) -> Double {
    let x = degrees.truncatingRemainder(dividingBy: 360)
    if x < -180 { return x + 360 }
    if x >= 180 { return x - 360 }
    return x
}

// Positive is a clockwise turn. Integrating rotation around gravity avoids
// the yaw singularity when a portrait phone is held upright.
struct Heading {
    private(set) var angle = 0.0
    private var previous: Double?

    mutating func update(time: Double, gravity: SIMD3<Double>, rate: SIMD3<Double>) -> Bool {
        defer { previous = time }
        guard let previous else { return true }
        let dt = time - previous
        guard dt > 0, dt <= 0.5 else { return false }
        let clockwise = (gravity * rate).sum()
        angle = wrap(angle + clockwise * dt * 180 / .pi)
        return true
    }
}

struct Frame: Sendable {
    let level: Double
    let balance: Double
    let duration: Double
    let clipped: Bool

    // Examine short windows so a single chirp isn't averaged over a long tap.
    // No sample pointers leave this method. Only four scalar values survive.
    static func analyze(left: UnsafePointer<Float>, right: UnsafePointer<Float>?,
                        count: Int, stride: Int, rate: Double) -> Frame? {
        guard count > 0, stride > 0, rate > 0 else { return nil }
        let span = max(32, Int(rate * 0.012))
        let other = right ?? left
        var bestPower = -1.0
        var balance = 0.0
        var clipped = false
        var start = 0
        while start < count {
            // Merge a short tail into this window so no onset is dropped.
            let end = count - start < span + span / 3 ? count : start + span
            var l = 0.0, r = 0.0, ll = 0.0, rr = 0.0
            var peak = 0.0
            for i in start..<end {
                let a = Double(left[i * stride])
                let b = Double(other[i * stride])
                l += a
                r += b
                ll += a * a
                rr += b * b
                peak = max(peak, abs(a), abs(b))
            }
            let n = Double(end - start)
            // Remove DC before comparing mean-square power.
            let pl = max(1e-12, (ll - l * l / n) / n)
            let pr = max(1e-12, (rr - r * r / n) / n)
            let power = (pl + pr) * 0.5
            if power > bestPower {
                bestPower = power
                balance = 10 * log10(pr / pl)
                clipped = peak >= 0.995
            }
            start = end
        }
        guard bestPower > 0, bestPower.isFinite, balance.isFinite else { return nil }
        return Frame(level: 10 * log10(bestPower), balance: balance,
                     duration: Double(count) / rate, clipped: clipped)
    }
}

struct StereoGate {
    private(set) var elapsed = 0.0
    private var background: Double?
    var ready: Bool { elapsed >= 0.7 }

    mutating func onset(_ frame: Frame) -> Bool {
        let floor = background ?? frame.level
        let fired = ready && frame.level > max(-62, floor + 8) && !frame.clipped
        let tau = ready ? 0.85 : 0.12
        background = floor + (frame.level - floor) * (1 - exp(-frame.duration / tau))
        elapsed += frame.duration
        return fired
    }
}

struct Cue: Equatable {
    let firstHeading: Double
    let bearings: [Double]

    // Two processed stereo channels do not identify microphone spacing or
    // source azimuth. These are intentionally broad display sectors, not a
    // calibrated dB-to-degree conversion. Never invent a side near center.
    static func estimate(_ frame: Frame, heading: Double) -> Cue? {
        let amount = abs(frame.balance)
        guard !frame.clipped, frame.level > -62, amount >= 2 else { return nil }
        let sector = amount < 5 ? 30.0 : amount < 10 ? 50.0 : 72.0
        let x = frame.balance > 0 ? sector : -sector
        return Cue(firstHeading: heading, bearings: [wrap(heading + x), wrap(heading + 180 - x)])
    }

    func relative(to heading: Double) -> [Double] { bearings.map { wrap($0 - heading) } }
}

struct Sweep {
    static let count = 12
    private var total = [Double](repeating: 0, count: count)
    private var duration = [Double](repeating: 0, count: count)
    var covered: [Int] { duration.indices.filter { duration[$0] >= 0.18 } }
    var complete: Bool { covered.count == Self.count }

    mutating func add(_ frame: Frame, heading: Double) {
        guard !frame.clipped, !complete else { return }
        let i = (Int((wrap(heading) / 30).rounded()) + Self.count) % Self.count
        let weight = min(frame.duration, 0.15)
        total[i] += frame.level * weight
        duration[i] += weight
    }

    var peak: Double? {
        guard complete else { return nil }
        let means = total.indices.map { total[$0] / duration[$0] }
        guard let i = means.indices.max(by: { means[$0] < means[$1] }),
              means[i] > -62, means[i] - means.sorted()[Self.count / 2] >= 3 else { return nil }
        return wrap(Double(i) * 30)
    }
}
