import Darwin
import Foundation

/// The person's real home folder.
///
/// Inside the App Sandbox (the Mac App Store version), `NSHomeDirectory()` and
/// a leading `~` point at the app's own container. The agents keep their logs
/// in the real home folder, so it is read from the account record instead.
public enum UserHome {
    public static let path: String = {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            let path = String(cString: directory)
            if !path.isEmpty { return path }
        }
        return NSHomeDirectory()
    }()

    /// Expands a leading `~` to the real home folder.
    public static func expandingTilde(_ path: String, home: String = UserHome.path) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst() }
        return path
    }

    /// Shows the real home folder as `~`.
    public static func abbreviating(_ path: String, home: String = UserHome.path) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
