//! Shared helpers: the golden fixtures, the iOS summary (`MediaFixtureExportTests.summary`) and sha256.

#![allow(dead_code)]

use std::collections::BTreeMap;
use std::path::PathBuf;

use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use yorin_backup::{Backup, BackupAnime, BackupManga, SettingValue, ShioriExtras};

pub fn fixture_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../../contracts/fixtures/backup")
}

pub fn fixture(name: &str) -> Vec<u8> {
    std::fs::read(fixture_dir().join(format!("{name}.tachibk"))).expect("fixture")
}

/// The fixture's uncompressed protobuf.
pub fn raw(name: &str) -> Vec<u8> {
    yorin_backup::decompress(&fixture(name)).unwrap().into_owned()
}

pub fn expected() -> Value {
    let text = std::fs::read_to_string(fixture_dir().join("media_compat_expected.json")).expect("expected json");
    serde_json::from_str(&text).unwrap()
}

pub fn sha256(data: &[u8]) -> String {
    Sha256::digest(data).iter().map(|b| format!("{b:02x}")).collect()
}

/// Top-level field numbers present in raw protobuf (sorted, unique).
pub fn top_level_fields(mut data: &[u8]) -> Vec<u64> {
    fn varint(data: &mut &[u8]) -> u64 {
        let mut result = 0u64;
        let mut shift = 0;
        loop {
            let byte = data[0];
            *data = &data[1..];
            result |= u64::from(byte & 0x7F) << shift;
            if byte & 0x80 == 0 {
                return result;
            }
            shift += 7;
        }
    }
    let mut fields = std::collections::BTreeSet::new();
    while !data.is_empty() {
        let key = varint(&mut data);
        fields.insert(key >> 3);
        match key & 7 {
            0 => {
                varint(&mut data);
            }
            1 => data = &data[8..],
            5 => data = &data[4..],
            2 => {
                let len = varint(&mut data) as usize;
                data = &data[len..];
            }
            other => panic!("wire type {other}"),
        }
    }
    fields.into_iter().collect()
}

fn extras_summary(extras: &ShioriExtras) -> Value {
    json!({
        "formatVersion": extras.format_version,
        "appId": extras.app_id,
        "stremioAddons": extras.stremio_addons.iter().map(|a| json!({
            "transportUrl": a.transport_url, "position": a.position, "enabled": a.enabled, "addedAt": a.added_at,
        })).collect::<Vec<_>>(),
        "mediaSourceRepos": extras.media_source_repos.iter().map(|r| json!({
            "url": r.url, "name": r.name, "kind": r.kind, "signingKey": r.signing_key,
        })).collect::<Vec<_>>(),
        "settings": extras.settings.iter().map(|s| match &s.value {
            SettingValue::Bool(v) => json!({"key": s.key, "type": "bool", "value": v}),
            SettingValue::Int(v) => json!({"key": s.key, "type": "sint64", "value": v}),
            SettingValue::Double(v) => json!({"key": s.key, "type": "double", "value": v}),
            SettingValue::String(v) => json!({"key": s.key, "type": "string", "value": v}),
            SettingValue::Strings(v) => json!({"key": s.key, "type": "strings", "value": v}),
        }).collect::<Vec<_>>(),
    })
}

fn anime_summary(a: &BackupAnime) -> Value {
    json!({
        "source": a.source.to_string(),
        "url": a.url,
        "title": a.title,
        "kind": a.kind,
        "favorite": a.favorite,
        "id": a.id.map(|v| v.to_string()),
        "parentId": a.parent_id.map(|v| v.to_string()),
        "seasonNumber": a.season_number,
        "year": a.year,
        "categories": a.categories,
        "externalIds": a.external_ids.iter().map(|x| json!({"provider": x.provider, "value": x.value})).collect::<Vec<_>>(),
        "stremioRef": a.stremio_ref.as_ref().map(|r| json!({"type": r.kind, "id": r.id})),
        "history": a.history.iter().map(|h| json!({"url": h.url, "lastRead": h.last_read, "readDuration": h.read_duration})).collect::<Vec<_>>(),
        "tracking": a.tracking.iter().map(|t| json!({
            "syncId": t.sync_id, "mediaId": t.media_id, "lastEpisodeSeen": f64::from(t.last_chapter_read),
            "score": f64::from(t.score), "status": t.status, "totalEpisodes": t.total_chapters,
        })).collect::<Vec<_>>(),
        "episodes": a.episodes.iter().map(|e| json!({
            "url": e.url, "name": e.name, "seen": e.seen, "bookmark": e.bookmark, "filler": e.fillermark,
            "positionMs": e.last_second_seen, "durationMs": e.total_seconds,
            "episodeNumber": f64::from(e.episode_number), "seasonNumber": e.season_number,
        })).collect::<Vec<_>>(),
    })
}

