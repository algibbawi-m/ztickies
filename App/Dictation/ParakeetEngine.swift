import AppKit
import AVFAudio
import FluidAudio
import ZtickiesCore

// Parakeet TDT 0.6B V2, the voice model built into Ztickies, run by FluidAudio 0.18.3, and Parakeet Ultra, a
// second build of the same family that the same engine runs (model-picker plan, task A3; for now only from a
// Debug gate folder). This is the only file that imports FluidAudio (scripts/test.sh fails otherwise).
// FluidAudio contains a model downloader; Ztickies never calls it: offline mode is switched on before any
// other FluidAudio call, each model is read from a folder of the app's own, and the app has no network
// entitlement (AGENTS.md, "No network").
//
// Concurrency (docs/DECISIONS.md, "Parakeet built in, part B"): every piece of state here is on the main actor.
// Two pieces of work run elsewhere, both by FluidAudio's or Core ML's design: the model load (synchronous,
// 0.24 s to about 31 s) in one detached task at utility priority, and each pass inside FluidAudio's own
// `AsrManager` actor, which the main actor awaits with a copy of the window's samples (or, at the release, of
// the whole session's). Ztickies adds no actor, queue or lock.

/// One shared copy of each Parakeet build. The selected build loads before dictation and stays in memory.
/// A different selection waits for an in-flight load or session and its cleanup before loading.
@MainActor
final class ParakeetModel {
    /// What differs between the Parakeet builds: the folder, the manifest and FluidAudio's version.
    private struct Build {
        /// The manifest's name in Resources (`VoiceModels.catalog`).
        let manifestName: String
        let folder: URL?
        let version: AsrModelVersion

        init(_ kind: SpeechEngineKind) {
            manifestName = VoiceModels.entry(kind)?.manifest ?? ""
            let resources = Bundle.main.resourceURL
            switch kind {
            case .parakeetV2:
                // Inside the app's Resources, copied there by scripts/bundle-model.sh.
                folder = resources?.appendingPathComponent("parakeet-tdt-0.6b-v2-coreml", isDirectory: true)
                version = .v2
            case .parakeetUltra:
                // Not built in. Until the download exists, only a Debug build reads it, from the gate folder
                // scripts/bundle-model.sh copies in when ZTICKIES_GATE_MODEL=parakeet-ultra (task A4).
                #if DEBUG
                folder = resources?.appendingPathComponent("gate-parakeet-ultra-coreml", isDirectory: true)
                #else
                folder = nil
                #endif
                version = .ultra
            case .apple:
                preconditionFailure("Apple's engine is not a Parakeet build")
            }
        }
    }

    /// Set before the first model is made, so before any FluidAudio call: every download surface in FluidAudio
    /// now throws.
    private static let offline: Void = {
        ModelHub.offlineMode = true
    }()

    private static var models: [SpeechEngineKind: ParakeetModel] = [:]
    private static var selected: ParakeetModel?
    private static var mayLoadSelected = false
    private static var readinessChanged: (() -> Void)?

    /// The one shared copy of a Parakeet build. `kind` must be a Parakeet kind.
    static func `for`(_ kind: SpeechEngineKind) -> ParakeetModel {
        if let model = models[kind] { return model }
        _ = offline
        let model = ParakeetModel(Build(kind))
        models[kind] = model
        return model
    }

    static func followSelection(_ kind: SpeechEngineKind?, mayLoad: Bool, readinessChanged: @escaping () -> Void) {
        selected = kind.map { Self.for($0) }
        mayLoadSelected = mayLoad
        Self.readinessChanged = readinessChanged
        reconcile()
    }

    static func checkAfterWake() {
        guard let selected else { return }
        // If the last load failed, wake is another chance to initialize Core ML.
        selected.loadFailed = false
        if selected.asr != nil || selected.updating { selected.needsWakeCheck = true }
        reconcile()
    }

    private static func reconcile() {
        for model in models.values where model !== selected { model.updateResidency(mayLoad: false) }
        if let selected {
            let otherStillInMemory = models.values.contains { $0 !== selected && ($0.asr != nil || $0.busy) }
            selected.updateResidency(mayLoad: mayLoadSelected && !otherStillInMemory)
        }
        readinessChanged?()
    }

