#if DEBUG
import AppKit
import Darwin
import QuartzCore

/// Photographs the main thread's call stack from another thread while a run-loop turn runs long.
nonisolated enum StallWatch {
    nonisolated(unsafe) static var turnStart: UInt64 = 0
    nonisolated(unsafe) static var mainPort: thread_t = 0
    nonisolated(unsafe) static var started = false
    nonisolated(unsafe) static var captures: [(turn: UInt64, at: UInt64, frames: [UInt])] = []
    static let lock = NSLock()
    static let depth = 48

    static func start() {
        guard !started else { return }
        started = true
        mainPort = mach_thread_self()
        Thread.detachNewThread {
            let buffer = UnsafeMutablePointer<UInt>.allocate(capacity: depth)
            var turn: UInt64 = 0
            var taken = 0
            while true {
                usleep(1000)
                let start = turnStart
                guard start != 0 else { continue }
                if start != turn { turn = start; taken = 0 }
                let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                guard taken < 6, now > start, now - start > 8_000_000 + UInt64(taken) * 12_000_000 else { continue }
                let count = backtrace(into: buffer)
                taken += 1
                let frames = Array(UnsafeBufferPointer(start: buffer, count: count))
                lock.lock(); captures.append((start, now, frames)); lock.unlock()
            }
        }
    }

    /// No allocation between suspend and resume: the main thread may hold the allocator's lock.
    private static func backtrace(into buffer: UnsafeMutablePointer<UInt>) -> Int {
        guard thread_suspend(mainPort) == KERN_SUCCESS else { return 0 }
        defer { thread_resume(mainPort) }
        var state = arm_thread_state64_t()
        var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(mainPort, ARM_THREAD_STATE64, $0, &size) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        var count = 0
        buffer[count] = UInt(state.__pc); count += 1
        buffer[count] = UInt(state.__lr); count += 1
        var fp = UInt(state.__fp)
        var pair: (UInt, UInt) = (0, 0)
        while fp != 0, fp % 8 == 0, count < depth {
            var read: vm_size_t = 0
            let ok = withUnsafeMutablePointer(to: &pair) {
                vm_read_overwrite(mach_task_self_, vm_address_t(fp), 16, vm_address_t(UInt(bitPattern: $0)), &read)
            }
            guard ok == KERN_SUCCESS, read == 16, pair.0 > fp || pair.0 == 0 else { break }
            buffer[count] = pair.1 & 0x0000_007F_FFFF_FFFF; count += 1
            fp = pair.0
        }
        return count
    }

    static func describe(_ address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let name = info.dli_sname else { return String(address, radix: 16) }
        return String(cString: name)
    }
}

/// TEMPORARY (final review): finds what the main thread was doing when the frame meter saw a gap.
/// Switched on with `-ZtickiesStallTrace YES`. Not for commit.
@MainActor
enum StallTrace {
    static let enabled = UserDefaults.standard.bool(forKey: "ZtickiesStallTrace")
    private static var origin: CFTimeInterval = 0
    private static var lines: [String] = []
    private static var counts: [String: Int] = [:]
    private static var observer: CFRunLoopObserver?
    private static var wake: CFTimeInterval = 0
    private static var marksInSpan: [String] = []
    private static var originNanos: UInt64 = 0
    private static var total = 0.0, mid = 0.0
    private static var spans = 0, midSpans = 0

    static func begin() {
        guard enabled else { return }
        origin = CACurrentMediaTime()
        total = 0; mid = 0; spans = 0; midSpans = 0
        lines = []
        counts = [:]
        marksInSpan = []
        wake = origin
        StallWatch.lock.lock(); StallWatch.captures = []; StallWatch.lock.unlock()
        StallWatch.start()
        StallWatch.turnStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        originNanos = StallWatch.turnStart
        guard observer == nil else { return }
        let activities: CFRunLoopActivity = [.afterWaiting, .beforeWaiting]
        observer = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, 0) { _, activity in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                if activity == .afterWaiting { wake = now; StallWatch.turnStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); return }
                StallWatch.turnStart = 0
                let busy = now - wake
                if origin > 0 { total += busy; spans += 1; if wake - origin > 0.2, wake - origin < 0.8 { mid += busy; midSpans += 1 } }
                if origin > 0, busy > 0.0075 {
                    let what = counts.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: " ")
                    lines.append(String(format: "+%.0f busy %.1f ms [%@] %@", (wake - origin) * 1000, busy * 1000, what,
                                        marksInSpan.joined(separator: "; ")))
                }
                counts = [:]
                marksInSpan = []
                wake = now
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    static func count(_ name: String) {
        guard enabled, origin > 0 else { return }
        counts[name, default: 0] += 1
    }

    static func now() -> CFTimeInterval { CACurrentMediaTime() }

    static func mark(_ name: String, since start: CFTimeInterval? = nil) {
        guard enabled, origin > 0 else { return }
        let now = CACurrentMediaTime()
        if let start {
            marksInSpan.append(String(format: "%@ %.1fms@+%.0f", name, (now - start) * 1000, (start - origin) * 1000))
        } else {
            marksInSpan.append(String(format: "%@@+%.0f", name, (now - origin) * 1000))
        }
    }

    static func dump() {
        guard enabled, origin > 0 else { return }
        origin = 0
        lines.append(String(format: "SUMMARY main thread busy %.0f ms in %d turns; +200..800 ms: %.0f ms in %d turns (%.2f ms each)",
                            total * 1000, spans, mid * 1000, midSpans, midSpans > 0 ? mid * 1000 / Double(midSpans) : 0))
        StallWatch.lock.lock(); let captures = StallWatch.captures; StallWatch.lock.unlock()
        for capture in captures where capture.turn >= originNanos {
            let names = capture.frames.prefix(40).map(StallWatch.describe).joined(separator: " < ")
            lines.append(String(format: "STACK turn +%.0f, %.0f ms in: %@", Double(capture.turn - originNanos) / 1e6,
                                Double(capture.at - capture.turn) / 1e6, names))
        }
        for line in lines { FileHandle.standardError.write(Data("ZtickiesSpreadCheck TRACE \(line)\n".utf8)) }
        lines = []
    }
}
#endif
