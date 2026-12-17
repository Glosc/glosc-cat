import Combine
import Foundation
import OSLog
import SwiftData
import SwiftUI

@MainActor
final class ContentViewModel: ObservableObject {
    let recorder = CatAudioRecorder()
    let samplePlayer = CatSamplePlayer()
    let speechTranscriber = HumanSpeechTranscriber()

    @Published var selectedMode: AppMode = .catToHuman
    @Published var latestInterpretation: CatInterpretation?
    @Published var generatedPhrase: CatPhrasePlan?
    @Published var humanText = ""
    @Published var selectedTone: CatTone = .soothe
    @Published var isImportingAudio = false
    @Published var isAnalyzingAudio = false
    @Published var errorMessage: String?
    @Published var statusMessage = L10n.tr("status.idle")

    private var cancellables = Set<AnyCancellable>()

    init() {
        // Forward changes from nested observable objects to self
        recorder.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        
        samplePlayer.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
            
        speechTranscriber.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func toggleRecording(modelContext: ModelContext) {
        guard !isAnalyzingAudio else { return }
        errorMessage = nil

        if recorder.isRecording {
            stopRecordingAndAnalyze(modelContext: modelContext)
            return
        }

        if samplePlayer.isPlaying { samplePlayer.stop() }
        statusMessage = L10n.tr("status.recording.listening")

        Task {
            do {
                try await recorder.start()
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = L10n.tr("status.recording.start_failed")
            }
        }
    }

    func stopRecordingAndAnalyze(modelContext: ModelContext) {
        do {
            let url = try recorder.stop()
            analyzeAudio(
                url: url,
                sourceLabel: L10n.tr("audio.recorded.label"),
                isTemporaryRecording: true,
                modelContext: modelContext
            )
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = L10n.tr("status.recording.stop_failed")
        }
    }

    func analyzeDemoClip(modelContext: ModelContext) {
        analyzeBundledSample(CatAudioSample.builtIn[0], modelContext: modelContext)
    }

    func handleImportedAudio(_ result: Result<[URL], Error>, modelContext: ModelContext) {
        errorMessage = nil

        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            analyzeAudio(url: url, modelContext: modelContext)
        case .failure:
            errorMessage = L10n.tr("error.import.no_file_selected")
        }
    }

    private func analyzeAudio(
        url: URL,
        sourceLabel: String? = nil,
        isTemporaryRecording: Bool = false,
        modelContext: ModelContext
    ) {
        guard !isAnalyzingAudio, !recorder.isRecording else { return }
        errorMessage = nil
        withAnimation(.easeInOut(duration: 0.22)) {
            latestInterpretation = nil
            isAnalyzingAudio = true
        }
        statusMessage = L10n.tr("status.analysis.running")

        Task {
            defer {
                isAnalyzingAudio = false
                if isTemporaryRecording {
                    do {
                        try FileManager.default.removeItem(at: url)
                    } catch {
                        Logger().error("Could not remove temporary audio: \(error.localizedDescription)")
                    }
                }
            }
            do {
                let result = try await CatAudioAnalyzer.analyze(url: url, sourceLabel: sourceLabel)
                saveInterpretation(result, modelContext: modelContext)
                withAnimation(.spring(response: 0.55, dampingFraction: 0.84)) {
                    latestInterpretation = result
                }
                statusMessage = result.confidenceNote
            } catch {
                errorMessage = (error as? AudioAnalysisError)?.errorDescription ?? L10n.tr("error.audio.conversion_failed")
                statusMessage = L10n.tr("status.sample.analysis_failed")
            }
        }
    }

    func analyzeBundledSample(_ sample: CatAudioSample, modelContext: ModelContext) {
        errorMessage = nil
        guard let url = sample.bundleURL else {
            errorMessage = L10n.tr("error.sample.missing_in_bundle")
            statusMessage = L10n.tr("status.sample.unavailable")
            return
        }
        analyzeAudio(url: url, sourceLabel: sample.analysisTitle, modelContext: modelContext)
    }

