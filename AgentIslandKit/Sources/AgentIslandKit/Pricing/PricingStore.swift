import Foundation

/// Loads and saves the editable `pricing.json`.
///
/// The defaults ship inside the app. On first launch they are copied to
/// Application Support, where the Settings editor (or any text editor) can change them.
public enum PricingStore {
    public enum StoreError: Error, LocalizedError {
        case missingDefaults
        case invalid(String)

        public var errorDescription: String? {
            switch self {
            case .missingDefaults: return "The built-in pricing table is missing from the app bundle."
            case .invalid(let reason): return "The pricing file could not be read: \(reason)"
            }
        }
    }

    /// The pricing table bundled with the app.
    public static func bundledDefaults() throws -> PricingTable {
        guard let url = Bundle.module.url(forResource: "pricing", withExtension: "json") else {
            throw StoreError.missingDefaults
        }
        return try decode(Data(contentsOf: url))
    }

    public static func decode(_ data: Data) throws -> PricingTable {
        do {
            return try JSONDecoder().decode(PricingTable.self, from: data)
        } catch let DecodingError.dataCorrupted(context) {
            throw StoreError.invalid(context.debugDescription)
        } catch let DecodingError.keyNotFound(key, _) {
            throw StoreError.invalid("missing \"\(key.stringValue)\"")
        } catch let DecodingError.typeMismatch(_, context) {
            throw StoreError.invalid(context.debugDescription)
        } catch {
            throw StoreError.invalid(error.localizedDescription)
        }
    }

    public static func encode(_ table: PricingTable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(table)
    }

    /// Loads the user's table, creating it from the defaults if it does not exist.
    /// A damaged file is kept aside as `pricing.invalid.json` and replaced by the defaults.
    public static func loadOrCreate(at url: URL) throws -> PricingTable {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            do {
                return try decode(Data(contentsOf: url))
            } catch {
                let backup = url.deletingLastPathComponent().appendingPathComponent("pricing.invalid.json")
                try? fm.removeItem(at: backup)
                try? fm.moveItem(at: url, to: backup)
            }
        }
        let defaults = try bundledDefaults()
        try save(defaults, to: url)
        return defaults
    }

    public static func save(_ table: PricingTable, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(table).write(to: url, options: .atomic)
    }
}
