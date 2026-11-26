import Foundation

/// Coalesces only unsaved changes. Failures stay pending until a later edit or explicit retry.
@MainActor
public final class Autosaver {
    /// How long the typing must pause before a waiting save is written.
    public static let debounce: Duration = .milliseconds(400)

    /// Waits until the given moment, and throws if the wait is cancelled.
    public typealias Sleep = @Sendable (ContinuousClock.Instant) async throws -> Void

    private let store: NoteStore
    private let sleep: Sleep
    private var pending: [UUID: Note] = [:]
    /// Readable by the tests, so they can wait for the save itself instead of watching the clock.
    private(set) var task: Task<Void, Never>?
    public var onError: ((any Error) -> Void)?
    public var pendingCount: Int { pending.count }

    /// `sleep` is replaced only by tests: they decide when the pause is over, so a busy Mac cannot
    /// make a timing test fail. The app always uses the real clock.
    public init(store: NoteStore, sleep: @escaping Sleep = { try await ContinuousClock().sleep(until: $0) }) {
        self.store = store
        self.sleep = sleep
    }

    public func schedule(_ note: Note) {
        pending[note.id] = note
        task?.cancel()
        let deadline = ContinuousClock.now.advanced(by: Self.debounce)
        let sleep = self.sleep
        task = Task { @MainActor [weak self] in
            do { try await sleep(deadline) }
            catch { return }
            guard let self else { return }
            do { try flush() }
            catch { onError?(error) }
        }
    }

    /// Forgets one sticky's waiting save: a new sticky emptied again before it was ever written.
    public func cancel(_ id: UUID) {
        pending.removeValue(forKey: id)
        if pending.isEmpty { task?.cancel(); task = nil }
    }

    public func flush() throws {
        task?.cancel()
        task = nil
        var firstError: (any Error)?
        for id in pending.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let note = pending[id] else { continue }
            do {
                try store.save(note)
                // A change observer may synchronously queue a newer edit while save announces success.
                if pending[id] == note { pending.removeValue(forKey: id) }
            } catch { if firstError == nil { firstError = error } }
        }
        if let firstError { throw firstError }
    }
}
