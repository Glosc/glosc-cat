//
//  CatServices.swift
//  glosc-cat
//
//  Created by GitHub Copilot on 2026/3/21.
//

import AVFoundation
import Combine
import Foundation
import OSLog
import Speech

nonisolated enum CatAudioAnalyzer {
    private static let references: [(CatAudioSample, CatAudioSignature)] = CatAudioSample.builtIn.compactMap { sample in
        guard let url = sample.bundleURL else { return nil }
        do {
            let snapshot = try CatAudioFeatures.extract(url: url, sourceLabel: sample.analysisTitle)
            return (sample, snapshot.signature)
        } catch {
            Logger().error("Skipping audio reference \(sample.id): \(error.localizedDescription)")
            return nil
        }
    }

    @concurrent
    static func analyze(url: URL, sourceLabel: String?) async throws -> CatInterpretation {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let label = sourceLabel ?? url.lastPathComponent
        let detected = CatSoundDetector.detect(in: url)
        let snapshot = try CatAudioFeatures.extract(
            url: url, sourceLabel: label, selectedFrames: detected?.isEmpty == false ? detected : nil
        )
        let result = interpret(snapshot)
        if detected?.isEmpty == true {
            // The system model has no cat-hiss label. Keep strong local hiss matches.
            guard let match = result.matchedSample,
                  match.similarity >= (match.sampleID == "go_away" ? 0.84 : 0.94) else {
                throw AudioAnalysisError.unclear
            }
        }
        return result
    }

    static func isDistinctMatch(best: Double, runnerUp: Double) -> Bool {
        best >= 0.76 && best - runnerUp >= 0.045
    }

    static func interpret(_ snapshot: CatAudioSnapshot) -> CatInterpretation {
        let rankedMatches = rankedSemanticMatches(for: snapshot)

        if let bestMatch = rankedMatches.first,
           let sample = CatAudioSample.builtIn.first(where: { $0.id == bestMatch.sampleID }),
           isDistinctMatch(best: bestMatch.similarity, runnerUp: rankedMatches.dropFirst().first?.similarity ?? 0) {
            let similarityText = Int((bestMatch.similarity * 100).rounded())

            return CatInterpretation(
                emotion: sample.semanticEmotion,
                need: sample.semanticNeed,
                explanation: L10n.format(
                    "analysis.match.explanation",
                    sample.analysisTitle,
                    similarityText,
                    bestMatch.comparisonSummary,
                    sample.semanticExplanation
                ),
                suggestion: sample.semanticSuggestion,
                confidenceNote: confidenceNote(for: bestMatch.similarity),
                sourceLabel: snapshot.sourceLabel,
                matchedSample: bestMatch,
                analysisSummary: L10n.tr("analysis.match.summary")
            )
        }

        return interpretHeuristically(snapshot)
    }

    private static func interpretHeuristically(_ snapshot: CatAudioSnapshot) -> CatInterpretation {
        let duration = snapshot.duration
        let intensity = snapshot.averageIntensity
        let peak = snapshot.peakIntensity
        let activity = snapshot.activityScore
        let analysisSummary = L10n.tr("analysis.heuristic.no_match.summary")

        if duration < 0.9 && peak > 0.72 {
            return CatInterpretation(
                emotion: L10n.tr("heuristic.urgent.emotion"),
                need: L10n.tr("heuristic.urgent.need"),
                explanation: L10n.tr("heuristic.urgent.explanation"),
                suggestion: L10n.tr("heuristic.urgent.suggestion"),
                confidenceNote: L10n.tr("heuristic.urgent.confidence"),
                sourceLabel: snapshot.sourceLabel,
                matchedSample: nil,
                analysisSummary: analysisSummary
            )
        }

        if duration > 2.5 && intensity < 0.2 {
            return CatInterpretation(
                emotion: L10n.tr("heuristic.affectionate.emotion"),
                need: L10n.tr("heuristic.affectionate.need"),
                explanation: L10n.tr("heuristic.affectionate.explanation"),
                suggestion: L10n.tr("heuristic.affectionate.suggestion"),
                confidenceNote: L10n.tr("heuristic.affectionate.confidence"),
                sourceLabel: snapshot.sourceLabel,
                matchedSample: nil,
                analysisSummary: analysisSummary
            )
        }

        if activity > 0.62 && peak > 0.58 {
            return CatInterpretation(
                emotion: L10n.tr("heuristic.uneasy.emotion"),
                need: L10n.tr("heuristic.uneasy.need"),
                explanation: L10n.tr("heuristic.uneasy.explanation"),
                suggestion: L10n.tr("heuristic.uneasy.suggestion"),
                confidenceNote: L10n.tr("heuristic.uneasy.confidence"),
                sourceLabel: snapshot.sourceLabel,
                matchedSample: nil,
                analysisSummary: analysisSummary
            )
        }

        if intensity > 0.42 && duration > 1.1 {
            return CatInterpretation(
                emotion: L10n.tr("heuristic.inviting.emotion"),
                need: L10n.tr("heuristic.inviting.need"),
                explanation: L10n.tr("heuristic.inviting.explanation"),
                suggestion: L10n.tr("heuristic.inviting.suggestion"),
                confidenceNote: L10n.tr("heuristic.inviting.confidence"),
                sourceLabel: snapshot.sourceLabel,
                matchedSample: nil,
                analysisSummary: analysisSummary
            )
        }

        return CatInterpretation(
            emotion: L10n.tr("heuristic.gentle.emotion"),
            need: L10n.tr("heuristic.gentle.need"),
            explanation: L10n.tr("heuristic.gentle.explanation"),
            suggestion: L10n.tr("heuristic.gentle.suggestion"),
            confidenceNote: L10n.tr("heuristic.gentle.confidence"),
            sourceLabel: snapshot.sourceLabel,
            matchedSample: nil,
            analysisSummary: analysisSummary
        )
    }

    private static func rankedSemanticMatches(for snapshot: CatAudioSnapshot) -> [CatSemanticMatch] {
        guard !snapshot.spectrum.isEmpty else { return [] }
        return references
            .map { sample, signature in
                let similarity = snapshot.signature.similarity(to: signature)

                return CatSemanticMatch(
                    sampleID: sample.id,
                    sampleTitle: sample.analysisTitle,
                    sampleIntent: sample.semanticNeed,
                    similarity: similarity,
                    comparisonSummary: comparisonSummary(for: snapshot.signature, against: signature, sampleTitle: sample.analysisTitle)
                )
            }
            .sorted { $0.similarity > $1.similarity }
    }

    private static func comparisonSummary(for lhs: CatAudioSignature, against rhs: CatAudioSignature, sampleTitle: String) -> String {
        let dimensions: [(String, Double)] = [
            (L10n.tr("analysis.dimension.duration"), min(abs(lhs.duration - rhs.duration) / max(max(lhs.duration, rhs.duration), 0.6), 1)),
            (L10n.tr("analysis.dimension.spectrum"), lhs.spectrumDistance(to: rhs)),
            (L10n.tr("analysis.dimension.rhythm"), abs(lhs.activityScore - rhs.activityScore)),
            (L10n.tr("analysis.dimension.texture"), abs(lhs.zeroCrossingRate - rhs.zeroCrossingRate)),
            (L10n.tr("analysis.dimension.pause_ratio"), abs(lhs.silenceRatio - rhs.silenceRatio))
        ]
        let bestDimensions = dimensions.sorted { $0.1 < $1.1 }.prefix(2).map(\.0)
        let dimensionText = bestDimensions.joined(separator: L10n.tr("analysis.dimension.separator"))
        return L10n.format("analysis.comparison.summary", dimensionText, sampleTitle)
    }

    private static func confidenceNote(for similarity: Double) -> String {
        switch similarity {
        case 0.92...:
            return L10n.tr("analysis.confidence.high")
        case 0.84..<0.92:
            return L10n.tr("analysis.confidence.medium")
        default:
            return L10n.tr("analysis.confidence.low")
        }
    }
}

