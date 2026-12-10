import Foundation

/// Fast, allocation-free scanning of one JSON object line.
///
/// Agent logs contain many large lines the app never needs (request dumps,
/// attachments). Reading only the top-level `"type"` first lets the parsers
/// skip those lines without building a full JSON object.
public enum JSONLineScanner {
    private static let quote = UInt8(ascii: "\"")
    private static let backslash = UInt8(ascii: "\\")
    private static let colon = UInt8(ascii: ":")
    private static let comma = UInt8(ascii: ",")
    private static let openBrace = UInt8(ascii: "{")
    private static let closeBrace = UInt8(ascii: "}")
    private static let openBracket = UInt8(ascii: "[")
    private static let closeBracket = UInt8(ascii: "]")

    @inline(__always)
    private static func isWhitespace(_ c: UInt8) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D
    }

    /// Returns the string value of `key` if it appears at the top level of the
    /// JSON object in `data`. Nested keys with the same name are ignored.
    public static func topLevelString(_ key: String, in data: Data) -> String? {
        let keyBytes = Array(key.utf8)
        return data.withUnsafeBytes { raw -> String? in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let n = raw.count
            var i = 0
            while i < n, isWhitespace(base[i]) { i += 1 }
            guard i < n, base[i] == openBrace else { return nil }
            i += 1
            var depth = 1
            var expectingKey = true

            while i < n {
                let c = base[i]
                if c == quote {
                    let start = i + 1
                    var j = start
                    var escaped = false
                    while j < n {
                        let cj = base[j]
                        if cj == backslash { escaped = true; j += 2; continue }
                        if cj == quote { break }
                        j += 1
                    }
                    guard j < n else { return nil }

                    if depth == 1 && expectingKey {
                        let length = j - start
                        let matches = !escaped && length == keyBytes.count && keyBytes.withUnsafeBufferPointer {
                            memcmp(base + start, $0.baseAddress!, length) == 0
                        }
                        i = j + 1
                        while i < n, base[i] != colon { i += 1 }
                        i += 1
                        while i < n, isWhitespace(base[i]) { i += 1 }
                        if matches {
                            guard i < n, base[i] == quote else { return nil }
                            let valueStart = i + 1
                            var k = valueStart
                            var valueEscaped = false
                            while k < n {
                                if base[k] == backslash { valueEscaped = true; k += 2; continue }
                                if base[k] == quote { break }
                                k += 1
                            }
                            guard k < n else { return nil }
                            if !valueEscaped {
                                return String(decoding: UnsafeBufferPointer(start: base + valueStart, count: k - valueStart), as: UTF8.self)
                            }
                            let literal = Data(bytes: base + valueStart - 1, count: k - valueStart + 2)
                            return (try? JSONSerialization.jsonObject(with: literal, options: [.fragmentsAllowed])) as? String
                        }
                        expectingKey = false
                        continue
                    }
                    i = j + 1
                    continue
                }
                switch c {
                case openBrace, openBracket:
                    depth += 1
                case closeBrace, closeBracket:
                    depth -= 1
                    if depth == 0 { return nil }
                case comma:
                    if depth == 1 { expectingKey = true }
                default:
                    break
                }
                i += 1
            }
            return nil
        }
    }

    /// Parses a full JSON object line.
    public static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any]
    }
}

// MARK: - Typed accessors for JSONSerialization output

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? {
        self[key] as? String
    }

    func int(_ key: String) -> Int {
        if let number = self[key] as? NSNumber { return number.intValue }
        if let string = self[key] as? String, let value = Int(string) { return value }
        return 0
    }

    func double(_ key: String) -> Double? {
        (self[key] as? NSNumber)?.doubleValue
    }

    func bool(_ key: String) -> Bool {
        (self[key] as? NSNumber)?.boolValue ?? false
    }

    func dict(_ key: String) -> [String: Any]? {
        self[key] as? [String: Any]
    }

    func array(_ key: String) -> [Any]? {
        self[key] as? [Any]
    }
}
