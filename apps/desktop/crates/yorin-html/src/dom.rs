//! Parsing: html5ever builds a mutable tree in a scratch arena (`Sink`), which is then flattened
//! into the immutable pre-order arena the rest of the crate reads (`Node`).

use std::borrow::Cow;
use std::cell::RefCell;

use html5ever::interface::{ElemName, ElementFlags, NodeOrText, QuirksMode, TreeSink};
use html5ever::tendril::{StrTendril, TendrilSink};
use html5ever::tree_builder::TreeBuilderOpts;
use html5ever::{parse_document, Attribute, LocalName, Namespace, ParseOpts, QualName};

/// "No node" in the flattened arena.
pub(crate) const NONE: u32 = u32::MAX;

pub(crate) struct Node {
    pub parent: u32,
    pub prev: u32,
    pub next: u32,
    pub first_child: u32,
    /// One past the last node of this subtree (nodes are numbered in document order).
    pub end: u32,
    pub prev_elem: u32,
    pub next_elem: u32,
    /// Index among the parent's element children.
    pub elem_index: u32,
    /// Number of element children.
    pub elem_children: u32,
    pub kind: Kind,
}

pub(crate) enum Kind {
    Document,
    Element(Box<ElementData>),
    Text(TextData),
    Comment(Box<str>),
    Doctype(Box<str>),
}

pub(crate) struct ElementData {
    /// Lower-case tag name.
    pub name: Box<str>,
    /// Attributes in source order, names lower-cased.
    pub attrs: Vec<(Box<str>, Box<str>)>,
    /// Lower-cased class names.
    pub classes: Vec<Box<str>>,
}

pub(crate) struct TextData {
    pub text: Box<str>,
    /// Inside `pre`, `textarea`, `title` or `plaintext` (any ancestor, as SwiftSoup 2.x).
    pub preserve: bool,
    /// Script/style contents (Jsoup's data nodes).
    pub data: bool,
}

impl Kind {
    pub fn element(&self) -> Option<&ElementData> {
        match self {
            Kind::Element(element) => Some(element),
            _ => None,
        }
    }
}

// Scratch tree built by html5ever.

const RAW_NONE: usize = usize::MAX;

enum RawData {
    Document,
    Fragment,
    Doctype(StrTendril),
    Text(StrTendril),
    Comment(StrTendril),
    Element {
        name: QualName,
        attrs: Vec<Attribute>,
        template: usize,
        mathml_point: bool,
    },
}

struct RawNode {
    parent: usize,
    prev: usize,
    next: usize,
    first: usize,
    last: usize,
    data: RawData,
}

impl RawNode {
    fn new(data: RawData) -> RawNode {
        RawNode {
            parent: RAW_NONE,
            prev: RAW_NONE,
            next: RAW_NONE,
            first: RAW_NONE,
            last: RAW_NONE,
            data,
        }
    }
}

struct Sink {
    nodes: RefCell<Vec<RawNode>>,
}

#[derive(Debug)]
pub(crate) struct OwnedName(QualName);

impl ElemName for OwnedName {
    fn ns(&self) -> &Namespace {
        &self.0.ns
    }

    fn local_name(&self) -> &LocalName {
        &self.0.local
    }
}

impl Sink {
    fn push(&self, data: RawData) -> usize {
        let mut nodes = self.nodes.borrow_mut();
        nodes.push(RawNode::new(data));
        nodes.len() - 1
    }

    fn detach(nodes: &mut [RawNode], node: usize) {
        let (parent, prev, next) = (nodes[node].parent, nodes[node].prev, nodes[node].next);
        if parent == RAW_NONE {
            return;
        }
        if prev != RAW_NONE {
            nodes[prev].next = next;
        } else {
            nodes[parent].first = next;
        }
        if next != RAW_NONE {
            nodes[next].prev = prev;
        } else {
            nodes[parent].last = prev;
        }
        nodes[node].parent = RAW_NONE;
        nodes[node].prev = RAW_NONE;
        nodes[node].next = RAW_NONE;
    }

    fn append_node(nodes: &mut [RawNode], parent: usize, child: usize) {
        Self::detach(nodes, child);
        let last = nodes[parent].last;
        nodes[child].parent = parent;
        nodes[child].prev = last;
        if last != RAW_NONE {
            nodes[last].next = child;
        } else {
            nodes[parent].first = child;
        }
        nodes[parent].last = child;
    }

    fn insert_before(nodes: &mut [RawNode], sibling: usize, child: usize) {
        Self::detach(nodes, child);
        let parent = nodes[sibling].parent;
        let prev = nodes[sibling].prev;
        nodes[child].parent = parent;
        nodes[child].next = sibling;
        nodes[child].prev = prev;
        nodes[sibling].prev = child;
        if prev != RAW_NONE {
            nodes[prev].next = child;
        } else if parent != RAW_NONE {
            nodes[parent].first = child;
        }
    }

