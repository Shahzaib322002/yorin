//! Aidoku sources for Yorin desktop: `.aix` packages (a source's WebAssembly, `source.json`, filters, settings and
//! icon) installed from Aidoku source lists, run in a sandboxed WebAssembly interpreter.
//!
//! A port of the iOS `AixRuntime` (`apps/ios/Packages/MangaKit/Sources/AixRuntime`), with the same import set,
//! names, ABI and behaviour. It runs the current source API (aidoku-rs, postcard values); lists for the old API
//! are refused with a clear message, as on iOS.
//!
//! The interpreter is `wasmi`: pure Rust and small, with no JIT, so it needs no executable-memory entitlement on
//! macOS and behaves the same on every platform (iOS uses WasmKit, an interpreter too). Sources only reach the
//! network through the app's guarded client and the imports below; they get no file system, clock beyond the
//! date, or other host access.

mod canvas;
pub mod dates;
pub mod defaults;
mod error;
pub mod filters;
pub mod host;
mod html;
mod imports;
mod js;
pub mod models;
mod net;
pub mod package;
pub mod postcard;
pub mod settings;
pub mod source;

#[cfg(test)]
mod tests;

use std::{future::Future, pin::Pin, sync::Arc};

pub use defaults::{MemoryStore, SettingsStore};
pub use error::AixError;
pub use package::{ListEntry, Package, SourceList};
pub use source::{AixSource, SourceEnv, SourcePage};

pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// Where a source's HTTP requests go: the guarded `yorin_net::Net` in the app, fixtures in tests.
pub trait Network: Send + Sync + 'static {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, yorin_net::NetError>>;
}

impl Network for Arc<yorin_net::Net> {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, yorin_net::NetError>> {
        let net = self.clone();
        Box::pin(async move { yorin_net::Net::send(&net, request).await })
    }
}

/// Kotlin's `generateId` (the same as `yorin_js::generate_source_id` and iOS `SourceID.generate`): the first 8 bytes
/// of MD5("<name lowercased>/<lang>/<versionId>"), big-endian, sign bit cleared.
pub fn generate_source_id(name: &str, lang: &str, version_id: i64) -> i64 {
    let digest = md5(format!("{}/{}/{}", name.to_lowercase(), lang, version_id).as_bytes());
    let mut bytes = [0u8; 8];
    bytes.copy_from_slice(&digest[..8]);
    (u64::from_be_bytes(bytes) & i64::MAX as u64) as i64
}

fn md5(data: &[u8]) -> [u8; 16] {
    use md5::{Digest, Md5};
    Md5::digest(data).into()
}
