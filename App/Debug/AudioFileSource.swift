#if DEBUG
import AVFoundation
import ZtickiesCore

/// Dictation audio from a file, for the dictation check: never the microphone.
/// Reads the file in the engine's format and feeds it faster than real time, then any silence asked for,
/// then calls `onDone`. `silent(seconds:)` is the same with no file: only zeros.
@MainActor
final class AudioFileSource: AudioSource {
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onLoudness: ((Double) -> Void)?
    var onInterrupted: (() -> Void)?
    /// Every buffer, silence included, has been passed on.
    var onDone: (() -> Void)?

    private let url: URL?
    private let silence: TimeInterval
    /// The file this many times end to end.
    private let times: Int
    /// Every buffer at once, with no pause: a backlog.
    private let atOnce: Bool
    /// Seconds of audio passed on so far.
    private(set) var fedSeconds: TimeInterval = 0
    private var feeding: Task<Void, Never>?
    private var started = false
    private(set) var isDone = false

    /// How much audio each step passes on, and how long it waits between steps: five times real time.
    private static let step: TimeInterval = 0.1
    private static let pause: Duration = .milliseconds(20)

    init(url: URL, silenceAfter silence: TimeInterval = 0, times: Int = 1, atOnce: Bool = false) {
        self.url = url
        self.silence = silence
        self.times = max(1, times)
        self.atOnce = atOnce
    }

    private init(silence: TimeInterval) {
        url = nil
        self.silence = silence
        times = 1
        atOnce = false
    }

    static func silent(seconds: TimeInterval = 2) -> AudioFileSource { AudioFileSource(silence: seconds) }

    func start() throws {
        if let url { _ = try AVAudioFile(forReading: url) }
        started = true
    }

    func deliver(in format: AVAudioFormat) {
        guard started, feeding == nil else { return }
        let buffers: [(AVAudioPCMBuffer, Double)]
        do { buffers = try read(in: format) } catch { onInterrupted?(); return }
        feeding = Task { [weak self] in
            for (buffer, level) in buffers {
                guard let self, !Task.isCancelled else { return }
                onLoudness?(level)
                onBuffer?(buffer)
                fedSeconds += Double(buffer.frameLength) / buffer.format.sampleRate
                if !atOnce { try? await Task.sleep(for: Self.pause) }
            }
            guard let self, !Task.isCancelled else { return }
            onLoudness?(0)
            isDone = true
            onDone?()
        }
    }

    func stop() {
        feeding?.cancel()
        started = false
    }

    /// The file's audio, then the silence, in steps of `step` seconds, each with its level.
    private func read(in format: AVAudioFormat) throws -> [(AVAudioPCMBuffer, Double)] {
        var buffers: [(AVAudioPCMBuffer, Double)] = []
        for _ in 0..<(url == nil ? 0 : times) {
            guard let url else { break }
            let file = try AVAudioFile(forReading: url)
            let frames = AVAudioFrameCount(file.processingFormat.sampleRate * Self.step)
            guard let converter = FormatConverter(from: file.processingFormat, to: format) else { return [] }
            while file.framePosition < file.length {
                guard let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { break }
                try file.read(into: chunk, frameCount: frames)
                guard chunk.frameLength > 0 else { break }
                if let converted = converter.convert(chunk) {
                    buffers.append((converted, MicrophoneCapture.level(of: chunk)))
                }
            }
        }
        let frames = AVAudioFrameCount(format.sampleRate * Self.step)
        for _ in 0..<Int((silence / Self.step).rounded()) {
            // A new buffer's memory starts as zeros: silence.
            guard let zeros = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { break }
            zeros.frameLength = frames
            for buffer in UnsafeMutableAudioBufferListPointer(zeros.mutableAudioBufferList) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            buffers.append((zeros, 0))
        }
        return buffers
    }
}

/// The fixture played in real time through an `AVAudioPlayerNode` whose mixer is silent, captured by the very
/// tap, conversion and loudness code the microphone uses (orchestrator's ruling 6). Nothing is heard, and
/// the microphone is never opened.
@MainActor
final class PlayedFileSource: AudioSource {
    var onBuffer: ((AVAudioPCMBuffer) -> Void)? {
        get { capture.onBuffer }
        set { capture.onBuffer = newValue }
    }
    var onLoudness: ((Double) -> Void)? {
        get { capture.onLoudness }
        set { capture.onLoudness = newValue }
    }
    var onInterrupted: (() -> Void)? {
        get { capture.onInterrupted }
        set { capture.onInterrupted = newValue }
    }
    /// The player has played the whole file.
    var onDone: (() -> Void)?
    private(set) var isDone = false

    private let file: AVAudioFile
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let capture: MicrophoneCapture

    init(url: URL) throws {
        file = try AVAudioFile(forReading: url)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
        // Played to no one: the check must not make a sound on the owner's Mac.
        engine.mainMixerNode.outputVolume = 0
        capture = MicrophoneCapture(node: player, engine: engine)
    }

    func start() throws {
        try capture.start()
        player.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                self?.isDone = true
                self?.onDone?()
            }
        }
        player.play()
    }

    func deliver(in format: AVAudioFormat) { capture.deliver(in: format) }

    func stop() {
        player.stop()
        capture.stop()
    }
}
#endif
