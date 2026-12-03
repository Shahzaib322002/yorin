//! JSON the way Foundation's `JSONEncoder` writes it, and the reading helpers the models decode with.
//!
//! iOS writes sync files with `outputFormatting = [.sortedKeys, .withoutEscapingSlashes]` (`SyncFile.encoded`,
//! `MediaSyncFile.encoded`), and breaks merge ties by comparing `JSONEncoder` output with only `.sortedKeys`, so
//! slashes escaped (`SyncModels.swift`, `SyncValue.winsTie`). Both are reproduced here:
//!
//! - **Compact**, no whitespace.
//! - **Sorted keys.** Every key iOS writes is ASCII (short model keys, provider ids, setting keys), where
//!   Foundation's order and a byte order agree, so keys are sorted by bytes.
//! - **Integers** (`Int`, `Int64`) as plain integers. **Doubles** as Swift's `description` with a trailing `.0`
//!   dropped, which is what Foundation does: `5.0` is written `5`, `5.5` stays `5.5`, and values above 2^53 or
//!   below 1e-4 use Swift's exponent form (`1e+16`, `1e-05`).
//! - **Strings**: `"` and `\` escaped, `\n \r \t \b \f` by name, other control characters as `\u00xx`, `/` as
//!   `\/` unless slashes are left alone, everything else raw UTF-8.

use serde_json::{Map, Value};

/// A JSON value with Swift's distinction between integers and doubles kept.
#[derive(Debug, Clone, PartialEq)]
pub enum J {
    Null,
    Bool(bool),
    Int(i64),
    Double(f64),
    Str(String),
    Arr(Vec<J>),
    Obj(Vec<(String, J)>),
}

impl J {
    pub(crate) fn str(value: &str) -> J {
        J::Str(value.to_owned())
    }
}

/// An object under construction, keys in any order (they are sorted when written).
#[derive(Default)]
pub(crate) struct Obj(Vec<(String, J)>);

impl Obj {
    pub(crate) fn new() -> Self {
        Self::default()
    }

    pub(crate) fn put(&mut self, key: &str, value: J) {
        self.0.push((key.to_owned(), value));
    }

    pub(crate) fn put_opt(&mut self, key: &str, value: Option<J>) {
        if let Some(value) = value {
            self.put(key, value);
        }
    }

    pub(crate) fn done(self) -> J {
        J::Obj(self.0)
    }
}

/// `value` as `JSONEncoder` writes it. `escape_slashes` is false for files (`.withoutEscapingSlashes`), true for
/// the tie-break comparison.
pub(crate) fn encode(value: &J, escape_slashes: bool) -> String {
    let mut out = String::new();
    write(value, escape_slashes, &mut out);
    out
}

fn write(value: &J, escape_slashes: bool, out: &mut String) {
    match value {
        J::Null => out.push_str("null"),
        J::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
        J::Int(i) => out.push_str(&i.to_string()),
        J::Double(d) => out.push_str(&swift_double(*d)),
        J::Str(s) => write_string(s, escape_slashes, out),
        J::Arr(items) => {
            out.push('[');
            for (i, item) in items.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                write(item, escape_slashes, out);
            }
            out.push(']');
        }
        J::Obj(fields) => {
            let mut sorted: Vec<&(String, J)> = fields.iter().collect();
            sorted.sort_by(|a, b| a.0.as_bytes().cmp(b.0.as_bytes()));
            out.push('{');
            for (i, (key, item)) in sorted.into_iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                write_string(key, escape_slashes, out);
                out.push(':');
                write(item, escape_slashes, out);
            }
            out.push('}');
        }
    }
}

