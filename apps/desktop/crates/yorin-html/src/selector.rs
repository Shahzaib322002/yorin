//! Jsoup's selector grammar, parsed into a small AST that `matcher` evaluates right to left.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

use crate::SelectError;

/// A comma-separated list of complex selectors.
pub(crate) struct Group(pub Vec<Complex>);

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Comb {
    Descendant,
    Child,
    Adjacent,
    Sibling,
}

pub(crate) struct Complex {
    /// A leading combinator (`> a`), relative to the element the query runs on.
    pub leading: Option<Comb>,
    pub compounds: Vec<Compound>,
    /// `combs[i]` sits between `compounds[i]` and `compounds[i + 1]`.
    pub combs: Vec<Comb>,
}

pub(crate) struct Compound {
    pub simples: Vec<Simple>,
    /// `:matchText`: the subject is a text node, seen as a copy of its parent element.
    pub match_text: bool,
    pub key: Key,
}

/// The most selective indexable part of a compound, used to pick candidates.
pub(crate) enum Key {
    None,
    Id(Box<str>),
    Class(Box<str>),
    Tag(Box<str>),
}

pub(crate) enum Simple {
    Any,
    Tag(Box<str>),
    /// `*|name`: `name` or any `prefix:name`.
    TagAnyNs(Box<str>),
    Id(Box<str>),
    Class(Box<str>),
    AttrHas(Box<str>),
    AttrPrefix(Box<str>),
    AttrEq(Box<str>, Box<str>),
    AttrNe(Box<str>, Box<str>),
    AttrStarts(Box<str>, Box<str>),
    AttrEnds(Box<str>, Box<str>),
    AttrContains(Box<str>, Box<str>),
    AttrRegex(Box<str>, JRegex),
    FirstChild,
    LastChild,
    OnlyChild,
    OnlyOfType,
    Nth {
        a: i64,
        b: i64,
        last: bool,
        of_type: bool,
    },
    Empty,
    Root,
    Eq(i64),
    Lt(i64),
    Gt(i64),
    Contains(Box<str>),
    ContainsOwn(Box<str>),
    ContainsWholeText(Box<str>),
    ContainsWholeOwnText(Box<str>),
    ContainsData(Box<str>),
    Matches(JRegex),
    MatchesOwn(JRegex),
    MatchesWholeText(JRegex),
    MatchesWholeOwnText(JRegex),
    MatchText,
    Has(Group),
    Not(Group),
    Is(Group),
}

impl Simple {
    /// Rough evaluation cost; cheap checks run first.
    fn cost(&self) -> u8 {
        match self {
            Simple::Any | Simple::Tag(_) | Simple::TagAnyNs(_) | Simple::Id(_) | Simple::Class(_) => 0,
            Simple::AttrHas(_)
            | Simple::AttrPrefix(_)
            | Simple::AttrEq(..)
            | Simple::AttrNe(..)
            | Simple::AttrStarts(..)
            | Simple::AttrEnds(..)
            | Simple::AttrContains(..)
            | Simple::MatchText => 1,
            Simple::AttrRegex(..) => 2,
            Simple::FirstChild
            | Simple::LastChild
            | Simple::OnlyChild
            | Simple::Eq(_)
            | Simple::Lt(_)
            | Simple::Gt(_)
            | Simple::Root
            | Simple::Empty => 2,
            Simple::OnlyOfType | Simple::Nth { .. } => 3,
            Simple::Contains(_)
            | Simple::ContainsOwn(_)
            | Simple::ContainsWholeText(_)
            | Simple::ContainsWholeOwnText(_)
            | Simple::ContainsData(_) => 5,
            Simple::Matches(_)
            | Simple::MatchesOwn(_)
            | Simple::MatchesWholeText(_)
            | Simple::MatchesWholeOwnText(_) => 6,
            Simple::Not(_) | Simple::Is(_) => 7,
            Simple::Has(_) => 8,
        }
    }
}

