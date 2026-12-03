//! The English-titles key (`docs/english-titles.md`), shared by the cache (`yorin-db`) and the lookups
//! (`yorin-track`). iOS `TitleAliasRules.normalise`, the webview's `normaliseTitle`.

use unicode_normalization::UnicodeNormalization;

/// NFKC, lowercase, everything but letters and digits to spaces, spaces collapsed and trimmed.
pub fn normalise(title: &str) -> String {
    let folded: String = title.nfkc().collect::<String>().to_lowercase();
    folded
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalises() {
        assert_eq!(normalise("Kaguya-sama: Love Is War"), "kaguya sama love is war");
        assert_eq!(normalise("  ＯＮＥ　ＰＩＥＣＥ "), "one piece");
        assert_eq!(
            normalise("Re:Zero kara Hajimeru Isekai Seikatsu"),
            "re zero kara hajimeru isekai seikatsu"
        );
        assert_eq!(normalise("Pokémon"), "pokémon");
        assert_eq!(normalise("進撃の巨人"), "進撃の巨人");
    }
}