enum CatPhraseComposer {
    static func generate(text: String, tone: CatTone) -> CatPhrasePlan {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortened = String(cleaned.prefix(24))
        let count = max(2, min(6, Int(ceil(Double(max(shortened.count, 4)) / 4.0))))
        let matchedSample = CatAudioSample.bestMatch(for: shortened, tone: tone)

        let units: [String]
        let explanation: String

        switch tone {
        case .soothe:
            units = [L10n.tr("catphrase.soothe.unit1"), L10n.tr("catphrase.soothe.unit2"), L10n.tr("catphrase.soothe.unit3")]
            explanation = L10n.tr("catphrase.soothe.explanation")
        case .call:
            units = [L10n.tr("catphrase.call.unit1"), L10n.tr("catphrase.call.unit2"), L10n.tr("catphrase.call.unit3")]
            explanation = L10n.tr("catphrase.call.explanation")
        case .praise:
            units = [L10n.tr("catphrase.praise.unit1"), L10n.tr("catphrase.praise.unit2"), L10n.tr("catphrase.praise.unit3")]
            explanation = L10n.tr("catphrase.praise.explanation")
        case .play:
            units = [L10n.tr("catphrase.play.unit1"), L10n.tr("catphrase.play.unit2"), L10n.tr("catphrase.play.unit3")]
            explanation = L10n.tr("catphrase.play.explanation")
        }

        let catText = (0..<count).map { units[$0 % units.count] }.joined(separator: " ")
        let playbackText = catText.replacingOccurrences(of: " ", with: "，")

        return CatPhrasePlan(
            originalText: shortened,
            tone: tone,
            catText: catText,
            explanation: L10n.format("catphrase.plan.explanation", explanation, matchedSample.title),
            playbackText: playbackText,
            sampleID: matchedSample.id,
            sampleTitle: matchedSample.title,
            sampleIntent: matchedSample.intent
        )
    }
}