/// The JSON iOS writes per fixture into `media_compat_expected.json`.
pub fn summary(backup: &Backup, protobuf: &[u8], detailed: bool) -> Value {
    let episodes: Vec<_> = backup.anime.iter().flat_map(|a| a.episodes.iter()).collect();
    let mut kinds: BTreeMap<String, usize> = BTreeMap::new();
    for a in &backup.anime {
        *kinds.entry(a.kind.to_string()).or_default() += 1;
    }
    let mut tracks: BTreeMap<String, usize> = BTreeMap::new();
    for t in backup.anime.iter().flat_map(|a| a.tracking.iter()) {
        *tracks.entry(t.sync_id.to_string()).or_default() += 1;
    }
    let mut out = json!({
        "protobufSha256": sha256(protobuf),
        "mangaOnlySha256": sha256(&backup.manga_protobuf()),
        "mangaCount": backup.manga.len(),
        "chapterCount": backup.manga.iter().map(|m| m.chapters.len()).sum::<usize>(),
        "mangaTitles": backup.manga.iter().take(3).map(|m: &BackupManga| m.title.clone()).collect::<Vec<_>>(),
        "animeCount": backup.anime.len(),
        "episodeCount": episodes.len(),
        "seenEpisodes": episodes.iter().filter(|e| e.seen).count(),
        "positionMsTotal": episodes.iter().map(|e| e.last_second_seen).sum::<i64>(),
        "durationMsTotal": episodes.iter().map(|e| e.total_seconds).sum::<i64>(),
        "historyCount": backup.anime.iter().map(|a| a.history.len()).sum::<usize>(),
        "animeCategories": backup.anime_categories.iter().map(|c| json!({"name": c.name, "order": c.order, "flags": c.flags})).collect::<Vec<_>>(),
        "animeSources": backup.anime_sources.iter().map(|s| json!({"id": s.source_id.to_string(), "name": s.name})).collect::<Vec<_>>(),
        "kinds": kinds,
        "tracksBySyncId": tracks,
        "topLevelFields": top_level_fields(protobuf),
    });
    if let Some(extras) = &backup.extras {
        out["extras"] = extras_summary(extras);
    }
    if detailed {
        out["anime"] = Value::Array(backup.anime.iter().map(anime_summary).collect());
    }
    out
}

pub fn varint(mut value: u64, out: &mut Vec<u8>) {
    while value >= 0x80 {
        out.push((value as u8 & 0x7F) | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
}

/// One length-delimited field: key, length, payload.
pub fn ld(field: u64, payload: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    varint((field << 3) | 2, &mut out);
    varint(payload.len() as u64, &mut out);
    out.extend_from_slice(payload);
    out
}

/// One varint field.
pub fn vf(field: u64, value: u64) -> Vec<u8> {
    let mut out = Vec::new();
    varint(field << 3, &mut out);
    varint(value, &mut out);
    out
}

/// Every field as (number, raw payload); scalar payloads are left empty.
pub fn split_fields(mut data: &[u8]) -> Vec<(u64, Vec<u8>)> {
    fn read(data: &mut &[u8]) -> u64 {
        let mut result = 0u64;
        let mut shift = 0;
        loop {
            let byte = data[0];
            *data = &data[1..];
            result |= u64::from(byte & 0x7F) << shift;
            if byte & 0x80 == 0 {
                return result;
            }
            shift += 7;
        }
    }
    let mut out = Vec::new();
    while !data.is_empty() {
        let key = read(&mut data);
        let payload = match key & 7 {
            0 => {
                read(&mut data);
                Vec::new()
            }
            1 => {
                data = &data[8..];
                Vec::new()
            }
            5 => {
                data = &data[4..];
                Vec::new()
            }
            _ => {
                let len = read(&mut data) as usize;
                let p = data[..len].to_vec();
                data = &data[len..];
                p
            }
        };
        out.push((key >> 3, payload));
    }
    out
}

/// JSON equality where numbers compare by value (`1` == `1.0`), as `NSDictionary` equality does.
pub fn json_eq(a: &Value, b: &Value, path: &str) -> Result<(), String> {
    match (a, b) {
        (Value::Number(x), Value::Number(y)) => {
            let same = match (x.as_i64(), y.as_i64()) {
                (Some(i), Some(j)) => i == j,
                _ => x.as_f64() == y.as_f64(),
            };
            if same {
                Ok(())
            } else {
                Err(format!("{path}: {x} != {y}"))
            }
        }
        (Value::Array(x), Value::Array(y)) => {
            if x.len() != y.len() {
                return Err(format!("{path}: length {} != {}", x.len(), y.len()));
            }
            for (i, (p, q)) in x.iter().zip(y).enumerate() {
                json_eq(p, q, &format!("{path}[{i}]"))?;
            }
            Ok(())
        }
        (Value::Object(x), Value::Object(y)) => {
            let xk: std::collections::BTreeSet<_> = x.keys().collect();
            let yk: std::collections::BTreeSet<_> = y.keys().collect();
            if xk != yk {
                return Err(format!("{path}: keys {xk:?} != {yk:?}"));
            }
            for (k, v) in x {
                json_eq(v, &y[k], &format!("{path}.{k}"))?;
            }
            Ok(())
        }
        _ if a == b => Ok(()),
        _ => Err(format!("{path}: {a} != {b}")),
    }
}
