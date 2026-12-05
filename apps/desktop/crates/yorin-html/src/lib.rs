//! Jsoup/SwiftSoup-compatible HTML for source scripts (`__host.parseHtml` and `HostElement`).
//!
//! # Design
//!
//! * html5ever parses into a scratch tree, which is flattened into an immutable arena numbered in
//!   document order. A [`NodeId`] is an index into it, so callers hold plain integers, every
//!   subtree is the contiguous range `id..end`, "is a descendant" is a range check, results sort
//!   by id into document order, and text walks are linear scans.
//! * Per-document indexes (tag, lower-cased class, id) give a selector's candidates directly;
//!   each candidate is matched right to left. Compiled selectors are cached globally (scripts
//!   repeat the same queries on every page) and `text()` is cached per node.
//! * Template contents are ordinary children, as in Jsoup.
//!
//! # Parity rules
//!
//! The reference is the extensions' Node harness (`scripts/lib/host/html.mjs`); where it and
//! the app's SwiftSoup (2.14.3, checked against its source) differ, SwiftSoup wins:
//!
//! * Text: SwiftSoup's `text()`, `ownText()`, `text(trimAndNormaliseWhitespace: false)` and
//!   `data()` rules: a space before block tags and `<br>` (none after a block), `&nbsp;`
//!   collapsed, script/style excluded, whitespace kept under any `pre`/`textarea`/`title`/
//!   `plaintext` ancestor, ASCII-whitespace trim.
//! * Selectors: Jsoup's grammar. Class selectors, `hasClass`, tag names and attribute *values*
//!   compare case-insensitively (`[a=v]` also trims the value; `[a!=v]` matches when `a` is
//!   missing); ids compare exactly. Extensions: `[^prefix]`, `[a~=regex]` (the raw value, quotes
//!   included, as SwiftSoup), `[abs:href]`, `:contains`/`:containsOwn` (search text lower-cased,
//!   not whitespace-normalised), `:containsData` (case-insensitive), `:matches`, `:matchesOwn`,
//!   `:eq/:lt/:gt` (element sibling index, unsigned), `:has` (selector lists, relative
//!   `:has(> a)`, `:has(+ a)`), `:not`. Beyond SwiftSoup, with the harness's or Jsoup's meaning:
//!   `:containsWholeText`, `:containsWholeOwnText`, `:matchesWholeText`, `:matchesWholeOwnText`,
//!   `:matchText` (text nodes posing as copies of their parent, as Jsoup's pseudo elements),
//!   `:is`, `:where`.
//! * Scope: `select` on an element includes the element itself when it matches and never looks
//!   above it; a leading combinator (`> a`) is relative to it. Structural pseudos do not match
//!   children of the document node, `:first-child`/`:last-child` never match the element the
//!   query runs on, `:empty` allows comments but no text, and `*` matches the document node
//!   itself (`#root`), all as SwiftSoup.
//! * Regexes are Java-style: the `regex` crate (inline flags such as `(?i)` work natively,
//!   `\Q…\E` is translated), with `fancy-regex` as the fallback for lookarounds and the like.
//! * URLs: `abs:` and `absUrl` resolve against the first `<base href>` (itself resolved against
//!   the parse URI) or the parse URI, with WHATWG rules; a value with leading or trailing
//!   whitespace gives "", as SwiftSoup's Foundation URLs do (the SDK retries trimmed).
//! * `html()`/`outerHtml()` are not pretty-printed (SwiftSoup's are); scripts should not assert
//!   on raw markup.

mod dom;
mod matcher;
mod selector;
mod text;

#[cfg(test)]
mod tests;

use std::cell::{Cell, OnceCell, RefCell};
use std::collections::HashMap;

use dom::{ElementData, Kind, Node, NONE};
use matcher::Ctx;

/// A node handle: an index into its [`Document`].
pub type NodeId = u32;

#[derive(Debug, thiserror::Error)]
pub enum SelectError {
    #[error("{0}")]
    Parse(String),
}

/// What a node is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NodeKind {
    Document,
    Element,
    Text,
    /// Script or style contents (Jsoup's data nodes).
    Data,
    Comment,
    Doctype,
}

/// A change [`Document::edited_html`] applies.
#[derive(Debug, Clone)]
pub enum Edit {
    Remove,
    ReplaceChildren(String),
    Prepend(String),
    Append(String),
    SetAttrs(Vec<(String, String)>),
}

