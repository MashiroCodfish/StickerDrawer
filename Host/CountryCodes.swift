import Foundation

struct CallingCountry: Identifiable, Hashable {
    let iso: String
    let dialCode: String

    var id: String { "\(iso)-\(dialCode)" }

    func name(locale: Locale = AppLanguage.current.locale) -> String {
        locale.localizedString(forRegionCode: iso) ?? iso
    }

    var flag: String {
        iso.uppercased().unicodeScalars.reduce(into: "") { result, scalar in
            guard scalar.value >= 65 && scalar.value <= 90,
                  let regional = Unicode.Scalar(0x1F1E6 + scalar.value - 65) else { return }
            result.unicodeScalars.append(regional)
        }
    }
}

enum CountryCodes {
    static let all: [CallingCountry] = [
        ("CN", "86"), ("HK", "852"), ("MO", "853"), ("TW", "886"),
        ("US", "1"), ("CA", "1"), ("GB", "44"), ("JP", "81"),
        ("KR", "82"), ("SG", "65"), ("MY", "60"), ("AU", "61"),
        ("NZ", "64"), ("DE", "49"), ("FR", "33"), ("IT", "39"),
        ("ES", "34"), ("NL", "31"), ("SE", "46"), ("NO", "47"),
        ("DK", "45"), ("FI", "358"), ("CH", "41"), ("AT", "43"),
        ("BE", "32"), ("IE", "353"), ("PT", "351"), ("PL", "48"),
        ("CZ", "420"), ("HU", "36"), ("RO", "40"), ("GR", "30"),
        ("RU", "7"), ("KZ", "7"), ("UA", "380"), ("BY", "375"),
        ("TR", "90"), ("IL", "972"), ("AE", "971"), ("SA", "966"),
        ("QA", "974"), ("IN", "91"), ("PK", "92"), ("BD", "880"),
        ("ID", "62"), ("TH", "66"), ("VN", "84"), ("PH", "63"),
        ("KH", "855"), ("MM", "95"), ("LA", "856"), ("NP", "977"),
        ("LK", "94"), ("BR", "55"), ("MX", "52"), ("AR", "54"),
        ("CL", "56"), ("CO", "57"), ("PE", "51"), ("VE", "58"),
        ("ZA", "27"), ("EG", "20"), ("NG", "234"), ("KE", "254"),
        ("MA", "212"), ("UZ", "998"), ("GE", "995"), ("AM", "374"),
        ("AZ", "994"), ("MN", "976"), ("IS", "354"), ("LU", "352"),
        ("EE", "372"), ("LV", "371"), ("LT", "370"), ("SK", "421"),
        ("SI", "386"), ("HR", "385"), ("RS", "381"), ("BG", "359"),
    ].map { CallingCountry(iso: $0.0, dialCode: $0.1) }

    static func sorted(locale: Locale = AppLanguage.current.locale) -> [CallingCountry] {
        all.sorted { $0.name(locale: locale).localizedCaseInsensitiveCompare($1.name(locale: locale)) == .orderedAscending }
    }

    static var defaultCountry: CallingCountry {
        let region = Locale.current.region?.identifier.uppercased() ?? "CN"
        return all.first { $0.iso == region } ?? CallingCountry(iso: "CN", dialCode: "86")
    }

    static func search(_ query: String, locale: Locale = AppLanguage.current.locale) -> [CallingCountry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = sorted(locale: locale)
        guard !needle.isEmpty else { return list }
        let digits = needle.filter(\.isNumber)
        return list.filter { country in
            country.name(locale: locale).localizedCaseInsensitiveContains(needle)
            || country.iso.localizedCaseInsensitiveContains(needle)
            || (!digits.isEmpty && country.dialCode.hasPrefix(digits))
        }
    }

    /// Combines a selected dial code with user input, preserving numbers pasted with a leading "+".
    static func fullPhoneNumber(dialCode: String, input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("+") {
            let digits = trimmed.filter(\.isNumber)
            return digits.isEmpty ? "" : "+\(digits)"
        }
        let digits = trimmed.filter(\.isNumber)
        guard !digits.isEmpty else { return "" }
        return "+\(dialCode)\(digits)"
    }

    /// Formats a Telegram phone number into readable international groups.
    static func formatInternational(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        guard !digits.isEmpty else { return raw }
        let matched = all
            .map(\.dialCode)
            .sorted { $0.count > $1.count }
            .first { digits.hasPrefix($0) && digits.count > $0.count }
        guard let code = matched else { return "+\(digits)" }
        let rest = String(digits.dropFirst(code.count))
        let grouped: String
        if code == "86", rest.count == 11 {
            let a = rest.prefix(3)
            let b = rest.dropFirst(3).prefix(4)
            let c = rest.dropFirst(7)
            grouped = "\(a) \(b) \(c)"
        } else if code == "1", rest.count == 10 {
            let a = rest.prefix(3)
            let b = rest.dropFirst(3).prefix(3)
            let c = rest.dropFirst(6)
            grouped = "\(a) \(b) \(c)"
        } else if rest.count == 8 {
            grouped = "\(rest.prefix(4)) \(rest.dropFirst(4))"
        } else {
            var chunks: [String] = []
            var cursor = rest.startIndex
            while cursor < rest.endIndex {
                let end = rest.index(cursor, offsetBy: 3, limitedBy: rest.endIndex) ?? rest.endIndex
                chunks.append(String(rest[cursor..<end]))
                cursor = end
            }
            grouped = chunks.joined(separator: " ")
        }
        return "+\(code) \(grouped)"
    }
}
