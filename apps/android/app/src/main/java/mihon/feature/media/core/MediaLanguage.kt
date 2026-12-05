package mihon.feature.media.core

/**
 * Display names for the language codes media providers use (ISO 639-1, both ISO 639-2 forms, and the few
 * OpenSubtitles-specific codes).
 */
object MediaLanguage {
    /**
     * English display name for [code]. Tries the whole code (lowercased, `_` read as `-`), then its primary subtag;
     * unknown codes come back uppercased, and an empty or missing code is "Unknown".
     */
    fun displayName(code: String?): String {
        val normalized = code.orEmpty().trim().lowercase().replace('_', '-')
        if (normalized.isEmpty()) return "Unknown"
        names[normalized]?.let { return it }
        names[normalized.substringBefore('-')]?.let { return it }
        return normalized.uppercase()
    }

    /** Whether [code] names a language at all (a code or an English name); untagged and `und` don't. */
    fun isKnown(code: String?): Boolean {
        val normalized = code.orEmpty().trim().lowercase().replace('_', '-')
        if (normalized.isEmpty() || normalized == "und") return false
        return normalized in names || normalized.substringBefore('-') in names ||
            names.values.any { it.equals(normalized, ignoreCase = true) }
    }

    /** Whether two codes name the same language (`ja` and `jpn` do). */
    fun matches(lhs: String?, rhs: String?): Boolean {
        if (lhs.isNullOrEmpty() || rhs.isNullOrEmpty()) return false
        return displayName(lhs).lowercase() == displayName(rhs).lowercase()
    }

    /**
     * A flag emoji for [code]: its own region (`pt-BR`), else the country most associated with the language, or
     * null when there is none (unknown codes, Basque, Catalan …).
     */
    fun flag(code: String?): String? {
        val normalized = code.orEmpty().trim().lowercase().replace('_', '-')
        if (normalized.isEmpty()) return null
        val region = normalized.substringAfter('-', "").takeIf { it.length == 2 && it.all(Char::isLetter) }
        val country = region ?: names[normalized]?.let(countries::get) ?: names[normalized.substringBefore('-')]
            ?.let(countries::get) ?: return null
        return country.uppercase().map { Character.toChars(0x1F1E6 + (it - 'A')).concatToString() }.joinToString("")
    }

    private val countries = mapOf(
        "English" to "gb", "Japanese" to "jp", "Spanish" to "es", "Spanish (Latin America)" to "mx",
        "Portuguese" to "pt", "Portuguese (Brazil)" to "br", "French" to "fr", "German" to "de", "Italian" to "it",
        "Chinese" to "cn", "Korean" to "kr", "Arabic" to "sa", "Russian" to "ru", "Polish" to "pl", "Turkish" to "tr",
        "Dutch" to "nl", "Swedish" to "se", "Norwegian" to "no", "Danish" to "dk", "Finnish" to "fi",
        "Czech" to "cz", "Hungarian" to "hu", "Romanian" to "ro", "Greek" to "gr", "Hebrew" to "il", "Hindi" to "in",
        "Indonesian" to "id", "Malay" to "my", "Thai" to "th", "Vietnamese" to "vn", "Ukrainian" to "ua",
        "Bulgarian" to "bg", "Croatian" to "hr", "Serbian" to "rs", "Slovak" to "sk", "Slovenian" to "si",
        "Estonian" to "ee", "Latvian" to "lv", "Lithuanian" to "lt", "Persian" to "ir", "Bengali" to "bd",
        "Urdu" to "pk", "Icelandic" to "is", "Filipino" to "ph", "Albanian" to "al", "Macedonian" to "mk",
        "Bosnian" to "ba", "Georgian" to "ge", "Armenian" to "am",
    )

    private val table = listOf(
        "en eng" to "English", "ja jpn" to "Japanese", "es spa" to "Spanish",
        "spn es-419 es-mx ea" to "Spanish (Latin America)", "pt por" to "Portuguese",
        "pob pt-br pb" to "Portuguese (Brazil)", "fr fre fra" to "French", "de ger deu" to "German",
        "it ita" to "Italian", "zh chi zho" to "Chinese", "ko kor" to "Korean", "ar ara" to "Arabic",
        "ru rus" to "Russian", "pl pol" to "Polish", "tr tur" to "Turkish", "nl dut nld" to "Dutch",
        "sv swe" to "Swedish", "no nor nb nob" to "Norwegian", "da dan" to "Danish", "fi fin" to "Finnish",
        "cs cze ces" to "Czech", "hu hun" to "Hungarian", "ro rum ron" to "Romanian", "el gre ell" to "Greek",
        "he heb" to "Hebrew", "hi hin" to "Hindi", "id ind" to "Indonesian", "ms may msa" to "Malay",
        "th tha" to "Thai", "vi vie" to "Vietnamese", "uk ukr" to "Ukrainian", "bg bul" to "Bulgarian",
        "hr hrv" to "Croatian", "sr srp" to "Serbian", "sk slo slk" to "Slovak", "sl slv" to "Slovenian",
        "et est" to "Estonian", "lv lav" to "Latvian", "lt lit" to "Lithuanian", "fa per fas" to "Persian",
        "bn ben" to "Bengali", "ta tam" to "Tamil", "te tel" to "Telugu", "ur urd" to "Urdu",
        "ca cat" to "Catalan", "eu baq eus" to "Basque", "gl glg" to "Galician", "is ice isl" to "Icelandic",
        "tl tgl fil" to "Filipino", "sq alb sqi" to "Albanian", "mk mac mkd" to "Macedonian",
        "bs bos" to "Bosnian", "ka geo kat" to "Georgian", "hy arm hye" to "Armenian",
    )

    private val names: Map<String, String> = buildMap {
        for ((codes, name) in table) codes.split(' ').forEach { put(it, name) }
    }
}