/// A parsed, immutable HTML document.
pub struct Document {
    nodes: Vec<Node>,
    location: String,
    base_uri: String,
    /// Every element id plus the document node, in document order.
    elements: Vec<u32>,
    by_tag: HashMap<Box<str>, Vec<u32>>,
    by_class: HashMap<Box<str>, Vec<u32>>,
    by_id: HashMap<Box<str>, Vec<u32>>,
    text_cache: Vec<OnceCell<Box<str>>>,
    lower_text_cache: Vec<OnceCell<Box<str>>>,
    /// The running query's range and its `:has` memo (see `matcher::memoised_has`).
    select_range: Cell<(u32, u32)>,
    has_memo: RefCell<Vec<(usize, Vec<u32>)>>,
}

/// Resolves `relative` against `base` like the app (SwiftSoup on Foundation URLs).
pub(crate) fn resolve_url(base: &str, relative: &str) -> String {
    if relative.starts_with(text::is_js_space) || relative.ends_with(text::is_js_space) {
        return String::new();
    }
    if let Ok(base) = url::Url::parse(base) {
        if let Ok(resolved) = base.join(relative) {
            return resolved.into();
        }
    }
    url::Url::parse(relative).map(String::from).unwrap_or_default()
}

impl Document {
    /// Parses `html` as a full document, like `Jsoup.parse(html, baseUri)`.
    pub fn parse(html: &str, base_uri: &str) -> Document {
        let nodes = dom::build(html);
        let mut elements = Vec::new();
        let mut by_tag: HashMap<Box<str>, Vec<u32>> = HashMap::new();
        let mut by_class: HashMap<Box<str>, Vec<u32>> = HashMap::new();
        let mut by_id: HashMap<Box<str>, Vec<u32>> = HashMap::new();
        let mut base_href = None;
        for (index, node) in nodes.iter().enumerate() {
            let id = index as u32;
            match &node.kind {
                Kind::Document if index == 0 => elements.push(id),
                Kind::Element(element) => {
                    elements.push(id);
                    by_tag.entry(element.name.clone()).or_default().push(id);
                    for class in &element.classes {
                        let list = by_class.entry(class.clone()).or_default();
                        if list.last() != Some(&id) {
                            list.push(id);
                        }
                    }
                    for (key, value) in &element.attrs {
                        if &**key == "id" {
                            by_id.entry(value.clone()).or_default().push(id);
                        } else if base_href.is_none() && &**key == "href" && &*element.name == "base" {
                            base_href = Some(value.to_string());
                        }
                    }
                }
                _ => {}
            }
        }
        // Jsoup takes the first <base href> as the document's base URI.
        let resolved_base = match base_href {
            Some(href) => Some(resolve_url(base_uri, &href))
                .filter(|s| !s.is_empty())
                .unwrap_or(base_uri.into()),
            None => base_uri.to_string(),
        };
        let count = nodes.len();
        Document {
            nodes,
            location: base_uri.to_string(),
            base_uri: resolved_base,
            elements,
            by_tag,
            by_class,
            by_id,
            text_cache: (0..count).map(|_| OnceCell::new()).collect(),
            lower_text_cache: (0..count).map(|_| OnceCell::new()).collect(),
            select_range: Cell::new((0, 0)),
            has_memo: RefCell::new(Vec::new()),
        }
    }

    /// The document node (tag name `#root`).
    pub fn root(&self) -> NodeId {
        0
    }

    /// The URI passed to [`Document::parse`].
    pub fn location(&self) -> &str {
        &self.location
    }

    /// Jsoup's `Element.select`: the node itself and its descendants that match, in document
    /// order, without duplicates.
    pub fn select(&self, node: NodeId, css: &str) -> Result<Vec<NodeId>, SelectError> {
        let group = selector::compile(css)?;
        if !self.valid(node) {
            return Ok(Vec::new());
        }
        let ctx = Ctx {
            boundary: node,
            anchor: node,
        };
        let end = self.nodes[node as usize].end;
        self.begin_query(node, end);
        let mut found = Vec::new();
        for complex in &group.0 {
            let compound = complex.compounds.last().expect("compound");
            self.for_each_candidate(compound, node, end, |candidate| {
                if self.matches_complex(complex, candidate, ctx) {
                    found.push(candidate);
                }
                true
            });
        }
        if group.0.len() > 1 {
            found.sort_unstable();
            found.dedup();
        }
        Ok(found)
    }