@MainActor
final class CatAudioRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var liveLevel: Double = 0.08

    private var recorder: AVAudioRecorder?
    private var meterTimer: Timer?

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw RecorderError.permissionDenied
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let recordingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cat-recording-\(UUID().uuidString).m4a")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        let recorder = try AVAudioRecorder(url: recordingURL, settings: settings)
        recorder.isMeteringEnabled = true
        recorder.prepareToRecord()

        guard recorder.record() else {
            throw RecorderError.startFailed
        }

        self.recorder = recorder
        isRecording = true
        startMetering()
    }

    func stop() throws -> URL {
        guard let recorder else {
            throw RecorderError.noActiveRecording
        }

        recorder.stop()
        stopMetering()
        isRecording = false

        self.recorder = nil

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        return recorder.url
    }

    private func startMetering() {
        stopMetering()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let recorder = self.recorder, self.isRecording else { return }
                recorder.updateMeters()
                let power = recorder.averagePower(forChannel: 0)
                self.liveLevel = max(0.08, pow(10, Double(min(max(power, -80), 0)) / 20))
            }
        }
    }

    private func stopMetering() {
        meterTimer?.invalidate()
        meterTimer = nil
        liveLevel = 0.08
    }

    enum RecorderError: LocalizedError {
        case permissionDenied
        case startFailed
        case noActiveRecording

        var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return L10n.tr("error.recorder.permission_denied")
            case .startFailed:
                return L10n.tr("error.recorder.start_failed")
            case .noActiveRecording:
                return L10n.tr("error.recorder.no_active_recording")
            }
        }
    }
}

@MainActor
final class HumanSpeechTranscriber: NSObject, ObservableObject {
    @Published private(set) var isTranscribing = false
    @Published private(set) var isFinalizing = false
    @Published private(set) var transcript = ""