    func playSample(_ sample: CatAudioSample, restartIfSame: Bool = false) {
        errorMessage = nil

        if samplePlayer.currentSampleID == sample.id, samplePlayer.isPlaying {
            if restartIfSame {
                samplePlayer.stop()
            } else {
                samplePlayer.stop()
                statusMessage = L10n.tr("status.sample.stopped")
                return
            }
        }

        do {
            try samplePlayer.play(sample: sample)
            let title = selectedMode == .catToHuman ? sample.analysisTitle : sample.title
            statusMessage = L10n.format("status.sample.previewing", title)
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = L10n.tr("status.sample.playback_failed")
        }
    }

    func playTonePreview(for tone: CatTone) {
        let sample = CatAudioSample.demoSample(for: tone)
        playSample(sample)
    }

    func toggleSpeechTranscription() {
        errorMessage = nil

        if speechTranscriber.isTranscribing {
            finishTranscription()
            return
        }

        if samplePlayer.isPlaying { samplePlayer.stop() }
        statusMessage = L10n.tr("status.transcription.listening")

        Task {
            do {
                try await speechTranscriber.start()
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = L10n.tr("status.transcription.start_failed")
            }
        }
    }

    private func finishTranscription(then action: (() -> Void)? = nil) {
        statusMessage = L10n.tr("status.transcription.finishing")
        speechTranscriber.finish { [weak self] text in
            guard let self else { return }
            humanText = text
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                statusMessage = L10n.tr("status.transcription.empty")
                return
            }
            statusMessage = L10n.tr("status.transcription.completed")
            action?()
        }
    }

    func generatePhrase(modelContext: ModelContext) {
        if speechTranscriber.isTranscribing {
            finishTranscription { [weak self] in self?.generatePhrase(modelContext: modelContext) }
            return
        }

        let trimmed = humanText.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            errorMessage = L10n.tr("error.phrase.empty_input")
            statusMessage = L10n.tr("status.phrase.missing_input")
            return
        }

        errorMessage = nil
        let plan = CatPhraseComposer.generate(text: trimmed, tone: selectedTone)
        generatedPhrase = plan
        statusMessage = L10n.tr("status.phrase.generated")
        savePhrase(plan, modelContext: modelContext)
        playMatchedSample(for: plan)
    }

    func playMatchedSample(for plan: CatPhrasePlan) {
        guard let sample = CatAudioSample.builtIn.first(where: { $0.id == plan.sampleID }) else {
            errorMessage = L10n.tr("error.phrase.sample_missing")
            statusMessage = L10n.tr("status.phrase.sample_unavailable")
            return
        }

        playSample(sample, restartIfSame: true)
        statusMessage = L10n.format("status.phrase.playing_sample", plan.sampleTitle)
    }

    private func saveInterpretation(_ interpretation: CatInterpretation, modelContext: ModelContext) {
        let record = InteractionRecord(
            modeRaw: AppMode.catToHuman.rawValue,
            title: interpretation.emotion,
            summary: "\(interpretation.need) · \(interpretation.confidenceNote)",
            detail: L10n.format("record.interpretation.detail", interpretation.explanation, interpretation.suggestion),
            accent: interpretation.emotion
        )
        modelContext.insert(record)
    }

    private func savePhrase(_ plan: CatPhrasePlan, modelContext: ModelContext) {
        let record = InteractionRecord(
            modeRaw: AppMode.humanToCat.rawValue,
            title: plan.catText,
            summary: L10n.format("record.phrase.summary", plan.tone.title),
            detail: plan.explanation,
            accent: plan.tone.title
        )
        modelContext.insert(record)
    }

    func isFavorite(_ plan: CatPhrasePlan, favoritePhrases: [FavoritePhrase]) -> Bool {
        favoritePhrases.contains {
            $0.originalText == plan.originalText && $0.toneRaw == plan.tone.rawValue
        }
    }

    func toggleFavorite(for plan: CatPhrasePlan, favoritePhrases: [FavoritePhrase], modelContext: ModelContext) {
        if let existing = favoritePhrases.first(where: {
            $0.originalText == plan.originalText && $0.toneRaw == plan.tone.rawValue
        }) {
            modelContext.delete(existing)
            statusMessage = L10n.tr("status.favorite.removed")
            return
        }

        let favorite = FavoritePhrase(
            originalText: plan.originalText,
            toneRaw: plan.tone.rawValue,
            catText: plan.catText
        )
        modelContext.insert(favorite)
        statusMessage = L10n.tr("status.favorite.added")
    }
}
