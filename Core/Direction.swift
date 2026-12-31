import Foundation

func wrap(_ degrees: Double) -> Double {
    let x = degrees.truncatingRemainder(dividingBy: 360)
    if x < -180 { return x + 360 }
    if x >= 180 { return x - 360 }
    return x
}

// Use the horizontal projection of the rear camera axis in Core Motion's
// gravity-aligned frame. A portrait phone is near the Euler yaw singularity.
// Absolute samples avoid accumulating integration error when callbacks jitter.
struct Heading {
    private(set) var angle = 0.0
    private(set) var upright = false
    private(set) var speed = 0.0
    private var origin: Double?
    private var previous: Double?

    // A rotation matrix and its transpose exchange the world and phone
    // frames. The measured gravity vector identifies the world-down axis.
    // The other projection is the phone's rear-facing axis in the room.
    static func projectedRear(gravity: SIMD2<Double>, row: SIMD2<Double>,
                              column: SIMD2<Double>) -> SIMD2<Double> {
        let colError = column + gravity
        let rowError = row + gravity
        return (colError * colError).sum() <= (rowError * rowError).sum() ? -row : -column
    }

    mutating func update(time: Double, gravity g: SIMD3<Double>, rate: SIMD3<Double>,
                         rear: SIMD2<Double>) -> Bool {
        guard time.isFinite, rear.x.isFinite, rear.y.isFinite,
              (g * rate).sum().isFinite else { self = Heading(); return false }
        let gap = previous.map { time - $0 > 0.5 || time <= $0 } ?? false
        previous = time
        if gap { origin = nil }
        // Hysteresis keeps the display from flapping near the tilt limit.
        upright = g.y < (upright ? -0.82 : -0.88) && (rear * rear).sum() > 0.6
        speed = sqrt((rate * rate).sum()) * 180 / .pi
        if upright {
            let azimuth = -atan2(rear.y, rear.x) * 180 / .pi
            let zero = origin ?? azimuth
            origin = zero
            angle = wrap(azimuth - zero)
        }
        return !gap
    }
}

struct Frame: Sendable {
    let level: Double
    let balance: Double
    let duration: Double
    let clipped: Bool
    var steadyLevel: Double?
    var tone: Double?

    // Estimate the crossing period only for fairly regular tones. This is
    // a veto for a dissimilar repeat, never proof of a common source.
    private static func frequency(_ samples: UnsafePointer<Float>, stride: Int,
                                  range: Range<Int>, mean: Double, peak: Double,
                                  rate: Double) -> Double? {
        guard peak > 0.0005 else { return nil }
        var armed = false
        var previous: Int?
        var periods = 0, total = 0, shortest = Int.max, longest = 0
        for i in range {
            let x = Double(samples[i * stride]) - mean
            if x < -peak * 0.25 { armed = true }
            if armed && x > peak * 0.25 {
                if let previous {
                    let n = i - previous
                    periods += 1
                    total += n
                    shortest = min(shortest, n)
                    longest = max(longest, n)
                }
                previous = i
                armed = false
            }
        }
        guard periods >= 4, Double(longest) <= Double(shortest) * 1.23 + 1 else { return nil }
        let hz = rate * Double(periods) / Double(total)
        return (350...8000).contains(hz) ? hz : nil
    }

