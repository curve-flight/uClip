import CryptoKit
import Foundation

public enum ContentAnalyzer {
    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    private static let exactDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let formatterLock = NSLock()

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    /// Detects standalone HEX (#RGB, #RRGGBB, #RRGGBBAA) or rgb()/rgba() color strings.
    public static func parseColor(from rawText: String) -> RGBAValue? {
        guard rawText.count <= 48 else { return nil }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 40 else { return nil }

        if trimmed.hasPrefix("#") {
            let hex = String(trimmed.dropFirst())
            guard hex.allSatisfy(\.isHexDigit) else { return nil }
            switch hex.count {
            case 3:
                let c = Array(hex)
                return parse6Hex("\(c[0])\(c[0])\(c[1])\(c[1])\(c[2])\(c[2])", alpha: 1.0)
            case 6:
                return parse6Hex(hex, alpha: 1.0)
            case 8:
                guard let alphaByte = UInt8(hex.suffix(2), radix: 16) else { return nil }
                return parse6Hex(String(hex.prefix(6)), alpha: Double(alphaByte) / 255.0)
            default:
                return nil
            }
        }

        let lower = trimmed.lowercased()
        guard (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")), lower.hasSuffix(")"),
              let open = lower.firstIndex(of: "(") else {
            return nil
        }

        let inner = lower[lower.index(after: open)..<lower.index(before: lower.endIndex)]
        let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3 || parts.count == 4,
              let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2]),
              (0...255).contains(r), (0...255).contains(g), (0...255).contains(b) else {
            return nil
        }

        var alpha = 1.0
        if parts.count == 4 {
            guard let parsedA = Double(parts[3]), (0...1).contains(parsedA) else { return nil }
            alpha = parsedA
        }
        return RGBAValue(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: alpha)
    }

    private static func parse6Hex(_ hex: String, alpha: Double) -> RGBAValue? {
        guard let v = UInt32(hex, radix: 16) else { return nil }
        return RGBAValue(
            red: Double((v >> 16) & 0xFF) / 255.0,
            green: Double((v >> 8) & 0xFF) / 255.0,
            blue: Double(v & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    /// Detects if text is a single valid HTTP/HTTPS URL.
    public static func parseURL(from rawText: String) -> URL? {
        guard rawText.count <= 2048 else { return nil }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"),
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: trimmed),
              url.host != nil else {
            return nil
        }
        return url
    }

    public static func formatByteSize(_ bytes: Int) -> String {
        formatByteSize(Int64(bytes))
    }

    public static func formatByteSize(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024.0 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024.0 { return String(format: "%.1f MB", mb) }
        return String(format: "%.2f GB", mb / 1024.0)
    }

    public static func formatRelativeTime(_ date: Date, now: Date = Date()) -> String {
        let diff = max(0, now.timeIntervalSince(date))
        if diff < 45 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60)) 分钟前" }
        if diff < 86400 { return "\(Int(diff / 3600)) 小时前" }
        let days = Int(diff / 86400)
        if days == 1 { return "昨天" }
        if days < 7 { return "\(days) 天前" }
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return shortDateFormatter.string(from: date)
    }

    public static func formatExactTime(_ date: Date) -> String {
        formatterLock.lock()
        let formatted = exactDateFormatter.string(from: date)
        formatterLock.unlock()
        return "\(formatted)（\(formatRelativeTime(date))）"
    }
}
