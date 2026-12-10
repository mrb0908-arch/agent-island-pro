import AgentIslandKit
import AppKit
import Foundation
import Observation

/// Folder access for the Mac App Store version.
///
/// That version runs in the App Sandbox, where macOS lets the app read only
/// the folders the person picks. Each pick is kept as a security-scoped
/// bookmark so it still works after a restart. The direct-download version is
/// not sandboxed: every folder counts as allowed and nothing is stored.
@MainActor
@Observable
final class FolderAccess {
    /// True inside the App Sandbox (the Mac App Store version).
    nonisolated static let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    let isSandboxed: Bool
    /// Folders the person allowed, as absolute paths.
    private(set) var allowedPaths: [String] = []

    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var scopedURLs: [String: URL] = [:]
    private static let key = "folderBookmarks"

    init(defaults: UserDefaults? = .standard, isSandboxed: Bool = FolderAccess.isSandboxed) {
        self.defaults = defaults
        self.isSandboxed = isSandboxed
    }

    /// Access for tests, screenshots and test mode: everything allowed, nothing saved.
    static func unrestricted() -> FolderAccess {
        FolderAccess(defaults: nil, isSandboxed: false)
    }

    /// Re-opens the folders allowed in earlier runs. Call once at launch,
    /// before the monitor starts reading.
    func restore() {
        guard isSandboxed, let defaults else { return }
        var stored = defaults.array(forKey: Self.key) as? [Data] ?? []
        var changed = false
        for (index, data) in stored.enumerated().reversed() {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) else {
                stored.remove(at: index)
                changed = true
                continue
            }
            guard url.startAccessingSecurityScopedResource() else { continue }
            scopedURLs[Self.realPath(of: url).path] = url
            if stale, let fresh = try? Self.realPath(of: url).bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                stored[index] = fresh
                changed = true
            }
        }
        if changed { defaults.set(stored, forKey: Self.key) }
        allowedPaths = scopedURLs.keys.sorted()
    }

    /// Keeps access to a folder the person just picked in an open panel.
    @discardableResult
    func remember(_ url: URL) -> Bool {
        guard isSandboxed else { return true }
        let url = Self.realPath(of: url.standardizedFileURL)
        guard scopedURLs[url.path] == nil else { return true }
        guard let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        _ = url.startAccessingSecurityScopedResource()
        scopedURLs[url.path] = url
        if let defaults {
            var stored = defaults.array(forKey: Self.key) as? [Data] ?? []
            stored.append(data)
            defaults.set(stored, forKey: Self.key)
        }
        allowedPaths = scopedURLs.keys.sorted()
        return true
    }

    /// Whether the app may read this path.
    func allows(_ path: String) -> Bool {
        guard isSandboxed else { return true }
        return Self.path(path, isInside: allowedPaths)
    }

    /// True when the App Store version still needs the person's OK to read
    /// the agents' folders in their home folder.
    var needsHomeAccess: Bool {
        isSandboxed && !allows(UserHome.path)
    }

    /// Inside the sandbox, the home folder comes back from an open panel (or a
    /// saved bookmark) as the app's own container folder, although the access
    /// macOS granted is for the real home folder. Maps it back.
    nonisolated static func realPath(of url: URL, containerHome: String = NSHomeDirectory(), realHome: String = UserHome.path) -> URL {
        guard containerHome != realHome, url.path == containerHome else { return url }
        return URL(fileURLWithPath: realHome, isDirectory: true)
    }

    nonisolated static func path(_ path: String, isInside folders: [String]) -> Bool {
        let path = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        return folders.contains { folder in
            let folder = folder.hasSuffix("/") && folder.count > 1 ? String(folder.dropLast()) : folder
            return path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
        }
    }

    // MARK: - Asking

    /// Shows an open panel at the home folder. Returns true when the person
    /// allowed it (or a folder inside it).
    @discardableResult
    func askForHomeFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: UserHome.path, isDirectory: true)
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Allow Access"
        panel.message = "Agent Island reads the session logs your agents keep in hidden folders here (.claude, .codex and .gemini). Click Allow Access to let it read your home folder. It never changes or uploads anything."
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return remember(url)
    }
}
