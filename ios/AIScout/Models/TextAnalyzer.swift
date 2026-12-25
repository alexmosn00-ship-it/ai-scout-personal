import Foundation

/// Product categories the price engine routes on (SPEC §5).
enum ProductCategory: String, Codable, CaseIterable {
    case lego
    case tradingCards
    case videoGames
    case toys
    case cameras
    case watches
    case audio
    case electronics
    case instruments
    case porcelain
    case jewelry
    case books
    case tools
    case fashion
    case other
}

/// What OCR text + barcodes say about a product (SPEC §4 Level 2), before
/// any image classification or cloud help. Pure value type.
struct TextAnalysis: Equatable {
    var brand: String?
    var brandCategory: ProductCategory?
    /// Model / part codes such as "DMG-01", "SCPH-1002", "AE-1".
    var modelCodes: [String] = []
    /// Valid EAN-13 / UPC-A / EAN-8 barcode.
    var gtin: String?
    /// LEGO set number (4–6 digits next to a LEGO brand mention).
    var legoSetNumber: String?
    /// Price written on a tag, e.g. "5 €" → 5 (purchase price candidate).
    var priceTag: Double?
    /// Category inferred from keywords when no brand matched.
    var keywordCategory: ProductCategory?
    /// The most informative OCR line (longest line with letters).
    var headline: String?
}

/// Rule-based text understanding for flea-market labels (DECISIONS D-07).
/// Deliberately simple and transparent; the optional cloud step (SPEC §4
/// Level 3) handles what rules cannot.
enum TextAnalyzer {
    /// Brand → category. Matching is case-insensitive on word boundaries.
    /// Extend freely: this list is the main lever on local accuracy.
    static let brands: [(name: String, category: ProductCategory)] = [
        ("LEGO", .lego), ("Playmobil", .toys), ("Märklin", .toys), ("Marklin", .toys),
        ("Fleischmann", .toys), ("Roco", .toys), ("Siku", .toys), ("Schuco", .toys),
        ("Matchbox", .toys), ("Hot Wheels", .toys), ("Barbie", .toys), ("Mattel", .toys),
        ("Hasbro", .toys), ("Steiff", .toys), ("Tamiya", .toys), ("Revell", .toys),
        ("Games Workshop", .toys), ("Warhammer", .toys), ("Star Wars", .toys),
        ("Pokemon", .tradingCards), ("Pokémon", .tradingCards), ("Yu-Gi-Oh", .tradingCards),
        ("Magic: The Gathering", .tradingCards), ("Panini", .tradingCards), ("Topps", .tradingCards),
        ("Nintendo", .videoGames), ("Game Boy", .videoGames), ("GameBoy", .videoGames),
        ("PlayStation", .videoGames), ("Sega", .videoGames), ("Atari", .videoGames),
        ("Xbox", .videoGames), ("Gamecube", .videoGames), ("Dreamcast", .videoGames),
        ("Canon", .cameras), ("Nikon", .cameras), ("Leica", .cameras), ("Olympus", .cameras),
        ("Pentax", .cameras), ("Minolta", .cameras), ("Zeiss", .cameras), ("Polaroid", .cameras),
        ("Rollei", .cameras), ("Hasselblad", .cameras), ("Praktica", .cameras), ("Zenit", .cameras),
        ("Зенит", .cameras), ("ЛОМО", .cameras), ("LOMO", .cameras),
        ("Rolex", .watches), ("Omega", .watches), ("Seiko", .watches), ("Casio", .watches),
        ("Swatch", .watches), ("Tissot", .watches), ("Junghans", .watches), ("Citizen", .watches),
        ("Braun", .electronics), ("Bang & Olufsen", .audio), ("B&O", .audio), ("Technics", .audio),
        ("Pioneer", .audio), ("Marantz", .audio), ("Grundig", .audio), ("Dual", .audio),
        ("Sansui", .audio), ("Akai", .audio), ("Revox", .audio), ("Bose", .audio),
        ("Sony", .electronics), ("Apple", .electronics), ("iPod", .electronics),
        ("Электроника", .electronics), ("Texas Instruments", .electronics), ("HP", .electronics),
        ("Rosenthal", .porcelain), ("Meissen", .porcelain), ("Villeroy & Boch", .porcelain),
        ("Hummel", .porcelain), ("Hutschenreuther", .porcelain), ("KPM", .porcelain),
        ("Arzberg", .porcelain), ("WMF", .other), ("Le Creuset", .other),
        ("Fender", .instruments), ("Gibson", .instruments), ("Yamaha", .instruments),
        ("Roland", .instruments), ("Korg", .instruments), ("Hohner", .instruments),
        ("Montblanc", .fashion), ("Hermès", .fashion), ("Hermes", .fashion),
        ("Louis Vuitton", .fashion), ("Gucci", .fashion), ("Chanel", .fashion), ("Prada", .fashion),
        ("Makita", .tools), ("Festool", .tools), ("Hilti", .tools), ("Bosch", .tools),
        ("Metabo", .tools), ("Fein", .tools),
    ]