    let folder: URL?
    /// The manifest's name in Resources, without `.manifest`.
    let manifestName: String
    private let manifest: ModelManifest?
    private let version: AsrModelVersion
    private var asr: AsrManager?
    /// A Core ML load, cleanup, or wake check is in flight.
    private var updating = false
    private var needsWakeCheck = false
    private var loadFailed = false
    private var inUse = false
    private var busy: Bool { updating || inUse }

    private init(_ build: Build) {
        manifestName = build.manifestName
        version = build.version
        folder = build.folder.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let text = Bundle.main.url(forResource: build.manifestName, withExtension: "manifest")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        manifest = text.flatMap { try? ModelManifest(parsing: $0) }
    }

    // MARK: Readiness

    /// What is wrong with the model's files, from their sizes. The fetch script, release script and
    /// dictation check also verify SHA-256.
    var problems: [ModelManifest.Problem] {
        guard let manifest else { return [.missing("\(manifestName).manifest")] }
        guard let folder else { return manifest.entries.map { .missing($0.path) } }
        var found: [String: Int64] = [:]
        for entry in manifest.entries {
            let path = folder.appendingPathComponent(entry.path).path
            if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber {
                found[entry.path] = size.int64Value
            }
        }
        return manifest.problems(found: found)
    }

    /// The files are all there, at their sizes.
    var filesComplete: Bool { problems.isEmpty }

    func readiness() -> DictationFlow.Model {
        if asr != nil { return needsWakeCheck || busy ? .warming : .ready }
        return loadFailed || !filesComplete ? .unavailable : .warming
    }

    // MARK: Loading and letting go

    private func updateResidency(mayLoad: Bool) {
        let action = VoiceModelResidency.action(selected: self === Self.selected, resident: asr != nil,
                                                busy: busy, mayLoad: mayLoad && !loadFailed,
                                                needsVerification: needsWakeCheck)
        switch action {
        case .wait: break
        case .load: startLoad()
        case .unload: unload()
        case .verify: verifyAfterWake()
        }
    }

    private func startLoad() {
        guard let folder, filesComplete else { return }
        updating = true
        let version = version
        let started = ProcessInfo.processInfo.systemUptime
        Task {
            defer { finishUpdate() }
            do {
                #if DEBUG
                let fails = checkLoadFails
                if let delay = checkLoadDelay { try await Task.sleep(for: .seconds(delay)) }
                if fails { throw CheckFailure.forced }
                #endif
                // `loadLocal` is synchronous file and Core ML work. Leave the app responsive during a long load.
                let models = try await Task.detached(priority: .utility) {
                    try AsrModels.loadLocal(from: folder, version: version)
                }.value
                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)
                asr = manager
                lastLoad = ProcessInfo.processInfo.systemUptime - started
                #if DEBUG
                checkLoadCount += 1
                #endif
            } catch {
                loadFailed = self === Self.selected
            }
        }
    }

    /// Seconds the last load took, for the check's report.
    private(set) var lastLoad: TimeInterval?

    /// Claim the loaded model before a session can use it. A session never waits for a load.
    func claim() -> AsrManager? {
        guard self === Self.selected, let asr, readiness() == .ready else { return nil }
        inUse = true
        return asr
    }

    func sessionEnded() {
        inUse = false
        Self.reconcile()
    }

    private func unload() {
        guard let asr else { return }
        updating = true
        self.asr = nil
        needsWakeCheck = false
        Task {
            await asr.cleanup()
            finishUpdate()
        }
    }

    private func verifyAfterWake() {
        guard let asr else { return }
        updating = true
        needsWakeCheck = false
        Task {
            defer { finishUpdate() }
            do {
                #if DEBUG
                if checkWakeProbeFails { throw CheckFailure.forced }
                #endif
                // A short, synthetic signal exercises Core ML after wake without opening an audio device.
                let silence = [Float](repeating: 0, count: Int(ParakeetEngine.sampleRate / 2))
                var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
                _ = try await asr.transcribe(silence, decoderState: &state)
            } catch {
                self.asr = nil
                await asr.cleanup()
            }
        }
    }

    private func finishUpdate() {
        updating = false
        Self.reconcile()
    }

    #if DEBUG
    // MARK: Check hooks

    private enum CheckFailure: Error { case forced }

    var checkLoadDelay: TimeInterval?
    var checkLoadFails = false {
        didSet { if !checkLoadFails { loadFailed = false } }
    }
    var checkWakeProbeFails = false
    private(set) var checkLoadCount = 0
    var checkIsUpdating: Bool { updating }
    var isLoaded: Bool { asr != nil }
    var offlineModeIsOn: Bool { ModelHub.offlineMode }
    #endif
}

