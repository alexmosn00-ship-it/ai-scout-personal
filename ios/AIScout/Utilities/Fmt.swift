import Foundation

/// Small formatting helpers for user-facing values (Russian locale).
enum Fmt {
    /// Russian-locale money, e.g. "12,50 €" (user-facing text is Russian).
    static func money(_ value: Double, currency: String = "EUR") -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.locale = Locale(identifier: "ru_RU")
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Compact percent, e.g. "240%". `value` is already in percent units.
    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }

    /// Short time, e.g. "14:05".
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
