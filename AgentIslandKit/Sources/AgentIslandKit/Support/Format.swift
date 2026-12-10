import Foundation

/// Shared number, money and time formatting.
public enum Format {
    /// "$0.00", "$4.21", "$1,204", "<$0.01".
    public static func cost(_ value: Double) -> String {
        if value > 0, value < 0.01 { return "<$0.01" }
        if value >= 1000 {
            return "$" + grouped(Int(value.rounded()))
        }
        return String(format: "$%.2f", value)
    }

    /// "980", "12.4K", "3.1M", "1.2B".
    public static func tokens(_ count: Int) -> String {
        let value = Double(count)
        switch count {
        case ..<1000: return "\(count)"
        case ..<10_000: return String(format: "%.1fK", value / 1000)
        case ..<1_000_000: return String(format: "%.0fK", value / 1000)
        case ..<10_000_000: return String(format: "%.1fM", value / 1_000_000)
        case ..<1_000_000_000: return String(format: "%.0fM", value / 1_000_000)
        default: return String(format: "%.1fB", value / 1_000_000_000)
        }
    }

    /// 1,234,567
    public static func grouped(_ count: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: NSNumber(value: count)) ?? "\(count)"
    }

    /// "12s", "4m 12s", "1h 8m", "3d 2h".
    public static func duration(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.down)))
        let days = total / 86_400
        let hours = (total % 86_400) / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if days > 0 { return hours > 0 ? "\(days)d \(hours)h" : "\(days)d" }
        if hours > 0 { return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h" }
        if minutes > 0 { return seconds > 0 && minutes < 10 ? "\(minutes)m \(seconds)s" : "\(minutes)m" }
        return "\(seconds)s"
    }

    /// Compact clock for live timers: "0:42", "4:12", "1:08:03".
    public static func clock(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// "just now", "4m ago", "3h ago", "2d ago".
    public static func ago(_ date: Date?, now: Date) -> String {
        guard let date else { return "—" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 45 { return "just now" }
        return duration(seconds).split(separator: " ").first.map { "\($0) ago" } ?? "just now"
    }

    /// Path with the home folder shown as "~".
    public static func abbreviatedPath(_ path: String?) -> String {
        guard let path, !path.isEmpty else { return "—" }
        return (path as NSString).abbreviatingWithTildeInPath
    }
}