    private let audioEngine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: AppLocalizationSupport.speechLocale)
    }
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var sessionID: UUID?
    private var onFinish: ((String) -> Void)?
    private var timeout: Task<Void, Never>?

    static func recognitionHints(for language: AppLanguage) -> [String] {
        guard language == .simplifiedChinese else { return [] }
        return CatAudioSample.builtIn.flatMap(\.keywords).filter { $0.count > 1 }
    }

    func start() async throws {
        guard let recognizer else {
            throw TranscriberError.notSupported
        }

        guard recognizer.isAvailable else {
            throw TranscriberError.temporarilyUnavailable
        }

        guard await requestSpeechPermission() else {
            throw TranscriberError.speechPermissionDenied
        }

        guard await AVAudioApplication.requestRecordPermission() else {
            throw TranscriberError.microphonePermissionDenied
        }

        stop()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        transcript = ""

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.taskHint = .dictation
        request.contextualStrings = Self.recognitionHints(for: AppLocalizationSupport.currentLanguage)
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = false
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            stop()
            throw TranscriberError.temporarilyUnavailable
        }
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            stop()
            throw error
        }
        let id = UUID()
        sessionID = id
        isTranscribing = true

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let finished = result?.isFinal == true || error != nil
            Task { @MainActor [weak self] in
                guard let self, sessionID == id else { return }
                if let text, !text.isEmpty { transcript = text }
                if finished { completeRecognition() }
            }
        }
    }

    // Finish input without cancelling the recognizer's final correction.
    func finish(_ completion: @escaping (String) -> Void) {
        guard let id = sessionID, !isFinalizing else { return }
        isFinalizing = true
        onFinish = completion
        endInput()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, sessionID == id else { return }
            completeRecognition()
        }
    }

    private func completeRecognition() {
        let completion = onFinish
        stop()
        completion?(transcript)
    }

    func stop() {
        sessionID = nil
        timeout?.cancel()
        timeout = nil
        onFinish = nil
        endInput()
        recognitionTask?.cancel()
        recognitionTask = nil
        isTranscribing = false
        isFinalizing = false
    }

    private func endInput() {
        guard let recognitionRequest else { return }
        if audioEngine.isRunning {
            audioEngine.stop()
        }

        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest.endAudio()
        self.recognitionRequest = nil

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func requestSpeechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        @unknown default:
            return false
        }
    }

    enum TranscriberError: LocalizedError {
        case notSupported
        case temporarilyUnavailable
        case speechPermissionDenied
        case microphonePermissionDenied

        var errorDescription: String? {
            switch self {
            case .notSupported:
                return L10n.tr("error.transcriber.not_supported")
            case .temporarilyUnavailable:
                return L10n.tr("error.transcriber.temporarily_unavailable")
            case .speechPermissionDenied:
                return L10n.tr("error.transcriber.speech_permission_denied")
            case .microphonePermissionDenied:
                return L10n.tr("error.transcriber.microphone_permission_denied")
            }
        }
    }
}

@MainActor
final class CatSpeechPlayer: NSObject, ObservableObject {
    @Published private(set) var isSpeaking = false

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func play(plan: CatPhrasePlan) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: plan.playbackText)
        utterance.voice = AVSpeechSynthesisVoice(language: AppLocalizationSupport.speechVoiceLanguageCode)
        utterance.volume = 0.95

        switch plan.tone {
        case .soothe:
            utterance.rate = 0.39
            utterance.pitchMultiplier = 1.18
        case .call:
            utterance.rate = 0.48
            utterance.pitchMultiplier = 1.26
        case .praise:
            utterance.rate = 0.44
            utterance.pitchMultiplier = 1.34
        case .play:
            utterance.rate = 0.52
            utterance.pitchMultiplier = 1.42
        }

        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

}

@MainActor
final class CatSamplePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var currentSampleID: String?

    private var player: AVAudioPlayer?

    func play(sample: CatAudioSample) throws {
        guard let url = sample.bundleURL else {
            throw SamplePlayerError.resourceMissing(sample.fullFileName)
        }

        stop()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let player = try AVAudioPlayer(contentsOf: url)
        player.delegate = self
        player.prepareToPlay()

        guard player.play() else {
            throw SamplePlayerError.playbackFailed
        }

        self.player = player
        isPlaying = true
        currentSampleID = sample.id
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
        currentSampleID = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        stop()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        stop()
    }

    enum SamplePlayerError: LocalizedError {
        case resourceMissing(String)
        case playbackFailed

        var errorDescription: String? {
            switch self {
            case .resourceMissing(let fileName):
                return L10n.format("error.sample.resource_missing", fileName)
            case .playbackFailed:
                return L10n.tr("error.sample.playback_failed")
            }
        }
    }
}

extension CatSpeechPlayer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor in
            isSpeaking = true
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            isSpeaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            isSpeaking = false
        }
    }
}