    // Inspect short windows for brief events but measure the entire buffer
    // for sweeps. Only scalar results leave the audio callback.
    static func analyze(left: UnsafePointer<Float>, right: UnsafePointer<Float>?,
                        count: Int, stride: Int, rate: Double) -> Frame? {
        guard count > 0, stride > 0, rate.isFinite, (1...384_000).contains(rate) else { return nil }
        let span = max(32, Int(rate * 0.012))
        let other = right ?? left
        var bestPower = -1.0, balance = 0.0, peak = 0.0, mean = 0.0
        var region = 0..<0
        var clipped = false
        var sumL = 0.0, sumR = 0.0, total = 0.0
        var start = 0
        while start < count {
            let end = count - start < span + span / 3 ? count : start + span
            var l = 0.0, r = 0.0, ll = 0.0, rr = 0.0, high = 0.0
            for i in start..<end {
                let a = Double(left[i * stride]), b = Double(other[i * stride])
                guard a.isFinite, b.isFinite else { return nil }
                l += a
                r += b
                ll += a * a
                rr += b * b
                high = max(high, abs(a), abs(b))
            }
            sumL += l
            sumR += r
            total += ll + rr
            clipped = clipped || high >= 0.995
            let n = Double(end - start)
            let pl = max(1e-12, (ll - l * l / n) / n)
            let pr = max(1e-12, (rr - r * r / n) / n)
            let power = (pl + pr) * 0.5
            if power > bestPower {
                bestPower = power
                balance = 10 * log10(pr / pl)
                region = start..<end
                mean = (pr > pl ? r : l) / n
                peak = high
            }
            start = end
        }
        let n = Double(count)
        let sustained = max(1e-12, (total - (sumL * sumL + sumR * sumR) / n) / (2 * n))
        let tone = frequency(balance > 0 ? other : left, stride: stride, range: region,
                             mean: mean, peak: peak, rate: rate)
        return Frame(level: 10 * log10(bestPower), balance: balance,
                     duration: n / rate, clipped: clipped,
                     steadyLevel: 10 * log10(sustained), tone: tone)
    }
}

enum Sensitivity: String, CaseIterable {
    case high = "Quiet", normal = "Typical", low = "Noisy"

    var rise: Double {
        switch self {
        case .high: return 5
        case .normal: return 8
        case .low: return 13
        }
    }
}

struct StereoGate {
    var sensitivity: Sensitivity = .normal
    private(set) var elapsed = 0.0
    private(set) var background: Double?
    private var samples = [Double]()
    private var quiet = 0.0
    private var armed = true
    var ready: Bool { elapsed >= 0.8 && samples.count >= 4 }
    var threshold: Double { max(-62, (background ?? -80) + sensitivity.rise) }

    init(sensitivity: Sensitivity = .normal) { self.sensitivity = sensitivity }

    mutating func onset(_ frame: Frame) -> Bool {
        if frame.clipped { armed = false; quiet = 0; return false }
        let step = min(0.15, frame.duration)
        if !ready {
            samples.append(frame.level)
            elapsed += step
            if ready { background = max(-76, samples.sorted()[samples.count / 2]) }
            return false
        }
        let floor = background ?? frame.level
        let above = frame.level > threshold
        let fired = above && armed
        if above {
            armed = false
            quiet = 0
        } else if frame.level < threshold - 2 {
            quiet += step
            if quiet >= 0.3 { armed = true }
        } else {
            quiet = 0
        }
        // Limit the influence of a brief loud event on the adaptive floor.
        let delta = min(6, frame.level - floor)
        background = max(-76, floor + delta * (1 - exp(-step / (above ? 1.8 : 0.9))))
        return fired
    }
}

struct Cue: Equatable {
    let firstHeading: Double
    let bearings: [Double]
    let balance: Double
    let level: Double
    let tone: Double?

    // Processed channels do not provide the microphone geometry. The three
    // broad sectors are illustrative. A centered event cannot pick a side.
    static func estimate(_ frame: Frame, heading: Double) -> Cue? {
        let amount = abs(frame.balance)
        // A missing channel also looks like a one-sided signal.
        guard !frame.clipped, frame.level > -62, (2...36).contains(amount) else { return nil }
        let sector = amount < 5 ? 30.0 : amount < 10 ? 50.0 : 72.0
        let x = frame.balance > 0 ? sector : -sector
        return Cue(firstHeading: heading, bearings: [wrap(heading + x), wrap(heading + 180 - x)],
                   balance: frame.balance, level: frame.level, tone: frame.tone)
    }

    func relative(to heading: Double) -> [Double] { bearings.map { wrap($0 - heading) } }

    func canCheck(at heading: Double) -> Bool {
        (55...125).contains(abs(wrap(heading - firstHeading)))
    }