/// A Java-style regular expression: the `regex` crate, or `fancy-regex` for lookarounds,
/// backreferences, atomic groups and possessive quantifiers.
pub(crate) enum JRegex {
    Fast(regex::Regex),
    Fancy(fancy_regex::Regex),
}

impl JRegex {
    pub fn new(pattern: &str) -> Result<JRegex, String> {
        let pattern = translate_java_regex(pattern);
        match regex::Regex::new(&pattern) {
            Ok(regex) => Ok(JRegex::Fast(regex)),
            Err(fast_error) => match fancy_regex::Regex::new(&pattern) {
                Ok(regex) => Ok(JRegex::Fancy(regex)),
                Err(_) => Err(fast_error.to_string()),
            },
        }
    }

    /// Java's `Matcher.find()`: a match anywhere.
    pub fn find(&self, text: &str) -> bool {
        match self {
            JRegex::Fast(regex) => regex.is_match(text),
            JRegex::Fancy(regex) => regex.is_match(text).unwrap_or(false),
        }
    }
}

/// Rewrites the Java-only parts of a pattern: `\Q…\E` quoting becomes escaped literals.
fn translate_java_regex(pattern: &str) -> String {
    if !pattern.contains("\\Q") {
        return pattern.to_string();
    }
    let mut out = String::with_capacity(pattern.len());
    let mut rest = pattern;
    while let Some(index) = rest.find('\\') {
        out.push_str(&rest[..index]);
        let after = &rest[index + 1..];
        let Some(next) = after.chars().next() else {
            out.push('\\');
            rest = "";
            break;
        };
        if next == 'Q' {
            let quoted = &after[1..];
            let (literal, remainder) = match quoted.find("\\E") {
                Some(end) => (&quoted[..end], &quoted[end + 2..]),
                None => (quoted, ""),
            };
            out.push_str(&regex::escape(literal));
            rest = remainder;
        } else {
            out.push('\\');
            out.push(next);
            rest = &after[next.len_utf8()..];
        }
    }
    out.push_str(rest);
    out
}

// Compiled-selector cache, shared by all documents (scripts repeat the same selectors).

const CACHE_LIMIT: usize = 2048;

fn cache() -> &'static Mutex<HashMap<String, Arc<Group>>> {
    static CACHE: OnceLock<Mutex<HashMap<String, Arc<Group>>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

pub(crate) fn compile(query: &str) -> Result<Arc<Group>, SelectError> {
    if let Some(group) = cache().lock().unwrap_or_else(|e| e.into_inner()).get(query) {
        return Ok(group.clone());
    }
    let group = Arc::new(parse_group(query)?);
    let mut cache = cache().lock().unwrap_or_else(|e| e.into_inner());
    if cache.len() >= CACHE_LIMIT {
        cache.clear();
    }
    cache.insert(query.to_string(), group.clone());
    Ok(group)
}

// Parsing.

pub(crate) fn parse_group(query: &str) -> Result<Group, SelectError> {
    if query.trim().is_empty() {
        return Err(SelectError::Parse("String must not be empty".into()));
    }
    let chars: Vec<char> = query.chars().collect();
    let mut parser = Parser { query, chars, pos: 0 };
    parser.group()
}

struct Parser<'a> {
    query: &'a str,
    chars: Vec<char>,
    pos: usize,
}

fn is_ident_char(c: char) -> bool {
    c.is_alphanumeric() || c == '-' || c == '_' || !c.is_ascii()
}

/// SwiftSoup: an unsigned decimal.
fn parse_index(arg: &str) -> Option<i64> {
    let arg = arg.trim();
    if arg.is_empty() || !arg.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    arg.parse().ok()
}

/// Jsoup's `TokenQueue.unescape`: a backslash keeps the next character literally.
fn unescape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars();
    while let Some(c) = chars.next() {
        if c == '\\' {
            if let Some(next) = chars.next() {
                out.push(next);
            }
        } else {
            out.push(c);
        }
    }
    out
}

fn unquote(value: &str) -> &str {
    let value = value.trim();
    let bytes = value.as_bytes();
    if bytes.len() >= 2 && (bytes[0] == b'"' || bytes[0] == b'\'') && bytes[bytes.len() - 1] == bytes[0] {
        &value[1..value.len() - 1]
    } else {
        value
    }
}