    /// The first match of [`Document::select`].
    pub fn select_first(&self, node: NodeId, css: &str) -> Result<Option<NodeId>, SelectError> {
        let group = selector::compile(css)?;
        if !self.valid(node) {
            return Ok(None);
        }
        let ctx = Ctx {
            boundary: node,
            anchor: node,
        };
        let mut end = self.nodes[node as usize].end;
        self.begin_query(node, end);
        let mut first = None;
        for complex in &group.0 {
            let compound = complex.compounds.last().expect("compound");
            self.for_each_candidate(compound, node, end, |candidate| {
                if self.matches_complex(complex, candidate, ctx) {
                    first = Some(candidate);
                    end = candidate;
                    false
                } else {
                    true
                }
            });
        }
        Ok(first)
    }

    /// Normalised text of the node and its descendants.
    pub fn text(&self, node: NodeId) -> String {
        if !self.valid(node) {
            return String::new();
        }
        self.cached_text(node).to_string()
    }

    /// Only the node's own text.
    pub fn own_text(&self, node: NodeId) -> String {
        if !self.valid(node) {
            return String::new();
        }
        text::own_text(&self.nodes, node)
    }

    /// Text without trimming or whitespace normalisation.
    pub fn whole_text(&self, node: NodeId) -> String {
        if !self.valid(node) {
            return String::new();
        }
        text::whole_text(&self.nodes, node)
    }

    /// Inner HTML.
    pub fn html(&self, node: NodeId) -> String {
        let mut out = String::new();
        if !self.valid(node) {
            return out;
        }
        let current = &self.nodes[node as usize];
        text::serialize_range(&self.nodes, node + 1, current.end, &mut out);
        if matches!(current.kind, Kind::Text(_)) {
            // A `:matchText` result: its content is the text node.
            text::serialize_range(&self.nodes, node, node + 1, &mut out);
        }
        out
    }

    /// Outer HTML (the document's is its inner HTML).
    pub fn outer_html(&self, node: NodeId) -> String {
        let mut out = String::new();
        if !self.valid(node) {
            return out;
        }
        match &self.nodes[node as usize].kind {
            Kind::Text(_) => {
                // A `:matchText` result poses as a copy of its parent around the text.
                let parent = self.nodes[node as usize].parent;
                match self.element(parent) {
                    Some(element) => {
                        text::open_tag(&mut out, &element.name, &element.attrs);
                        text::serialize_range(&self.nodes, node, node + 1, &mut out);
                        out.push_str("</");
                        out.push_str(&element.name);
                        out.push('>');
                    }
                    None => text::serialize_range(&self.nodes, node, node + 1, &mut out),
                }
            }
            Kind::Document => text::serialize_range(&self.nodes, node + 1, self.nodes[node as usize].end, &mut out),
            _ => text::serialize_range(&self.nodes, node, self.nodes[node as usize].end, &mut out),
        }
        out
    }

    /// The attribute's value, or "" when missing. An `abs:` prefix resolves it as a URL.
    pub fn attr(&self, node: NodeId, name: &str) -> String {
        let lower = name.trim().to_lowercase();
        if let Some(key) = lower.strip_prefix("abs:") {
            return self.abs_url(node, key);
        }
        self.element_for(node)
            .and_then(|e| self.raw_attr(e, &lower))
            .unwrap_or_default()
            .to_string()
    }

    /// Every attribute of the element, in source order (names lower-case); empty for other nodes.
    pub fn attributes(&self, node: NodeId) -> Vec<(String, String)> {
        match self.nodes.get(node as usize).map(|n| &n.kind) {
            Some(Kind::Element(element)) => element
                .attrs
                .iter()
                .map(|(k, v)| (k.to_string(), v.to_string()))
                .collect(),
            _ => vec![],
        }
    }

    /// Whether the attribute exists (`abs:x`: exists and resolves to a URL).
    pub fn has_attr(&self, node: NodeId, name: &str) -> bool {
        self.valid(node) && self.has_attr_inner(node, &name.trim().to_lowercase())
    }