fn write_string(s: &str, escape_slashes: bool, out: &mut String) {
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '/' if escape_slashes => out.push_str("\\/"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
}

/// A `Double` as Foundation's `JSONEncoder` writes it: Swift's shortest round-trip `description`, with a
/// trailing `.0` dropped. Non-finite values cannot be encoded by Foundation (it throws); they are written as 0.
pub(crate) fn swift_double(x: f64) -> String {
    if !x.is_finite() {
        return "0".to_owned();
    }
    let magnitude = x.abs();
    if magnitude != 0.0 && (magnitude < 1e-4 || magnitude > 9_007_199_254_740_992.0) {
        // Swift: "1e-05", "1.2345e+16"; Rust's `{:e}` gives the same digits as "1e-5", "1.2345e16".
        let s = format!("{x:e}");
        let (mantissa, exponent) = s.split_once('e').unwrap_or((&s, "0"));
        let exponent: i32 = exponent.parse().unwrap_or(0);
        let sign = if exponent < 0 { '-' } else { '+' };
        return format!("{mantissa}e{sign}{:02}", exponent.abs());
    }
    // Rust's Display is the shortest round-trip form without an exponent, and prints whole values without ".0".
    format!("{x}")
}

// MARK: Reading

/// A decoding failure, with where it happened.
pub(crate) type DResult<T> = Result<T, String>;

pub(crate) fn as_obj<'a>(value: &'a Value, what: &str) -> DResult<&'a Map<String, Value>> {
    value.as_object().ok_or_else(|| format!("{what}: expected an object"))
}

pub(crate) fn as_arr<'a>(value: &'a Value, what: &str) -> DResult<&'a Vec<Value>> {
    value.as_array().ok_or_else(|| format!("{what}: expected an array"))
}

pub(crate) fn int(value: &Value, what: &str) -> DResult<i64> {
    if let Some(i) = value.as_i64() {
        return Ok(i);
    }
    // Foundation reads a number written with a fraction into an Int when it is whole.
    match value.as_f64() {
        Some(d) if d.fract() == 0.0 && d.abs() < 9.2e18 => Ok(d as i64),
        _ => Err(format!("{what}: expected an integer")),
    }
}

pub(crate) fn double(value: &Value, what: &str) -> DResult<f64> {
    value.as_f64().ok_or_else(|| format!("{what}: expected a number"))
}

pub(crate) fn boolean(value: &Value, what: &str) -> DResult<bool> {
    value.as_bool().ok_or_else(|| format!("{what}: expected a bool"))
}

pub(crate) fn string(value: &Value, what: &str) -> DResult<String> {
    value
        .as_str()
        .map(str::to_owned)
        .ok_or_else(|| format!("{what}: expected a string"))
}

/// A present, non-null key (Swift's `decode`).
pub(crate) fn req<'a>(obj: &'a Map<String, Value>, key: &str) -> DResult<&'a Value> {
    match obj.get(key) {
        Some(Value::Null) | None => Err(format!("missing key \"{key}\"")),
        Some(value) => Ok(value),
    }
}

/// An absent or null key reads as nil (Swift's `decodeIfPresent`); a present one of the wrong type is an error.
pub(crate) fn opt<'a>(obj: &'a Map<String, Value>, key: &str) -> Option<&'a Value> {
    match obj.get(key) {
        Some(Value::Null) | None => None,
        Some(value) => Some(value),
    }
}

pub(crate) fn opt_int(obj: &Map<String, Value>, key: &str) -> DResult<Option<i64>> {
    opt(obj, key).map(|v| int(v, key)).transpose()
}

pub(crate) fn opt_string(obj: &Map<String, Value>, key: &str) -> DResult<Option<String>> {
    opt(obj, key).map(|v| string(v, key)).transpose()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn doubles_print_like_foundation() {
        assert_eq!(swift_double(5.0), "5");
        assert_eq!(swift_double(5.5), "5.5");
        assert_eq!(swift_double(-1.0), "-1");
        assert_eq!(swift_double(0.1), "0.1");
        assert_eq!(swift_double(0.0001), "0.0001");
        assert_eq!(swift_double(0.00001), "1e-05");
        assert_eq!(swift_double(1e16), "1e+16");
        assert_eq!(swift_double(9_007_199_254_740_992.0), "9007199254740992");
        // A chapter number that went through Float on iOS (`ChapterRecord.chapterNumber`).
        assert_eq!(swift_double(5.1f32 as f64), "5.099999904632568");
    }

    #[test]
    fn strings_and_keys() {
        let value = Obj::new();
        let mut value = value;
        value.put("u", J::str("/a/b"));
        value.put("b", J::Arr(vec![J::Bool(true), J::Int(3)]));
        value.put("ab", J::str("é\"\\\n\u{1}"));
        let v = value.done();
        assert_eq!(encode(&v, false), r#"{"ab":"é\"\\\n\u0001","b":[true,3],"u":"/a/b"}"#);
        assert_eq!(encode(&v, true), r#"{"ab":"é\"\\\n\u0001","b":[true,3],"u":"\/a\/b"}"#);
    }
}
