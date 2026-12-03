//! Just enough protobuf for Tachiyomi backups, a line-by-line port of iOS `Protobuf.swift`.
//!
//! The format is kotlinx.serialization's `ProtoBuf`: varints for integers and booleans (negative numbers as
//! ten-byte two's complement varints, never zigzag, except the one `sint64` in `Setting`), fixed32 for
//! `Float`, fixed64 for `Double`, length-delimited strings and messages, repeated fields one entry per tag.
//!
//! Writer rules (they decide the bytes, so they mirror Swift exactly):
//! - `int`/`bool`/`double`/`sint64`/`string` skip the default value (0, false, 0.0, "") unless `always`;
//! - `float` has no `always` and skips 0 (and -0.0, since `-0.0 == 0.0`), like Swift's `value != 0`;
//! - floats and doubles are written as their IEEE bit pattern, little endian;
//! - repeated scalars are written unpacked (one tag per value); the reader accepts packed runs too.
//!
//! Reader rules: unknown fields are skipped by the callers; wire types 3/4 (groups) are an error, as on iOS;
//! a value read with the "wrong" accessor degrades the way Swift's does (a string from a varint is "", a
//! float from a varint is 0), so odd forks decode identically on both platforms.

use crate::Error;

const VARINT: u64 = 0;
const FIXED64: u64 = 1;
const LENGTH_DELIMITED: u64 = 2;
const FIXED32: u64 = 5;

/// One field as read from the wire. `Bytes` borrows from the input, so nested messages are not copied.
#[derive(Debug, Clone, Copy)]
pub(crate) enum Value<'a> {
    Varint(u64),
    Fixed64(u64),
    Fixed32(u32),
    Bytes(&'a [u8]),
}

impl<'a> Value<'a> {
    pub fn uint64(&self) -> u64 {
        match *self {
            Value::Varint(v) | Value::Fixed64(v) => v,
            Value::Fixed32(v) => u64::from(v),
            Value::Bytes(_) => 0,
        }
    }

    /// Swift's `Int` is 64-bit on every Apple platform, so `value.int` and `value.int64` are the same.
    pub fn int64(&self) -> i64 {
        self.uint64() as i64
    }

    pub fn bool(&self) -> bool {
        self.uint64() != 0
    }

    pub fn float(&self) -> f32 {
        match *self {
            Value::Fixed32(bits) => f32::from_bits(bits),
            _ => 0.0,
        }
    }

    pub fn double(&self) -> f64 {
        match *self {
            Value::Fixed64(bits) => f64::from_bits(bits),
            Value::Fixed32(bits) => f64::from(f32::from_bits(bits)),
            _ => 0.0,
        }
    }

    /// A zigzag-encoded (`sint64`) varint.
    pub fn sint64(&self) -> i64 {
        let raw = self.uint64();
        ((raw >> 1) as i64) ^ -((raw & 1) as i64)
    }

    pub fn data(&self) -> &'a [u8] {
        match *self {
            Value::Bytes(data) => data,
            _ => &[],
        }
    }

    /// Invalid UTF-8 reads as "", as `String(bytes:encoding:.utf8) ?? ""` does.
    pub fn string(&self) -> String {
        std::str::from_utf8(self.data()).map(str::to_owned).unwrap_or_default()
    }

    /// A repeated varint field may arrive packed (one length-delimited run) or one per tag.
    pub fn packed_varints(&self) -> Vec<u64> {
        match *self {
            Value::Bytes(data) => {
                let mut reader = Reader::new(data);
                let mut values = Vec::new();
                while !reader.is_at_end() {
                    match reader.read_varint() {
                        Ok(v) => values.push(v),
                        Err(_) => break,
                    }
                }
                values
            }
            _ => vec![self.uint64()],
        }
    }
}

pub(crate) struct Reader<'a> {
    bytes: &'a [u8],
    position: usize,
}

impl<'a> Reader<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        Reader { bytes, position: 0 }
    }

    pub fn is_at_end(&self) -> bool {
        self.position >= self.bytes.len()
    }

    pub fn read_varint(&mut self) -> Result<u64, Error> {
        let mut result: u64 = 0;
        let mut shift: u32 = 0;
        while self.position < self.bytes.len() {
            let byte = self.bytes[self.position];
            self.position += 1;
            result |= u64::from(byte & 0x7F).checked_shl(shift).unwrap_or(0);
            if byte & 0x80 == 0 {
                return Ok(result);
            }
            shift += 7;
            if shift >= 64 {
                return Err(Error::Unreadable("varint too long".into()));
            }
        }
        Err(Error::Unreadable("truncated varint".into()))
    }

    fn read(&mut self, count: usize) -> Result<&'a [u8], Error> {
        let end = self
            .position
            .checked_add(count)
            .filter(|end| *end <= self.bytes.len())
            .ok_or_else(|| Error::Unreadable("truncated field".into()))?;
        let slice = &self.bytes[self.position..end];
        self.position = end;
        Ok(slice)
    }

    /// The next (field number, value), or `None` at the end.
    pub fn next_field(&mut self) -> Result<Option<(u64, Value<'a>)>, Error> {
        if self.is_at_end() {
            return Ok(None);
        }
        let key = self.read_varint()?;
        let field = key >> 3;
        let value = match key & 7 {
            VARINT => Value::Varint(self.read_varint()?),
            FIXED64 => {
                let raw = self.read(8)?;
                Value::Fixed64(u64::from_le_bytes(raw.try_into().expect("8 bytes")))
            }
            FIXED32 => {
                let raw = self.read(4)?;
                Value::Fixed32(u32::from_le_bytes(raw.try_into().expect("4 bytes")))
            }
            LENGTH_DELIMITED => {
                let length = self.read_varint()?;
                let length = usize::try_from(length).map_err(|_| Error::Unreadable("truncated field".into()))?;
                Value::Bytes(self.read(length)?)
            }
            other => return Err(Error::Unreadable(format!("unsupported wire type {other}"))),
        };
        Ok(Some((field, value)))
    }

    /// Calls `each` for every field in order (repeated fields arrive several times).
    pub fn for_each(mut self, mut each: impl FnMut(u64, Value<'a>) -> Result<(), Error>) -> Result<(), Error> {
        while let Some((field, value)) = self.next_field()? {
            each(field, value)?;
        }
        Ok(())
    }
}

