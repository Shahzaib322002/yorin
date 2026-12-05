//! JNI for `mihon.feature.media.torrent.TorrentNative`. Every call blocks; Kotlin calls them off the main thread.
//! Errors and panics become a `java.io.IOException`.

pub mod server;
pub mod service;

use std::{
    panic::{catch_unwind, AssertUnwindSafe},
    path::PathBuf,
};

use jni::{
    objects::{JClass, JObjectArray, JString},
    sys::{jint, jlong, jlongArray, jstring},
    JNIEnv,
};
use yorin_torrent::TorrentSpec;

fn throw(env: &mut JNIEnv, message: &str) {
    let _ = env.throw_new("java/io/IOException", message);
}

/// Runs `f`, turning a panic into an error.
fn guarded<T>(f: impl FnOnce() -> Result<T, String>) -> Result<T, String> {
    catch_unwind(AssertUnwindSafe(f)).unwrap_or_else(|p| {
        let text = p
            .downcast_ref::<String>()
            .cloned()
            .or_else(|| p.downcast_ref::<&str>().map(|s| s.to_string()))
            .unwrap_or_else(|| "panic".into());
        Err(format!("Torrent engine error: {text}"))
    })
}

fn string(env: &mut JNIEnv, s: &JString) -> Option<String> {
    if s.is_null() {
        return None;
    }
    env.get_string(s).ok().map(String::from)
}

#[no_mangle]
pub extern "system" fn Java_mihon_feature_media_torrent_TorrentNative_start<'l>(
    mut env: JNIEnv<'l>,
    _: JClass<'l>,
    cache_dir: JString<'l>,
    cap_bytes: jlong,
) -> jint {
    let Some(dir) = string(&mut env, &cache_dir) else {
        throw(&mut env, "No cache folder");
        return -1;
    };
    let config = service::config(PathBuf::from(dir), u64::try_from(cap_bytes).unwrap_or(0));
    match guarded(|| service::start(config)) {
        Ok(port) => jint::from(port),
        Err(e) => {
            throw(&mut env, &e);
            -1
        }
    }
}

#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub extern "system" fn Java_mihon_feature_media_torrent_TorrentNative_open<'l>(
    mut env: JNIEnv<'l>,
    _: JClass<'l>,
    info_hash: JString<'l>,
    file_idx: jint,
    sources: JObjectArray<'l>,
    filename: JString<'l>,
    season: jint,
    episode: jint,
    name: JString<'l>,
    token: JString<'l>,
) -> jlong {
    let hash = string(&mut env, &info_hash).unwrap_or_default();
    let mut list = vec![];
    let count = env.get_array_length(&sources).unwrap_or(0);
    for i in 0..count {
        if let Ok(item) = env.get_object_array_element(&sources, i) {
            if let Some(s) = string(&mut env, &JString::from(item)) {
                list.push(s);
            }
        }
    }
    let Some(mut spec) =
        TorrentSpec::new(&hash, (file_idx >= 0).then_some(i64::from(file_idx)), &list)
    else {
        throw(&mut env, "Not a torrent info hash");
        return -1;
    };
    spec.filename = string(&mut env, &filename);
    spec.name = string(&mut env, &name);
    spec.episode = (season >= 0 && episode >= 0).then_some((season as u32, episode as u32));
    let token = string(&mut env, &token).unwrap_or_default();
    match guarded(|| service::open(spec, token)) {
        Ok(id) => id as jlong,
        Err(e) => {
            throw(&mut env, &e);
            -1
        }
    }
}

#[no_mangle]
pub extern "system" fn Java_mihon_feature_media_torrent_TorrentNative_status<'l>(
    env: JNIEnv<'l>,
    _: JClass<'l>,
    id: jlong,
) -> jlongArray {
    let (values, _) =
        guarded(|| Ok(service::status(id as u64))).unwrap_or(([4, 0, 0, 0, 0, 0, 0, 0], None));
    let Ok(array) = env.new_long_array(values.len() as i32) else {
        return std::ptr::null_mut();
    };
    let _ = env.set_long_array_region(&array, 0, &values);
    array.into_raw()
}

#[no_mangle]
pub extern "system" fn Java_mihon_feature_media_torrent_TorrentNative_error<'l>(
    env: JNIEnv<'l>,
    _: JClass<'l>,
    id: jlong,
) -> jstring {
    let error = guarded(|| Ok(service::status(id as u64).1)).unwrap_or_else(Some);
    match error.and_then(|e| env.new_string(e).ok()) {
        Some(s) => s.into_raw(),
        None => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "system" fn Java_mihon_feature_media_torrent_TorrentNative_close<'l>(
    _: JNIEnv<'l>,
    _: JClass<'l>,
    id: jlong,
) {
    let _ = guarded(|| {
        service::close(id as u64);
        Ok(())
    });
}

#[no_mangle]
pub extern "system" fn Java_mihon_feature_media_torrent_TorrentNative_pauseAll<'l>(
    _: JNIEnv<'l>,
    _: JClass<'l>,
) {
    let _ = guarded(|| {
        service::pause_all();
        Ok(())
    });
}

#[no_mangle]
pub extern "system" fn Java_mihon_feature_media_torrent_TorrentNative_resumeAll<'l>(
    _: JNIEnv<'l>,
    _: JClass<'l>,
) {
    let _ = guarded(|| {
        service::resume_all();
        Ok(())
    });
}

#[no_mangle]
pub extern "system" fn Java_mihon_feature_media_torrent_TorrentNative_stop<'l>(
    _: JNIEnv<'l>,
    _: JClass<'l>,
) {
    let _ = guarded(|| {
        service::stop();
        Ok(())
    });
}
