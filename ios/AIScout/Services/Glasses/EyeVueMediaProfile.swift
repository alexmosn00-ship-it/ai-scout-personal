import Foundation

/// One photo listed by the glasses' Wi-Fi media server.
struct EyeVueMediaItem: Equatable, Sendable {
    /// Path as the glasses list it, e.g. "DCIM/100HUNTI/IMG_0001.JPG".
    var remoteName: String
    var sizeBytes: Int
    var timecode: Int

    var fileName: String { (remoteName as NSString).lastPathComponent }

    /// Stable identity across syncs (the glasses restart numbering after
    /// being emptied, so the name alone is not enough).
    var identity: String { "\(remoteName)|\(sizeBytes)|\(timecode)" }
}

/// How a glasses model family serves live video and media over its own
/// hotspot (docs/RESEARCH-CY03.md §2–§3, CyanBridge `EyevueMedia.kt`).
///
/// iPhones cannot join Wi-Fi Direct, so this app always uses the glasses'
/// own access point (DECISIONS D-01). Models whose project code contains
/// "T" (the owner's CY03 reports "TK8" per research) are the T-series:
/// `192.168.169.1`, RTSP at `/h264`, JSON file list. Other families use
/// `192.168.1.254`, an HTTP live trigger and an XML file list.
struct EyeVueMediaProfile: Equatable, Sendable {
    var baseIP: String
    var isTSeries: Bool

    /// Hotspot password shared by every EyeVue model.
    static let hotspotPassword = "12345678"

    static func forProject(_ project: String?) -> EyeVueMediaProfile {
        let code = (project ?? "").uppercased()
        if code.contains("SK") {
            return EyeVueMediaProfile(baseIP: "192.168.1.254", isTSeries: false)
        }
        if code.contains("T") {
            return EyeVueMediaProfile(baseIP: "192.168.169.1", isTSeries: true)
        }
        // Unknown family: the generic hotspot address (P2P variants are
        // unusable on iPhone).
        return EyeVueMediaProfile(baseIP: "192.168.1.254", isTSeries: false)
    }

    /// HTTP request that starts the stream on non-T models (none on T).
    var liveTriggerURL: URL? {
        isTSeries ? nil : URL(string: "http://\(baseIP)/?custom=1&cmd=3001&par=1")
    }

    var rtspURL: URL {
        URL(string: isTSeries ? "rtsp://\(baseIP)/h264" : "rtsp://\(baseIP)/xxx.mov")!
    }

    var manifestURL: URL {
        URL(string: isTSeries ? "http://\(baseIP)/app/getfilelist" : "http://\(baseIP)/?custom=1&cmd=3015")!
    }

    func mediaURL(for item: EyeVueMediaItem) -> URL? {
        var path = item.remoteName.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !isTSeries && !path.uppercased().hasPrefix("DCIM/") {
            path = "DCIM/100HUNTI/" + path
        }
        let encoded = path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
        }.joined(separator: "/")
        return URL(string: "http://\(baseIP)/\(encoded)")
    }

    /// Photos only (videos/audio are ignored by this app).
    func parseManifest(_ body: Data) -> [EyeVueMediaItem] {
        let items = isTSeries ? Self.parseJSONManifest(body) : Self.parseXMLManifest(body)
        var seen = Set<String>()
        return items.filter { item in
            let lower = item.fileName.lowercased()
            guard lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") else { return false }
            return seen.insert(item.remoteName).inserted
        }
    }

    // MARK: - Manifest formats

    /// T-series: `{"info":[{"files":[{"name":…,"size":…,"createtimestr":…}]}]}`.
    static func parseJSONManifest(_ body: Data) -> [EyeVueMediaItem] {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let groups = root["info"] as? [[String: Any]] else { return [] }
        return groups.flatMap { group -> [EyeVueMediaItem] in
            let files = group["files"] as? [[String: Any]] ?? []
            return files.compactMap { file in
                guard let name = file["name"] as? String, !name.isEmpty else { return nil }
                return EyeVueMediaItem(remoteName: normalize(name),
                                       sizeBytes: intValue(file["size"]) ?? -1,
                                       timecode: intValue(file["createtimestr"]) ?? 0)
            }
        }
    }

    /// Other families: `<File><NAME>…</NAME><SIZE>…</SIZE><TIMECODE>…</TIMECODE></File>`.
    static func parseXMLManifest(_ body: Data) -> [EyeVueMediaItem] {
        let text = String(decoding: body, as: UTF8.self)
        guard let fileRegex = try? NSRegularExpression(pattern: "<File[^>]*>([\\s\\S]*?)</File\\s*>",
                                                       options: .caseInsensitive) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return fileRegex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range(at: 1), in: text) else { return nil }
            let fields = String(text[r])
            guard let name = tag("NAME", in: fields), !name.isEmpty else { return nil }
            return EyeVueMediaItem(remoteName: normalize(name),
                                   sizeBytes: Int(tag("SIZE", in: fields) ?? "") ?? -1,
                                   timecode: Int(tag("TIMECODE", in: fields) ?? "") ?? 0)
        }
    }

    private static func tag(_ name: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "<\(name)>([^<]*)</\(name)>"),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r]).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func normalize(_ name: String) -> String {
        var value = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\", with: "/")
        if value.count > 2, value.dropFirst().hasPrefix(":/") {
            value = String(value.dropFirst(3))
        }
        while value.hasPrefix("/") { value.removeFirst() }
        return value
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String { return Int(text) ?? Double(text).map { Int($0) } }
        return nil
    }
}
