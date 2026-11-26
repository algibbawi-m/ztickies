import AVFAudio
import Speech
import ZtickiesCore

/// Apple's on-device speech engine (`SpeechAnalyzer` with a `SpeechTranscriber`). Runs on this Mac only:
/// the gate of Nov 17 transcribed with no network entitlement and no Speech Recognition permission
/// (docs/DECISIONS.md, "v2 dictation gate").
@MainActor
final class AppleSpeechEngine: SpeechEngine {
    let kind = SpeechEngineKind.apple

    private var transcriber: SpeechTranscriber?
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var tasks: [Task<Void, Never>] = []

    /// The Mac's own English variant when the Mac's language is English and the engine knows it; else en-US.
    static func locale() async -> Locale {
        let fallback = Locale(identifier: "en-US")
        let current = Locale.current
        guard current.language.languageCode == .english, let region = current.region else { return fallback }
        let variant = Locale(identifier: "en-\(region.identifier)")
        let supported = await SpeechTranscriber.supportedLocales
        return supported.contains { same($0, variant) } ? variant : fallback
    }

    private static func same(_ a: Locale, _ b: Locale) -> Bool { a.identifier(.bcp47) == b.identifier(.bcp47) }

    /// Apple's engine sends its last words as it goes: the confirm wait is enough.
    var lastWordsWait: TimeInterval? { nil }

    /// The gate found `AssetInventory.status(forModules:)` saying "supported" for an installed en-US model,
    /// so the installed locales are the answer that matches the Mac.
    func readiness() async -> DictationFlow.Model {
        let locale = await Self.locale()
        let installed = await SpeechTranscriber.installedLocales
        return installed.contains { Self.same($0, locale) } ? .ready : .unavailable
    }

    func prepare() async throws -> AVAudioFormat {
        let locale = await Self.locale()
        // Provisional ("volatile") results let the slip fill while the person is still speaking. Fast results
        // make them come as the words are spoken: without it, a real-time feed gave no words for about 4 s.
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechEngineError.noAudioFormat
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        self.transcriber = transcriber
        self.analyzer = analyzer
        return format
    }

    func start() throws -> AsyncStream<Transcript> {
        guard let analyzer, let transcriber else { throw SpeechEngineError.notPrepared }
        let (inputs, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        let (transcripts, output) = AsyncStream.makeStream(of: Transcript.self)
        tasks.append(Task {
            do { try await analyzer.start(inputSequence: inputs) } catch { output.finish() }
        })
        tasks.append(Task {
            do {
                for try await result in transcriber.results {
                    output.yield(.segment(String(result.text.characters), final: result.isFinal))
                }
            } catch {}
            output.finish()
        })
        return transcripts
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        input?.yield(AnalyzerInput(buffer: buffer))
    }

    func finish() async {
        input?.finish()
        input = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
    }

    func cancel() {
        input?.finish()
        input = nil
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        transcriber = nil
    }
}
