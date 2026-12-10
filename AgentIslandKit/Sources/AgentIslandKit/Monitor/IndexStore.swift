import Foundation

/// Saves parsed session state and per-file read offsets between launches.
///
/// This is what makes reading incremental across restarts: on the next launch
/// each log is read only from its saved offset. The file is a cache; if it is
/// missing or from another version, logs are simply read again.
public enum IndexStore {
    public static let schemaVersion = 3

    public struct IndexFile: Codable {
        public var schemaVersion: Int
        public var savedAt: Date
        public var records: [SessionRecord]
        public var cursors: [String: FileCursor]

        public init(records: [SessionRecord], cursors: [String: FileCursor]) {
            self.schemaVersion = IndexStore.schemaVersion
            self.savedAt = Date()
            self.records = records
            self.cursors = cursors
        }
    }

    public static func load(from url: URL) -> IndexFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = PropertyListDecoder()
        guard let index = try? decoder.decode(IndexFile.self, from: data),
              index.schemaVersion == schemaVersion
        else { return nil }
        return index
    }

    @discardableResult
    public static func save(_ index: IndexFile, to url: URL) -> Bool {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(index) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
