import Foundation

/// How the app was asked to run.
struct LaunchOptions {
    enum Mode: Equatable {
        /// Normal use.
        case normal
        /// Runs the golden path against generated logs in a temporary folder.
        case testMode
        /// Renders marketing screenshots with demo data into a folder, then quits.
        case screenshots(URL)
        /// Renders plain captures of each surface (for the website), then quits.
        case captures(URL)
        /// Hosting unit tests: start nothing.
        case unitTestHost
    }

    var mode: Mode
    /// Test mode: where to write the JSON report.
    var reportURL: URL?
    /// Test mode: quit when the run is finished (exit code 0 = passed).
    var exitWhenDone: Bool

    static func parse(arguments: [String] = CommandLine.arguments, environment: [String: String] = ProcessInfo.processInfo.environment) -> LaunchOptions {
        if environment["XCTestConfigurationFilePath"] != nil, !arguments.contains("--test-mode") {
            return LaunchOptions(mode: .unitTestHost, reportURL: nil, exitWhenDone: false)
        }
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        if let folder = value(after: "--screenshots") {
            let url = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true)
            return LaunchOptions(mode: .screenshots(url), reportURL: nil, exitWhenDone: true)
        }
        if let folder = value(after: "--captures") {
            let url = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true)
            return LaunchOptions(mode: .captures(url), reportURL: nil, exitWhenDone: true)
        }
        if arguments.contains("--test-mode") || environment["AGENT_ISLAND_TEST_MODE"] == "1" {
            let report = value(after: "--test-report").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            return LaunchOptions(mode: .testMode, reportURL: report, exitWhenDone: arguments.contains("--exit-when-done"))
        }
        return LaunchOptions(mode: .normal, reportURL: nil, exitWhenDone: false)
    }
}