    func agrees(with other: Cue) -> Double? {
        guard canCheck(at: other.firstHeading) else { return nil }
        if let a = tone, let b = other.tone, max(a, b) > 1.22 * min(a, b) { return nil }
        var pairs = [(gap: Double, midpoint: Double)]()
        for a in bearings {
            for b in other.bearings {
                let difference = wrap(b - a)
                pairs.append((abs(difference), wrap(a + difference / 2)))
            }
        }
        pairs.sort { $0.gap < $1.gap }
        // Two plausible intersections still mean two possible directions.
        guard let best = pairs.first, best.gap <= 38,
              pairs[1].gap - best.gap >= 16 else { return nil }
        return best.midpoint
    }
}

struct PairSearch {
    private(set) var first: Cue?
    private(set) var second: Cue?
    private(set) var result: Double?
    private(set) var gate: StereoGate
    private(set) var feedback: String?
    private var settled = 0.0

    init(sensitivity: Sensitivity = .normal) { gate = StereoGate(sensitivity: sensitivity) }

    var bearings: [Double] { result.map { [$0] } ?? first?.bearings ?? [] }
    func canRead(at heading: Double) -> Bool {
        gate.ready && result == nil && (first?.canCheck(at: heading) ?? true)
    }

    mutating func pause() { settled = 0; feedback = nil }

    mutating func hear(_ frame: Frame, heading: Double, still: Bool) {
        guard result == nil else { return }
        guard still else { pause(); return }
        settled += min(0.15, frame.duration)
        let onset = gate.onset(frame)
        if onset && settled >= 0.3 { mark(frame, heading: heading) }
    }

    mutating func mark(_ frame: Frame, heading: Double) {
        guard canRead(at: heading) else { return }
        guard let next = Cue.estimate(frame, heading: heading) else {
            feedback = frame.clipped ? "Overload. Step back." :
                frame.level <= -62 ? "Too faint. Move closer." :
                abs(frame.balance) > 36 ? "Check that both microphones are clear." :
                "No clear side. Turn a little and try again."
            return
        }
        if let first {
            guard let match = first.agrees(with: next) else {
                feedback = "Readings disagree. First cue kept. Try the same beep again."
                return
            }
            second = next
            result = match
        } else {
            first = next
        }
        feedback = nil
        settled = 0
    }
}

struct Sweep {
    static let count = 12
    private struct Sample { let level: Double; let seconds: Double }
    private var bins = Array(repeating: [Sample](), count: count)
    private var seconds = [Double](repeating: 0, count: count)
    private(set) var levels = [Double?](repeating: nil, count: count)
    var covered: [Int] { levels.indices.filter { levels[$0] != nil } }
    var complete: Bool { !levels.contains(nil) }

    static func index(_ heading: Double) -> Int {
        (Int((wrap(heading) / 30).rounded()) + count) % count
    }

    var progress: [Double] {
        levels.indices.map { levels[$0] == nil ? min(0.95, seconds[$0] / 0.32) : 1 }
    }

    func nextTurn(from heading: Double) -> Double? {
        let missing = levels.indices.filter { levels[$0] == nil }
        return missing.map { wrap(Double($0 * 30) - heading) }.min { abs($0) < abs($1) }
    }

    mutating func add(_ frame: Frame, heading: Double) {
        let level = frame.steadyLevel ?? frame.level
        let i = Self.index(heading)
        guard !frame.clipped, level > -75, levels[i] == nil, frame.duration > 0 else { return }
        let weight = min(frame.duration, 0.12)
        bins[i].append(Sample(level: level, seconds: weight))
        seconds[i] += weight
        guard seconds[i] >= 0.32, bins[i].count >= 3 else { return }
        // A short knock or isolated chirp shouldn't win a sweep.
        var sum = 0.0
        for sample in bins[i].sorted(by: { $0.level < $1.level }) {
            sum += sample.seconds
            if sum >= seconds[i] / 2 { levels[i] = sample.level; break }
        }
        bins[i].removeAll()
    }

    var contrast: Double? {
        guard complete else { return nil }
        let all = levels.compactMap { $0 }.sorted()
        return all[11] - (all[5] + all[6]) / 2
    }

