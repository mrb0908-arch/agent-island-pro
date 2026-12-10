import Foundation

/// Where reading of one log file stopped.
public struct FileCursor: Codable, Hashable, Sendable {
    /// Inode of the file when it was read; a new inode means the file was replaced.
    public var inode: UInt64
    /// Byte offset just after the last complete line that was read.
    public var offset: UInt64
    /// File size when last checked.
    public var size: UInt64

    public init(inode: UInt64, offset: UInt64, size: UInt64) {
        self.inode = inode
        self.offset = offset
        self.size = size
    }
}

/// Reads only the bytes appended to a JSONL file since the last read.
///
/// Files are streamed in fixed-size chunks. A trailing line without a newline
/// is left for the next read, so a line that is still being written is never
/// parsed half-way. A file is read from the start again only if it was
/// replaced (new inode) or truncated.
public enum IncrementalFileReader {
    public struct Result: Sendable {
        public var cursor: FileCursor
        /// True if the file was replaced or truncated and reading restarted at 0.
        public var didReset: Bool
        public var linesRead: Int
        public var bytesRead: UInt64
    }

    public enum ReadError: Error {
        case unavailable(String)
    }

    public static func fileInfo(at path: String) -> (inode: UInt64, size: UInt64, modified: Date)? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        return (UInt64(info.st_ino), UInt64(info.st_size), modified)
    }

    /// Calls `body` once for every complete, non-empty line after `cursor`.
    public static func readNewLines(
        atPath path: String,
        cursor: FileCursor?,
        chunkSize: Int = 1 << 20,
        _ body: (Data) -> Void
    ) throws -> Result {
        guard let info = fileInfo(at: path) else { throw ReadError.unavailable(path) }

        var start: UInt64 = 0
        var reset = false
        if let cursor {
            if cursor.inode == info.inode, info.size >= cursor.offset {
                start = cursor.offset
            } else {
                reset = true
            }
        }
        if start == info.size {
            return Result(cursor: FileCursor(inode: info.inode, offset: start, size: info.size), didReset: reset, linesRead: 0, bytesRead: 0)
        }

        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw ReadError.unavailable(path) }
        defer { close(fd) }
        guard lseek(fd, off_t(start), SEEK_SET) >= 0 else { throw ReadError.unavailable(path) }

        var pending = Data()
        var consumed: UInt64 = 0
        var totalRead: UInt64 = 0
        var lines = 0
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        while true {
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, chunkSize) }
            if count < 0 {
                if errno == EINTR { continue }
                throw ReadError.unavailable(path)
            }
            if count == 0 { break }
            totalRead += UInt64(count)
            pending.append(buffer, count: count)

            var lineStart = pending.startIndex
            while let newline = pending[lineStart...].firstIndex(of: 0x0A) {
                if newline > lineStart {
                    body(pending[lineStart..<newline])
                    lines += 1
                }
                lineStart = pending.index(after: newline)
            }
            let used = lineStart - pending.startIndex
            consumed += UInt64(used)
            if used > 0 { pending.removeSubrange(pending.startIndex..<lineStart) }
        }

        let cursor = FileCursor(inode: info.inode, offset: start + consumed, size: start + totalRead)
        return Result(cursor: cursor, didReset: reset, linesRead: lines, bytesRead: totalRead)
    }
}
