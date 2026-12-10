import Darwin
import Foundation

/// A running command-line agent.
public struct AgentProcess: Hashable, Sendable, Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let parentPID: Int32
    public let agent: AgentKind
    public let executablePath: String
    public let arguments: [String]
    public let workingDirectory: String?
    public let startedAt: Date?
    public let ttyName: String?

    public init(pid: Int32, parentPID: Int32, agent: AgentKind, executablePath: String, arguments: [String], workingDirectory: String?, startedAt: Date?, ttyName: String?) {
        self.pid = pid
        self.parentPID = parentPID
        self.agent = agent
        self.executablePath = executablePath
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.startedAt = startedAt
        self.ttyName = ttyName
    }

    /// A long-lived server process that hosts many sessions (for example
    /// `codex app-server`). Its folder says nothing about which session it runs.
    public var isServer: Bool {
        let serverWords: Set<String> = ["app-server", "exec-server", "mcp-server", "mcp", "proto", "daemon"]
        if arguments.dropFirst().contains(where: { serverWords.contains($0) }) { return true }
        return workingDirectory == nil || workingDirectory == "/"
    }
}

/// Lists running claude / codex / gemini processes using libproc.
/// Works for the current user's processes without any special permission.
public enum ProcessScanner {
    /// Returns nil if the process table could not be read at all.
    public static func scan() -> [AgentProcess]? {
        guard let pids = allProcessIDs() else { return nil }

        var result: [AgentProcess] = []
        let myPID = getpid()
        for pid in pids where pid > 0 && pid != myPID {
            guard let path = executablePath(of: pid) else { continue }
            let name = (path as NSString).lastPathComponent
            // Native installs run a file named after its version
            // (~/.local/share/claude/versions/2.1.339), so also check the
            // process name and the install folder.
            var agent = agentKind(forExecutable: name) ?? agentKind(forInstallPath: path)
            if agent == nil, let processName = processName(of: pid) {
                agent = agentKind(forExecutable: processName)
            }
            var arguments: [String] = []
            if agent == nil, ["node", "bun", "deno"].contains(name) {
                arguments = self.arguments(of: pid)
                if arguments.count > 1 {
                    agent = agentKind(forExecutable: (arguments[1] as NSString).lastPathComponent)
                }
            }
            guard let kind = agent else { continue }
            if arguments.isEmpty { arguments = self.arguments(of: pid) }
            let info = bsdInfo(of: pid)
            result.append(AgentProcess(
                pid: pid,
                parentPID: info?.parent ?? 0,
                agent: kind,
                executablePath: path,
                arguments: arguments,
                workingDirectory: workingDirectory(of: pid),
                startedAt: info?.started,
                ttyName: info?.tty
            ))
        }
        return result
    }

    /// Every process id, or nil if neither process list can be read.
    ///
    /// The App Sandbox blocks `proc_listallpids` but allows the sysctl process
    /// table, and the per-process calls below work in both.
    public static func allProcessIDs() -> [pid_t]? {
        let count = proc_listallpids(nil, 0)
        if count > 0 {
            var pids = [pid_t](repeating: 0, count: Int(count) + 64)
            let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
            if filled > 0 { return Array(pids.prefix(Int(filled))) }
        }
        return processTableIDs()
    }

    /// Process ids from the `KERN_PROC_ALL` sysctl table.
    public static func processTableIDs() -> [pid_t]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        let stride = MemoryLayout<kinfo_proc>.stride
        // Room for processes started between the two calls.
        var table = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        var bytes = table.count * stride
        let status = table.withUnsafeMutableBytes { sysctl(&mib, 4, $0.baseAddress, &bytes, nil, 0) }
        guard status == 0 else { return nil }
        let ids = table.prefix(bytes / stride).map(\.kp_proc.p_pid)
        return ids.isEmpty ? nil : ids
    }

    static func agentKind(forExecutable name: String) -> AgentKind? {
        AgentKind.allCases.first { $0.executableNames.contains(name) }
    }

    static func agentKind(forInstallPath path: String) -> AgentKind? {
        if path.contains("/claude/versions/") { return .claude }
        return nil
    }

    /// The short process name the kernel keeps (what `ps -o comm` shows).
    public static func processName(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        let length = buffer.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    public static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    public static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let result = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size)
        guard result == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw -> String in
            let bytes = raw.bindMemory(to: CChar.self)
            return String(cString: bytes.baseAddress!)
        }
        return path.isEmpty ? nil : path
    }

    public struct BSDInfo: Sendable {
        public var parent: Int32
        public var started: Date
        public var tty: String?
    }

    public static func bsdInfo(of pid: pid_t) -> BSDInfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let started = Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
        var tty: String?
        let device = info.e_tdev
        if device != UInt32.max, device != 0, let name = devname(dev_t(bitPattern: device), S_IFCHR) {
            let string = String(cString: name)
            if !string.isEmpty, string != "??" { tty = "/dev/" + string }
        }
        return BSDInfo(parent: Int32(bitPattern: info.pbi_ppid), started: started, tty: tty)
    }

    /// Process arguments via `KERN_PROCARGS2`.
    public static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        // Skip the executable path and the padding NULs after it.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var args: [String] = []
        var start = index
        while index < size, args.count < Int(argc) {
            if buffer[index] == 0 {
                args.append(String(decoding: buffer[start..<index], as: UTF8.self))
                start = index + 1
            }
            index += 1
        }
        return args
    }

    /// The chain of parent process ids, nearest first, stopping at launchd.
    public static func ancestors(of pid: pid_t, limit: Int = 24) -> [pid_t] {
        var chain: [pid_t] = []
        var current = pid
        for _ in 0..<limit {
            guard let parent = bsdInfo(of: current)?.parent, parent > 1, parent != current else { break }
            chain.append(parent)
            current = parent
        }
        return chain
    }
}