    var peak: Double? {
        guard let contrast, contrast >= 3 else { return nil }
        let values = levels.compactMap { $0 }
        guard let i = values.indices.max(by: { values[$0] < values[$1] }), values[i] > -62 else { return nil }
        for j in values.indices {
            let gap = abs(i - j)
            if min(gap, Self.count - gap) > 1 && values[i] - values[j] < 1.5 { return nil }
        }
        return wrap(Double(i) * 30)
    }
}

// Silent scalar fixtures, passed through the same gate, pairing and sweep as
// live audio. The fictional beep is ahead-right, the hum is behind-left.
enum Practice {
    static let quiet = Frame(level: -55, balance: 0, duration: 0.1, clipped: false)
    static func chirp(_ heading: Double) -> Frame {
        let delta = sin((50 - heading) * .pi / 180) * 9
        return Frame(level: -19, balance: delta, duration: 0.1, clipped: false, tone: 2200)
    }

    static func hum(_ heading: Double) -> Frame {
        let level = -48 + 15 * pow(max(0, cos((heading + 120) * .pi / 180)), 2)
        return Frame(level: level, balance: 0, duration: 0.1, clipped: false)
    }
}

// An orientation-indexed level history, not simultaneous source separation.
// Headings use the same session origin as Heading.angle. Nothing in the map
// rotates when the phone turns. Only the renderer subtracts the live heading.
struct SoundMap {
    static let count = 24
    static let lifetime = 45.0
    private static let minimum = 0.24
    private static let span = 360.0 / Double(count)

    static func index(_ heading: Double) -> Int {
        guard heading.isFinite else { return 0 }
        return (Int(floor(wrap(heading) / span + 0.5)) + count) % count
    }

    static func bearing(_ index: Int) -> Double { wrap(Double(index % count) * span) }

    private struct Sample {
        let level: Double
        let weight: Double
    }

    // Only the current visit needs raw scalars. A fresh visit replaces a
    // sector once enough audio has arrived, even if the sound got quieter.
    private var current: Int?
    private var lastTime: Double?
    private var samples: [Sample] = []
    private var weight = 0.0
    private var clock: Double?
    private var observed = [Double?](repeating: nil, count: count)
    private(set) var levels = [Double?](repeating: nil, count: count)
    private(set) var peaks: [Int] = []
    private(set) var leader: Int?
    private(set) var contrast: Double?
    var covered: [Int] { levels.indices.filter { levels[$0] != nil } }
    var ages: [Double?] { observed.map { time in time.map { (clock ?? $0) - $0 } } }
    var progress: [Double] {
        levels.indices.map { i in
            if levels[i] != nil { return 1 }
            return current == i ? min(0.95, weight / Self.minimum) : 0
        }
    }

    private mutating func leaveSector() {
        current = nil
        samples.removeAll(keepingCapacity: true)
        weight = 0
        lastTime = nil
    }

    // Call even while tilted or turning too quickly to collect new samples.
    // Stop advancing time to inspect a deliberately held snapshot.
    mutating func advance(to time: Double) {
        guard time.isFinite, time >= (clock ?? time) else { return }
        clock = time
        if let lastTime, time - lastTime > 0.25 { leaveSector() }
        var expired = false
        for i in observed.indices {
            guard let stamp = observed[i], time - stamp >= Self.lifetime else { continue }
            levels[i] = nil
            observed[i] = nil
            expired = true
        }
        if expired { rank() }
    }

    mutating func add(_ frame: Frame, heading: Double, time: Double) {
        guard time.isFinite, time >= (clock ?? time) else { return }
        advance(to: time)
        let level = frame.steadyLevel ?? frame.level
        guard !frame.clipped, level.isFinite, level <= 0, frame.duration.isFinite,
              frame.duration > 0, heading.isFinite else { leaveSector(); return }
        let i = Self.index(heading)
        if current != i { leaveSector(); current = i }
        lastTime = time
        // Cap a buffer's contribution so an isolated knock cannot win a vote.
        let sample = Sample(level: level, weight: min(0.1, frame.duration))
        samples.append(sample)
        weight += sample.weight
        while samples.count > 128 || weight - samples[0].weight >= 0.44 {
            weight -= samples.removeFirst().weight
        }
        guard samples.count >= 3, weight >= Self.minimum else { return }
        var middle = weight / 2
        for value in samples.sorted(by: { $0.level < $1.level }) {
            middle -= value.weight
            if middle > 1e-9 { continue }
            // Sustained silence invalidates a previous high reading. It is
            // not a usable noise floor for computing directional contrast.
            let result = value.level > -75 ? value.level : nil
            observed[i] = result == nil ? nil : time
            if result != levels[i] {
                levels[i] = result
                rank()
            }
            break
        }
    }

