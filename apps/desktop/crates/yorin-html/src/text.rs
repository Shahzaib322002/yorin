//! SwiftSoup's text rules (`text`, `ownText`, `wholeText`, `data`) and an HTML serialiser.
//! Subtrees are contiguous ranges of the arena, so every walk is a linear scan.

use crate::dom::{Kind, Node, NONE};

/// Tags SwiftSoup treats as blocks (Tag.swift), for the spaces `text()` puts between them.
const BLOCK_TAGS: &[&str] = &[
    "html",
    "head",
    "body",
    "frameset",
    "script",
    "noscript",
    "style",
    "meta",
    "link",
    "title",
    "frame",
    "noframes",
    "noembed",
    "section",
    "nav",
    "aside",
    "hgroup",
    "header",
    "footer",
    "p",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
    "ul",
    "ol",
    "pre",
    "listing",
    "div",
    "blockquote",
    "hr",
    "address",
    "figure",
    "figcaption",
    "form",
    "fieldset",
    "center",
    "dir",
    "applet",
    "marquee",
    "ins",
    "del",
    "s",
    "dl",
    "dt",
    "dd",
    "li",
    "table",
    "caption",
    "thead",
    "tfoot",
    "tbody",
    "colgroup",
    "col",
    "tr",
    "th",
    "td",
    "video",
    "audio",
    "canvas",
    "details",
    "menu",
    "plaintext",
    "template",
    "article",
    "main",
    "svg",
    "math",
];

fn is_block_or_br(name: &str) -> bool {
    name == "br" || BLOCK_TAGS.contains(&name)
}

/// The whitespace Jsoup's `appendNormalisedWhitespace` collapses (includes `&nbsp;`).
fn is_collapsible(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\n' | '\u{c}' | '\r' | '\u{a0}')
}

/// SwiftSoup's ASCII whitespace for trimming: space and `\t` to `\r`.
pub(crate) fn is_ascii_space(c: char) -> bool {
    c == ' ' || ('\t'..='\r').contains(&c)
}

/// JavaScript's `\s`.
pub(crate) fn is_js_space(c: char) -> bool {
    matches!(
        c,
        '\t' | '\n' | '\u{b}' | '\u{c}' | '\r' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'
            ..='\u{200a}' | '\u{2028}' | '\u{2029}' | '\u{202f}' | '\u{205f}' | '\u{3000}' | '\u{feff}'
    )
}

pub(crate) fn trim(text: &str) -> &str {
    text.trim_matches(is_ascii_space)
}

fn append_normalised(out: &mut String, text: &str, strip_leading: bool, last_was_white: &mut bool) {
    let mut reached_non_white = false;
    for c in text.chars() {
        if is_collapsible(c) {
            if (strip_leading && !reached_non_white) || *last_was_white {
                continue;
            }
            out.push(' ');
            *last_was_white = true;
        } else {
            out.push(c);
            *last_was_white = false;
            reached_non_white = true;
        }
    }
}

/// SwiftSoup's `lastCharIsWhitespace`: only a space counts.
fn ends_with_space(text: &str) -> bool {
    text.ends_with(' ')
}

/// `text()`: normalised text of the node and its descendants, script/style excluded.
pub(crate) fn text(nodes: &[Node], node: u32) -> String {
    let mut out = String::new();
    let mut last_was_white = false;
    for id in node..nodes[node as usize].end {
        match &nodes[id as usize].kind {
            Kind::Text(text) => {
                if text.data {
                    continue;
                }
                if text.preserve {
                    out.push_str(&text.text);
                    last_was_white = text.text.ends_with(' ');
                } else {
                    let strip = out.is_empty() || last_was_white;
                    append_normalised(&mut out, &text.text, strip, &mut last_was_white);
                }
            }
            Kind::Element(element) if !out.is_empty() && is_block_or_br(&element.name) && !last_was_white => {
                out.push(' ');
                last_was_white = true;
            }
            _ => {}
        }
    }
    trim(&out).to_string()
}

