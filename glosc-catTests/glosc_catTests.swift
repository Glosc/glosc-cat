//
//  glosc_catTests.swift
//  glosc-catTests
//
//  Created by XiaoM on 2026/3/21.
//

import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import glosc_cat

@MainActor
@Suite(.serialized)
struct glosc_catTests {

    private let languageOverrideKey = "app.language.override"

    private func audioFile(_ samples: [Float], rate: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = buffer.frameCapacity
        let output = try #require(buffer.floatChannelData?[0])
        output.update(from: samples, count: samples.count)
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    private func extract(_ samples: [Float], rate: Double = 16_000) throws -> CatAudioSnapshot {
        let url = try audioFile(samples, rate: rate)
        defer { try? FileManager.default.removeItem(at: url) }
        return try CatAudioFeatures.extract(url: url, sourceLabel: "测试录音")
    }

    private func tone(_ frequency: Double, rate: Double = 16_000) -> [Float] {
        (0..<Int(rate / 2)).map { Float(0.2 * sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    @Test func rejectsSilenceClicksHumAndBroadbandNoise() throws {
        let silence = [Float](repeating: 0, count: 16_000)
        var click = silence
        click[4_800] = 0.95
        var seed: UInt32 = 42
        let noise = silence.map { _ -> Float in
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return (Float(seed) / Float(UInt32.max) - 0.5) * 0.1
        }
        for samples in [silence, click, tone(60), noise, tone(500).map { $0 * 0.001 }] {
            #expect(throws: AudioAnalysisError.unclear) { try extract(samples) }
        }
        #expect(throws: AudioAnalysisError.tooShort) { try extract(Array(tone(500).prefix(800))) }
    }

    @Test func measuresInternalPausesAndIgnoresPadding() throws {
        let sound = tone(600)
        let pause = [Float](repeating: 0, count: 8_000)
        let result = try extract(pause + sound + pause + sound + pause)
        #expect(abs(result.duration - 1.5) < 0.01)
        #expect(abs(result.silenceRatio - 1.0 / 3) < 0.01)
    }

    @Test func spectrumDistinguishesFrequenciesAcrossSampleRates() throws {
        let a = try extract(tone(600)).signature
        let b = try extract(tone(600, rate: 44_100), rate: 44_100).signature
        let c = try extract(tone(3_200)).signature
        #expect(a.similarity(to: b) > 0.95)
        #expect(a.similarity(to: c) < 0.60)
    }

    @Test func weakOrAmbiguousMatchesDoNotSelectASample() {
        #expect(!CatAudioAnalyzer.isDistinctMatch(best: 0.69, runnerUp: 0.3))
        #expect(!CatAudioAnalyzer.isDistinctMatch(best: 0.91, runnerUp: 0.90))
        #expect(CatAudioAnalyzer.isDistinctMatch(best: 0.89, runnerUp: 0.70))
    }

    @Test func bundledSoundsKeepTheirIdentityWithPaddingLowerGainAndHum() async throws {
        for sample in CatAudioSample.builtIn {
            let url = try #require(sample.bundleURL)
            let original = try await CatAudioAnalyzer.analyze(url: url, sourceLabel: nil)
            #expect(original.matchedSample?.sampleID == sample.id)
            if sample.id == "hungry_now" {
                #expect(!original.shareText.contains("饿"))
                #expect(!original.need.contains("开饭"))
            }
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let channels = try #require(buffer.floatChannelData)
            let padding = [Float](repeating: 0, count: Int(format.sampleRate * 0.813))
            var quieter = padding
            for i in 0..<Int(buffer.frameLength) {
                var sum: Float = 0
                for c in 0..<Int(format.channelCount) { sum += channels[c][i] }
                quieter.append(sum * 0.25 / Float(format.channelCount))
            }
            quieter += padding
            for i in quieter.indices {
                quieter[i] += Float(0.0005 * sin(2 * .pi * 60 * Double(i) / format.sampleRate))
            }
            let modified = try audioFile(quieter, rate: format.sampleRate)
            defer { try? FileManager.default.removeItem(at: modified) }
            let result = try await CatAudioAnalyzer.analyze(url: modified, sourceLabel: nil)
            #expect(result.matchedSample?.sampleID == sample.id)
        }
    }

    @Test func classifierSeparatesMeowsFromAnUnrelatedTone() async throws {
        let sample = try #require(CatAudioSample.builtIn.first { $0.id == "meal_time" }?.bundleURL)
        let detected = try #require(CatSoundDetector.detect(in: sample))
        #expect(!detected.isEmpty)
        let sound = tone(1_000)
        let url = try audioFile(sound + sound + sound, rate: 16_000)
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: AudioAnalysisError.unclear) {
            try await CatAudioAnalyzer.analyze(url: url, sourceLabel: nil)
        }
    }

    @Test func silentImportDoesNotCreateAHistoryEntry() async throws {
        let container = try ModelContainer(
            for: InteractionRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let viewModel = ContentViewModel()
        let url = try audioFile([Float](repeating: 0, count: 16_000), rate: 16_000)
        defer { try? FileManager.default.removeItem(at: url) }
        viewModel.handleImportedAudio(.success([url]), modelContext: container.mainContext)
        let deadline = ContinuousClock.now + .seconds(5)
        while viewModel.isAnalyzingAudio, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!viewModel.isAnalyzingAudio)
        #expect(viewModel.errorMessage == AudioAnalysisError.unclear.errorDescription)
        #expect(viewModel.latestInterpretation == nil)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<InteractionRecord>()) == 0)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func speechHintsUsePhrasesForTheRecognitionLanguage() {
        let chinese = HumanSpeechTranscriber.recognitionHints(for: .simplifiedChinese)
        #expect(chinese.contains("吃罐头"))
        #expect(chinese.contains("逗猫棒"))
        #expect(!chinese.contains("吃"))
        #expect(HumanSpeechTranscriber.recognitionHints(for: .english).isEmpty)
    }

    @Test func quietLongMeowProducesReadableAnalysis() async throws {
        let snapshot = CatAudioSnapshot(
            duration: 3.1,
            averageIntensity: 0.12,
            peakIntensity: 0.24,
            activityScore: 0.18,
            zeroCrossingRate: 0.09,
            silenceRatio: 0.33,
            sourceLabel: "测试录音"
        )

        let result = CatAudioAnalyzer.interpret(snapshot)

        #expect(!result.emotion.isEmpty)
        #expect(!result.need.isEmpty)
        #expect(!result.suggestion.isEmpty)
        #expect(!result.analysisSummary.isEmpty)
    }

    @Test func shortLoudMeowProducesReadableAnalysis() async throws {
        let snapshot = CatAudioSnapshot(
            duration: 0.7,
            averageIntensity: 0.68,
            peakIntensity: 0.88,
            activityScore: 0.62,
            zeroCrossingRate: 0.34,
            silenceRatio: 0.12,
            sourceLabel: "测试录音"
        )

        let result = CatAudioAnalyzer.interpret(snapshot)

        #expect(!result.emotion.isEmpty)
        #expect(!result.explanation.isEmpty)
        #expect(!result.confidenceNote.isEmpty)
    }

    @Test func audioSignatureSimilarityPrefersCloserReference() async throws {
        func signature(_ id: String) throws -> CatAudioSignature {
            let url = try #require(CatAudioSample.builtIn.first { $0.id == id }?.bundleURL)
            return try CatAudioFeatures.extract(url: url, sourceLabel: id).signature
        }
        let candidate = try signature("come_here")
        let hungryMeow = try signature("meal_time")
        let purr = try signature("like_you")
        #expect(candidate.similarity(to: hungryMeow) > candidate.similarity(to: purr))
    }

    @Test func phraseComposerKeepsOriginalMeaningAndTone() async throws {
        let plan = CatPhraseComposer.generate(text: "来吃饭啦，不要挑食", tone: .call)

        #expect(plan.originalText == "来吃饭啦，不要挑食")
        #expect(plan.tone == .call)
        #expect(!plan.catText.isEmpty)
        #expect(!plan.explanation.isEmpty)
        #expect(plan.sampleID == "meal_time")
        #expect(!plan.sampleTitle.isEmpty)
        #expect(!plan.sampleIntent.isEmpty)
    }

    @Test func builtInSamplesCoverTonePreview() async throws {
        #expect(CatAudioSample.builtIn.count >= 4)

        for tone in CatTone.allCases {
            let sample = CatAudioSample.demoSample(for: tone)

            #expect(sample.canPlayInApp)
            #expect(sample.recommendedTone != nil)
        }
    }

    @Test func sampleMatcherPrefersKeywordIntent() async throws {
        let playSample = CatAudioSample.bestMatch(for: "快来陪我玩一会儿", tone: .play)
        let foodSample = CatAudioSample.bestMatch(for: "来吃饭啦", tone: .call)

        #expect(playSample.id == "play_together")
        #expect(foodSample.id == "meal_time")
    }

    @Test func languageOverrideChangesLocalizedHeroTitle() async throws {
        UserDefaults.standard.removeObject(forKey: languageOverrideKey)
        defer { UserDefaults.standard.removeObject(forKey: languageOverrideKey) }

        AppLocalizationSupport.setOverrideLanguage(.english)

        #expect(AppLocalizationSupport.overrideLanguage == .english)
        #expect(L10n.tr("hero.title") == "Glosc Cat")
    }

    @Test func clearingLanguageOverrideReturnsToFollowSystem() async throws {
        UserDefaults.standard.removeObject(forKey: languageOverrideKey)
        defer { UserDefaults.standard.removeObject(forKey: languageOverrideKey) }

        AppLocalizationSupport.setOverrideLanguage(.simplifiedChinese)
        #expect(AppLocalizationSupport.overrideLanguage == .simplifiedChinese)

        AppLocalizationSupport.setOverrideLanguage(nil)

        #expect(AppLocalizationSupport.overrideLanguage == nil)
        #expect(AppLocalizationSupport.isFollowingSystem)
    }

    @Test func chineseOverrideKeepsChineseHeroTitle() async throws {
        UserDefaults.standard.removeObject(forKey: languageOverrideKey)
        defer { UserDefaults.standard.removeObject(forKey: languageOverrideKey) }

        AppLocalizationSupport.setOverrideLanguage(.simplifiedChinese)

        #expect(L10n.tr("hero.title") == "说猫语")
    }
}
