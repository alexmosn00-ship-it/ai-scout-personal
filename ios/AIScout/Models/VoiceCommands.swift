import Foundation

/// Spoken commands (SPEC §7: analyze / ignore / save a product).
enum VoiceCommand: Equatable {
    /// Capture and analyse what the glasses see now.
    case analyze
    /// Keep the last observation (user override, SPEC §8).
    case save
    /// Ignore the last observation (user override, SPEC §8).
    case ignore
    /// Repeat the last announcement.
    case repeatLast
    case pauseScanning
    case resumeScanning
    /// "цена 15" — purchase price of the last observation.
    case setPrice(Double)
}

/// Russian command parser (pure, unit-tested). Keyword based: the
/// recognizer returns free text such as "сохрани это" or "цена 15 евро".
enum VoiceCommandParser {
    static func parse(_ transcript: String) -> VoiceCommand? {
        let text = transcript.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if ["цена", "стоит", "за "].contains(where: { text.contains($0) }),
           let value = number(in: text) {
            return .setPrice(value)
        }
        let table: [([String], VoiceCommand)] = [
            (["повтори"], .repeatLast),
            (["сохрани", "запомни", "беру", "оставь"], .save),
            (["пропусти", "игнор", "не надо", "не интересно", "дальше"], .ignore),
            (["пауза", "стоп", "останов", "хватит"], .pauseScanning),
            (["продолж", "старт", "начни", "поехали", "возобнов"], .resumeScanning),
            (["анализ", "проверь", "что это", "сканируй", "посмотри", "оцени"], .analyze),
        ]
        for (words, command) in table where words.contains(where: { text.contains($0) }) {
            return command
        }
        return nil
    }

    /// First number in the text: digits ("15", "12,5") or Russian words
    /// ("пятнадцать", "сто двадцать").
    static func number(in text: String) -> Double? {
        if let digits = TextAnalyzer.firstMatch(#"(\d+(?:[.,]\d{1,2})?)"#, in: text) {
            return Double(digits.replacingOccurrences(of: ",", with: "."))
        }
        var total = 0
        var found = false
        for word in text.split(whereSeparator: { !$0.isLetter }) {
            let token = String(word)
            // Short stems must match the whole word ("сто" ≠ "стоит");
            // long stems may carry case endings ("двадцати").
            if let value = wordValues.first(where: {
                token == $0.key || ($0.key.count >= 5 && token.hasPrefix($0.key))
            })?.value {
                total += value
                found = true
            }
        }
        return found ? Double(total) : nil
    }

    /// Word stems → values. Stems avoid case endings ("пятнадцать",
    /// "пятнадцати"). Longer stems are checked first by sorting.
    static let wordValues: [(key: String, value: Int)] = [
        ("ноль", 0), ("один", 1), ("одна", 1), ("два", 2), ("две", 2), ("три", 3), ("четыре", 4),
        ("пять", 5), ("шесть", 6), ("семь", 7), ("восемь", 8), ("девять", 9), ("десять", 10),
        ("одиннадцат", 11), ("двенадцат", 12), ("тринадцат", 13), ("четырнадцат", 14),
        ("пятнадцат", 15), ("шестнадцат", 16), ("семнадцат", 17), ("восемнадцат", 18),
        ("девятнадцат", 19), ("двадцат", 20), ("тридцат", 30), ("сорок", 40),
        ("пятьдесят", 50), ("шестьдесят", 60), ("семьдесят", 70), ("восемьдесят", 80),
        ("девяносто", 90), ("сто", 100), ("двести", 200), ("триста", 300),
        ("четыреста", 400), ("пятьсот", 500), ("шестьсот", 600), ("семьсот", 700),
        ("восемьсот", 800), ("девятьсот", 900), ("тысяч", 1000),
    ].sorted { $0.key.count > $1.key.count }
}
