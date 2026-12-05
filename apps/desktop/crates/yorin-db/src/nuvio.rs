//! Nuvio-format plugin repositories and their providers (`v908-desktop-nuvio`, `docs/NUVIO_PLUGINS.md`). Desktop
//! only for now: not in backups or sync.

use rusqlite::{params, Connection, OptionalExtension};

use crate::Result;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RepoRow {
    /// The manifest URL.
    pub url: String,
    /// The manifest as last fetched (the text, parsed by `yorin-nuvio`).
    pub manifest_json: String,
    pub position: i64,
    pub added_at: i64,
    pub updated_at: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProviderRow {
    pub repo_url: String,
    pub id: String,
    pub enabled: bool,
    /// The downloaded script; `None` until it downloaded once.
    pub code: Option<String>,
    pub sha256: Option<String>,
    /// The manifest version the script was downloaded for.
    pub version: Option<String>,
    pub fetched_at: Option<i64>,
    /// Why the last download failed.
    pub error: Option<String>,
}

pub fn repos(conn: &Connection) -> Result<Vec<RepoRow>> {
    let mut stmt = conn.prepare(
        "SELECT url, manifest_json, position, added_at, updated_at FROM desktop_nuvio_repo ORDER BY position, added_at",
    )?;
    let rows = stmt
        .query_map([], |r| {
            Ok(RepoRow {
                url: r.get(0)?,
                manifest_json: r.get(1)?,
                position: r.get(2)?,
                added_at: r.get(3)?,
                updated_at: r.get(4)?,
            })
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn save_repo(conn: &Connection, repo: &RepoRow) -> Result<()> {
    conn.execute(
        "INSERT INTO desktop_nuvio_repo(url, manifest_json, position, added_at, updated_at) VALUES (?, ?, ?, ?, ?) \
         ON CONFLICT(url) DO UPDATE SET manifest_json = excluded.manifest_json, position = excluded.position, \
         updated_at = excluded.updated_at",
        params![
            repo.url,
            repo.manifest_json,
            repo.position,
            repo.added_at,
            repo.updated_at
        ],
    )?;
    Ok(())
}

/// Removes the repository and its providers.
pub fn remove_repo(conn: &Connection, url: &str) -> Result<()> {
    conn.execute("DELETE FROM desktop_nuvio_provider WHERE repo_url = ?", [url])?;
    conn.execute("DELETE FROM desktop_nuvio_repo WHERE url = ?", [url])?;
    Ok(())
}

fn provider_of(r: &rusqlite::Row<'_>) -> rusqlite::Result<ProviderRow> {
    Ok(ProviderRow {
        repo_url: r.get(0)?,
        id: r.get(1)?,
        enabled: r.get::<_, i64>(2)? != 0,
        code: r.get(3)?,
        sha256: r.get(4)?,
        version: r.get(5)?,
        fetched_at: r.get(6)?,
        error: r.get(7)?,
    })
}

const PROVIDER_COLUMNS: &str = "repo_url, id, enabled, code, sha256, version, fetched_at, error";

/// Every provider row (with code), repositories in order.
pub fn providers(conn: &Connection) -> Result<Vec<ProviderRow>> {
    let mut stmt = conn.prepare(&format!(
        "SELECT p.{} FROM desktop_nuvio_provider p JOIN desktop_nuvio_repo r ON r.url = p.repo_url \
         ORDER BY r.position, r.added_at, p.rowid",
        PROVIDER_COLUMNS.replace(", ", ", p.")
    ))?;
    let rows = stmt.query_map([], provider_of)?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn provider(conn: &Connection, repo_url: &str, id: &str) -> Result<Option<ProviderRow>> {
    Ok(conn
        .query_row(
            &format!("SELECT {PROVIDER_COLUMNS} FROM desktop_nuvio_provider WHERE repo_url = ? AND id = ?"),
            params![repo_url, id],
            provider_of,
        )
        .optional()?)
}

pub fn save_provider(conn: &Connection, p: &ProviderRow) -> Result<()> {
    conn.execute(
        &format!(
            "INSERT INTO desktop_nuvio_provider({PROVIDER_COLUMNS}) VALUES (?, ?, ?, ?, ?, ?, ?, ?) \
             ON CONFLICT(repo_url, id) DO UPDATE SET enabled = excluded.enabled, code = excluded.code, \
             sha256 = excluded.sha256, version = excluded.version, fetched_at = excluded.fetched_at, \
             error = excluded.error"
        ),
        params![
            p.repo_url,
            p.id,
            p.enabled as i64,
            p.code,
            p.sha256,
            p.version,
            p.fetched_at,
            p.error
        ],
    )?;
    Ok(())
}

pub fn set_provider_enabled(conn: &Connection, repo_url: &str, id: &str, enabled: bool) -> Result<()> {
    conn.execute(
        "UPDATE desktop_nuvio_provider SET enabled = ? WHERE repo_url = ? AND id = ?",
        params![enabled as i64, repo_url, id],
    )?;
    Ok(())
}

/// Drops providers the repository no longer lists.
pub fn retain_providers(conn: &Connection, repo_url: &str, ids: &[String]) -> Result<()> {
    for row in providers(conn)?.into_iter().filter(|p| p.repo_url == repo_url) {
        if !ids.contains(&row.id) {
            conn.execute(
                "DELETE FROM desktop_nuvio_provider WHERE repo_url = ? AND id = ?",
                params![repo_url, row.id],
            )?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn repos_and_providers_round_trip() {
        let conn = crate::open_in_memory().unwrap();
        let repo = RepoRow {
            url: "https://repo.example.test/manifest.json".into(),
            manifest_json: "{\"scrapers\":[]}".into(),
            position: 0,
            added_at: 1,
            updated_at: 1,
        };
        save_repo(&conn, &repo).unwrap();
        let p = ProviderRow {
            repo_url: repo.url.clone(),
            id: "example-json".into(),
            enabled: true,
            code: Some("module.exports = {}".into()),
            sha256: Some("abc".into()),
            version: Some("1.0.0".into()),
            fetched_at: Some(2),
            error: None,
        };
        save_provider(&conn, &p).unwrap();
        save_provider(
            &conn,
            &ProviderRow {
                id: "example-html".into(),
                enabled: false,
                code: None,
                ..p.clone()
            },
        )
        .unwrap();
        assert_eq!(repos(&conn).unwrap(), vec![repo.clone()]);
        assert_eq!(providers(&conn).unwrap().len(), 2);
        set_provider_enabled(&conn, &repo.url, "example-html", true).unwrap();
        assert!(provider(&conn, &repo.url, "example-html").unwrap().unwrap().enabled);
        retain_providers(&conn, &repo.url, &["example-json".into()]).unwrap();
        assert_eq!(providers(&conn).unwrap(), vec![p]);
        remove_repo(&conn, &repo.url).unwrap();
        assert!(repos(&conn).unwrap().is_empty());
        assert!(providers(&conn).unwrap().is_empty());
    }
}
