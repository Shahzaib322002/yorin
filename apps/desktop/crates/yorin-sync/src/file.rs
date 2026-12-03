//! The files themselves: `devices/<installID>.json` (`SyncFile.swift`) and `media/<installID>.json.gz`
//! (`MediaSyncFile.swift`), with their versioning: `fv` is the format that wrote the file, `mr` the oldest reader
//! that understands it; a reader older than `mr` skips the file and says so.

use std::io::{Read, Write};

use serde::Serialize;
use serde_json::Value;

use crate::json::{self, as_obj, int, opt, req, string, DResult, Obj, J};
use crate::media_model::MediaSyncSnapshot;
use crate::model::{Millis, SyncExtras, SyncSnapshot};

/// One app install taking part in sync (`SyncDevice`; every key written and required).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SyncDevice {
    pub install_id: String,
    pub name: String,
    /// "Yorin", "Shiori", "Tachiyomi".
    pub brand: String,
    /// "iPhone", "MacBook Pro".
    pub model: String,
    pub app_version: String,
}

impl SyncDevice {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("id", J::str(&self.install_id));
        o.put("n", J::str(&self.name));
        o.put("b", J::str(&self.brand));
        o.put("m", J::str(&self.model));
        o.put("v", J::str(&self.app_version));
        o.done()
    }

    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "device")?;
        Ok(Self {
            install_id: string(req(o, "id")?, "id")?,
            name: string(req(o, "n")?, "n")?,
            brand: string(req(o, "b")?, "b")?,
            model: string(req(o, "m")?, "m")?,
            app_version: string(req(o, "v")?, "v")?,
        })
    }
}

/// Why a file could not be taken in.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum FileError {
    /// `SyncFileError.newerFormat`, with iOS's message.
    #[error("{device} uses a newer sync format. Update the app on this device to sync with it.")]
    NewerFormat { device: String, format: i64 },
    #[error("the file isn't a readable sync file ({0})")]
    Invalid(String),
}

/// `Shiori Sync/devices/<installID>.json`: one device's snapshot and who wrote it.
#[derive(Debug, Clone, PartialEq)]
pub struct SyncFile {
    pub format: i64,
    pub min_reader: i64,
    pub device: SyncDevice,
    /// When the file was written, in milliseconds.
    pub written_at: Millis,
    pub snapshot: SyncSnapshot,
    /// Settings and custom covers; files from older builds (and desktop) have none.
    pub extras: Option<SyncExtras>,
}

impl SyncFile {
    /// 2 added extras and category sorts; 3 added the device behind each reading position (`pd`).
    pub const FORMAT_VERSION: i64 = 3;
    pub const MIN_READER_VERSION: i64 = 1;

    pub fn new(device: SyncDevice, written_at: Millis, snapshot: SyncSnapshot, extras: Option<SyncExtras>) -> Self {
        Self {
            format: Self::FORMAT_VERSION,
            min_reader: Self::MIN_READER_VERSION,
            device,
            written_at,
            snapshot,
            extras: extras.filter(|e| !e.is_empty()),
        }
    }

    /// Plain JSON, sorted keys, slashes unescaped (`SyncFile.encoded`).
    pub fn encoded(&self) -> Vec<u8> {
        let mut o = Obj::new();
        o.put("fv", J::Int(self.format));
        o.put("mr", J::Int(self.min_reader));
        o.put("d", self.device.to_j());
        o.put("at", J::Int(self.written_at));
        o.put("s", self.snapshot.to_j());
        o.put_opt("x", self.extras.as_ref().map(SyncExtras::to_j));
        json::encode(&o.done(), false).into_bytes()
    }

