//! The binary format sources and the host exchange values in: serde's
//! [postcard](https://postcard.jamesmunns.com/wire-format) wire format (iOS `Postcard.swift`).
//!
//! Unsigned integers are LEB128 varints, signed ones are zigzag-encoded first, floats are little-endian IEEE 754,
//! strings and sequences carry a varint length, `Option` is a `0`/`1` tag, an enum is a varint variant index followed
//! by its fields, and a struct is just its fields in declaration order.

use std::collections::BTreeMap;

#[derive(Default)]
pub struct Writer {
    pub bytes: Vec<u8>,
}

impl Writer {
    pub fn encode(body: impl FnOnce(&mut Writer)) -> Vec<u8> {
        let mut w = Writer::default();
        body(&mut w);
        w.bytes
    }

    pub fn varint(&mut self, mut value: u64) {
        while value >= 0x80 {
            self.bytes.push((value as u8 & 0x7F) | 0x80);
            value >>= 7;
        }
        self.bytes.push(value as u8);
    }

    pub fn int(&mut self, value: i64) {
        self.varint(((value << 1) ^ (value >> 63)) as u64);
    }

    pub fn bool(&mut self, value: bool) {
        self.bytes.push(value as u8);
    }

    pub fn f32(&mut self, value: f32) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    pub fn f64(&mut self, value: f64) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    pub fn raw(&mut self, bytes: &[u8]) {
        self.bytes.extend_from_slice(bytes);
    }

    pub fn string(&mut self, value: &str) {
        self.varint(value.len() as u64);
        self.bytes.extend_from_slice(value.as_bytes());
    }

    pub fn optional<T>(&mut self, value: Option<&T>, write: impl FnOnce(&mut Writer, &T)) {
        match value {
            None => self.bytes.push(0),
            Some(v) => {
                self.bytes.push(1);
                write(self, v);
            }
        }
    }

    pub fn opt_string(&mut self, value: Option<&String>) {
        self.optional(value, |w, s| w.string(s));
    }

    pub fn strings(&mut self, values: &[String]) {
        self.varint(values.len() as u64);
        for v in values {
            self.string(v);
        }
    }

    pub fn opt_strings(&mut self, values: Option<&Vec<String>>) {
        self.optional(values, |w, v| w.strings(v));
    }

    /// A `HashMap<String, String>`, in key order so the output is stable.
    pub fn map(&mut self, values: &BTreeMap<String, String>) {
        self.varint(values.len() as u64);
        for (k, v) in values {
            self.string(k);
            self.string(v);
        }
    }
}

#[derive(Debug, thiserror::Error)]
#[error("{0}")]
pub struct Failure(pub String);

type R<T> = Result<T, Failure>;

pub struct Reader<'a> {
    bytes: &'a [u8],
    offset: usize,
}

impl<'a> Reader<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, offset: 0 }
    }

    pub fn is_at_end(&self) -> bool {
        self.offset >= self.bytes.len()
    }

    pub fn byte(&mut self) -> R<u8> {
        let b = *self
            .bytes
            .get(self.offset)
            .ok_or_else(|| Failure("Unexpected end of data".into()))?;
        self.offset += 1;
        Ok(b)
    }

    pub fn varint(&mut self) -> R<u64> {
        let mut result = 0u64;
        let mut shift = 0u32;
        loop {
            let b = self.byte()?;
            if shift >= 64 {
                return Err(Failure("Varint too long".into()));
            }
            result |= u64::from(b & 0x7F) << shift;
            if b & 0x80 == 0 {
                return Ok(result);
            }
            shift += 7;
        }
    }

    pub fn int(&mut self) -> R<i64> {
        let raw = self.varint()?;
        Ok(((raw >> 1) as i64) ^ -((raw & 1) as i64))
    }

    pub fn i32(&mut self) -> R<i32> {
        Ok(self.int()? as i32)
    }

    pub fn length(&mut self) -> R<usize> {
        let v = self.varint()?;
        // Every element takes at least one byte, so a longer count means corrupt data.
        if v > (self.bytes.len() - self.offset) as u64 {
            return Err(Failure(format!("Implausible length {v}")));
        }
        Ok(v as usize)
    }

    pub fn bool(&mut self) -> R<bool> {
        match self.byte()? {
            0 => Ok(false),
            1 => Ok(true),
            other => Err(Failure(format!("Invalid bool {other}"))),
        }
    }

    pub fn raw(&mut self, count: usize) -> R<&'a [u8]> {
        if self.offset + count > self.bytes.len() {
            return Err(Failure("Unexpected end of data".into()));
        }
        let s = &self.bytes[self.offset..self.offset + count];
        self.offset += count;
        Ok(s)
    }

    pub fn f32(&mut self) -> R<f32> {
        let s = self.raw(4)?;
        Ok(f32::from_le_bytes([s[0], s[1], s[2], s[3]]))
    }

    pub fn f64(&mut self) -> R<f64> {
        let s = self.raw(8)?;
        let mut b = [0u8; 8];
        b.copy_from_slice(s);
        Ok(f64::from_le_bytes(b))
    }

    pub fn string(&mut self) -> R<String> {
        let n = self.length()?;
        let s = self.raw(n)?;
        String::from_utf8(s.to_vec()).map_err(|_| Failure("Invalid UTF-8 string".into()))
    }

    pub fn optional<T>(&mut self, read: impl FnOnce(&mut Self) -> R<T>) -> R<Option<T>> {
        if self.bool()? {
            Ok(Some(read(self)?))
        } else {
            Ok(None)
        }
    }

    pub fn opt_string(&mut self) -> R<Option<String>> {
        self.optional(|r| r.string())
    }

    pub fn opt_bool(&mut self) -> R<Option<bool>> {
        self.optional(|r| r.bool())
    }

    pub fn array<T>(&mut self, mut read: impl FnMut(&mut Self) -> R<T>) -> R<Vec<T>> {
        let n = self.length()?;
        let mut out = Vec::with_capacity(n.min(1024));
        for _ in 0..n {
            out.push(read(self)?);
        }
        Ok(out)
    }

    pub fn strings(&mut self) -> R<Vec<String>> {
        self.array(|r| r.string())
    }

    pub fn opt_strings(&mut self) -> R<Option<Vec<String>>> {
        self.optional(|r| r.strings())
    }

    pub fn map(&mut self) -> R<BTreeMap<String, String>> {
        Ok(self.array(|r| Ok((r.string()?, r.string()?)))?.into_iter().collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips() {
        let bytes = Writer::encode(|w| {
            w.varint(300);
            w.int(-3);
            w.f32(1.5);
            w.string("héllo");
            w.opt_string(None);
            w.strings(&["a".into(), "b".into()]);
            w.bool(true);
        });
        assert_eq!(&bytes[..2], &[0xAC, 0x02]);
        assert_eq!(bytes[2], 5); // zigzag(-3)
        let mut r = Reader::new(&bytes);
        assert_eq!(r.varint().unwrap(), 300);
        assert_eq!(r.int().unwrap(), -3);
        assert_eq!(r.f32().unwrap(), 1.5);
        assert_eq!(r.string().unwrap(), "héllo");
        assert_eq!(r.opt_string().unwrap(), None);
        assert_eq!(r.strings().unwrap(), vec!["a", "b"]);
        assert!(r.bool().unwrap());
        assert!(r.is_at_end());
    }

    #[test]
    fn refuses_implausible_lengths() {
        let mut r = Reader::new(&[0xFF, 0x01]);
        assert!(r.string().is_err());
    }
}
