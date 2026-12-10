import Foundation

/// Fast timestamp handling for log lines.
///
/// `ISO8601DateFormatter` is too slow for millions of lines, so RFC 3339
/// timestamps (`2026-12-09T20:59:26.123Z`, `...+02:00`) are parsed by hand.
public enum LogTime {
    @inline(__always)
    private static func digit(_ c: UInt8) -> Int? {
        c >= 48 && c <= 57 ? Int(c - 48) : nil
    }

    private static func number(_ bytes: UnsafeBufferPointer<UInt8>, _ from: Int, _ count: Int) -> Int? {
        guard from + count <= bytes.count else { return nil }
        var value = 0
        for i in from..<(from + count) {
            guard let d = digit(bytes[i]) else { return nil }
            value = value * 10 + d
        }
        return value
    }

    /// Days since 1970-01-01 for a proleptic Gregorian date.
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// Parses an RFC 3339 timestamp. Returns nil for anything else.
    public static func parse(_ string: String) -> Date? {
        var s = string
        return s.withUTF8 { bytes -> Date? in
            guard bytes.count >= 19,
                  let year = number(bytes, 0, 4), bytes[4] == 45,
                  let month = number(bytes, 5, 2), bytes[7] == 45,
                  let day = number(bytes, 8, 2), bytes[10] == 84 || bytes[10] == 32,
                  let hour = number(bytes, 11, 2), bytes[13] == 58,
                  let minute = number(bytes, 14, 2), bytes[16] == 58,
                  let second = number(bytes, 17, 2),
                  (1...12).contains(month), (1...31).contains(day)
            else { return nil }

            var index = 19
            var fraction = 0.0
            if index < bytes.count, bytes[index] == 46 {
                index += 1
                var scale = 0.1
                while index < bytes.count, let d = digit(bytes[index]) {
                    fraction += Double(d) * scale
                    scale /= 10
                    index += 1
                }
            }
            var offsetSeconds = 0
            if index < bytes.count {
                let sign = bytes[index]
                if sign == 90 || sign == 122 { // Z or z
                    offsetSeconds = 0
                } else if sign == 43 || sign == 45, let oh = number(bytes, index + 1, 2) {
                    var om = 0
                    if index + 3 < bytes.count, bytes[index + 3] == 58 {
                        om = number(bytes, index + 4, 2) ?? 0
                    } else {
                        om = number(bytes, index + 3, 2) ?? 0
                    }
                    offsetSeconds = (oh * 3600 + om * 60) * (sign == 45 ? -1 : 1)
                }
            }
            let days = daysFromCivil(year: year, month: month, day: day)
            let seconds = Double(days * 86_400 + hour * 3_600 + minute * 60 + second - offsetSeconds) + fraction
            return Date(timeIntervalSince1970: seconds)
        }
    }

    /// Parses numbers as seconds or milliseconds since 1970, and strings as RFC 3339.
    public static func parse(any value: Any?) -> Date? {
        switch value {
        case let string as String:
            if let date = parse(string) { return date }
            if let number = Double(string) { return fromEpoch(number) }
            return nil
        case let number as NSNumber:
            return fromEpoch(number.doubleValue)
        default:
            return nil
        }
    }

    private static func fromEpoch(_ value: Double) -> Date? {
        guard value > 0 else { return nil }
        // Values above ~year 5138 in seconds are milliseconds.
        return Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
    }

    /// Local calendar day, formatted `yyyy-MM-dd`.
    public static func dayKey(_ date: Date, timeZone: TimeZone = .current) -> String {
        var time = time_t(date.timeIntervalSince1970.rounded(.down))
        if timeZone == TimeZone.current {
            var parts = tm()
            localtime_r(&time, &parts)
            return format(year: Int(parts.tm_year) + 1900, month: Int(parts.tm_mon) + 1, day: Int(parts.tm_mday))
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return format(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    private static func format(year: Int, month: Int, day: Int) -> String {
        let m = month < 10 ? "0\(month)" : "\(month)"
        let d = day < 10 ? "0\(day)" : "\(day)"
        return "\(year)-\(m)-\(d)"
    }

    /// The start of a `yyyy-MM-dd` day in the current time zone.
    public static func date(fromDayKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