/// One dictation with a Parakeet build (planner's call 3, orchestrator's ruling 9). Parakeet hears a stretch
/// of audio at once, so while the key is held the engine keeps a window of recent audio and transcribes it again
/// every half second. `ParakeetWindow` (in the core) decides which words the slip shows as confirmed and how far
/// the window moves on; this engine only applies it, and a long dictation costs the same per pass.
///
/// A window that moves on in mid-sentence can start on a word the last window already heard, so the slip may
/// show it twice or with a capital. So the saved words do not come from the windows: the engine also keeps the
/// whole session's audio (5 minutes is about 19 MB), and at the release one last pass over all of it gives the
/// session's text, which replaces every word shown. The audio is let go when the session ends or is cancelled.
@MainActor
final class ParakeetEngine: SpeechEngine {
    let kind: SpeechEngineKind

    /// Parakeet's input: 16 kHz mono floats. The microphone's converter resamples to it.
    fileprivate static let sampleRate = 16_000.0
    /// FluidAudio refuses less audio than this (`ASRConstants.minimumRequiredSamples`).
    private static let shortestAudio = 0.3

    private let model: ParakeetModel
    private let rule = ParakeetWindow()
    private var asr: AsrManager?
    private var decoderLayers = 2
    /// The window's audio, from its start.
    private var samples: [Float] = []
    /// The whole session's audio, for the last pass at the release.
    private var heard: [Float] = []
    private var output: AsyncStream<Transcript>.Continuation?
    /// Absolute end of the last audio window sent to the model, in samples.
    private var lastPassEnd = 0
    private var inFlight: Task<Void, Never>?
    private var holding = false
    private var finishing = false
    private var cancelled = false

    /// `kind` must be a Parakeet kind (`SpeechEngines.make`).
    init(kind: SpeechEngineKind) {
        self.kind = kind
        model = ParakeetModel.for(kind)
        // Settings can change during async preparation. Claim the accepted session's model now.
        asr = model.claim()
        holding = asr != nil
    }

    func readiness() async -> DictationFlow.Model { model.readiness() }

