import Foundation

/// Display names for the language codes media providers use (ISO 639-1, both ISO 639-2 forms, and the few
/// OpenSubtitles-specific codes).
public enum MediaLanguage {
    /// English display name for `code`. Tries the whole code (lowercased, `_` read as `-`), then its primary
    /// subtag; unknown codes come back uppercased, and an empty or missing code is "Unknown".
    public static func displayName(_ code: String?) -> String {
        let normalized = (code ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "_", with: "-")
        guard !normalized.isEmpty else { return "Unknown" }
        if let name = names[normalized] {
            return name
        }
        if let primary = normalized.split(separator: "-").first, let name = names[String(primary)] {
            return name
        }
        return normalized.uppercased()
    }

    /// Whether two codes name the same language (`ja` and `jpn` do).
    public static func matches(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs, !lhs.isEmpty, !rhs.isEmpty else { return false }
        return displayName(lhs).lowercased() == displayName(rhs).lowercased()
    }

    /// Whether `code` names a language this table knows (a code or an English name); `und`, empty and unknown
    /// codes are not.
    public static func isKnown(_ code: String?) -> Bool {
        let normalized = (code ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "_", with: "-")
        guard !normalized.isEmpty else { return false }
        if names[normalized] != nil {
            return true
        }
        if let primary = normalized.split(separator: "-").first, names[String(primary)] != nil {
            return true
        }
        return table.contains { $0.1.lowercased() == normalized }
    }

    /// One code per language in the table (the two-letter one, `es-419` and `pt-br` for the regional ones), for
    /// language pickers.
    public static let pickerCodes: [String] = table.compactMap { codes, _ in
        codes.split(separator: " ").map(String.init).first { $0.count == 2 || $0.contains("-") }
    }

    private static let names: [String: String] = {
        var map: [String: String] = [:]
        for (codes, name) in table {
            for code in codes.split(separator: " ") {
                map[String(code)] = name
            }
        }
        return map
    }()

    private static let table: [(String, String)] = [
        ("en eng", "English"), ("ja jpn", "Japanese"), ("es spa", "Spanish"),
        ("spn es-419 es-mx ea", "Spanish (Latin America)"), ("pt por", "Portuguese"),
        ("pob pt-br pb", "Portuguese (Brazil)"), ("fr fre fra", "French"), ("de ger deu", "German"),
        ("it ita", "Italian"), ("zh chi zho", "Chinese"), ("ko kor", "Korean"), ("ar ara", "Arabic"),
        ("ru rus", "Russian"), ("pl pol", "Polish"), ("tr tur", "Turkish"), ("nl dut nld", "Dutch"),
        ("sv swe", "Swedish"), ("no nor nb nob", "Norwegian"), ("da dan", "Danish"), ("fi fin", "Finnish"),
        ("cs cze ces", "Czech"), ("hu hun", "Hungarian"), ("ro rum ron", "Romanian"), ("el gre ell", "Greek"),
        ("he heb", "Hebrew"), ("hi hin", "Hindi"), ("id ind", "Indonesian"), ("ms may msa", "Malay"),
        ("th tha", "Thai"), ("vi vie", "Vietnamese"), ("uk ukr", "Ukrainian"), ("bg bul", "Bulgarian"),
        ("hr hrv", "Croatian"), ("sr srp", "Serbian"), ("sk slo slk", "Slovak"), ("sl slv", "Slovenian"),
        ("et est", "Estonian"), ("lv lav", "Latvian"), ("lt lit", "Lithuanian"), ("fa per fas", "Persian"),
        ("bn ben", "Bengali"), ("ta tam", "Tamil"), ("te tel", "Telugu"), ("ur urd", "Urdu"),
        ("ca cat", "Catalan"), ("eu baq eus", "Basque"), ("gl glg", "Galician"), ("is ice isl", "Icelandic"),
        ("tl tgl fil", "Filipino"), ("sq alb sqi", "Albanian"), ("mk mac mkd", "Macedonian"),
        ("bs bos", "Bosnian"), ("ka geo kat", "Georgian"), ("hy arm hye", "Armenian"),
    ]
}
