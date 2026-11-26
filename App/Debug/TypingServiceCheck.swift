#if DEBUG
import AppKit
import ZtickiesCore

/// Uses the real embedded service. Insertion is limited to the separate disposable receiver.
enum TypingServiceCheck {
    private static let flag = "ZtickiesTypingServiceCheck"
    private static var requested: String? { UserDefaults.standard.string(forKey: flag) }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard requested != nil else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TypingService-\(UUID())")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        try store.load()
        return store
    }

    static func runIfRequested() {
        guard let requested else { return }
        Task { @MainActor in
            guard let authorized = await OtherAppDictation.authorization() else { fail("embedded service did not answer") }
            switch requested {
            case "probe":
                finish("embedded service answered without requesting Accessibility")
            case "grant":
                await OtherAppDictation.offerAccess()
                finish("displayed the first-use explanation if access was needed")
            case "insert", "read-only", "plain", "no-field", "denied":
                guard authorized == (requested != "denied") else { fail("unexpected Accessibility status: \(authorized)") }
                guard let receiver = NSWorkspace.shared.frontmostApplication,
                      receiver.bundleIdentifier == "org.example.ztickies-typing-receiver",
                      receiver.bundleURL?.lastPathComponent == "ZtickiesTypingReceiver.app" else {
                    fail("disposable receiver is not in front")
                }
                let text = "mint lantern • café\nThe second line keeps the clipboard unchanged."
                let target = await OtherAppDictation.capture(in: receiver)
                let delivered = await target?.insert(text) ?? false
                guard delivered == (requested == "insert" || requested == "plain") else {
                    fail("the service returned \(delivered) in \(requested) mode")
                }
                finish("checked \(requested) against the disposable receiver")
            default:
                fail("unknown check mode")
            }
        }
    }

    private static func finish(_ message: String) {
        print("\(flag) PASS \(message)")
        NSApp.terminate(nil)
    }

    private static func fail(_ message: String) -> Never {
        print("\(flag) FAIL \(message)")
        exit(EXIT_FAILURE)
    }
}
#endif
