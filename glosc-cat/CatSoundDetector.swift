import CoreMedia
import Foundation
import OSLog
import SoundAnalysis

// A missing observation (short clip or unavailable classifier) is not a negative result.
nonisolated final class CatSoundDetector: NSObject, SNResultsObserving {
    private var catFrames: IndexSet?
    private var failed = false

    static func detect(in url: URL) -> IndexSet? {
        do {
            let analyzer = try SNAudioFileAnalyzer(url: url)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTime(seconds: 0.5, preferredTimescale: 48_000)
            request.overlapFactor = 0.5
            let observer = CatSoundDetector()
            try analyzer.add(request, withObserver: observer)
            analyzer.analyze()
            return observer.failed ? nil : observer.catFrames
        } catch {
            Logger().error("Sound classification unavailable: \(error.localizedDescription)")
            return nil
        }
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        if catFrames == nil { catFrames = IndexSet() }
        let isCat = result.classifications.contains {
            $0.confidence >= 0.35 && ["cat", "cat_meow", "cat_purr"].contains($0.identifier)
        }
        guard isCat else { return }
        // Keep the attack and decay next to each positive half-second window.
        let start = max(0, result.timeRange.start.seconds - 0.15)
        let end = result.timeRange.end.seconds + 0.15
        let step = CatAudioFeatures.frameDuration
        catFrames?.insert(integersIn: Int(start / step)..<Int(ceil(end / step)))
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        failed = true
        Logger().error("Sound classification failed: \(error.localizedDescription)")
    }
}
