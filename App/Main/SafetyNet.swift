import AppKit
import ZtickiesCore

/// Check deleted boards and the calendar at launch and hourly. Done expiry and automatic backups run once per day.
final class SafetyNet {
    private static let interval: TimeInterval = 3600

    private let store: NoteStore
    /// Writes what is still waiting to be saved, so the copy holds the newest text.
    private let flush: () -> Bool
    /// An overdue sticky can stay while its editor is open.
    private let protectedDoneNote: () -> UUID?
    private var timer: Timer?
    private var copying = false
    private var lastDoneCheck: String?
    private var deferredDoneNote: UUID?
    var onDoneExpired: (([UUID]) -> Void)?

    init(store: NoteStore, protectedDoneNote: @escaping () -> UUID?, flush: @escaping () -> Bool) {
        self.store = store
        self.protectedDoneNote = protectedDoneNote
        self.flush = flush
    }

    var status: BackupManager.Status { BackupManager(layout: store.layout).status() }

    func start() {
        run()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.run() }
        }
        timer.tolerance = Self.interval / 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// - force: "Back up now": today's copy is made again even if it exists.
    /// - done: called on the main thread with the reason, if the copy failed.
    func run(force: Bool = false, now: Date = Date(), done: (@MainActor (String?) -> Void)? = nil) {
        store.purgeDeletedBoards(now: now)
        let saved = flush()
        // One copy at a time. A second request while one runs is answered when asked again.
        guard !copying else { done?(nil); return }
        if saved { expireDone(now: now) }
        copying = true
        let manager = BackupManager(layout: store.layout)
        // Only this copy runs away from the main thread: it reads Notes and writes inside Backups.
        Task.detached(priority: .utility) { [weak self] in
            let failure: String?
            do {
                try manager.backUp(now: now, force: force)
                failure = nil
            } catch { failure = error.localizedDescription }
            await MainActor.run {
                self?.copying = false
                done?(failure)
            }
        }
    }

    private func expireDone(now: Date) {
        let day = DayStamp.string(for: now)
        let protected = protectedDoneNote()
        let retention = Preferences.doneRetention
        if day == lastDoneCheck {
            guard let deferred = deferredDoneNote, deferred != protected else { return }
            deferredDoneNote = nil
            if store.retryExpiredDone(deferred, retention: retention, now: now) { onDoneExpired?([deferred]) }
            return
        }
        lastDoneCheck = day
        if let protected, let cutoff = retention.cutoff(asOf: now),
           let doneAt = store.notes[protected]?.details.doneAt, doneAt <= cutoff {
            deferredDoneNote = protected
        } else {
            deferredDoneNote = nil
        }
        let expired = store.purgeExpiredDone(retention, now: now, excluding: protected)
        if !expired.isEmpty { onDoneExpired?(expired) }
    }
}
