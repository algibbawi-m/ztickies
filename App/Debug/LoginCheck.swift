#if DEBUG
import AppKit
import ServiceManagement
import ZtickiesCore

/// Does "Launch at login" work for this build, inside its sandbox? (owner, Nov 17)
/// Run with `-ZtickiesLoginCheck YES`, and only with the owner's yes: this is the one check that changes
/// something on the Mac outside the app. It adds this Debug build to the Mac's login items and takes it out
/// again at once. The Mac may show its own "Login Item Added" notice.
/// A build that is already a login item is left as it is, and only reported.
/// It asks the Mac's service directly, not the pretend login item the other checks use.
/// Not covered: that Ztickies really starts at the next login, and the Release build.
@MainActor
enum LoginCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesLoginCheck") }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Login-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        report("isolated fixture ready: no stickies; the owner's notes untouched")
        return store
    }

    static func runIfRequested() {
        guard isRequested else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let service = SMAppService.mainApp
            let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
            report("sandbox=\(sandboxed) status before: \(name(service.status))")
            if service.status == .enabled {
                report("PASS this build is already a login item; nothing was changed")
                NSApp.terminate(nil)
                return
            }
            var registered = false
            do {
                try service.register()
                registered = service.status == .enabled
                report("after register: \(name(service.status))")
            } catch { report("register refused: \(error.localizedDescription)") }
            // Taken out again whatever happened, so the Mac is left as it was found.
            var removed = false
            do {
                try await service.unregister()
                removed = service.status != .enabled
                report("after unregister: \(name(service.status))")
            } catch {
                removed = service.status != .enabled
                report("unregister refused: \(error.localizedDescription); status \(name(service.status))")
            }
            if registered && removed {
                report("PASS the Mac took this build as a login item and gave it up again; a real login remains manual")
            } else {
                report("FAIL registered \(registered), removed \(removed)")
            }
            NSApp.terminate(nil)
        }
    }

    private static func name(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: "not registered"
        case .enabled: "enabled"
        case .requiresApproval: "requires approval"
        case .notFound: "not found"
        @unknown default: "unknown"
        }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesLoginCheck \(line)\n".utf8)) }
}
#endif
