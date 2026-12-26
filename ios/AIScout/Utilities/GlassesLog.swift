import Foundation

/// In-memory journal of what the app and the CY03 glasses exchanged:
/// raw BLE control frames (hex), connection events, Wi-Fi/hotspot steps
/// and sync results. Shown in Settings → «Журнал обмена с очками» so the
/// owner can share it from the phone when a hardware test fails
/// (docs/TEST-PLAN.md HW-*). Not persisted; no images, no personal data.
final class GlassesLog: ObservableObject, @unchecked Sendable {
    static let shared = GlassesLog()

    @Published private(set) var lines: [String] = []
    static let capacity = 500

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    /// Safe from any thread; the list itself is only touched on main.
    func add(_ text: String) {
        let line = "\(Self.clock.string(from: Date())) \(text)"
        let append = { [weak self] in
            guard let self else { return }
            self.lines.append(line)
            if self.lines.count > Self.capacity {
                self.lines.removeFirst(self.lines.count - Self.capacity)
            }
        }
        if Thread.isMainThread { append() } else { DispatchQueue.main.async(execute: append) }
    }

    func clear() {
        lines.removeAll()
    }

    var text: String {
        lines.joined(separator: "\n")
    }

    /// `AB 55 00 03 67 30 97` style dump, truncated for long values.
    static func hex(_ data: Data, limit: Int = 48) -> String {
        let head = data.prefix(limit).map { String(format: "%02X", $0) }.joined(separator: " ")
        return data.count > limit ? "\(head) … (\(data.count) B)" : head
    }
}
