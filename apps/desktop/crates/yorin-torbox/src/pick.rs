//! Which file of a cached torrent plays: the add-on's file name, else its `fileIdx` (TorBox numbers files in the
//! torrent's order), else the episode in a season pack, else the largest video (`docs/TORBOX.md`, step 4).

use yorin_torrent::select::{episode_of, is_video};

use crate::api::TbFile;

/// The TorBox file id to play, or `None` when the torrent has no video.
pub fn pick_file(
    files: &[TbFile],
    file_idx: Option<i64>,
    filename: Option<&str>,
    episode: Option<(u32, u32)>,
) -> Option<u64> {
    let videos: Vec<&TbFile> = files.iter().filter(|f| is_video(&f.name)).collect();
    if let Some(name) = filename.map(str::trim).filter(|n| !n.is_empty()) {
        let name = name.rsplit(['/', '\\']).next().unwrap_or(name);
        if let Some(f) = videos.iter().find(|f| f.short_name().eq_ignore_ascii_case(name)) {
            return Some(f.id);
        }
    }
    if let Some(idx) = file_idx.and_then(|i| u64::try_from(i).ok()) {
        if let Some(f) = videos.iter().find(|f| f.id == idx) {
            return Some(f.id);
        }
    }
    let largest = |list: Vec<&TbFile>| {
        list.into_iter()
            .fold(None, |best: Option<&TbFile>, f| match best {
                Some(b) if b.size >= f.size => Some(b),
                _ => Some(f),
            })
            .map(|f| f.id)
    };
    if let Some(ep) = episode {
        let matching: Vec<&TbFile> = videos
            .iter()
            .copied()
            .filter(|f| episode_of(&f.name) == Some(ep))
            .collect();
        if let Some(id) = largest(matching) {
            return Some(id);
        }
    }
    largest(videos)
}
