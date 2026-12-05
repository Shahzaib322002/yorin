-- Which library a media category belongs to on this computer: `anime` or `movies` (Movies & TV). A category with no
-- row here (made on a phone, or before sections existed) shows in both. Local only: the cloud sync and backups carry
-- the categories themselves but not this, so on the phones every media category stays shared.
CREATE TABLE desktop_media_category_section(
    category_id INTEGER NOT NULL PRIMARY KEY REFERENCES media_category(_id) ON DELETE CASCADE,
    section TEXT NOT NULL CHECK(section IN ('anime', 'movies'))
);
