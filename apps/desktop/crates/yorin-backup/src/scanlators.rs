//! `mangas.filtered_scanlators`: J2K's `[a][b]` encoding of the scanlators hidden per manga (iOS
//! `ScanlatorFilter.encode/decode`). Backups carry them as a sorted list (`BackupManga` field 108).

use std::collections::BTreeSet;

/// The stored form, sorted so equal sets store equally; `None` when empty.
pub(crate) fn encode(scanlators: &BTreeSet<String>) -> Option<String> {
    let names: Vec<&String> = scanlators.iter().filter(|s| !s.is_empty()).collect();
    if names.is_empty() {
        return None;
    }
    Some(names.iter().map(|n| format!("[{n}]")).collect())
}

/// The set a stored value holds. A value without brackets is one scanlator.
pub(crate) fn decode(stored: Option<&str>) -> BTreeSet<String> {
    let Some(stored) = stored.filter(|s| !s.is_empty()) else {
        return BTreeSet::new();
    };
    if !(stored.starts_with('[') && stored.ends_with(']') && stored.chars().count() >= 2) {
        return BTreeSet::from([stored.to_owned()]);
    }
    let inner = &stored[1..stored.len() - 1];
    inner.split("][").filter(|s| !s.is_empty()).map(str::to_owned).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_j2k_encoding() {
        let set = BTreeSet::from(["b".to_owned(), "a".to_owned(), String::new()]);
        assert_eq!(encode(&set).as_deref(), Some("[a][b]"));
        assert_eq!(decode(Some("[a][b]")), BTreeSet::from(["a".to_owned(), "b".to_owned()]));
        assert_eq!(decode(Some("solo")), BTreeSet::from(["solo".to_owned()]));
        assert!(decode(None).is_empty());
        assert_eq!(encode(&BTreeSet::new()), None);
    }
}