    /// The attribute resolved against the document's base URI, or "" when missing or invalid.
    pub fn abs_url(&self, node: NodeId, name: &str) -> String {
        let key = name.trim().to_lowercase();
        match self.element_for(node).and_then(|e| self.raw_attr(e, &key)) {
            Some(value) => resolve_url(&self.base_uri, value),
            None => String::new(),
        }
    }

    /// Lower-case tag name; `#root` for the document, the parent's for a `:matchText` result.
    pub fn tag_name(&self, node: NodeId) -> String {
        if !self.valid(node) {
            return String::new();
        }
        match &self.nodes[node as usize].kind {
            Kind::Document => "#root".into(),
            _ => self.element_for(node).map(|e| e.name.to_string()).unwrap_or_default(),
        }
    }

    pub fn id(&self, node: NodeId) -> String {
        self.attr(node, "id")
    }

    /// Case-insensitive, as Jsoup.
    pub fn has_class(&self, node: NodeId, name: &str) -> bool {
        let name = name.to_lowercase();
        self.element_for(node)
            .is_some_and(|e| e.classes.iter().any(|c| **c == name))
    }

    /// Script/style contents and comments.
    pub fn data(&self, node: NodeId) -> String {
        if !self.valid(node) {
            return String::new();
        }
        text::data(&self.nodes, node)
    }

    /// A form value: a textarea's text, else the `value` attribute.
    pub fn val(&self, node: NodeId) -> String {
        if self.element(node).is_some_and(|e| &*e.name == "textarea") {
            self.text(node)
        } else {
            self.attr(node, "value")
        }
    }

    pub fn parent(&self, node: NodeId) -> Option<NodeId> {
        if !self.valid(node) {
            return None;
        }
        let parent = self.nodes[node as usize].parent;
        (parent != NONE).then_some(parent)
    }

    /// Element children only.
    pub fn children(&self, node: NodeId) -> Vec<NodeId> {
        let mut out = Vec::new();
        if !self.valid(node) {
            return out;
        }
        let mut child = self.nodes[node as usize].first_child;
        while child != NONE {
            if matches!(self.nodes[child as usize].kind, Kind::Element(_)) {
                out.push(child);
            }
            child = self.nodes[child as usize].next;
        }
        out
    }

    pub fn next_element_sibling(&self, node: NodeId) -> Option<NodeId> {
        if !self.valid(node) {
            return None;
        }
        let current = &self.nodes[node as usize];
        let next = if matches!(current.kind, Kind::Element(_)) {
            current.next_elem
        } else {
            let mut next = current.next;
            while next != NONE && !matches!(self.nodes[next as usize].kind, Kind::Element(_)) {
                next = self.nodes[next as usize].next;
            }
            next
        };
        (next != NONE).then_some(next)
    }

    pub fn previous_element_sibling(&self, node: NodeId) -> Option<NodeId> {
        if !self.valid(node) {
            return None;
        }
        let current = &self.nodes[node as usize];
        let prev = if matches!(current.kind, Kind::Element(_)) {
            current.prev_elem
        } else {
            let mut prev = current.prev;
            while prev != NONE && !matches!(self.nodes[prev as usize].kind, Kind::Element(_)) {
                prev = self.nodes[prev as usize].prev;
            }
            prev
        };
        (prev != NONE).then_some(prev)
    }

    /// How many nodes the document has (ids are `0..len`).
    pub fn len(&self) -> usize {
        self.nodes.len()
    }

    pub fn is_empty(&self) -> bool {
        self.nodes.len() <= 1
    }

    /// One past the last node of the node's subtree.
    pub fn subtree_end(&self, node: NodeId) -> NodeId {
        self.nodes.get(node as usize).map(|n| n.end).unwrap_or(node)
    }

    pub fn node_kind(&self, node: NodeId) -> Option<NodeKind> {
        Some(match &self.nodes.get(node as usize)?.kind {
            Kind::Document => NodeKind::Document,
            Kind::Element(_) => NodeKind::Element,
            Kind::Text(text) if text.data => NodeKind::Data,
            Kind::Text(_) => NodeKind::Text,
            Kind::Comment(_) => NodeKind::Comment,
            Kind::Doctype(_) => NodeKind::Doctype,
        })
    }

