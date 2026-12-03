//! Which file of a torrent to play: the add-on's `fileIdx` when it is a video, else the file the add-on named, else
//! the episode in a season pack (`S01E05`, `1x05`), else the largest video.

/// One file in the torrent, in the torrent's order (the order `fileIdx` counts in).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileEntry {
    /// Path inside the torrent, `/`-separated.
    pub path: String,
    pub len: u64,
}

impl FileEntry {
    pub fn new(path: impl Into<String>, len: u64) -> Self {
        Self { path: path.into(), len }
    }

    pub fn name(&self) -> &str {
        self.path.rsplit(['/', '\\']).next().unwrap_or(&self.path)
    }
}

/// Extensions the players open.
pub const VIDEO_EXTENSIONS: &[&str] = &[
    "mkv", "mp4", "m4v", "webm", "avi", "mov", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg",
];

pub fn is_video(path: &str) -> bool {
    let lower = path.to_ascii_lowercase();
    let Some((stem, ext)) = lower.rsplit_once('.') else {
        return false;
    };
    let name = stem.rsplit(['/', '\\']).next().unwrap_or(stem);
    VIDEO_EXTENSIONS.contains(&ext) && !name.contains("sample") && !name.starts_with("_____padding")
}

/// The file to play, or `None` when the torrent has no video.
pub fn select_file(
    files: &[FileEntry],
    file_idx: Option<usize>,
    filename: Option<&str>,
    episode: Option<(u32, u32)>,
) -> Option<usize> {
    let video = |i: &usize| files.get(*i).is_some_and(|f| is_video(&f.path));
    if let Some(i) = file_idx.filter(video) {
        return Some(i);
    }
    if let Some(name) = filename.map(str::trim).filter(|n| !n.is_empty()) {
        let name = name.rsplit(['/', '\\']).next().unwrap_or(name);
        if let Some(i) = (0..files.len()).find(|i| video(i) && files[*i].name().eq_ignore_ascii_case(name)) {
            return Some(i);
        }
    }
    if let Some((season, number)) = episode {
        let matches: Vec<usize> = (0..files.len())
            .filter(|i| video(i) && episode_of(&files[*i].path) == Some((season, number)))
            .collect();
        if let Some(i) = matches.into_iter().max_by_key(|i| files[*i].len) {
            return Some(i);
        }
    }
    // Largest video; ties keep the first.
    (0..files.len())
        .filter(video)
        .fold(None, |best: Option<usize>, i| match best {
            Some(b) if files[b].len >= files[i].len => Some(b),
            _ => Some(i),
        })
}

/// `S01E05`, `s1e5`, `S01.E05`, `1x05` in a file name → (1, 5).
pub fn episode_of(path: &str) -> Option<(u32, u32)> {
    let name = path.rsplit(['/', '\\']).next().unwrap_or(path).to_ascii_lowercase();
    let b = name.as_bytes();
    let digits = |from: usize| -> (Option<u32>, usize) {
        let end = (from..b.len()).find(|&j| !b[j].is_ascii_digit()).unwrap_or(b.len());
        if end == from || end - from > 4 {
            return (None, end);
        }
        (name[from..end].parse().ok(), end)
    };
    for i in 0..b.len() {
        let boundary = i == 0 || !b[i - 1].is_ascii_alphanumeric();
        if !boundary {
            continue;
        }
        // sNNeNN / sNN.eNN / sNN eNN
        if b[i] == b's' {
            let (season, end) = digits(i + 1);
            let Some(season) = season else { continue };
            let mut j = end;
            if j < b.len() && (b[j] == b'.' || b[j] == b' ' || b[j] == b'_' || b[j] == b'-') {
                j += 1;
            }
            if j < b.len() && b[j] == b'e' {
                if let (Some(ep), _) = digits(j + 1) {
                    return Some((season, ep));
                }
            }
        }
        // NNxNN
        if b[i].is_ascii_digit() {
            let (season, end) = digits(i);
            if let Some(season) = season {
                if end - i <= 2 && end < b.len() && b[end] == b'x' {
                    let (ep, after) = digits(end + 1);
                    if let Some(ep) = ep.filter(|_| after - (end + 1) <= 3) {
                        if after == b.len() || !b[after].is_ascii_alphanumeric() {
                            return Some((season, ep));
                        }
                    }
                }
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack() -> Vec<FileEntry> {
        vec![
            FileEntry::new("Show S01/Show.S01E01.1080p.mkv", 900),
            FileEntry::new("Show S01/Show.S01E02.1080p.mkv", 1_100),
            FileEntry::new("Show S01/Show.S01E03.1080p.mkv", 1_000),
            FileEntry::new("Show S01/Subs/Show.S01E02.en.srt", 50),
            FileEntry::new("Show S01/Sample/show.s01e03.sample.mkv", 10),
            FileEntry::new("Show S01/README.txt", 1),
        ]
    }

    #[test]
    fn file_idx_wins_when_it_is_a_video() {
        assert_eq!(select_file(&pack(), Some(0), None, None), Some(0));
        // An index pointing at a subtitle or out of range falls through to the largest video.
        assert_eq!(select_file(&pack(), Some(3), None, None), Some(1));
        assert_eq!(select_file(&pack(), Some(99), None, None), Some(1));
    }

    #[test]
    fn season_packs_match_the_filename_then_the_episode() {
        let files = pack();
        assert_eq!(select_file(&files, None, Some("Show.S01E03.1080p.mkv"), None), Some(2));
        assert_eq!(select_file(&files, None, Some("show.s01e03.1080P.MKV"), None), Some(2));
        assert_eq!(select_file(&files, None, Some("missing.mkv"), Some((1, 1))), Some(0));
        assert_eq!(select_file(&files, None, None, Some((1, 3))), Some(2));
        // The sample of E03 never counts.
        assert_eq!(select_file(&files, None, None, Some((1, 9))), Some(1));
    }

    #[test]
    fn largest_video_otherwise_and_none_without_video() {
        let movie = vec![
            FileEntry::new("Movie/movie.nfo", 5),
            FileEntry::new("Movie/Movie.2010.mp4", 700),
            FileEntry::new("Movie/Movie.2010.mkv", 700),
            FileEntry::new("Movie/extras/trailer.mp4", 40),
        ];
        assert_eq!(select_file(&movie, None, None, None), Some(1));
        assert_eq!(select_file(&[FileEntry::new("a.iso", 9)], None, None, None), None);
        assert_eq!(select_file(&[], Some(0), None, None), None);
    }

    #[test]
    fn episode_patterns() {
        assert_eq!(episode_of("Show.S02E10.720p.mkv"), Some((2, 10)));
        assert_eq!(episode_of("show s2.e3.mkv"), Some((2, 3)));
        assert_eq!(episode_of("[Grp] Show - 1x05 [1080p].mkv"), Some((1, 5)));
        assert_eq!(episode_of("Show.2160p.x265.mkv"), None);
        assert_eq!(episode_of("dir/S03E01/notes.txt"), None);
        assert_eq!(episode_of("Movie.1920x1080.mkv"), None);
    }

    #[test]
    fn videos_by_extension() {
        assert!(is_video("a/b.MKV"));
        assert!(!is_video("a/b.srt"));
        assert!(!is_video("a/sample.mkv"));
        assert!(!is_video("noext"));
    }
}
