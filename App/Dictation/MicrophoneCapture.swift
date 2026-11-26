import AVFoundation
import ZtickiesCore

/// Where a dictation's audio comes from: the microphone, or in a Debug check a file. Buffers arrive on the
/// main actor. Until `deliver(in:)` names the engine's format they are held, so the first word is kept while
/// the engine still prepares; from then on each one is converted and passed to `onBuffer`.
///
/// A protocol for the same reason as `SpeechEngine`: the dictation check must swap the microphone for a file
/// and still drive the same controller (docs/DECISIONS.md, v2 dictation).
@MainActor
protocol AudioSource: AnyObject {
    var onBuffer: ((AVAudioPCMBuffer) -> Void)? { get set }
    /// The level of the latest audio, 0 to 1 (`Loudness.level`), before any smoothing.
    var onLoudness: ((Double) -> Void)? { get set }
    /// The audio stopped by itself (an audio device came or went): the session ends at once.
    var onInterrupted: (() -> Void)? { get set }
    func start() throws
    func deliver(in format: AVAudioFormat)
    /// Stops listening. Audio already held is still delivered once the format is named.
    func stop()
}

enum AudioSourceError: Error {
    /// The node has no audio to give: no microphone, or no input device chosen.
    case noInput
}

/// One buffer copied off the audio thread, with its level. Only the receiver touches the copy afterwards,
/// which is what makes handing it across threads safe.
nonisolated struct AudioChunk: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
    let level: Double
}

/// The microphone: access, the tap on an audio node, conversion to the engine's format, and loudness.
///
/// It taps a node it is given (orchestrator's ruling 6): the microphone's input node for real, a player node
/// in the dictation check, so the check runs exactly this tap, conversion and loudness code without opening
/// the microphone.
///
/// The tap is the one place in Ztickies that runs off the main actor (docs/DECISIONS.md, v2 dictation): Core
/// Audio calls it on its own real-time thread. It is made in a `nonisolated` function as a `@Sendable` closure
/// and touches no main-actor state; it copies the buffer, measures it, and yields into a continuation.
@MainActor
final class MicrophoneCapture: AudioSource {
    // MARK: Access

    static var status: DictationFlow.Microphone {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    /// Shows the Mac's microphone prompt. Only ever called at the first dictation (DictationFlow).
    static func request() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    /// System Settings, Privacy & Security, Microphone.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!

    /// The real microphone. This is the only place Ztickies touches an input node.
    static func microphone() -> MicrophoneCapture {
        #if DEBUG
        inputNodeUses += 1
        #endif
        let engine = AVAudioEngine()
        return MicrophoneCapture(node: engine.inputNode, engine: engine)
    }

    #if DEBUG
    /// How many times the microphone's input node was asked for. The dictation check needs it to stay 0.
    private(set) static var inputNodeUses = 0
    #endif

    // MARK: Capture

    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onLoudness: ((Double) -> Void)?
    var onInterrupted: (() -> Void)?

    private let node: AVAudioNode
    private let engine: AVAudioEngine
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var reader: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var target: AVAudioFormat?
    private var converter: FormatConverter?
    private var held: [AVAudioPCMBuffer] = []
    private var tapped = false

    init(node: AVAudioNode, engine: AVAudioEngine) {
        self.node = node
        self.engine = engine
    }

    func start() throws {
        guard !tapped else { return }
        let format = node.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw AudioSourceError.noInput }
        let (chunks, continuation) = AsyncStream.makeStream(of: AudioChunk.self, bufferingPolicy: .unbounded)
        self.continuation = continuation
        node.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(into: continuation))
        tapped = true
        // A new or removed microphone, or another output, changes the engine's setup and stops it.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onInterrupted?() }
        }
        reader = Task { [weak self] in
            for await chunk in chunks { self?.receive(chunk) }
        }
        if !engine.isRunning {
            engine.prepare()
            do { try engine.start() } catch { stop(); throw error }
        }
    }

    func deliver(in format: AVAudioFormat) {
        target = format
        let waiting = held
        held.removeAll()
        waiting.forEach(pass)
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard tapped else { return }
        tapped = false
        node.removeTap(onBus: 0)
        engine.stop()
        // The reader still hands on what the tap already gave, then ends.
        continuation?.finish()
        continuation = nil
    }

    private func receive(_ chunk: AudioChunk) {
        onLoudness?(chunk.level)
        if target == nil { held.append(chunk.buffer) } else { pass(chunk.buffer) }
    }

    private func pass(_ buffer: AVAudioPCMBuffer) {
        guard let target else { return }
        if converter == nil || converter?.input != buffer.format {
            converter = FormatConverter(from: buffer.format, to: target)
        }
        guard let converted = converter?.convert(buffer) else { return }
        onBuffer?(converted)
    }

    /// Runs on Core Audio's thread. Made here, outside the main actor, so the closure carries no main-actor
    /// isolation: a main-actor closure called on that thread stops the app under Swift 6.
    nonisolated private static func tap(into continuation: AsyncStream<AudioChunk>.Continuation) -> AVAudioNodeTapBlock {
        { @Sendable buffer, _ in
            guard let copy = copied(buffer) else { return }
            continuation.yield(AudioChunk(buffer: copy, level: level(of: buffer)))
        }
    }

    /// The tap's buffer is reused by Core Audio after the tap returns, so its samples are copied out.
    nonisolated static func copied(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        copy.frameLength = buffer.frameLength
        let from = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (source, destination) in zip(from, to) {
            guard let data = source.mData, let into = destination.mData else { continue }
            let bytes = min(source.mDataByteSize, destination.mDataByteSize)
            memcpy(into, data, Int(bytes))
        }
        return copy
    }

    /// The first channel's loudness; 0 for a buffer that is not floating point.
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0] else { return 0 }
        return Loudness.level(rms: Loudness.rms(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))))
    }
}

/// Converts buffers from one audio format to another, keeping the converter's state from buffer to buffer.
@MainActor
final class FormatConverter {
    let input: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter?

    init?(from input: AVAudioFormat, to output: AVAudioFormat) {
        self.input = input
        self.output = output
        if input == output {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: input, to: output) else { return nil }
            self.converter = converter
        }
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let ratio = output.sampleRate / input.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, inputStatus in
            if given {
                // More is coming in the next buffer: the converter keeps what it has not used yet.
                inputStatus.pointee = .noDataNow
                return nil
            }
            given = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, converted.frameLength > 0 else { return nil }
        return converted
    }
}
