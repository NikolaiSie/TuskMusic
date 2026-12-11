import Foundation

/// librosa.pyin with the settings `pitch.py` uses, ported step for step: YIN's difference
/// function, a probability for every trough under a spread of thresholds, then a Viterbi
/// path through pitch and voicing. Mauch and Dixon, "pYIN", ICASSP 2014.
enum PYIN {
    static let fmin = 65.0, fmax = 1050.0 // Hz, C2 to C6
    static let frameLength = 2048
    static let binsPerSemitone = 10 // resolution 0.1 semitone
    /// floor(12 * 10 * log2(fmax / fmin)) + 1
    static let pitchBins = Int((12 * Double(binsPerSemitone) * log2(fmax / fmin)).rounded(.down)) + 1
    static let minPeriod = Int((DSP.sampleRate / fmax).rounded(.down))
    static let maxPeriod = min(Int((DSP.sampleRate / fmin).rounded(.up)), frameLength - 1)

    private static let thresholds = 100
    private static let boltzmann = 2.0
    private static let noTroughProbability = 0.01
    private static let switchProbability = 0.01
    private static let transitionMinimum = 1e-4
    private static let maxTransitionRate = 35.92 // octaves per second
    private static let tiny = Double.leastNormalMagnitude // numpy's tiny, for log(0)

    struct Output {
        let frequencies: [Double] // the fundamental, Hz, NaN where unvoiced
        let voiced: [Bool]
        let voicedProbability: [Double]
    }

    static func track(_ samples: [Float]) -> Output {
        let frames = DSP.frameCount(samples.count)
        guard let fourier = Fourier(size: 4096) else {
            return Output(frequencies: [], voiced: [], voicedProbability: [])
        }
        let beta = betaProbabilities()
        var observations = [Double](repeating: 0, count: frames * 2 * pitchBins)
        var voicedProbability = [Double](repeating: 0, count: frames)
        var frame = [Float](repeating: 0, count: fourier.size)
        for index in 0..<frames {
            let start = index * DSP.hop - frameLength / 2
            for offset in 0..<frameLength {
                let sample = start + offset
                frame[offset] = sample >= 0 && sample < samples.count ? samples[sample] : 0
            }
            let yin = differenceFunction(frame, fourier: fourier)
            let shifts = parabolicShifts(yin)
            voicedProbability[index] = observe(yin: yin, shifts: shifts, beta: beta,
                                               into: &observations, frame: index)
        }
        let states = viterbi(observations, frames: frames)
        var frequencies = [Double](repeating: .nan, count: frames)
        var voiced = [Bool](repeating: false, count: frames)
        for (index, state) in states.enumerated() where state < pitchBins {
            voiced[index] = true
            frequencies[index] = fmin * pow(2, Double(state) / Double(12 * binsPerSemitone))
        }
        return Output(frequencies: frequencies, voiced: voiced, voicedProbability: voicedProbability)
    }

    /// The thresholds 0, 0.01, ... 1, computed as numpy.linspace does (step times index, the
    /// last one exactly 1), so a trough right on one compares the same way.
    static func threshold(_ index: Int) -> Double { index == thresholds ? 1 : Double(index) * 0.01 }

    /// The beta(2, 18) prior over the thresholds, as the probability of each step.
    static func betaProbabilities() -> [Double] {
        func cdf(_ value: Double) -> Double { 1 - pow(1 - value, 18) * (1 + 18 * value) }
        return (0..<thresholds).map { cdf(threshold($0 + 1)) - cdf(threshold($0)) }
    }

    /// The cumulative mean normalized difference for periods minPeriod...maxPeriod of one frame
    /// (the first `frameLength` values of `frame`, the rest zeros), as librosa computes it.
    static func differenceFunction(_ frame: [Float], fourier: Fourier) -> [Float] {
        let spectrum = fourier.forward(frame)
        let power = zip(spectrum.real, spectrum.imaginary).map { $0 * $0 + $1 * $1 }
        let acf = fourier.inverseReal(power)
        // Energy: the running sum of squares, its first term zeroed as librosa's is.
        var energy = [Float](repeating: 0, count: maxPeriod + 1)
        var running: Float = 0
        for index in 0...maxPeriod {
            running += frame[index] * frame[index]
            energy[index] = index == 0 ? 0 : running
        }
        var difference = [Float](repeating: 0, count: maxPeriod + 1)
        for lag in 1...maxPeriod {
            difference[lag] = 2 * (acf[0] - acf[lag]) - energy[lag - 1]
        }
        var cumulativeMean = [Float](repeating: 0, count: maxPeriod)
        var total: Float = 0
        for lag in 1...maxPeriod {
            total += difference[lag]
            cumulativeMean[lag - 1] = total / Float(lag)
        }
        return (minPeriod...maxPeriod).map {
            difference[$0] / (cumulativeMean[$0 - 1] + Float.leastNormalMagnitude)
        }
    }

    /// Where each value's parabola through its neighbors bottoms out, relative to it; 0 at
    /// the ends and wherever that would be more than one step away.
    static func parabolicShifts(_ values: [Float]) -> [Float] {
        var shifts = [Float](repeating: 0, count: values.count)
        guard values.count > 2 else { return shifts }
        for index in 1..<(values.count - 1) {
            let curve = values[index + 1] + values[index - 1] - 2 * values[index]
            let slope = (values[index + 1] - values[index - 1]) / 2
            shifts[index] = abs(slope) >= abs(curve) ? 0 : -slope / curve
        }
        return shifts
    }