    /// Appends text to `previous` when it is a text node, else returns a new text node.
    fn text_node(&self, previous: usize, text: StrTendril) -> Option<usize> {
        {
            let mut nodes = self.nodes.borrow_mut();
            if previous != RAW_NONE {
                if let RawData::Text(existing) = &mut nodes[previous].data {
                    existing.push_tendril(&text);
                    return None;
                }
            }
        }
        Some(self.push(RawData::Text(text)))
    }
}

impl TreeSink for Sink {
    type Handle = usize;
    type Output = Vec<RawNode>;
    type ElemName<'a> = OwnedName;

    fn finish(self) -> Vec<RawNode> {
        self.nodes.into_inner()
    }

    fn parse_error(&self, _msg: Cow<'static, str>) {}

    fn get_document(&self) -> usize {
        0
    }

    fn elem_name<'a>(&'a self, target: &'a usize) -> OwnedName {
        match &self.nodes.borrow()[*target].data {
            RawData::Element { name, .. } => OwnedName(name.clone()),
            _ => panic!("not an element"),
        }
    }

    fn create_element(&self, name: QualName, attrs: Vec<Attribute>, flags: ElementFlags) -> usize {
        let template = if flags.template {
            self.push(RawData::Fragment)
        } else {
            RAW_NONE
        };
        self.push(RawData::Element {
            name,
            attrs,
            template,
            mathml_point: flags.mathml_annotation_xml_integration_point,
        })
    }

    fn create_comment(&self, text: StrTendril) -> usize {
        self.push(RawData::Comment(text))
    }

    fn create_pi(&self, _target: StrTendril, data: StrTendril) -> usize {
        self.push(RawData::Comment(data))
    }

    fn append(&self, parent: &usize, child: NodeOrText<usize>) {
        let child = match child {
            NodeOrText::AppendNode(node) => node,
            NodeOrText::AppendText(text) => {
                let last = self.nodes.borrow()[*parent].last;
                match self.text_node(last, text) {
                    Some(node) => node,
                    None => return,
                }
            }
        };
        Self::append_node(&mut self.nodes.borrow_mut(), *parent, child);
    }

    fn append_based_on_parent_node(&self, element: &usize, prev_element: &usize, child: NodeOrText<usize>) {
        if self.nodes.borrow()[*element].parent != RAW_NONE {
            self.append_before_sibling(element, child);
        } else {
            self.append(prev_element, child);
        }
    }

    fn append_doctype_to_document(&self, name: StrTendril, _public_id: StrTendril, _system_id: StrTendril) {
        let node = self.push(RawData::Doctype(name));
        Self::append_node(&mut self.nodes.borrow_mut(), 0, node);
    }

    fn get_template_contents(&self, target: &usize) -> usize {
        match &self.nodes.borrow()[*target].data {
            RawData::Element { template, .. } if *template != RAW_NONE => *template,
            _ => panic!("not a template"),
        }
    }

    fn same_node(&self, x: &usize, y: &usize) -> bool {
        x == y
    }

    fn set_quirks_mode(&self, _mode: QuirksMode) {}

    fn append_before_sibling(&self, sibling: &usize, child: NodeOrText<usize>) {
        let child = match child {
            NodeOrText::AppendNode(node) => node,
            NodeOrText::AppendText(text) => {
                let prev = self.nodes.borrow()[*sibling].prev;
                match self.text_node(prev, text) {
                    Some(node) => node,
                    None => return,
                }
            }
        };
        Self::insert_before(&mut self.nodes.borrow_mut(), *sibling, child);
    }

    fn add_attrs_if_missing(&self, target: &usize, new_attrs: Vec<Attribute>) {
        if let RawData::Element { attrs, .. } = &mut self.nodes.borrow_mut()[*target].data {
            for attr in new_attrs {
                if !attrs.iter().any(|existing| existing.name == attr.name) {
                    attrs.push(attr);
                }
            }
        }
    }

    fn remove_from_parent(&self, target: &usize) {
        Self::detach(&mut self.nodes.borrow_mut(), *target);
    }

    fn reparent_children(&self, node: &usize, new_parent: &usize) {
        let mut nodes = self.nodes.borrow_mut();
        let mut child = nodes[*node].first;
        while child != RAW_NONE {
            let next = nodes[child].next;
            Self::append_node(&mut nodes, *new_parent, child);
            child = next;
        }
    }

    fn is_mathml_annotation_xml_integration_point(&self, handle: &usize) -> bool {
        matches!(
            self.nodes.borrow()[*handle].data,
            RawData::Element { mathml_point: true, .. }
        )
    }
}

const PRESERVE_WHITESPACE_TAGS: [&str; 4] = ["pre", "plaintext", "title", "textarea"];

fn qualified(name: &QualName) -> String {
    match &name.prefix {
        Some(prefix) => format!("{}:{}", prefix, name.local).to_lowercase(),
        None => name.local.to_lowercase(),
    }
}