/// Decodes every field of `bytes` with `each`.
pub(crate) fn fields<'a>(bytes: &'a [u8], each: impl FnMut(u64, Value<'a>) -> Result<(), Error>) -> Result<(), Error> {
    Reader::new(bytes).for_each(each)
}

#[derive(Default)]
pub(crate) struct Writer {
    pub data: Vec<u8>,
}

impl Writer {
    pub fn new() -> Self {
        Writer::default()
    }

    fn varint(&mut self, mut value: u64) {
        while value >= 0x80 {
            self.data.push((value as u8 & 0x7F) | 0x80);
            value >>= 7;
        }
        self.data.push(value as u8);
    }

    fn key(&mut self, field: u64, wire: u64) {
        self.varint((field << 3) | wire);
    }

    pub fn int(&mut self, field: u64, value: i64, always: bool) {
        if !always && value == 0 {
            return;
        }
        self.key(field, VARINT);
        self.varint(value as u64);
    }

    pub fn bool(&mut self, field: u64, value: bool, always: bool) {
        if !always && !value {
            return;
        }
        self.key(field, VARINT);
        self.varint(u64::from(value));
    }

    pub fn float(&mut self, field: u64, value: f32) {
        if value == 0.0 {
            return;
        }
        self.key(field, FIXED32);
        self.data.extend_from_slice(&value.to_bits().to_le_bytes());
    }

    /// A double as fixed64, as kotlinx writes `Double`.
    pub fn double(&mut self, field: u64, value: f64, always: bool) {
        if !always && value == 0.0 {
            return;
        }
        self.key(field, FIXED64);
        self.data.extend_from_slice(&value.to_bits().to_le_bytes());
    }

    /// A zigzag varint (`sint64`).
    pub fn sint64(&mut self, field: u64, value: i64, always: bool) {
        if !always && value == 0 {
            return;
        }
        self.key(field, VARINT);
        self.varint(((value << 1) ^ (value >> 63)) as u64);
    }

    pub fn string(&mut self, field: u64, value: &str, always: bool) {
        if !always && value.is_empty() {
            return;
        }
        self.bytes(field, value.as_bytes());
    }

    pub fn opt_string(&mut self, field: u64, value: Option<&str>) {
        if let Some(value) = value {
            self.string(field, value, false);
        }
    }

    pub fn bytes(&mut self, field: u64, value: &[u8]) {
        self.key(field, LENGTH_DELIMITED);
        self.varint(value.len() as u64);
        self.data.extend_from_slice(value);
    }

    /// A nested message, built into its own buffer first (the length prefix comes before it).
    pub fn message(&mut self, field: u64, build: impl FnOnce(&mut Writer)) {
        let mut nested = Writer::new();
        build(&mut nested);
        self.bytes(field, &nested.data);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// iOS `MediaBackupWireTests.protobufPrimitives`.
    #[test]
    fn primitives_round_trip() {
        let mut writer = Writer::new();
        writer.double(1, -1.5, true);
        writer.sint64(2, -10, true);
        writer.sint64(3, i64::MIN, true);
        let mut values = Vec::new();
        fields(&writer.data, |_, v| {
            values.push(v);
            Ok(())
        })
        .unwrap();
        assert_eq!(values[0].double(), -1.5);
        assert_eq!(values[1].sint64(), -10);
        assert_eq!(values[1].uint64(), 19);
        assert_eq!(values[2].sint64(), i64::MIN);
    }

    #[test]
    fn negative_ints_are_ten_byte_varints_and_defaults_are_skipped() {
        let mut writer = Writer::new();
        writer.int(1, -1, false);
        writer.int(2, 0, false);
        writer.float(3, -0.0);
        writer.string(4, "", false);
        writer.bool(5, false, true);
        assert_eq!(
            writer.data,
            [0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01, 0x28, 0x00]
        );
    }

    #[test]
    fn truncated_input_is_an_error() {
        assert!(fields(&[0x0A, 0x05, 0x01], |_, _| Ok(())).is_err());
        assert!(fields(&[0x08, 0x80], |_, _| Ok(())).is_err());
        assert!(fields(&[0x0B], |_, _| Ok(())).is_err());
    }
}
