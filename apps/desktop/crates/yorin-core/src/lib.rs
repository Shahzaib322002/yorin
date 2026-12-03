//! Yorin core: models, ids and pure helpers shared by every crate (plan §2.1 `shiori-core`).
//! M0 holds only the vocabulary the shell needs; chapter recognition and title matching land in M1.

pub mod chapters;
pub mod library_update;
pub mod titles;

use serde::{Deserialize, Serialize};

/// The three modes (four with Books in M5). They share one skeleton and never mix on a screen.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Mode {
    Manga,
    Anime,
    Movies,
}

/// What a library entry is. Movies and TV share the Movies & TV mode.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Manga,
    Anime,
    Tv,
    Movie,
}

impl Kind {
    pub fn mode(self) -> Mode {
        match self {
            Kind::Manga => Mode::Manga,
            Kind::Anime => Mode::Anime,
            Kind::Tv | Kind::Movie => Mode::Movies,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn movies_and_tv_share_a_mode() {
        assert_eq!(Kind::Tv.mode(), Mode::Movies);
        assert_eq!(Kind::Movie.mode(), Mode::Movies);
        assert_eq!(Kind::Anime.mode(), Mode::Anime);
    }
}