/// `ownText()`: only the node's own text nodes, `<br>` as a space.
pub(crate) fn own_text(nodes: &[Node], node: u32) -> String {
    if matches!(nodes[node as usize].kind, Kind::Text(_)) {
        return text(nodes, node);
    }
    let mut out = String::new();
    let mut last_was_white = false;
    let mut child = nodes[node as usize].first_child;
    while child != NONE {
        match &nodes[child as usize].kind {
            Kind::Text(text) if !text.data => {
                if text.preserve {
                    out.push_str(&text.text);
                } else {
                    let strip = out.is_empty() || ends_with_space(&out);
                    append_normalised(&mut out, &text.text, strip, &mut last_was_white);
                }
                last_was_white = ends_with_space(&out);
            }
            Kind::Element(element) if &*element.name == "br" && !ends_with_space(&out) => out.push(' '),
            _ => {}
        }
        child = nodes[child as usize].next;
    }
    trim(&out).to_string()
}

/// `text(trimAndNormaliseWhitespace: false)`: raw text, a space before blocks and `<br>`.
pub(crate) fn whole_text(nodes: &[Node], node: u32) -> String {
    let mut out = String::new();
    let mut last_was_white = false;
    for id in node..nodes[node as usize].end {
        match &nodes[id as usize].kind {
            Kind::Text(text) => {
                if text.data {
                    continue;
                }
                out.push_str(&text.text);
                if !text.text.is_empty() {
                    last_was_white = text.text.ends_with(' ');
                }
            }
            Kind::Element(element) if !out.is_empty() && is_block_or_br(&element.name) && !last_was_white => {
                out.push(' ');
                last_was_white = true;
            }
            _ => {}
        }
    }
    out
}

/// The node's own text nodes concatenated, unnormalised (`:containsWholeOwnText`).
pub(crate) fn whole_own_text(nodes: &[Node], node: u32) -> String {
    if let Kind::Text(text) = &nodes[node as usize].kind {
        return text.text.to_string();
    }
    let mut out = String::new();
    let mut child = nodes[node as usize].first_child;
    while child != NONE {
        if let Kind::Text(text) = &nodes[child as usize].kind {
            out.push_str(&text.text);
        }
        child = nodes[child as usize].next;
    }
    out
}

/// `data()`: script and style contents and comments, recursively.
pub(crate) fn data(nodes: &[Node], node: u32) -> String {
    let mut out = String::new();
    for id in node + 1..nodes[node as usize].end {
        match &nodes[id as usize].kind {
            Kind::Text(text) if text.data => out.push_str(&text.text),
            Kind::Comment(text) => out.push_str(text),
            _ => {}
        }
    }
    out
}

// Serialisation (HTML5 fragment serialisation, not pretty-printed, like the Node harness).

const VOID_TAGS: &[&str] = &[
    "area", "base", "basefont", "bgsound", "br", "col", "embed", "frame", "hr", "img", "input", "keygen", "link",
    "meta", "param", "source", "track", "wbr",
];
const RAW_TEXT_TAGS: &[&str] = &["style", "script", "xmp", "iframe", "noembed", "noframes", "plaintext"];

fn escape_text(out: &mut String, text: &str) {
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '\u{a0}' => out.push_str("&nbsp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            _ => out.push(c),
        }
    }
}

fn escape_attr(out: &mut String, text: &str) {
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '\u{a0}' => out.push_str("&nbsp;"),
            '"' => out.push_str("&quot;"),
            _ => out.push(c),
        }
    }
}

pub(crate) fn open_tag(out: &mut String, name: &str, attrs: &[(Box<str>, Box<str>)]) {
    out.push('<');
    out.push_str(name);
    for (key, value) in attrs {
        out.push(' ');
        out.push_str(key);
        out.push_str("=\"");
        escape_attr(out, value);
        out.push('"');
    }
    out.push('>');
}

fn close_tag(out: &mut String, name: &str) {
    if !VOID_TAGS.contains(&name) {
        out.push_str("</");
        out.push_str(name);
        out.push('>');
    }
}