fn parse_nth(arg: &str) -> Option<(i64, i64)> {
    let text: String = arg
        .chars()
        .filter(|c| !c.is_whitespace())
        .collect::<String>()
        .to_lowercase();
    match text.as_str() {
        "odd" => return Some((2, 1)),
        "even" => return Some((2, 0)),
        _ => {}
    }
    let parse_signed = |s: &str| -> Option<i64> {
        if s.is_empty() || s.starts_with("+-") || s.starts_with("--") {
            return None;
        }
        s.strip_prefix('+').unwrap_or(s).parse().ok()
    };
    match text.find('n') {
        Some(index) => {
            let a = match &text[..index] {
                "" | "+" => 1,
                "-" => -1,
                other => parse_signed(other)?,
            };
            let rest = &text[index + 1..];
            let b = if rest.is_empty() {
                0
            } else if rest.starts_with('+') || rest.starts_with('-') {
                parse_signed(rest)?
            } else {
                return None;
            };
            Some((a, b))
        }
        None => Some((0, parse_signed(&text)?)),
    }
}

impl Parser<'_> {
    fn error(&self, message: impl std::fmt::Display) -> SelectError {
        SelectError::Parse(format!("Could not parse query '{}': {}", self.query, message))
    }

    fn unexpected(&self) -> SelectError {
        let rest: String = self.chars[self.pos.min(self.chars.len())..].iter().collect();
        self.error(format_args!("unexpected token at '{rest}'"))
    }

    fn peek(&self) -> Option<char> {
        self.chars.get(self.pos).copied()
    }

    fn peek_at(&self, offset: usize) -> Option<char> {
        self.chars.get(self.pos + offset).copied()
    }

    fn skip_ws(&mut self) -> bool {
        let start = self.pos;
        while self.peek().is_some_and(char::is_whitespace) {
            self.pos += 1;
        }
        self.pos > start
    }

    fn group(&mut self) -> Result<Group, SelectError> {
        let mut complexes = Vec::new();
        loop {
            complexes.push(self.complex()?);
            if self.peek() == Some(',') {
                self.pos += 1;
            } else if self.pos >= self.chars.len() {
                return Ok(Group(complexes));
            } else {
                return Err(self.unexpected());
            }
        }
    }

    fn combinator(&mut self) -> Option<Comb> {
        let comb = match self.peek()? {
            '>' => Comb::Child,
            '+' => Comb::Adjacent,
            '~' => Comb::Sibling,
            _ => return None,
        };
        self.pos += 1;
        Some(comb)
    }

    fn complex(&mut self) -> Result<Complex, SelectError> {
        self.skip_ws();
        let leading = self.combinator();
        self.skip_ws();
        let mut compounds = Vec::new();
        let mut combs = Vec::new();
        loop {
            compounds.push(self.compound()?);
            let had_ws = self.skip_ws();
            match self.peek() {
                None | Some(',') => break,
                Some(_) => {
                    if let Some(comb) = self.combinator() {
                        self.skip_ws();
                        combs.push(comb);
                    } else if had_ws {
                        combs.push(Comb::Descendant);
                    } else {
                        return Err(self.unexpected());
                    }
                }
            }
        }
        Ok(Complex {
            leading,
            compounds,
            combs,
        })
    }

    /// Reads an identifier with CSS escapes (`\:`, `\31 `).
    fn ident(&mut self, extra: &[char]) -> String {
        let mut out = String::new();
        while let Some(c) = self.peek() {
            if c == '\\' {
                self.pos += 1;
                let mut hex = String::new();
                while hex.len() < 6 && self.peek().is_some_and(|c| c.is_ascii_hexdigit()) {
                    hex.push(self.peek().unwrap_or('0'));
                    self.pos += 1;
                }
                if hex.is_empty() {
                    if let Some(next) = self.peek() {
                        out.push(next);
                        self.pos += 1;
                    }
                } else {
                    let code = u32::from_str_radix(&hex, 16).unwrap_or(0xfffd);
                    out.push(char::from_u32(code).filter(|&c| c != '\0').unwrap_or('\u{fffd}'));
                    if self.peek().is_some_and(char::is_whitespace) {
                        self.pos += 1;
                    }
                }
            } else if is_ident_char(c) || extra.contains(&c) {
                out.push(c);
                self.pos += 1;
            } else {
                break;
            }
        }
        out
    }

    /// Reads from an opening bracket to its match, as Jsoup's `chompBalanced`: quotes and
    /// escaped brackets do not count. Returns the inner text.
    fn balanced(&mut self, open: char, close: char) -> Result<String, SelectError> {
        let start = self.pos;
        let mut depth = 0usize;
        let mut in_single = false;
        let mut in_double = false;
        let mut in_quote_regex = false;
        let mut i = self.pos;
        while i < self.chars.len() {
            let c = self.chars[i];
            let escaped = i > 0 && self.chars[i - 1] == '\\' && !(i > 1 && self.chars[i - 2] == '\\');
            if c == '\\' && self.chars.get(i + 1) == Some(&'Q') {
                in_quote_regex = true;
            } else if c == '\\' && self.chars.get(i + 1) == Some(&'E') {
                in_quote_regex = false;
            }
            if !escaped && !in_quote_regex {
                if c == '\'' && c != open && !in_double {
                    in_single = !in_single;
                } else if c == '"' && c != open && !in_single {
                    in_double = !in_double;
                }
            }
            if !(in_single || in_double || in_quote_regex || escaped) {
                if c == open {
                    depth += 1;
                } else if c == close {
                    depth -= 1;
                    if depth == 0 {
                        self.pos = i + 1;
                        return Ok(self.chars[start + 1..i].iter().collect());
                    }
                }
            }
            i += 1;
        }
        let rest: String = self.chars[start..].iter().collect();
        Err(self.error(format_args!("Did not find balanced marker at '{rest}'")))
    }

    fn compound(&mut self) -> Result<Compound, SelectError> {
        let mut simples = Vec::new();
        let start = self.pos;
        match self.peek() {
            Some('*') if self.peek_at(1) == Some('|') => {
                self.pos += 2;
                let name = self.ident(&[]).to_lowercase();
                if name.is_empty() {
                    return Err(self.unexpected());
                }
                simples.push(Simple::TagAnyNs(name.into()));
            }
            Some('*') => {
                self.pos += 1;
                simples.push(Simple::Any);
            }
            Some(c) if is_ident_char(c) || c == '\\' || c == '|' => {
                let name = self.ident(&['|']).to_lowercase().replace('|', ":");
                simples.push(Simple::Tag(name.into()));
            }
            _ => {}
        }
        loop {
            match self.peek() {
                Some('#') => {
                    self.pos += 1;
                    let id = self.ident(&[]);
                    if id.is_empty() {
                        return Err(self.unexpected());
                    }
                    simples.push(Simple::Id(id.into()));
                }
                Some('.') => {
                    self.pos += 1;
                    let class = self.ident(&[]);
                    if class.is_empty() {
                        return Err(self.unexpected());
                    }
                    simples.push(Simple::Class(class.to_lowercase().into()));
                }
                Some('[') => {
                    let content = self.balanced('[', ']')?;
                    simples.push(self.attribute(&content)?);
                }
                Some(':') => {
                    let simple = self.pseudo()?;
                    simples.push(simple);
                }
                _ => break,
            }
        }
        if self.pos == start || simples.is_empty() {
            return Err(self.unexpected());
        }
        simples.sort_by_key(Simple::cost);
        let match_text = simples.iter().any(|simple| matches!(simple, Simple::MatchText));
        let key = simples
            .iter()
            .find_map(|simple| match simple {
                Simple::Id(id) => Some(Key::Id(id.clone())),
                _ => None,
            })
            .or_else(|| {
                simples.iter().find_map(|simple| match simple {
                    Simple::Class(class) => Some(Key::Class(class.clone())),
                    _ => None,
                })
            })
            .or_else(|| {
                simples.iter().find_map(|simple| match simple {
                    Simple::Tag(tag) => Some(Key::Tag(tag.clone())),
                    _ => None,
                })
            })
            .unwrap_or(Key::None);
        Ok(Compound {
            simples,
            match_text,
            key,
        })
    }

    fn attribute(&self, content: &str) -> Result<Simple, SelectError> {
        let body = content.trim();
        if body.is_empty() {
            return Err(self.error("attribute query must not be empty"));
        }
        if let Some(prefix) = body.strip_prefix('^') {
            let prefix = prefix.trim();
            if prefix.is_empty() {
                return Err(self.error("attribute prefix must not be empty"));
            }
            return Ok(Simple::AttrPrefix(prefix.to_lowercase().into()));
        }
        const OPS: [&str; 6] = ["!=", "^=", "$=", "*=", "~=", "="];
        let found = body.char_indices().find_map(|(index, _)| {
            OPS.iter()
                .find(|op| body[index..].starts_with(**op))
                .map(|op| (index, *op))
        });
        let Some((index, op)) = found else {
            return Ok(Simple::AttrHas(body.to_lowercase().into()));
        };
        let key: Box<str> = body[..index].trim().to_lowercase().into();
        if key.is_empty() {
            return Err(self.error(format_args!("unexpected token at '[{content}]'")));
        }
        let raw = body[index + op.len()..].trim();
        if op == "~=" {
            // SwiftSoup compiles the raw remainder: quotes stay part of the pattern.
            let pattern = raw;
            let regex = JRegex::new(pattern).map_err(|e| self.error(format_args!("invalid regex '{pattern}': {e}")))?;
            return Ok(Simple::AttrRegex(key, regex));
        }
        if raw.is_empty() {
            return Err(self.error("value must not be empty"));
        }
        let value: Box<str> = unquote(raw).trim().to_lowercase().into();
        Ok(match op {
            "=" => Simple::AttrEq(key, value),
            "!=" => Simple::AttrNe(key, value),
            "^=" => Simple::AttrStarts(key, value),
            "$=" => Simple::AttrEnds(key, value),
            _ => Simple::AttrContains(key, value),
        })
    }

    fn pseudo(&mut self) -> Result<Simple, SelectError> {
        let start = self.pos;
        self.pos += 1;
        let mut name = String::new();
        while let Some(c) = self.peek() {
            if c.is_ascii_alphanumeric() || c == '-' {
                name.push(c.to_ascii_lowercase());
                self.pos += 1;
            } else {
                break;
            }
        }
        let arg = if self.peek() == Some('(') {
            Some(self.balanced('(', ')')?)
        } else {
            None
        };
        let unknown = |parser: &mut Self| {
            parser.pos = start;
            Err(parser.unexpected())
        };
        let Some(arg) = arg else {
            return match name.as_str() {
                "first-child" => Ok(Simple::FirstChild),
                "last-child" => Ok(Simple::LastChild),
                "only-child" => Ok(Simple::OnlyChild),
                "first-of-type" => Ok(Simple::Nth {
                    a: 0,
                    b: 1,
                    last: false,
                    of_type: true,
                }),
                "last-of-type" => Ok(Simple::Nth {
                    a: 0,
                    b: 1,
                    last: true,
                    of_type: true,
                }),
                "only-of-type" => Ok(Simple::OnlyOfType),
                "empty" => Ok(Simple::Empty),
                "root" => Ok(Simple::Root),
                "matchtext" => Ok(Simple::MatchText),
                _ => unknown(self),
            };
        };
        let text_arg = |parser: &Self, label: &str| -> Result<String, SelectError> {
            let text = unescape(&arg);
            if text.is_empty() {
                return Err(parser.error(format_args!(":{label}(text) query must not be empty")));
            }
            Ok(text)
        };
        let regex_arg = |parser: &Self, label: &str| -> Result<JRegex, SelectError> {
            if arg.trim().is_empty() {
                return Err(parser.error(format_args!(":{label}(regex) query must not be empty")));
            }
            JRegex::new(&arg).map_err(|e| parser.error(format_args!("invalid regex '{arg}': {e}")))
        };
        let index_arg = |parser: &Self| parse_index(&arg).ok_or_else(|| parser.error("Index must be numeric"));
        let nth = |parser: &Self, last: bool, of_type: bool| {
            parse_nth(&arg)
                .map(|(a, b)| Simple::Nth { a, b, last, of_type })
                .ok_or_else(|| parser.error(format_args!("Could not parse nth-index '{arg}': unexpected format")))
        };
        let sub_group = |parser: &Self, label: &str| -> Result<Group, SelectError> {
            if arg.trim().is_empty() {
                return Err(parser.error(format_args!(":{label}(selector) sub-select must not be empty")));
            }
            parse_group(&arg)
        };
        match name.as_str() {
            // SwiftSoup lower-cases the search text without normalising its whitespace.
            "contains" => Ok(Simple::Contains(text_arg(self, "contains")?.to_lowercase().into())),
            "containsown" => Ok(Simple::ContainsOwn(
                text_arg(self, "containsOwn")?.to_lowercase().into(),
            )),
            "containswholetext" => Ok(Simple::ContainsWholeText(text_arg(self, "containsWholeText")?.into())),
            "containswholeowntext" => Ok(Simple::ContainsWholeOwnText(
                text_arg(self, "containsWholeOwnText")?.into(),
            )),
            "containsdata" => Ok(Simple::ContainsData(
                text_arg(self, "containsData")?.to_lowercase().into(),
            )),
            "matches" => Ok(Simple::Matches(regex_arg(self, "matches")?)),
            "matchesown" => Ok(Simple::MatchesOwn(regex_arg(self, "matchesOwn")?)),
            "matcheswholetext" => Ok(Simple::MatchesWholeText(regex_arg(self, "matchesWholeText")?)),
            "matcheswholeowntext" => Ok(Simple::MatchesWholeOwnText(regex_arg(self, "matchesWholeOwnText")?)),
            "eq" => Ok(Simple::Eq(index_arg(self)?)),
            "lt" => Ok(Simple::Lt(index_arg(self)?)),
            "gt" => Ok(Simple::Gt(index_arg(self)?)),
            "nth-child" => nth(self, false, false),
            "nth-last-child" => nth(self, true, false),
            "nth-of-type" => nth(self, false, true),
            "nth-last-of-type" => nth(self, true, true),
            "has" => Ok(Simple::Has(sub_group(self, "has")?)),
            "not" => Ok(Simple::Not(sub_group(self, "not")?)),
            "is" | "where" => Ok(Simple::Is(sub_group(self, &name)?)),
            _ => unknown(self),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nth_formats() {
        assert_eq!(parse_nth("odd"), Some((2, 1)));
        assert_eq!(parse_nth("even"), Some((2, 0)));
        assert_eq!(parse_nth("3"), Some((0, 3)));
        assert_eq!(parse_nth("+3"), Some((0, 3)));
        assert_eq!(parse_nth("2n+1"), Some((2, 1)));
        assert_eq!(parse_nth("2n + 1"), Some((2, 1)));
        assert_eq!(parse_nth("-n+3"), Some((-1, 3)));
        assert_eq!(parse_nth("n"), Some((1, 0)));
        assert_eq!(parse_nth("3n-2"), Some((3, -2)));
        assert_eq!(parse_nth("x"), None);
        assert_eq!(parse_nth("2n1"), None);
    }

    #[test]
    fn java_regex_quoting() {
        assert_eq!(translate_java_regex(r"a\Q.*\Eb"), r"a\.\*b");
        assert_eq!(translate_java_regex(r"\d+"), r"\d+");
        assert!(JRegex::new(r"foo(?=bar)").unwrap().find("foobar"));
        assert!(!JRegex::new(r"foo(?=bar)").unwrap().find("foobaz"));
        assert!(JRegex::new(r"(?i)CHAPTER").unwrap().find("chapter 1"));
        assert!(JRegex::new(r"(").is_err());
    }
}