    /// Keyword → category when no brand matched.
    static let keywords: [(word: String, category: ProductCategory)] = [
        ("camera", .cameras), ("objektiv", .cameras), ("lens", .cameras), ("kamera", .cameras),
        ("watch", .watches), ("uhr", .watches), ("часы", .watches),
        ("vinyl", .audio), ("schallplatte", .audio), ("cassette", .audio), ("verstärker", .audio),
        ("amplifier", .audio), ("plattenspieler", .audio),
        ("console", .videoGames), ("konsole", .videoGames), ("spiel", .videoGames),
        ("porzellan", .porcelain), ("porcelain", .porcelain), ("фарфор", .porcelain),
        ("silver", .jewelry), ("silber", .jewelry), ("gold", .jewelry), ("925", .jewelry),
        ("book", .books), ("buch", .books), ("книга", .books),
    ]

    static func analyze(text: String, barcodes: [String]) -> TextAnalysis {
        var result = TextAnalysis()
        let lowered = text.lowercased()

        if let match = brands.first(where: { containsWord($0.name.lowercased(), in: lowered) }) {
            result.brand = match.name
            result.brandCategory = match.category
        }
        result.keywordCategory = keywords.first { lowered.contains($0.word) }?.category
        result.gtin = barcodes.first(where: isValidGTIN)
        result.modelCodes = modelCodes(in: text)
        result.priceTag = priceTag(in: text)
        if result.brand == "LEGO" {
            result.legoSetNumber = firstMatch(#"(?<![\d.,])(\d{4,6})(?![\d.,])"#, in: text)
        }
        result.headline = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.rangeOfCharacter(from: .letters) != nil }
            .max { $0.count < $1.count }
        return result
    }

    // MARK: - Building blocks

    static func containsWord(_ word: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        return firstMatch("(?<![\\p{L}\\d])\(escaped)(?![\\p{L}\\d])", in: text) != nil
    }

    /// Alphanumeric codes mixing letters and digits (3–12 chars, optional
    /// dash), e.g. "DMG-01", "SCPH-1002", "AE-1", "F-91W".
    static func modelCodes(in text: String) -> [String] {
        let pattern = #"(?<![\p{L}\d])([A-Z]{1,5}-?\d{1,5}[A-Z]{0,3}|\d{1,4}-?[A-Z]{1,4}\d{0,3})(?![\p{L}\d])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        return regex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range(at: 1), in: text) else { return nil }
            let code = String(text[r])
            guard code.count >= 3, code.count <= 12,
                  code.rangeOfCharacter(from: .decimalDigits) != nil,
                  code.rangeOfCharacter(from: .letters) != nil,
                  !["EUR", "CM", "MM", "KG", "ML"].contains(where: { code.hasSuffix($0) }),
                  seen.insert(code).inserted else { return nil }
            return code
        }
    }

    /// First price written as "5 €", "€5", "5,50 EUR", "12 euro", "300 руб".
    static func priceTag(in text: String) -> Double? {
        let number = #"(\d{1,4}(?:[.,]\d{1,2})?)"#
        let currency = #"(?:€|eur\b|euro\b|евро|руб|₽)"#
        let patterns = ["\(number)\\s*\(currency)", "\(currency)\\s*\(number)"]
        for pattern in patterns {
            if let value = firstMatch(pattern, in: text.lowercased()) {
                return Double(value.replacingOccurrences(of: ",", with: "."))
            }
        }
        return nil
    }

    /// EAN-13 / UPC-A (12) / EAN-8 checksum validation.
    static func isValidGTIN(_ code: String) -> Bool {
        let digits = code.compactMap { $0.wholeNumberValue }
        guard digits.count == code.count, [8, 12, 13].contains(digits.count) else { return false }
        let body = digits.dropLast()
        var sum = 0
        for (index, digit) in body.reversed().enumerated() {
            sum += digit * (index % 2 == 0 ? 3 : 1)
        }
        return (10 - sum % 10) % 10 == digits.last
    }

    static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        let group = match.numberOfRanges > 1 ? 1 : 0
        guard let range = Range(match.range(at: group), in: text) else { return nil }
        return String(text[range])
    }
}
