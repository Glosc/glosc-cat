import Accelerate
import AVFoundation
import Foundation

nonisolated enum AudioAnalysisError: LocalizedError {
    case tooShort, unclear, conversionFailed

    var errorDescription: String? {
        switch self {
        case .tooShort: L10n.tr("error.audio.too_short")
        case .unclear: L10n.tr("error.audio.unclear")
        case .conversionFailed: L10n.tr("error.audio.conversion_failed")
        }
    }
}

nonisolated enum CatAudioFeatures {
    static let frameDuration = 0.02
    private static let minimumFrames = 6
    private static let bandEdges: [Double] = [
        0, 150, 250, 350, 450, 550, 700, 850, 1_000, 1_250, 1_500,
        1_750, 2_000, 2_250, 2_500, 2_750, 3_000, 3_500, 4_000, 5_000, 6_000, 8_000
    ]

    private struct Frame {
        let rms: Double
        let peak: Double
        let crossings: Double
        let bands: [Double]
        let flatness: Double
    }

    static func extract(url: URL, sourceLabel: String, selectedFrames: IndexSet? = nil) throws -> CatAudioSnapshot {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate.isFinite, (1_000...384_000).contains(rate), format.channelCount > 0 else {
            throw AudioAnalysisError.conversionFailed
        }
        let size = Int((rate * frameDuration).rounded())
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)),
              let channels = buffer.floatChannelData else { throw AudioAnalysisError.conversionFailed }

        // Keep the time window and frequency bands comparable across sample rates.
        let fftSize = 1 << Int(ceil(log2(Double(size))))
        let fft = try vDSP.DiscreteFourierTransform(
            count: fftSize, direction: .forward, transformType: .complexComplex, ofType: Float.self
        )
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        let edges = bandEdges.map { min(fftSize / 2, max(1, Int(ceil($0 * Double(fftSize) / rate)))) }
        let zeros = [Float](repeating: 0, count: fftSize)
        var input = zeros
        var frames: [Frame] = []
        let length = file.length
        while file.framePosition < length {
            try file.read(into: buffer, frameCount: AVAudioFrameCount(size))
            guard buffer.frameLength == size else { break }
            if let selectedFrames, !selectedFrames.contains(frames.count) {
                frames.append(Frame(rms: 0, peak: 0, crossings: 0, bands: [], flatness: 0))
                continue
            }
            let count = Int(format.channelCount)
            for i in 0..<size {
                var sum: Float = 0
                for c in 0..<count { sum += channels[c][i] }
                guard sum.isFinite else { throw AudioAnalysisError.conversionFailed }
                input[i] = min(1, max(-1, sum / Float(count)))
            }
            let mean = vDSP.mean(input.prefix(size))
            var crossings = 0
            var previous: Float = 0
            var power = 0.0
            var peak = 0.0
            for i in 0..<size {
                let value = input[i] - mean
                if i > 0, value.sign != previous.sign { crossings += 1 }
                previous = value
                power += Double(value * value)
                peak = max(peak, abs(Double(value)))
                input[i] = value * window[i]
            }
            let transformed = fft.transform(real: input, imaginary: zeros)
            var bands: [Double] = []
            var logPower = 0.0
            for (lower, upper) in zip(edges, edges.dropFirst()) {
                var energy = 0.0
                for bin in lower..<upper {
                    let real = transformed.real[bin]
                    let imaginary = transformed.imaginary[bin]
                    let magnitudeSquared = Double(real * real + imaginary * imaginary)
                    energy += magnitudeSquared
                    logPower += log(max(magnitudeSquared, 1e-20))
                }
                bands.append(energy)
            }
            let bins = Double((edges.last ?? 1) - 1)
            let flatness = exp(logPower / bins) / max(bands.reduce(0, +) / bins, 1e-20)
            frames.append(Frame(
                rms: sqrt(power / Double(size)), peak: peak,
                crossings: Double(crossings) * rate / Double(size), bands: bands, flatness: flatness
            ))
        }
        return try summarize(frames, sourceLabel: sourceLabel)
    }

    private static func summarize(_ frames: [Frame], sourceLabel: String) throws -> CatAudioSnapshot {
        guard frames.count >= minimumFrames else { throw AudioAnalysisError.tooShort }
        // One loud tap must not set the gate for the entire recording.
        let levels = frames.map(\.rms).sorted()
        let strong = levels[levels.count - minimumFrames]
        let floor = levels[levels.count / 5]
        let threshold = max(0.0008, strong * 0.08, min(floor * 2.5, strong * 0.32))
        let active = frames.indices.filter { i in
            frames[i].rms >= threshold && ((i > 0 && frames[i - 1].rms >= threshold)
                || (i + 1 < frames.count && frames[i + 1].rms >= threshold))
        }
        guard active.count >= minimumFrames, let first = active.first, let last = active.last else {
            throw AudioAnalysisError.unclear
        }

        var bands = [Double](repeating: 0, count: bandEdges.count - 1)
        var power = 0.0, peak = 0.0, crossings = 0.0, flatness = 0.0
        var envelope = [Double](repeating: 0, count: last - first + 1)
        for i in active {
            let frame = frames[i]
            envelope[i - first] = min(1, frame.rms / strong)
            power += frame.rms * frame.rms
            peak = max(peak, frame.peak)
            crossings += frame.crossings
            flatness += frame.flatness
            for j in bands.indices { bands[j] += frame.bands[j] }
        }
        let total = bands.reduce(0, +)
        let count = Double(active.count)
        // Reject broadband noise and low-frequency rumble, not just digital silence.
        guard total > 0, flatness / count < 0.40, bands[0] / total < 0.96 else {
            throw AudioAnalysisError.unclear
        }
        let variation = zip(envelope, envelope.dropFirst()).reduce(0.0) { $0 + abs($1.0 - $1.1) }
        return CatAudioSnapshot(
            duration: Double(envelope.count) * frameDuration,
            averageIntensity: min(1, sqrt(power / count) * 4.2),
            peakIntensity: min(1, peak * 1.08),
            activityScore: min(1, 3 * variation / Double(envelope.count - 1)),
            zeroCrossingRate: min(1, crossings / count / 12_000),
            silenceRatio: 1 - count / Double(envelope.count),
            sourceLabel: sourceLabel,
            spectrum: bands.map { $0 / total }
        )
    }
}
