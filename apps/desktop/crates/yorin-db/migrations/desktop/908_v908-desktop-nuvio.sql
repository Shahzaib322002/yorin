-- Nuvio-format plugin repositories (docs/NUVIO_PLUGINS.md). Per repository the manifest as last fetched; per provider
-- the user's switch and the downloaded script with its SHA-256 (re-checked before every run), or why it is missing.
CREATE TABLE desktop_nuvio_repo(
    url TEXT NOT NULL PRIMARY KEY,
    manifest_json TEXT NOT NULL,
    position INTEGER NOT NULL DEFAULT 0,
    added_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
CREATE TABLE desktop_nuvio_provider(
    repo_url TEXT NOT NULL REFERENCES desktop_nuvio_repo(url) ON DELETE CASCADE,
    id TEXT NOT NULL,
    enabled INTEGER NOT NULL,
    code TEXT,
    sha256 TEXT,
    version TEXT,
    fetched_at INTEGER,
    error TEXT,
    PRIMARY KEY(repo_url, id)
);
