import Foundation

/// Matches the Locations search against countries and nodes. Case and accents are ignored, so
/// "turkiye" finds Türkiye, and common English names work too, so "turkey" finds it as well.
nonisolated enum LocationSearch {
    /// How well something matched. Lower comes first in the results.
    enum Rank: Int, Comparable {
        case countryStart
        case countryWord
        case place
        case node

        static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue }
    }

    /// The query as it is compared: trimmed, lowercased and without accents.
    static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// `countryStart` for the code or the start of a name, `countryWord` for the start of a later word.
    static func rank(country code: String, query: String) -> Rank? {
        guard !code.isEmpty, !query.isEmpty else { return nil }
        if code.lowercased() == query { return .countryStart }
        let names = countryNames(code).map(normalize)
        if names.contains(where: { $0.hasPrefix(query) }) { return .countryStart }
        let words = names.flatMap { $0.split(whereSeparator: { " -'’(),.".contains($0) }) }
        return words.contains(where: { $0.hasPrefix(query) }) ? .countryWord : nil
    }

    /// `place` for a city or region, `node` for an ISP or node ID.
    static func rank(node: Proposal, query: String) -> Rank? {
        guard !query.isEmpty else { return nil }
        if normalize(node.city).contains(query) || normalize(node.region).contains(query) { return .place }
        if normalize(node.isp).contains(query) || node.providerId.lowercased().contains(query) { return .node }
        return nil
    }

    /// The name in the phone's language, in English, and other common English names.
    private static func countryNames(_ code: String) -> [String] {
        var names = [CountryName.name(for: code)]
        if let english = english.localizedString(forRegionCode: code) {
            names.append(english)
        }
        names += aliases[code.uppercased()] ?? []
        return names
    }

    private static let english = Locale(identifier: "en")

    /// Older or everyday English names that the system's country names leave out.
    private static let aliases: [String: [String]] = [
        "AE": ["UAE", "Emirates"],
        "BA": ["Bosnia"],
        "BO": ["Bolivia"],
        "CD": ["DR Congo", "DRC"],
        "CI": ["Ivory Coast"],
        "CV": ["Cape Verde"],
        "CZ": ["Czech Republic", "Czechia"],
        "GB": ["UK", "Great Britain", "Britain", "England", "Scotland", "Wales"],
        "HK": ["Hong Kong"],
        "IR": ["Iran"],
        "KP": ["North Korea"],
        "KR": ["South Korea", "Korea"],
        "LA": ["Laos"],
        "MD": ["Moldova"],
        "MK": ["Macedonia"],
        "MM": ["Burma"],
        "MO": ["Macau"],
        "NL": ["Holland"],
        "PS": ["Palestine"],
        "RU": ["Russia"],
        "SY": ["Syria"],
        "SZ": ["Swaziland"],
        "TL": ["East Timor"],
        "TR": ["Turkey"],
        "TW": ["Taiwan"],
        "TZ": ["Tanzania"],
        "US": ["USA", "United States of America", "America"],
        "VA": ["Vatican"],
        "VE": ["Venezuela"],
        "VN": ["Vietnam"],
    ]
}