    /// Reads a file, plain or gzipped JSON. A file whose `mr` is newer than this reader is refused.
    pub fn decode(data: &[u8]) -> Result<Self, FileError> {
        let value = parse(data)?;
        let (format, device) = check_header(&value, Self::FORMAT_VERSION)?;
        let read = || -> DResult<Self> {
            let o = as_obj(&value, "file")?;
            Ok(Self {
                format,
                min_reader: int(req(o, "mr")?, "mr")?,
                device,
                written_at: int(req(o, "at")?, "at")?,
                snapshot: SyncSnapshot::from_j(req(o, "s")?)?,
                extras: opt(o, "x").map(SyncExtras::from_j).transpose()?,
            })
        };
        read().map_err(FileError::Invalid)
    }
}

/// `Shiori Sync/media/<installID>.json.gz`: one device's media snapshot, gzipped JSON.
#[derive(Debug, Clone, PartialEq)]
pub struct MediaSyncFile {
    pub format: i64,
    pub min_reader: i64,
    pub device: SyncDevice,
    pub written_at: Millis,
    pub snapshot: MediaSyncSnapshot,
}

impl MediaSyncFile {
    pub const FORMAT_VERSION: i64 = 1;
    pub const MIN_READER_VERSION: i64 = 1;

    pub fn new(device: SyncDevice, written_at: Millis, snapshot: MediaSyncSnapshot) -> Self {
        Self {
            format: Self::FORMAT_VERSION,
            min_reader: Self::MIN_READER_VERSION,
            device,
            written_at,
            snapshot,
        }
    }

    /// The JSON before compression.
    pub fn json(&self) -> Vec<u8> {
        let mut o = Obj::new();
        o.put("fv", J::Int(self.format));
        o.put("mr", J::Int(self.min_reader));
        o.put("d", self.device.to_j());
        o.put("at", J::Int(self.written_at));
        o.put("s", self.snapshot.to_j());
        json::encode(&o.done(), false).into_bytes()
    }

    /// Gzipped JSON (`MediaSyncFile.encoded`).
    pub fn encoded(&self) -> Vec<u8> {
        let mut encoder = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
        encoder.write_all(&self.json()).expect("writing to memory");
        encoder.finish().expect("writing to memory")
    }

    /// Reads a file, gzipped or plain JSON.
    pub fn decode(data: &[u8]) -> Result<Self, FileError> {
        let value = parse(data)?;
        let (format, device) = check_header(&value, Self::FORMAT_VERSION)?;
        let read = || -> DResult<Self> {
            let o = as_obj(&value, "file")?;
            Ok(Self {
                format,
                min_reader: int(req(o, "mr")?, "mr")?,
                device,
                written_at: int(req(o, "at")?, "at")?,
                snapshot: MediaSyncSnapshot::from_j(req(o, "s")?)?,
            })
        };
        read().map_err(FileError::Invalid)
    }
}

/// `Gzip.isGzip`: more than two bytes starting 1F 8B.
pub(crate) fn is_gzip(data: &[u8]) -> bool {
    data.len() > 2 && data[0] == 0x1F && data[1] == 0x8B
}

fn parse(data: &[u8]) -> Result<Value, FileError> {
    let json = if is_gzip(data) {
        let mut out = Vec::new();
        flate2::read::MultiGzDecoder::new(data)
            .read_to_end(&mut out)
            .map_err(|e| FileError::Invalid(format!("gzip: {e}")))?;
        out
    } else {
        data.to_vec()
    };
    serde_json::from_slice(&json).map_err(|e| FileError::Invalid(e.to_string()))
}

/// Just enough of a file to tell whether the rest can be read (`SyncFileHeader`).
fn check_header(value: &Value, reader: i64) -> Result<(i64, SyncDevice), FileError> {
    let header = || -> DResult<(i64, i64, SyncDevice)> {
        let o = as_obj(value, "file")?;
        Ok((
            int(req(o, "fv")?, "fv")?,
            int(req(o, "mr")?, "mr")?,
            SyncDevice::from_j(req(o, "d")?)?,
        ))
    };
    let (format, min_reader, device) = header().map_err(FileError::Invalid)?;
    if min_reader > reader {
        return Err(FileError::NewerFormat {
            device: device.name,
            format,
        });
    }
    Ok((format, device))
}