    private static func distance(_ a: Int, _ b: Int) -> Int {
        let gap = abs(a - b)
        return min(gap, count - gap)
    }

    private mutating func rank() {
        peaks = []
        leader = nil
        contrast = nil
        let values = levels.compactMap { $0 }.sorted()
        guard values.count >= 6, let top = values.last else { return }
        let median = (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
        contrast = top - median
        guard top - median >= 3, top > -62 else { return }

        // Require both sides to have been measured. A rising edge at the
        // frontier of a partial scan is not evidence of a local maximum.
        let n = Self.count
        let candidates = levels.indices.filter { i in
            guard let level = levels[i], level > -62, level - median >= 3,
                  let left = levels[(i + n - 1) % n], let right = levels[(i + 1) % n]
            else { return false }
            guard level >= max(left, right) else { return false }
            let l = min(left, levels[(i + n - 2) % n] ?? left)
            let r = min(right, levels[(i + 2) % n] ?? right)
            return level - max(l, r) >= 0.5
        }.sorted { levels[$0]! > levels[$1]! }
        for i in candidates where peaks.allSatisfy({ Self.distance(i, $0) >= 4 }) {
            peaks.append(i)
            if peaks.count == 3 { break }
        }
        // Include unbracketed rivals in the veto. A missing neighbor must
        // never make a tie or a louder observation elsewhere disappear.
        guard let best = peaks.first, levels[best] == top else { return }
        for i in levels.indices where Self.distance(i, best) >= 4 {
            if let level = levels[i], top - level < 1.5 { return }
        }
        leader = best
    }
}

extension Practice {
    static func map(_ heading: Double) -> Frame {
        let axis = cos((heading - 60) * .pi / 180)
        let gain = axis >= 0 ? 19.0 : 12.0
        let level = -51 + gain * pow(axis, 4)
        return Frame(level: level, balance: 0, duration: 0.1, clipped: false)
    }
}

// Motion and audio timestamps must share one monotonic clock in seconds.
// An ineligible pose (tilted or turning too fast) breaks the interpolation chain.
struct PointingHistory {
    private static let window = 0.120
    private struct Pose {
        let time: Double
        let heading: Double
    }
    private var poses = [Pose]()

    mutating func record(time: Double, heading: Double, eligible: Bool) {
        guard time.isFinite, time >= 0, heading.isFinite, eligible else {
            poses.removeAll(keepingCapacity: true)
            return
        }
        if let last = poses.last, time <= last.time || time > last.time + Self.window {
            poses.removeAll(keepingCapacity: true)
        }
        // Keep one extra edge for interpolation at the cutoff. At 30 Hz
        // this normally holds five poses. Cap memory even if the rate changes.
        while poses.count >= 16 || (poses.count > 1 && poses[1].time < time - Self.window) {
            poses.removeFirst()
        }
        poses.append(Pose(time: time, heading: wrap(heading)))
    }

    func facing(at time: Double) -> Double? {
        guard time.isFinite, let last = poses.last, time >= last.time - Self.window,
              time <= last.time + Self.window else { return nil }
        // Audio may arrive before the next motion sample. Hold, never extrapolate.
        if time >= last.time { return last.heading }
        guard let i = poses.lastIndex(where: { $0.time <= time }) else { return nil }
        let a = poses[i], b = poses[i + 1]
        let fraction = (time - a.time) / (b.time - a.time)
        return wrap(a.heading + fraction * wrap(b.heading - a.heading))
    }
}
