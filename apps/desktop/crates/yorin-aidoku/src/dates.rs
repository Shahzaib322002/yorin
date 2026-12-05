//! `std.parse_date`: a date in a Unicode (`DateFormatter`) pattern, as the bindings document, turned into chrono's
//! format. Month and weekday names are English only (chrono parses no other language).

use chrono::{DateTime, NaiveDate, NaiveDateTime, NaiveTime, TimeZone};

/// Seconds since 1970, or `None` when the text doesn't match the pattern.
pub fn parse(text: &str, pattern: &str, _locale: &str, timezone: &str) -> Option<f64> {
    let text = text.trim();
    let format = convert(pattern);
    if format.contains("%z") {
        return DateTime::parse_from_str(text, &format)
            .ok()
            .map(|d| d.timestamp() as f64);
    }
    let naive = NaiveDateTime::parse_from_str(text, &format).ok().or_else(|| {
        NaiveDate::parse_from_str(text, &format)
            .ok()
            .map(|d| d.and_time(NaiveTime::MIN))
    })?;
    let seconds = match timezone {
        "" | "UTC" => naive.and_utc().timestamp(),
        "current" => chrono::Local.from_local_datetime(&naive).earliest()?.timestamp(),
        name => match name.parse::<chrono_tz::Tz>() {
            Ok(tz) => tz.from_local_datetime(&naive).earliest()?.timestamp(),
            Err(_) => naive.and_utc().timestamp(),
        },
    };
    Some(seconds as f64)
}

/// A Unicode date pattern as a chrono format string.
pub fn convert(pattern: &str) -> String {
    let chars: Vec<char> = pattern.chars().collect();
    let mut out = String::new();
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        if c == '\'' {
            // Quoted literal; '' is a single quote.
            if chars.get(i + 1) == Some(&'\'') {
                out.push('\'');
                i += 2;
                continue;
            }
            i += 1;
            while i < chars.len() {
                if chars[i] == '\'' {
                    if chars.get(i + 1) == Some(&'\'') {
                        out.push('\'');
                        i += 2;
                        continue;
                    }
                    break;
                }
                push_literal(&mut out, chars[i]);
                i += 1;
            }
            i += 1;
            continue;
        }
        if !c.is_ascii_alphabetic() {
            push_literal(&mut out, c);
            i += 1;
            continue;
        }
        let mut n = 1;
        while chars.get(i + n) == Some(&c) {
            n += 1;
        }
        i += n;
        out.push_str(match (c, n) {
            ('y' | 'u', 2) => "%y",
            ('y' | 'u', _) => "%Y",
            ('M' | 'L', 1 | 2) => "%m",
            ('M' | 'L', 3) => "%b",
            ('M' | 'L', _) => "%B",
            ('d', _) => "%d",
            ('D', _) => "%j",
            ('H', _) => "%H",
            ('k', _) => "%H",
            ('h' | 'K', _) => "%I",
            ('m', _) => "%M",
            ('s', _) => "%S",
            ('S', _) => "%f",
            ('a', _) => "%p",
            ('E', 1..=3) => "%a",
            ('E', _) => "%A",
            ('Z' | 'x' | 'X' | 'O', _) => "%z",
            // Time zone names can't be parsed; the timezone argument covers them.
            ('z' | 'v' | 'V', _) => "",
            _ => "",
        });
    }
    out
}

fn push_literal(out: &mut String, c: char) {
    if c == '%' {
        out.push_str("%%");
    } else {
        out.push(c);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converts_unicode_patterns() {
        assert_eq!(convert("MMM dd, yyyy"), "%b %d, %Y");
        assert_eq!(convert("yyyy-MM-dd'T'HH:mm:ss"), "%Y-%m-%dT%H:%M:%S");
        assert_eq!(convert("dd/MM/yy"), "%d/%m/%y");
    }

    #[test]
    fn parses_dates() {
        assert_eq!(
            parse("Jan 02, 2024", "MMM dd, yyyy", "en_US", "UTC"),
            Some(1_704_153_600.0)
        );
        assert_eq!(
            parse(" 2024-01-02T03:04:05 ", "yyyy-MM-dd'T'HH:mm:ss", "", ""),
            Some(1_704_164_645.0)
        );
        assert_eq!(parse("not a date", "yyyy", "", "UTC"), None);
    }
}
