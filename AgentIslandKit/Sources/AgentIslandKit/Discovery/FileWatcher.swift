import CoreServices
import Foundation

/// Watches folders with FSEvents and reports changed file paths.
public final class FileWatcher {
    private var stream: FSEventStreamRef?
    private let paths: [String]
    private let queue: DispatchQueue
    private let latency: CFTimeInterval
    fileprivate let handler: ([String]) -> Void

    public init(paths: [String], queue: DispatchQueue, latency: CFTimeInterval = 0.2, handler: @escaping ([String]) -> Void) {
        self.paths = paths
        self.queue = queue
        self.latency = latency
        self.handler = handler
    }

    deinit {
        stop()
    }

    public var isRunning: Bool { stream != nil }

    @discardableResult
    public func start() -> Bool {
        guard stream == nil, !paths.isEmpty else { return false }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
            let array = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            var changed: [String] = []
            changed.reserveCapacity(count)
            for index in 0..<CFArrayGetCount(array) {
                if let value = CFArrayGetValueAtIndex(array, index) {
                    let string = Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
                    changed.append(string)
                }
            }
            watcher.handler(changed)
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
        )
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else { return false }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }
        stream = created
        return true
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