/// Parses `html` as a full document and flattens it into document order.
pub(crate) fn build(html: &str) -> Vec<Node> {
    let sink = Sink {
        nodes: RefCell::new(vec![RawNode::new(RawData::Document)]),
    };
    let opts = ParseOpts {
        tree_builder: TreeBuilderOpts {
            scripting_enabled: false,
            ..Default::default()
        },
        ..Default::default()
    };
    let raw = parse_document(sink, opts).one(StrTendril::from_slice(html));
    flatten(raw)
}

fn raw_children(raw: &[RawNode], node: usize, out: &mut Vec<usize>) {
    out.clear();
    let mut child = raw[node].first;
    while child != RAW_NONE {
        out.push(child);
        child = raw[child].next;
    }
    // Jsoup keeps a template's contents as ordinary children.
    if let RawData::Element { template, .. } = raw[node].data {
        if template != RAW_NONE {
            let mut child = raw[template].first;
            while child != RAW_NONE {
                out.push(child);
                child = raw[child].next;
            }
        }
    }
}

fn flatten(mut raw: Vec<RawNode>) -> Vec<Node> {
    let mut nodes: Vec<Node> = Vec::with_capacity(raw.len());
    let mut stack: Vec<(usize, u32)> = vec![(0, NONE)];
    let mut children = Vec::new();
    while let Some((index, parent)) = stack.pop() {
        let id = nodes.len() as u32;
        raw_children(&raw, index, &mut children);
        for &child in children.iter().rev() {
            stack.push((child, id));
        }
        let data = std::mem::replace(&mut raw[index].data, RawData::Fragment);
        let kind = match data {
            RawData::Document | RawData::Fragment => Kind::Document,
            RawData::Doctype(name) => Kind::Doctype(name.as_ref().into()),
            RawData::Comment(text) => Kind::Comment(text.as_ref().into()),
            RawData::Text(text) => Kind::Text(TextData {
                text: text.as_ref().into(),
                preserve: false,
                data: false,
            }),
            RawData::Element { name, attrs, .. } => {
                let attrs: Vec<(Box<str>, Box<str>)> = attrs
                    .iter()
                    .map(|attr| (qualified(&attr.name).into(), attr.value.as_ref().into()))
                    .collect();
                let classes = attrs
                    .iter()
                    .find(|(key, _)| &**key == "class")
                    .map(|(_, value)| {
                        value
                            .split_ascii_whitespace()
                            .map(|class| class.to_lowercase().into())
                            .collect()
                    })
                    .unwrap_or_default();
                Kind::Element(Box::new(ElementData {
                    name: qualified(&name).into(),
                    attrs,
                    classes,
                }))
            }
        };
        nodes.push(Node {
            parent,
            prev: NONE,
            next: NONE,
            first_child: NONE,
            end: id + 1,
            prev_elem: NONE,
            next_elem: NONE,
            elem_index: 0,
            elem_children: 0,
            kind,
        });
    }

    // Subtree ends: children have larger ids than their parents.
    for id in (1..nodes.len()).rev() {
        let parent = nodes[id].parent as usize;
        let end = nodes[id].end;
        if nodes[parent].end < end {
            nodes[parent].end = end;
        }
    }

    // Sibling links, in one forward pass (children of a node appear in order).
    let mut last_child = vec![NONE; nodes.len()];
    let mut last_elem = vec![NONE; nodes.len()];
    for id in 1..nodes.len() {
        let parent = nodes[id].parent as usize;
        let last = last_child[parent];
        if last == NONE {
            nodes[parent].first_child = id as u32;
        } else {
            nodes[last as usize].next = id as u32;
            nodes[id].prev = last;
        }
        last_child[parent] = id as u32;
        if matches!(nodes[id].kind, Kind::Element(_)) {
            let last = last_elem[parent];
            if last != NONE {
                nodes[last as usize].next_elem = id as u32;
                nodes[id].prev_elem = last;
            }
            nodes[id].elem_index = nodes[parent].elem_children;
            nodes[parent].elem_children += 1;
            last_elem[parent] = id as u32;
        }
    }

    // Text flags: data nodes (script/style) and whitespace-preserving ancestors.
    for id in 1..nodes.len() {
        if !matches!(nodes[id].kind, Kind::Text(_)) {
            continue;
        }
        let parent = nodes[id].parent;
        let data = nodes[parent as usize]
            .kind
            .element()
            .is_some_and(|el| matches!(&*el.name, "script" | "style"));
        // SwiftSoup 2.x inherits whitespace preservation through every ancestor.
        let mut preserve = false;
        let mut current = parent;
        while current != NONE {
            if let Some(el) = nodes[current as usize].kind.element() {
                if PRESERVE_WHITESPACE_TAGS.contains(&&*el.name) {
                    preserve = true;
                    break;
                }
            }
            current = nodes[current as usize].parent;
        }
        if let Kind::Text(text) = &mut nodes[id].kind {
            text.data = data;
            text.preserve = preserve;
        }
    }
    nodes
}
