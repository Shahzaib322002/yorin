//! Cloud sync against a scripted server that keeps rows like `sync_push` / `sync_pull` do (merge rule, revs,
//! paging), with the desktop database in memory.

use std::sync::{Arc, Mutex};

use serde_json::{json, Value};
use yorin_account::{
    engine::{self, PUSH_BATCH},
    http::{HttpRequest, HttpResponse, MockHttp},
    merge::{incoming_wins, Table},
    store, time, Client,
};
use yorin_db::rusqlite::{params, Connection};

#[derive(Clone, Debug)]
struct ServerRow {
    table: Table,
    wire: Value,
    key: String,
    updated_at: i64,
    rev: i64,
}

#[derive(Default)]
struct Server {
    rows: Vec<ServerRow>,
    rev: i64,
    /// Rows per pull page (all tables together).
    page: usize,
    pushes: Vec<usize>,
    pulls: Vec<i64>,
}

fn key_of(table: Table, w: &Value) -> String {
    match table {
        Table::Library => w["item_key"].as_str().unwrap().to_string(),
        Table::Progress => format!(
            "{}\n{}",
            w["item_key"].as_str().unwrap(),
            w["unit_key"].as_str().unwrap()
        ),
        Table::Categories => w["category_key"].as_str().unwrap().to_string(),
    }
}

impl Server {
    fn put(&mut self, table: Table, wire: Value) {
        let key = key_of(table, &wire);
        let at = time::parse_iso(wire["updated_at"].as_str().unwrap()).unwrap();
        let existing = self.rows.iter().position(|r| r.table == table && r.key == key);
        let wins = incoming_wins(
            table,
            existing.map(|i| (self.rows[i].updated_at, &self.rows[i].wire["data"])),
            at,
            &wire["data"],
            false,
        ) || existing.is_none();
        if !wins {
            return;
        }
        self.rev += 1;
        let row = ServerRow {
            table,
            wire,
            key,
            updated_at: at,
            rev: self.rev,
        };
        match existing {
            Some(i) => self.rows[i] = row,
            None => self.rows.push(row),
        }
    }

    fn handle(&mut self, req: &HttpRequest) -> HttpResponse {
        assert_eq!(req.header_value("Authorization"), Some("Bearer tok"));
        let body = req.body_json();
        if req.url.ends_with("/rpc/sync_push") {
            let changes = &body["p_changes"];
            let mut n = 0;
            for table in Table::ALL {
                for w in changes[table.name()].as_array().unwrap() {
                    self.put(table, w.clone());
                    n += 1;
                }
            }
            assert!(n <= PUSH_BATCH, "a push of {n} rows");
            self.pushes.push(n);
            return HttpResponse::json(200, &json!(n));
        }
        if req.url.ends_with("/rpc/sync_pull") {
            let cursor = body["p_cursor"].as_i64().unwrap();
            self.pulls.push(cursor);
            let mut after: Vec<&ServerRow> = self.rows.iter().filter(|r| r.rev > cursor).collect();
            after.sort_by_key(|r| r.rev);
            let page = self.page.max(1);
            let more = after.len() > page;
            after.truncate(page);
            let mut out = json!({ "library": [], "progress": [], "categories": [], "more": more,
                                  "server_time": time::iso(1_000_000_000_000) });
            let mut top = cursor;
            for r in after {
                let mut w = r.wire.clone();
                w["rev"] = json!(r.rev);
                out[r.table.name()].as_array_mut().unwrap().push(w);
                top = top.max(r.rev);
            }
            out["cursor"] = json!(top);
            return HttpResponse::json(200, &out);
        }
        panic!("unexpected {}", req.url)
    }
}

fn setup(page: usize) -> (Client, Arc<Mutex<Server>>, Arc<MockHttp>) {
    let server = Arc::new(Mutex::new(Server {
        page,
        ..Default::default()
    }));
    let s = server.clone();
    let http = Arc::new(MockHttp::new(move |req| s.lock().unwrap().handle(req)));
    (
        Client::with_project(http.clone(), "https://x.supabase.co", "pk"),
        server,
        http,
    )
}

fn db() -> Mutex<Connection> {
    let conn = yorin_db::open_in_memory().unwrap();
    conn.execute("UPDATE sync_flags SET clock = ?", [999_999_000_000i64])
        .unwrap();
    Mutex::new(conn)
}

/// Server clock = device clock (the test server answers 1_000_000_000_000 and `now` says the same).
const NOW: i64 = 1_000_000_000_000;
fn now() -> i64 {
    NOW
}

