//! Display names for the language codes media providers use (ISO 639-1, both ISO 639-2 forms, and the few
//! OpenSubtitles-specific codes), as iOS `MediaLanguage.swift`.

const TABLE: &[(&str, &str)] = &[
    ("en eng", "English"),
    ("ja jpn", "Japanese"),
    ("es spa", "Spanish"),
    ("spn es-419 es-mx ea", "Spanish (Latin America)"),
    ("pt por", "Portuguese"),
    ("pob pt-br pb", "Portuguese (Brazil)"),
    ("fr fre fra", "French"),
    ("de ger deu", "German"),
    ("it ita", "Italian"),
    ("zh chi zho", "Chinese"),
    ("ko kor", "Korean"),
    ("ar ara", "Arabic"),
    ("ru rus", "Russian"),
    ("pl pol", "Polish"),
    ("tr tur", "Turkish"),
    ("nl dut nld", "Dutch"),
    ("sv swe", "Swedish"),
    ("no nor nb nob", "Norwegian"),
    ("da dan", "Danish"),
    ("fi fin", "Finnish"),
    ("cs cze ces", "Czech"),
    ("hu hun", "Hungarian"),
    ("ro rum ron", "Romanian"),
    ("el gre ell", "Greek"),
    ("he heb", "Hebrew"),
    ("hi hin", "Hindi"),
    ("id ind", "Indonesian"),
    ("ms may msa", "Malay"),
    ("th tha", "Thai"),
    ("vi vie", "Vietnamese"),
    ("uk ukr", "Ukrainian"),
    ("bg bul", "Bulgarian"),
    ("hr hrv", "Croatian"),
    ("sr srp", "Serbian"),
    ("sk slo slk", "Slovak"),
    ("sl slv", "Slovenian"),
    ("et est", "Estonian"),
    ("lv lav", "Latvian"),
    ("lt lit", "Lithuanian"),
    ("fa per fas", "Persian"),
    ("bn ben", "Bengali"),
    ("ta tam", "Tamil"),
    ("te tel", "Telugu"),
    ("ur urd", "Urdu"),
    ("ca cat", "Catalan"),
    ("eu baq eus", "Basque"),
    ("gl glg", "Galician"),
    ("is ice isl", "Icelandic"),
    ("tl tgl fil", "Filipino"),
    ("sq alb sqi", "Albanian"),
    ("mk mac mkd", "Macedonian"),
    ("bs bos", "Bosnian"),
    ("ka geo kat", "Georgian"),
    ("hy arm hye", "Armenian"),
];

fn lookup(code: &str) -> Option<&'static str> {
    TABLE
        .iter()
        .find(|(codes, _)| codes.split(' ').any(|c| c == code))
        .map(|(_, name)| *name)
}

/// English display name for `code`: the whole code (lowercased, `_` read as `-`), then its primary subtag; unknown
/// codes come back uppercased, an empty or missing code is "Unknown".
pub fn display_name(code: Option<&str>) -> String {
    let normalized = code.unwrap_or("").trim().to_lowercase().replace('_', "-");
    if normalized.is_empty() {
        return "Unknown".into();
    }
    if let Some(name) = lookup(&normalized) {
        return name.into();
    }
    if let Some(name) = normalized.split('-').next().and_then(lookup) {
        return name.into();
    }
    normalized.to_uppercase()
}

/// The code Yorin uses for a language: the regional form when the table has one ("es-419", "pt-br"), else the
/// ISO 639-1 code ("eng" and "en" are both "en"). Unknown codes come back lowercased.
pub fn canonical(code: &str) -> String {
    let normalized = code.trim().to_lowercase().replace('_', "-");
    let row = TABLE
        .iter()
        .find(|(codes, _)| codes.split(' ').any(|c| c == normalized))
        .or_else(|| {
            let primary = normalized.split('-').next()?;
            TABLE.iter().find(|(codes, _)| codes.split(' ').any(|c| c == primary))
        });
    let Some((codes, _)) = row else {
        return normalized;
    };
    codes
        .split(' ')
        .find(|c| c.contains('-'))
        .or_else(|| codes.split(' ').find(|c| c.len() == 2))
        .unwrap_or(codes.split(' ').next().unwrap_or_default())
        .to_string()
}

/// Whether two codes are the same language ignoring the region: "es-419" and "spa" are, "en" and "es" are not.
pub fn same_base(lhs: &str, rhs: &str) -> bool {
    let base = |c: &str| canonical(c).split('-').next().unwrap_or_default().to_string();
    !lhs.trim().is_empty() && !rhs.trim().is_empty() && base(lhs) == base(rhs)
}

/// The language a country's flag stands for in release names (🇬🇧 English, 🇲🇽 Latin American Spanish).
pub fn from_country(country: &str) -> Option<&'static str> {
    Some(match country.to_ascii_uppercase().as_str() {
        "GB" | "US" | "UK" | "AU" | "CA" | "NZ" | "IE" => "en",
        "ES" => "es",
        "MX" | "AR" | "CO" | "CL" | "PE" | "VE" => "es-419",
        "IT" => "it",
        "FR" | "BE" => "fr",
        "DE" | "AT" | "CH" => "de",
        "PT" => "pt",
        "BR" => "pt-br",
        "RU" => "ru",
        "JP" => "ja",
        "KR" => "ko",
        "CN" | "TW" | "HK" => "zh",
        "IN" => "hi",
        "PL" => "pl",
        "NL" => "nl",
        "TR" => "tr",
        "SA" | "AE" | "EG" => "ar",
        "UA" => "uk",
        "SE" => "sv",
        "NO" => "no",
        "DK" => "da",
        "FI" => "fi",
        "CZ" => "cs",
        "HU" => "hu",
        "RO" => "ro",
        "GR" => "el",
        "IL" => "he",
        "TH" => "th",
        "VN" => "vi",
        "ID" => "id",
        "MY" => "ms",
        "PH" => "tl",
        "IR" => "fa",
        "BG" => "bg",
        "HR" => "hr",
        "RS" => "sr",
        "SK" => "sk",
        "SI" => "sl",
        "EE" => "et",
        "LV" => "lv",
        "LT" => "lt",
        _ => return None,
    })
}

/// Whether two codes name the same language (`ja` and `jpn` do).
pub fn matches(lhs: Option<&str>, rhs: Option<&str>) -> bool {
    match (lhs, rhs) {
        (Some(l), Some(r)) if !l.is_empty() && !r.is_empty() => {
            display_name(Some(l)).to_lowercase() == display_name(Some(r)).to_lowercase()
        }
        _ => false,
    }
}