fn element_name(nodes: &[Node], id: u32) -> &str {
    nodes[id as usize].kind.element().map(|el| &*el.name).unwrap_or("")
}

/// Serialises the nodes in `start..end` (whole subtrees, in document order).
pub(crate) fn serialize_range(nodes: &[Node], start: u32, end: u32, out: &mut String) {
    let mut open: Vec<u32> = Vec::new();
    for id in start..end {
        while let Some(&top) = open.last() {
            if nodes[top as usize].end <= id {
                close_tag(out, element_name(nodes, top));
                open.pop();
            } else {
                break;
            }
        }
        let node = &nodes[id as usize];
        match &node.kind {
            Kind::Document => {}
            Kind::Element(element) => {
                open_tag(out, &element.name, &element.attrs);
                // The parser drops a leading newline in these, so the serialiser restores it.
                if matches!(&*element.name, "pre" | "textarea" | "listing") && node.first_child != NONE {
                    if let Kind::Text(text) = &nodes[node.first_child as usize].kind {
                        if text.text.starts_with('\n') {
                            out.push('\n');
                        }
                    }
                }
                open.push(id);
            }
            Kind::Text(text) => {
                let parent = element_name(nodes, node.parent);
                if RAW_TEXT_TAGS.contains(&parent) {
                    out.push_str(&text.text);
                } else {
                    escape_text(out, &text.text);
                }
            }
            Kind::Comment(text) => {
                out.push_str("<!--");
                out.push_str(text);
                out.push_str("-->");
            }
            Kind::Doctype(name) => {
                out.push_str("<!DOCTYPE ");
                out.push_str(name);
                out.push('>');
            }
        }
    }
    while let Some(top) = open.pop() {
        close_tag(out, element_name(nodes, top));
    }
}

/// One change to a document, applied while serialising it (`Document::edited_html`).
pub(crate) enum EditOp<'a> {
    /// Leaves the node and its subtree out.
    Remove,
    /// Replaces the node's children with raw markup.
    ReplaceChildren(&'a str),
    /// Raw markup before the node's first child.
    Prepend(&'a str),
    /// Raw markup after the node's last child.
    Append(&'a str),
    /// The node's attributes.
    SetAttrs(&'a [(Box<str>, Box<str>)]),
}

/// The whole document as markup, with `op` applied to `target`.
pub(crate) fn serialize_edited(nodes: &[Node], target: u32, op: &EditOp<'_>) -> String {
    let mut out = String::new();
    let mut open: Vec<u32> = Vec::new();
    let end = nodes.first().map(|n| n.end).unwrap_or(0);
    let target_end = nodes.get(target as usize).map(|n| n.end).unwrap_or(target);
    let close = |out: &mut String, top: u32| {
        if top == target {
            if let EditOp::Append(markup) = op {
                out.push_str(markup);
            }
        }
        close_tag(out, element_name(nodes, top));
    };
    let mut id = 1;
    while id < end {
        while let Some(&top) = open.last() {
            if nodes[top as usize].end > id {
                break;
            }
            close(&mut out, top);
            open.pop();
        }
        let node = &nodes[id as usize];
        match (&node.kind, id == target) {
            (_, true) if matches!(op, EditOp::Remove) => {
                id = target_end;
                continue;
            }
            (Kind::Element(element), is_target) => {
                let attrs = match op {
                    EditOp::SetAttrs(attrs) if is_target => attrs,
                    _ => &element.attrs[..],
                };
                open_tag(&mut out, &element.name, attrs);
                match op {
                    EditOp::ReplaceChildren(markup) if is_target => {
                        out.push_str(markup);
                        close_tag(&mut out, &element.name);
                        id = target_end;
                        continue;
                    }
                    EditOp::Prepend(markup) if is_target => out.push_str(markup),
                    _ => {}
                }
                open.push(id);
            }
            _ => serialize_range(nodes, id, id + 1, &mut out),
        }
        id += 1;
    }
    while let Some(top) = open.pop() {
        close(&mut out, top);
    }
    out
}
