import Foundation
import Synchronization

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
        if contains(folded(node.city), query) || contains(folded(node.region), query) { return .place }
        if contains(folded(node.isp), query) || contains(folded(node.providerId), query) { return .node }
        return nil
    }

    /// Node fields folded once: thousands of nodes share a few cities and ISPs, and folding them
    /// again on every keystroke made typing lag.
    private static let foldCache = Mutex<[String: String]>([:])

    /// Byte comparison of two folded strings, far faster than `String.contains` over thousands of nodes.
    private static func contains(_ text: String, _ query: String) -> Bool {
        var text = text, query = query
        return text.withUTF8 { t in
            query.withUTF8 { q in
                guard !q.isEmpty, q.count <= t.count else { return q.isEmpty }
                let first = q[0]
                for start in 0...(t.count - q.count) where t[start] == first {
                    var index = 1
                    while index < q.count, t[start + index] == q[index] { index += 1 }
                    if index == q.count { return true }
                }
                return false
            }
        }
    }

    private static func folded(_ text: String) -> String {
        if text.isEmpty { return text }
        return foldCache.withLock { cache in
            if let value = cache[text] { return value }
            let value = normalize(text)
            cache[text] = value
            return value
        }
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
