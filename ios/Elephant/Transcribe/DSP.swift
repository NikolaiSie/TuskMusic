import Accelerate
import Foundation

/// The few pieces of librosa the transcriber uses, written to give the same numbers as the
/// server's Python (server/app/transcribe/), so `make ios-eval` scores both alike.
enum DSP {
    static let sampleRate = 22_050.0
    /// Samples per analysis frame, about 12 ms. Every frame-by-frame series shares it.
    static let hop = 256

    /// How many frames librosa makes from `count` samples with `center=True` and an even
    /// frame length: the signal is padded by half a frame each side.
    static func frameCount(_ count: Int) -> Int { 1 + count / hop }

    /// librosa.frames_to_time: where each frame sits, in seconds.
    static func times(_ frames: Int) -> [Double] {
        (0..<frames).map { Double($0 * hop) / sampleRate }
    }

    /// librosa.feature.rms(center=True, pad_mode="constant"): the root mean square of each
    /// frame, the signal padded with zeros by half a frame each side.
    static func rms(_ samples: [Float], frameLength: Int) -> [Double] {
        let frames = frameCount(samples.count)
        var out = [Double](repeating: 0, count: frames)
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for frame in 0..<frames {
                let start = frame * hop - frameLength / 2
                let low = max(0, start), high = min(samples.count, start + frameLength)
                guard low < high else { continue }
                var sum: Float = 0
                vDSP_svesq(base + low, 1, &sum, vDSP_Length(high - low))
                out[frame] = (Double(sum) / Double(frameLength)).squareRoot()
            }
        }
        return out
    }

    /// librosa.amplitude_to_db with its defaults (amin 1e-5, top_db 80). `ref` nil means
    /// relative to the loudest value, as `ref=np.max` does.
    static func amplitudeToDB(_ amplitudes: [Double], ref: Double? = nil) -> [Double] {
        let amin = 1e-10 // amin squared: the conversion works in power
        let reference = ref ?? (amplitudes.max() ?? 0)
        let offset = 10 * log10(max(amin, reference * reference))
        let decibels = amplitudes.map { 10 * log10(max(amin, $0 * $0)) - offset }
        guard let top = decibels.max() else { return decibels }
        return decibels.map { max($0, top - 80) }
    }

    /// For each frame of librosa.stft(n_fft: 512, hop: 256, center=True, pad_mode="constant",
    /// a periodic Hann window), the sum of the magnitudes from bin `fromBin` up to Nyquist.
    static func spectralSum(_ samples: [Float], fromBin: Int) -> [Double] {
        let size = 512
        let frames = frameCount(samples.count)
        let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        guard let dft = Fourier(size: size) else { return [] }
        var frame = [Float](repeating: 0, count: size)
        var out = [Double](repeating: 0, count: frames)
        for index in 0..<frames {
            let start = index * hop - size / 2
            for offset in 0..<size {
                let sample = start + offset
                frame[offset] = sample >= 0 && sample < samples.count ? samples[sample] * window[offset] : 0
            }
            let (real, imaginary) = dft.forward(frame)
            var sum = 0.0
            for bin in fromBin...(size / 2) {
                sum += Double((real[bin] * real[bin] + imaginary[bin] * imaginary[bin]).squareRoot())
            }
            out[index] = sum
        }
        return out
    }

    /// The median, averaging the middle two of an even count, as numpy does.
    static func median<C: Collection>(_ values: C) -> Double where C.Element == Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return .nan }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    static func mean<C: Collection>(_ values: C) -> Double where C.Element == Double {
        values.isEmpty ? .nan : values.reduce(0, +) / Double(values.count)
    }

    /// The population standard deviation, as numpy's default (ddof 0).
    static func standardDeviation<C: Collection>(_ values: C) -> Double where C.Element == Double {
        let average = mean(values)
        return mean(values.map { ($0 - average) * ($0 - average) }).squareRoot()
    }
}

/// Python's round(), and numpy's: halves go to the even neighbor.
func pythonRound(_ value: Double) -> Int { Int(value.rounded(.toNearestOrEven)) }

/// Python's round(value, 3).
func round3(_ value: Double) -> Double { (value * 1000).rounded(.toNearestOrEven) / 1000 }

/// An unscaled complex discrete Fourier transform, the same sums numpy's FFT computes.
struct Fourier {
    private let forwardDFT: vDSP.DiscreteFourierTransform<Float>
    private let inverseDFT: vDSP.DiscreteFourierTransform<Float>
    let size: Int
    private let zeros: [Float]

    init?(size: Int) {
        guard let forward = try? vDSP.DiscreteFourierTransform(count: size, direction: .forward,
                                                                 transformType: .complexComplex, ofType: Float.self),
              let inverse = try? vDSP.DiscreteFourierTransform(count: size, direction: .inverse,
                                                                 transformType: .complexComplex, ofType: Float.self)
        else { return nil }
        forwardDFT = forward
        inverseDFT = inverse
        self.size = size
        zeros = [Float](repeating: 0, count: size)
    }

    /// The spectrum of a real signal, `size` long.
    func forward(_ real: [Float]) -> (real: [Float], imaginary: [Float]) {
        let output = forwardDFT.transform(real: real, imaginary: zeros)
        return (output.0, output.1)
    }

    /// The real part of the inverse transform of a real spectrum, divided by `size`.
    func inverseReal(_ real: [Float]) -> [Float] {
        let scale = 1 / Float(size)
        return inverseDFT.transform(real: real, imaginary: zeros).0.map { $0 * scale }
    }
}