    /// The local minima of one frame's difference function, the ends included.
    static func troughs(_ yin: [Float]) -> [Int] {
        let count = yin.count
        guard count > 1 else { return [] }
        var found: [Int] = yin[0] < yin[1] ? [0] : []
        for index in 1..<max(1, count - 1) where yin[index] < yin[index - 1] && yin[index] <= yin[index + 1] {
            found.append(index)
        }
        if yin[count - 1] < yin[count - 2] { found.append(count - 1) }
        return found
    }

    /// How likely each trough is to be the period: for every threshold, a Boltzmann prior over
    /// the troughs under it (the shorter periods first), weighted by the beta prior on that
    /// threshold. Whatever no trough is under goes to the lowest one, scaled down.
    static func troughProbabilities(_ heights: [Double], beta: [Double]) -> [Double] {
        var probabilities = [Double](repeating: 0, count: heights.count)
        guard !heights.isEmpty else { return probabilities }
        let decay = 1 - exp(-boltzmann)
        for step in 0..<thresholds {
            let limit = threshold(step + 1)
            let below = heights.indices.filter { heights[$0] < limit }
            guard !below.isEmpty else { continue }
            let normalizer = 1 - exp(-boltzmann * Double(below.count))
            for (position, trough) in below.enumerated() {
                probabilities[trough] += decay * exp(-boltzmann * Double(position)) / normalizer * beta[step]
            }
        }
        var lowest = 0
        for index in heights.indices where heights[index] < heights[lowest] { lowest = index }
        let notBelow = (0..<thresholds).filter { heights[lowest] >= threshold($0 + 1) }.count
        probabilities[lowest] += noTroughProbability * beta[..<notBelow].reduce(0, +)
        return probabilities
    }

    /// Fill one frame's observation probabilities (voiced pitch bins, then unvoiced) and return
    /// the probability that anything is sung in it.
    private static func observe(yin: [Float], shifts: [Float], beta: [Double],
                                into observations: inout [Double], frame: Int) -> Double {
        let troughs = troughs(yin)
        let probabilities = troughProbabilities(troughs.map { Double(yin[$0]) }, beta: beta)
        let base = frame * 2 * pitchBins
        for (trough, probability) in zip(troughs, probabilities) where probability != 0 {
            let period = Double(minPeriod + trough) + Double(shifts[trough])
            let frequency = DSP.sampleRate / period
            let bin = Double(12 * binsPerSemitone) * log2(frequency / fmin)
            let index = min(max(pythonRound(bin), 0), pitchBins)
            observations[base + index] = probability
        }
        var voiced = 0.0
        for bin in 0..<pitchBins { voiced += observations[base + bin] }
        voiced = min(max(voiced, 0), 1)
        for bin in pitchBins..<(2 * pitchBins) {
            observations[base + bin] = (1 - voiced) / Double(pitchBins)
        }
        return voiced
    }

    /// The local "triangle" transition within each voicing, and a small chance of switching
    /// between voiced and unvoiced. Row: the state left, column: the state entered.
    static func pitchTransition() -> [Double] {
        let semitonesPerFrame = pythonRound(maxTransitionRate * 12 * Double(DSP.hop) / DSP.sampleRate)
        let width = semitonesPerFrame * binsPerSemitone + 1
        let half = width / 2
        // scipy's symmetric triangle window of odd width: 1/(half+1) ... 1 ... 1/(half+1).
        let window = (0..<width).map { 1 - Double(abs($0 - half)) / Double(half + 1) }
        var matrix = [Double](repeating: 0, count: pitchBins * pitchBins)
        for source in 0..<pitchBins {
            let low = max(0, source - half), high = min(pitchBins - 1, source + half)
            let total = (low...high).reduce(0.0) { $0 + window[$1 - source + half] }
            for target in low...high {
                matrix[source * pitchBins + target] = window[target - source + half] / total
            }
        }
        return matrix
    }

    /// For each state, the states it can be entered from, in ascending order, with the log
    /// probability of that step: only steps at least transition_min_prob likely.
    static func predecessors() -> [[(state: Int, logProbability: Double)]] {
        let bins = pitchBins, states = 2 * pitchBins
        let pitch = pitchTransition()
        let cutoff = log(transitionMinimum + tiny)
        return (0..<states).map { target in
            (0..<states).compactMap { source in
                let stay = (source < bins) == (target < bins)
                let chance = (stay ? 1 - switchProbability : switchProbability)
                    * pitch[(source % bins) * bins + target % bins]
                let logChance = log(chance + tiny)
                return logChance >= cutoff ? (source, logChance) : nil
            }
        }
    }

    /// librosa.sequence.viterbi with transition_min_prob: only transitions at least that likely
    /// are searched, ties go to the lowest state, and the path is read back from the end.
    static func viterbi(_ observations: [Double], frames: Int) -> [Int] {
        let states = 2 * pitchBins
        guard frames > 0 else { return [] }
        let incoming = predecessors()
        var value = (0..<states).map { log(observations[$0] + tiny) + log(1 / Double(states) + tiny) }
        var next = [Double](repeating: 0, count: states)
        var pointers = [UInt16](repeating: 0, count: frames * states)
        for frame in 1..<max(frames, 1) {
            let base = frame * states
            for target in 0..<states {
                var best = -Double.infinity, source = 0
                for candidate in incoming[target] {
                    let cost = value[candidate.state] + candidate.logProbability
                    if cost > best {
                        best = cost
                        source = candidate.state
                    }
                }
                pointers[base + target] = UInt16(source)
                next[target] = log(observations[base + target] + tiny) + best
            }
            swap(&value, &next)
        }
        var path = [Int](repeating: 0, count: frames)
        var last = 0
        for state in 0..<states where value[state] > value[last] { last = state }
        path[frames - 1] = last
        for frame in stride(from: frames - 2, through: 0, by: -1) {
            path[frame] = Int(pointers[(frame + 1) * states + path[frame + 1]])
        }
        return path
    }
}
