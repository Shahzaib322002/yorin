//! Lenient readers over `serde_json::Value`, as iOS `StremioJSON.swift`: blank strings read as missing, numbers may
//! come as strings and strings as numbers, since add-ons are inconsistent.

use serde_json::{Map, Value};

pub(crate) type Obj = Map<String, Value>;

pub(crate) fn object(data: &[u8]) -> Option<Obj> {
    match serde_json::from_slice::<Value>(data).ok()? {
        Value::Object(o) => Some(o),
        _ => None,
    }
}

pub(crate) fn text(obj: &Obj, key: &str) -> Option<String> {
    match obj.get(key)? {
        Value::String(s) if !s.trim().is_empty() => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

pub(crate) fn boolean(obj: &Obj, key: &str) -> Option<bool> {
    match obj.get(key)? {
        Value::Bool(b) => Some(*b),
        Value::Number(n) => n.as_f64().map(|f| f != 0.0),
        Value::String(s) if s == "true" => Some(true),
        Value::String(s) if s == "false" => Some(false),
        _ => None,
    }
}

pub(crate) fn int(obj: &Obj, key: &str) -> Option<i64> {
    match obj.get(key)? {
        Value::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    }
}

pub(crate) fn number(obj: &Obj, key: &str) -> Option<f64> {
    match obj.get(key)? {
        Value::Number(n) => n.as_f64(),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    }
}

/// A string list; `None` when the key is missing. A single string reads as a one-item list.
pub(crate) fn strings(obj: &Obj, key: &str) -> Option<Vec<String>> {
    match obj.get(key)? {
        Value::Array(items) => Some(
            items
                .iter()
                .filter_map(|v| match v {
                    Value::String(s) if !s.is_empty() => Some(s.clone()),
                    Value::Number(n) => Some(n.to_string()),
                    _ => None,
                })
                .collect(),
        ),
        Value::String(s) => Some(vec![s.clone()]),
        _ => None,
    }
}

/// A display list: arrays, or a comma-separated string ("Drama, Crime"). Empty when missing.
pub(crate) fn list(obj: &Obj, key: &str) -> Vec<String> {
    match obj.get(key) {
        Some(Value::Array(items)) => items
            .iter()
            .filter_map(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .collect(),
        Some(Value::String(s)) => s
            .split(',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .collect(),
        _ => vec![],
    }
}

pub(crate) fn objects<'a>(obj: Option<&'a Obj>, key: &str) -> Vec<&'a Obj> {
    obj.and_then(|o| o.get(key))
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(Value::as_object).collect())
        .unwrap_or_default()
}

pub(crate) fn child<'a>(obj: &'a Obj, key: &str) -> Option<&'a Obj> {
    obj.get(key).and_then(Value::as_object)
}

/// Days from 1970-01-01 to a civil date (Howard Hinnant's algorithm).
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

fn num(s: &str) -> Option<i64> {
    (!s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()))
        .then(|| s.parse().ok())
        .flatten()
}

/// Milliseconds since 1970 from an ISO 8601 date or date-time ("2008-01-21T05:00:00.000Z", "2010-07-16",
/// "2010-07-16T00:00:00+02:00"). A date-time that does not parse falls back to its date.
pub(crate) fn date_ms(text: Option<&str>) -> Option<i64> {
    let t = text?.trim();
    if t.len() < 10 {
        return None;
    }
    let date = t.get(..10)?;
    let (y, m, d) = (num(date.get(0..4)?)?, num(date.get(5..7)?)?, num(date.get(8..10)?)?);
    if date.as_bytes()[4] != b'-' || date.as_bytes()[7] != b'-' || !(1..=12).contains(&m) || !(1..=31).contains(&d) {
        return None;
    }
    let day_ms = days_from_civil(y, m, d) * 86_400_000;
    let time_ms = t
        .get(10..)
        .and_then(|rest| rest.strip_prefix('T').or_else(|| rest.strip_prefix(' ')))
        .and_then(parse_time)
        .unwrap_or(0);
    Some(day_ms + time_ms)
}

/// `hh:mm:ss[.fff](Z|±hh:mm)` → ms after midnight UTC.
fn parse_time(rest: &str) -> Option<i64> {
    let (h, mi, s) = (num(rest.get(0..2)?)?, num(rest.get(3..5)?)?, num(rest.get(6..8)?)?);
    let mut tail = rest.get(8..)?;
    let mut ms = 0;
    if let Some(frac) = tail.strip_prefix('.') {
        let digits: String = frac.chars().take_while(char::is_ascii_digit).collect();
        let mut f: String = digits.chars().take(3).collect();
        while f.len() < 3 {
            f.push('0');
        }
        ms = num(&f)?;
        tail = &frac[digits.len()..];
    }
    let offset = match tail {
        "" | "Z" | "z" => 0,
        _ => {
            let sign = match tail.as_bytes()[0] {
                b'+' => 1,
                b'-' => -1,
                _ => return None,
            };
            let o = &tail[1..];
            let (oh, om) = (num(o.get(0..2)?)?, num(o.get(o.len() - 2..)?)?);
            sign * (oh * 3600 + om * 60) * 1000
        }
    };
    Some(((h * 60 + mi) * 60 + s) * 1000 + ms - offset)
}

/// The first four-digit run in `text` ("2008–2013" → 2008).
pub(crate) fn year(text: Option<&str>) -> Option<i64> {
    let mut digits = String::new();
    for c in text?.chars() {
        if c.is_ascii_digit() {
            digits.push(c);
            if digits.len() == 4 {
                return digits.parse().ok();
            }
        } else {
            digits.clear();
        }
    }
    None
}

#[cfg(test)]
mod tests {
    #[test]
    fn dates() {
        assert_eq!(
            super::date_ms(Some("2008-01-21T05:00:00.000Z")),
            Some(1_200_891_600_000)
        );
        assert_eq!(super::date_ms(Some("1970-01-02")), Some(86_400_000));
        assert_eq!(super::date_ms(Some("1970-01-01T02:00:00+02:00")), Some(0));
        assert_eq!(super::date_ms(Some("nope")), None);
        assert_eq!(super::year(Some("2008–2013")), Some(2008));
    }
}
