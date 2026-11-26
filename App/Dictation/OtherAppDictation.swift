import AppKit

/// The app stays sandboxed. Only the private typing service can ask macOS about another app's focused element.
@MainActor
enum OtherAppDictation {
    static let explanation = "Ztickies needs Accessibility access to insert your dictation at the text cursor in other apps."

    final class Target {
        private let app: NSRunningApplication
        private let connection: NSXPCConnection

        fileprivate init(app: NSRunningApplication, connection: NSXPCConnection) {
            self.app = app
            self.connection = connection
        }

        isolated deinit { connection.invalidate() }

        fileprivate func prepare() async -> Bool {
            await call(on: connection) { $0.prepare(process: app.processIdentifier, reply: $1) } == true
        }

        func insert(_ text: String) async -> Bool {
            guard !app.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return false }
            return await call(on: connection) { $0.insert(text, reply: $1) } == true
        }
    }

    static func capture(in app: NSRunningApplication?) async -> Target? {
        guard !Task.isCancelled, let app, !app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
              let connection = connect() else { return nil }
        let target = Target(app: app, connection: connection)
        return await target.prepare() && !Task.isCancelled ? target : nil
    }

    static func offerAccess() async {
        guard !Preferences.typingAccessOffered, let trusted = await authorization(),
              !Preferences.typingAccessOffered else { return }
        Preferences.typingAccessOffered = true
        guard !trusted else { return }

        let alert = NSAlert()
        alert.messageText = "Dictate into other apps"
        alert.informativeText = explanation
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        _ = await access(prompt: true)
    }

    static func authorization() async -> Bool? { await access(prompt: false) }

    private static func access(prompt: Bool) async -> Bool? {
        guard let connection = connect() else { return nil }
        defer { connection.invalidate() }
        return await call(on: connection) { $0.checkAccess(prompt: prompt, reply: $1) }
    }

    private static func connect() -> NSXPCConnection? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        let connection = NSXPCConnection(serviceName: bundleID + ".typing")
        connection.remoteObjectInterface = NSXPCInterface(with: ZtickiesTypingService.self)
        connection.resume()
        return connection
    }

    private static func call(on connection: NSXPCConnection,
                             _ request: (any ZtickiesTypingService, @escaping @Sendable (Bool) -> Void) -> Void) async -> Bool? {
        await withCheckedContinuation { continuation in
            // XPC runs the request's reply or error handler exactly once.
            let remote = connection.remoteObjectProxyWithErrorHandler { _ in continuation.resume(returning: nil) }
            guard let service = remote as? any ZtickiesTypingService else {
                continuation.resume(returning: nil)
                return
            }
            request(service) { continuation.resume(returning: $0) }
        }
    }
}