    func prepare() async throws -> AVAudioFormat {
        guard !cancelled, let asr else { throw SpeechEngineError.notPrepared }
        decoderLayers = await asr.decoderLayerCount
        guard !cancelled else { throw SpeechEngineError.notPrepared }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1) else {
            endHold()
            throw SpeechEngineError.noAudioFormat
        }
        return format
    }

    func start() throws -> AsyncStream<Transcript> {
        guard asr != nil, !cancelled else { throw SpeechEngineError.notPrepared }
        let (transcripts, output) = AsyncStream.makeStream(of: Transcript.self)
        self.output = output
        return transcripts
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        guard !finishing, !cancelled, let channel = buffer.floatChannelData?[0] else { return }
        let audio = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
        samples.append(contentsOf: audio)
        heard.append(contentsOf: audio)
        passIfReady()
    }

    /// The last pass's longest wait, from the audio heard so far (`DictationFlow.lastPassWait`).
    var lastWordsWait: TimeInterval? { DictationFlow.lastPassWait(audio: seconds(heard.count)) }

    func finish() async {
        guard !finishing, !cancelled, output != nil else { return }
        finishing = true
        // No more window passes. A pass in flight is dropped (its result is not used once `finishing` is set);
        // it is waited for so the model hears one pass at a time.
        await inFlight?.value
        if !cancelled, seconds(heard.count) >= Self.shortestAudio {
            await lastPass()
        }
        output?.finish()
        output = nil
        letAudioGo()
        endHold()
    }

    /// One pass over the whole session (FluidAudio cuts audio over 15 s into overlapping pieces itself). Its
    /// text is the session's: sent as one final transcript that replaces every word shown. A failure sends
    /// nothing, and the flow saves the words shown.
    private func lastPass() async {
        guard let asr else { return }
        let audio = heard
        var state = TdtDecoderState.make(decoderLayers: decoderLayers)
        let started = ProcessInfo.processInfo.systemUptime
        guard let result = try? await asr.transcribe(audio, decoderState: &state), !cancelled else { return }
        #if DEBUG
        Self.checkLastPass = ProcessInfo.processInfo.systemUptime - started
        #endif
        output?.yield(.whole(result.text))
    }

    private func letAudioGo() {
        samples = []
        heard = []
    }

    func cancel() {
        cancelled = true
        // A pass still using Core ML keeps the model until it returns, even if its words are discarded.
        output?.finish()
        output = nil
        letAudioGo()
        if !finishing && inFlight == nil { endHold() }
    }

    private func endHold() {
        guard holding else { return }
        holding = false
        asr = nil
        model.sessionEnded()
    }

    // MARK: Passes

    private func seconds(_ count: Int) -> TimeInterval { Double(count) / Self.sampleRate }

    /// Drive the preview from captured samples so an audio buffer that misses a timer tick doesn't wait another cycle.
    private func passIfReady() {
        guard inFlight == nil, output != nil, !finishing, !cancelled,
              let length = rule.passLength(window: seconds(samples.count)) else { return }
        let count = min(samples.count, Int((length * Self.sampleRate).rounded()))
        let end = heard.count - samples.count + count
        // On a backlog, catch up while each pass advances the absolute end. Never repeat the same audio window.
        guard end > lastPassEnd,
              lastPassEnd == 0 || seconds(end - lastPassEnd) >= rule.config.passInterval
                || length == rule.config.longestPass else { return }
        lastPassEnd = end
        inFlight = Task { [weak self] in
            guard let self else { return }
            await pass(count: count)
            inFlight = nil
            if cancelled && !finishing { endHold() } else { passIfReady() }
        }
    }

    private func pass(count: Int) async {
        guard let asr, !cancelled, !finishing else { return }
        let audio = Array(samples.prefix(count))
        var state = TdtDecoderState.make(decoderLayers: decoderLayers)
        let started = ProcessInfo.processInfo.systemUptime
        let result: ASRResult
        do {
            result = try await asr.transcribe(audio, decoderState: &state)
        } catch {
            // The model failed: the stream ends, and the flow keeps every word shown and says it stopped.
            guard !cancelled, !finishing else { return }
            output?.finish()
            output = nil
            return
        }
        // Released meanwhile: the last pass over the whole session decides the words.
        guard !cancelled, !finishing else { return }
        #if DEBUG
        Self.checkPassTimes.append(ProcessInfo.processInfo.systemUptime - started)
        #endif
        let words = buildWordTimings(from: result.tokenTimings ?? []).map {
            ParakeetWindow.Word(text: $0.word, start: $0.startTime, end: $0.endTime)
        }
        let outcome = rule.outcome(words: words, passLength: seconds(count))
        output?.yield(.live(confirmed: outcome.confirmed, provisional: outcome.provisional))
        #if DEBUG
        if let confirmed = outcome.confirmed { Self.checkCommits.append(confirmed) }
        #endif
        let drop = min(samples.count, Int((outcome.advance * Self.sampleRate).rounded()))
        samples.removeFirst(drop)
    }

    #if DEBUG
    // MARK: Check hooks

    /// How long each pass took, in seconds, across sessions since the check last emptied it.
    static var checkPassTimes: [TimeInterval] = []
    /// Every confirmed segment sent, in order, across sessions since the check last emptied it.
    static var checkCommits: [String] = []
    /// How long the last pass over the whole session took, at the last release.
    static var checkLastPass: TimeInterval?
    #endif
}