fn add_manga(conn: &Connection) -> i64 {
    conn.execute(
        "INSERT INTO mangas(source, url, title, status, thumbnail_url, favorite, initialized, viewer, hideTitle, chapter_flags, date_added) \
         VALUES (2, '/m', 'Berserk', 1, 'https://c/b.jpg', 1, 1, 0, 0, 0, 5)",
        [],
    )
    .unwrap();
    let id = conn.last_insert_rowid();
    for (i, read) in [(1, true), (2, false)] {
        conn.execute(
            "INSERT INTO chapters(manga_id, url, name, read, bookmark, last_page_read, pages_left, chapter_number, source_order, date_fetch, date_upload) \
             VALUES (?, ?, ?, ?, 0, ?, 0, ?, ?, 0, 0)",
            params![id, format!("/m/{i}"), format!("Chapter {i}"), read, if read { 20 } else { 0 }, i as f64, 10 - i],
        )
        .unwrap();
    }
    conn.execute(
        "INSERT INTO categories(name, sort, flags, manga_order) VALUES ('Reading', 1, 0, '')",
        [],
    )
    .unwrap();
    let cat = conn.last_insert_rowid();
    conn.execute(
        "INSERT INTO mangas_categories(manga_id, category_id) VALUES (?, ?)",
        params![id, cat],
    )
    .unwrap();
    id
}

fn add_anime(conn: &Connection) -> i64 {
    conn.execute(
        "INSERT INTO media(kind, source_id, url, title, favorite, date_added) VALUES (0, 7, '/a', 'Frieren', 1, 9)",
        [],
    )
    .unwrap();
    let id = conn.last_insert_rowid();
    // Sub and dub of episode 1 share a key; episode 2 is half watched.
    for (url, number, seen, pos) in [
        ("/a/1-sub", 1.0, true, 0),
        ("/a/1-dub", 1.0, false, 0),
        ("/a/2", 2.0, false, 600_000),
    ] {
        conn.execute(
            "INSERT INTO media_episode(media_id, url, name, episode_number, season_number, seen, position_ms, duration_ms) \
             VALUES (?, ?, 'Ep', ?, -1, ?, ?, 1400000)",
            params![id, url, number, seen, pos],
        )
        .unwrap();
    }
    conn.execute(
        "INSERT INTO media_external_id(media_id, provider, value) VALUES (?, 'anilist', '154587')",
        [id],
    )
    .unwrap();
    id
}

#[tokio::test]
async fn first_sign_in_pushes_everything_with_contract_keys() {
    let (client, server, _) = setup(1000);
    let db = db();
    add_manga(&db.lock().unwrap());
    add_anime(&db.lock().unwrap());
    let report = engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    let s = server.lock().unwrap();
    let keys: Vec<(Table, String)> = s.rows.iter().map(|r| (r.table, r.key.clone())).collect();
    for want in [
        (Table::Library, "manga:2:/m".to_string()),
        (Table::Library, "media:7:/a".into()),
        (Table::Progress, "manga:2:/m\nch:/m/1".into()),
        (Table::Progress, "media:7:/a\nep:1:1".into()),
        (Table::Progress, "media:7:/a\nep:1:2".into()),
        (Table::Categories, "manga:reading".into()),
    ] {
        assert!(keys.contains(&want), "missing {want:?} in {keys:?}");
    }
    // The unread chapter is not a row.
    assert!(!keys.iter().any(|(_, k)| k.ends_with("ch:/m/2")));
    assert_eq!(report.pushed as usize, s.rows.len());
    let lib = s.rows.iter().find(|r| r.key == "manga:2:/m").unwrap();
    assert_eq!(lib.wire["kind"], "manga");
    assert_eq!(lib.wire["data"]["categories"], json!(["manga:reading"]));
    assert_eq!(lib.wire["data"]["source_id"], "2");
    let anime = s.rows.iter().find(|r| r.key == "media:7:/a").unwrap();
    assert_eq!(
        (
            anime.wire["kind"].as_str(),
            anime.wire["data"]["external_ids"]["anilist"].as_str()
        ),
        (Some("anime"), Some("154587"))
    );
    let ep1 = s.rows.iter().find(|r| r.key == "media:7:/a\nep:1:1").unwrap();
    assert_eq!(ep1.wire["data"]["watched"], true);
    let ep2 = s.rows.iter().find(|r| r.key == "media:7:/a\nep:1:2").unwrap();
    assert_eq!(ep2.wire["data"]["position_ms"], 600_000);
    // Stamped rows carry the trigger time; the cursor moved to the end.
    assert_eq!(ep2.updated_at, 999_999_000_000);
    drop(s);

    // A second sync has nothing to push.
    let again = engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    assert_eq!(again.pushed, 0);
    assert_eq!(again.applied, 0);
    assert_eq!(store::counts(&db.lock().unwrap()).unwrap().library, 2);
}