    /// Every child node (elements, text, comments).
    pub fn child_nodes(&self, node: NodeId) -> Vec<NodeId> {
        let mut out = Vec::new();
        if !self.valid(node) {
            return out;
        }
        let mut child = self.nodes[node as usize].first_child;
        while child != NONE {
            out.push(child);
            child = self.nodes[child as usize].next;
        }
        out
    }

    /// The next node of any kind under the same parent.
    pub fn next_sibling(&self, node: NodeId) -> Option<NodeId> {
        let next = self.nodes.get(node as usize)?.next;
        (next != NONE).then_some(next)
    }

    pub fn previous_sibling(&self, node: NodeId) -> Option<NodeId> {
        let prev = self.nodes.get(node as usize)?.prev;
        (prev != NONE).then_some(prev)
    }

    /// The document's markup with one change applied, for hosts that let scripts change a document: they parse
    /// the result again ([`Document::parse`]). Node ids after `node`'s subtree shift by the change in node count.
    pub fn edited_html(&self, node: NodeId, edit: &Edit) -> String {
        let attrs: Vec<(Box<str>, Box<str>)>;
        let op = match edit {
            Edit::Remove => text::EditOp::Remove,
            Edit::ReplaceChildren(markup) => text::EditOp::ReplaceChildren(markup),
            Edit::Prepend(markup) => text::EditOp::Prepend(markup),
            Edit::Append(markup) => text::EditOp::Append(markup),
            Edit::SetAttrs(list) => {
                attrs = list
                    .iter()
                    .map(|(k, v)| (k.to_lowercase().into_boxed_str(), v.clone().into_boxed_str()))
                    .collect();
                text::EditOp::SetAttrs(&attrs)
            }
        };
        text::serialize_edited(&self.nodes, node, &op)
    }

    // Internals shared with the matcher.

    fn begin_query(&self, start: u32, end: u32) {
        self.select_range.set((start, end));
        self.has_memo.borrow_mut().clear();
    }

    fn valid(&self, node: NodeId) -> bool {
        (node as usize) < self.nodes.len()
    }

    fn element(&self, node: u32) -> Option<&ElementData> {
        self.nodes.get(node as usize).and_then(|n| n.kind.element())
    }

    /// The element behind `node`: itself, or the parent of a text node (`:matchText` results).
    fn element_for(&self, node: u32) -> Option<&ElementData> {
        match &self.nodes.get(node as usize)?.kind {
            Kind::Element(element) => Some(element),
            Kind::Text(_) => self.element(self.nodes[node as usize].parent),
            _ => None,
        }
    }

    pub(crate) fn raw_attr<'a>(&self, element: &'a ElementData, key: &str) -> Option<&'a str> {
        element.attrs.iter().find(|(k, _)| &**k == key).map(|(_, v)| &**v)
    }

    pub(crate) fn tag_str(&self, node: u32) -> &str {
        self.element(node).map(|e| &*e.name).unwrap_or("")
    }

    /// `key` is lower-case; `abs:` requires a resolvable URL.
    pub(crate) fn has_attr_inner(&self, node: u32, key: &str) -> bool {
        match key.strip_prefix("abs:") {
            Some(key) => self
                .element_for(node)
                .and_then(|e| self.raw_attr(e, key))
                .is_some_and(|value| !resolve_url(&self.base_uri, value).is_empty()),
            None => self.element_for(node).is_some_and(|e| self.raw_attr(e, key).is_some()),
        }
    }

    /// An attribute value for selector evaluation (`abs:` resolved; missing → `None`).
    pub(crate) fn selector_attr(&self, node: u32, key: &str) -> Option<std::borrow::Cow<'_, str>> {
        let element = self.element(node)?;
        match key.strip_prefix("abs:") {
            Some(key) => {
                let resolved = resolve_url(&self.base_uri, self.raw_attr(element, key)?);
                (!resolved.is_empty()).then_some(resolved.into())
            }
            None => self.raw_attr(element, key).map(Into::into),
        }
    }

    pub(crate) fn cached_text(&self, node: u32) -> &str {
        self.text_cache[node as usize].get_or_init(|| text::text(&self.nodes, node).into())
    }

    pub(crate) fn lower_text(&self, node: u32) -> &str {
        self.lower_text_cache[node as usize].get_or_init(|| self.cached_text(node).to_lowercase().into())
    }
}
