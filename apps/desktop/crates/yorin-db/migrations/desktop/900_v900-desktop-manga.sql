-- Desktop-only tables for M1 (repos, installed extensions, source preferences, page bookmarks) and the library
-- full-text index. Every object is named desktop_* so the iOS schema snapshot stays comparable, and nothing here
-- changes an iOS table: a database file still opens in the iOS app (FTS5 ships in its SQLite too).
CREATE TABLE desktop_repo(
  url TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  added_at INTEGER NOT NULL
);
CREATE TABLE desktop_extension(
  pkg TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  lang TEXT NOT NULL,
  nsfw BOOLEAN NOT NULL,
  version_code INTEGER NOT NULL,
  version_name TEXT NOT NULL,
  api INTEGER NOT NULL,
  repo_url TEXT NOT NULL,
  sha256 TEXT NOT NULL,
  icon_url TEXT,
  sources_json TEXT NOT NULL,
  installed_at INTEGER NOT NULL
);
CREATE TABLE desktop_source_pref(
  source_id INTEGER NOT NULL,
  key TEXT NOT NULL,
  value_json TEXT NOT NULL,
  PRIMARY KEY(source_id, key)
);
CREATE TABLE desktop_page_bookmark(
  chapter_id INTEGER NOT NULL,
  page INTEGER NOT NULL,
  PRIMARY KEY(chapter_id, page),
  FOREIGN KEY(chapter_id) REFERENCES chapters(_id) ON DELETE CASCADE
);
CREATE VIRTUAL TABLE desktop_library_fts USING fts5(
  title, author, artist, genre, description,
  content='mangas', content_rowid='_id', tokenize='unicode61 remove_diacritics 2'
);
CREATE TRIGGER desktop_library_fts_ai AFTER INSERT ON mangas BEGIN
  INSERT INTO desktop_library_fts(rowid, title, author, artist, genre, description)
  VALUES (new._id, new.title, new.author, new.artist, new.genre, new.description);
END;
CREATE TRIGGER desktop_library_fts_ad AFTER DELETE ON mangas BEGIN
  INSERT INTO desktop_library_fts(desktop_library_fts, rowid, title, author, artist, genre, description)
  VALUES ('delete', old._id, old.title, old.author, old.artist, old.genre, old.description);
END;
CREATE TRIGGER desktop_library_fts_au AFTER UPDATE OF title, author, artist, genre, description ON mangas BEGIN
  INSERT INTO desktop_library_fts(desktop_library_fts, rowid, title, author, artist, genre, description)
  VALUES ('delete', old._id, old.title, old.author, old.artist, old.genre, old.description);
  INSERT INTO desktop_library_fts(rowid, title, author, artist, genre, description)
  VALUES (new._id, new.title, new.author, new.artist, new.genre, new.description);
END;
INSERT INTO desktop_library_fts(desktop_library_fts) VALUES ('rebuild');