#[tokio::test]
async fn newer_cloud_rows_apply_and_older_ones_lose() {
    let (client, server, _) = setup(1000);
    let db = db();
    let manga = add_manga(&db.lock().unwrap());
    let anime = add_anime(&db.lock().unwrap());
    engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    {
        let mut s = server.lock().unwrap();
        let later = time::iso(999_999_500_000);
        let earlier = time::iso(999_000_000_000);
        // Another device read chapter 2, watched episode 2 and dropped the manga from a category;
        // an offline device's older un-watch of episode 1 must lose.
        s.put(Table::Progress, json!({ "item_key": "manga:2:/m", "unit_key": "ch:/m/2", "data": { "read": true, "last_page": 18 }, "updated_at": later, "deleted": false }));
        s.put(Table::Progress, json!({ "item_key": "media:7:/a", "unit_key": "ep:1:2", "data": { "watched": true, "position_ms": 1400000, "duration_ms": 1400000 }, "updated_at": later, "deleted": false }));
        s.put(Table::Progress, json!({ "item_key": "media:7:/a", "unit_key": "ep:1:1", "data": { "watched": false, "position_ms": 0 }, "updated_at": earlier, "deleted": false }));
        s.put(Table::Library, json!({ "item_key": "manga:2:/m", "kind": "manga", "data": { "title": "Berserk", "favorite": true, "categories": [], "extra": 1 }, "updated_at": later, "deleted": false }));
        // A title only the cloud has, in a category only the cloud has.
        s.put(Table::Categories, json!({ "category_key": "anime:airing", "data": { "name": "Airing", "order": 3, "kind": "anime" }, "updated_at": later, "deleted": false }));
        s.put(Table::Library, json!({ "item_key": "media:8:/x", "kind": "tv", "data": { "title": "Severance", "favorite": true, "categories": ["anime:airing"], "external_ids": { "imdb": "tt11280740" } }, "updated_at": later, "deleted": false }));
    }
    let report = engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    assert!(report.applied >= 4, "{report:?}");
    let conn = db.lock().unwrap();
    let read: bool = conn
        .query_row("SELECT read FROM chapters WHERE url = '/m/2'", [], |r| r.get(0))
        .unwrap();
    assert!(read);
    let (seen, pos): (bool, i64) = conn
        .query_row(
            "SELECT seen, position_ms FROM media_episode WHERE url = '/a/2'",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert!(seen && pos == 1_400_000);
    let sub_seen: bool = conn
        .query_row("SELECT seen FROM media_episode WHERE url = '/a/1-sub'", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert!(sub_seen, "an older un-watch is ignored");
    let cats: i64 = conn
        .query_row(
            "SELECT count(*) FROM mangas_categories WHERE manga_id = ?",
            [manga],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(cats, 0);
    let (title, kind, fav): (String, i64, bool) = conn
        .query_row(
            "SELECT title, kind, favorite FROM media WHERE source_id = 8 AND url = '/x'",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!((title.as_str(), kind, fav), ("Severance", 1, true));
    let in_airing: i64 = conn
        .query_row(
            "SELECT count(*) FROM media_categories mc JOIN media_category c ON c._id = mc.category_id \
             JOIN media m ON m._id = mc.media_id WHERE c.name = 'Airing' AND m.url = '/x'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(in_airing, 1);
    // The applied changes were stamped with the cloud's time, not sent back as local edits.
    let stamped: i64 = conn
        .query_row("SELECT updated_at FROM media_sync_changes WHERE entity = 'episode' AND key = '7\n/a\n/a/2' AND field = 'seen'", [], |r| r.get(0))
        .unwrap();
    assert_eq!(stamped, 999_999_500_000);
    let _ = anime;
    drop(conn);
    let s = server.lock().unwrap();
    // The offline device's row was overwritten by this device's newer watched mark.
    let ep1 = s.rows.iter().find(|r| r.key == "media:7:/a\nep:1:1").unwrap();
    assert_eq!(ep1.wire["data"]["watched"], true);
    // The cloud's "anime:airing" is the local "Airing": no "media:airing" copy, and nothing was deleted.
    assert!(!s.rows.iter().any(|r| r.key == "media:airing"));
    assert!(!s.rows.iter().any(|r| r.wire["deleted"] == true));
    drop(s);

    // Nothing left to do.
    let revs = server.lock().unwrap().rev;
    let again = engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    let s = server.lock().unwrap();
    let changed: Vec<_> = s.rows.iter().filter(|r| r.rev > revs).map(|r| &r.wire).collect();
    assert_eq!((again.pushed, again.applied), (0, 0), "{changed:?}");
}

#[tokio::test]
async fn local_changes_after_a_sync_are_pushed() {
    let (client, server, _) = setup(1000);
    let db = db();
    let manga = add_manga(&db.lock().unwrap());
    engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    {
        let conn = db.lock().unwrap();
        conn.execute("UPDATE sync_flags SET clock = ?", [999_999_900_000i64])
            .unwrap();
        conn.execute(
            "UPDATE chapters SET read = 1, last_page_read = 5 WHERE url = '/m/2'",
            [],
        )
        .unwrap();
        conn.execute("UPDATE mangas SET favorite = 0 WHERE _id = ?", [manga])
            .unwrap();
        conn.execute("DELETE FROM categories WHERE name = 'Reading'", [])
            .unwrap();
    }
    let report = engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    assert_eq!(report.pushed, 3, "{report:?}");
    let s = server.lock().unwrap();
    let ch = s.rows.iter().find(|r| r.key == "manga:2:/m\nch:/m/2").unwrap();
    assert_eq!(
        (ch.wire["data"]["read"].as_bool(), ch.updated_at),
        (Some(true), 999_999_900_000)
    );
    let lib = s.rows.iter().find(|r| r.key == "manga:2:/m").unwrap();
    assert_eq!(lib.wire["data"]["favorite"], false);
    let cat = s.rows.iter().find(|r| r.key == "manga:reading").unwrap();
    assert_eq!(cat.wire["deleted"], true);
}

#[tokio::test]
async fn pushes_are_batched_and_pulls_page_with_more() {
    let (client, server, http) = setup(7);
    let db = db();
    {
        let conn = db.lock().unwrap();
        let id = add_manga(&conn);
        let tx = conn.unchecked_transaction().unwrap();
        for i in 0..(PUSH_BATCH + 500) {
            tx.execute(
                "INSERT INTO chapters(manga_id, url, name, read, bookmark, last_page_read, pages_left, chapter_number, source_order, date_fetch, date_upload) \
                 VALUES (?, ?, 'c', 1, 0, 0, 0, ?, 0, 0, 0)",
                params![id, format!("/bulk/{i}"), i as f64],
            )
            .unwrap();
        }
        tx.commit().unwrap();
    }
    let report = engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    {
        let s = server.lock().unwrap();
        assert_eq!(s.pushes.len(), 2);
        assert!(s.pushes.iter().all(|n| *n <= PUSH_BATCH));
        assert_eq!(s.pushes.iter().sum::<usize>(), report.pushed as usize);
        assert!(s.rows.len() > PUSH_BATCH);
    }

    // A fresh device pulls it all, 7 rows a page, following the cursor.
    let other = Mutex::new(yorin_db::open_in_memory().unwrap());
    let before = http.requests().len();
    engine::pull_all(&client, "tok", &other, &now).await.unwrap();
    let s = server.lock().unwrap();
    let pages = http.requests().len() - before;
    assert_eq!(pages, s.rows.len().div_ceil(7));
    let cursors = &s.pulls[s.pulls.len() - pages..];
    assert!(cursors.windows(2).all(|w| w[1] > w[0]), "cursor moves forward");
    let conn = other.lock().unwrap();
    let stored: i64 = conn
        .query_row("SELECT count(*) FROM desktop_cloud_row", [], |r| r.get(0))
        .unwrap();
    assert_eq!(stored as usize, s.rows.len());
    assert_eq!(store::meta_i64(&conn, store::META_CURSOR).unwrap(), s.rev);
}

#[tokio::test]
async fn another_account_starts_from_scratch() {
    let (client, _, _) = setup(1000);
    let db = db();
    add_manga(&db.lock().unwrap());
    engine::run(&client, "tok", "u1", &db, &now).await.unwrap();
    assert!(store::meta_i64(&db.lock().unwrap(), store::META_CURSOR).unwrap() > 0);
    store::bind_user(&db.lock().unwrap(), "u2").unwrap();
    let conn = db.lock().unwrap();
    assert_eq!(store::meta_i64(&conn, store::META_CURSOR).unwrap(), 0);
    let n: i64 = conn
        .query_row("SELECT count(*) FROM desktop_cloud_row", [], |r| r.get(0))
        .unwrap();
    assert_eq!(n, 0);
    // Local data stays.
    let m: i64 = conn.query_row("SELECT count(*) FROM mangas", [], |r| r.get(0)).unwrap();
    assert_eq!(m, 1);
}
