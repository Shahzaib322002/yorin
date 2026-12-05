//! The `html` module: Jsoup-style documents behind descriptors (iOS `AixImports+HTML` on SwiftSoup), on
//! `yorin-html`, the same Jsoup/SwiftSoup-compatible engine the JavaScript sources use.
//!
//! `yorin-html` documents are immutable, so a change (`remove`, `set_attr`, `append`…) serialises the document with
//! the change, parses it again and moves every descriptor of that document to the new node ids.

use std::{cell::RefCell, rc::Rc};

use wasmi::{Caller, Val};
use yorin_html::{Document, Edit, NodeKind};

use crate::host::{arg_string, ret, ret_bool, Args, Handler, Host, Object};

pub struct HtmlDoc {
    pub doc: Document,
}

impl HtmlDoc {
    pub fn parse(html: &str, base: &str) -> Self {
        Self {
            doc: Document::parse(html, base),
        }
    }
}

type DocRef = Rc<RefCell<HtmlDoc>>;

/// `html` result codes (`HtmlError` in aidoku-rs).
mod code {
    pub const INVALID_DESCRIPTOR: i32 = -1;
    pub const INVALID_QUERY: i32 = -4;
    pub const NO_RESULT: i32 = -5;
}

enum Target {
    Node(DocRef, u32),
    Nodes(DocRef, Vec<u32>, bool),
}

fn target(c: &Caller<'_, Host>, args: &[Val]) -> Option<Target> {
    match c.data().descriptors.get(args.i32(0))? {
        Object::Node(d, id) => Some(Target::Node(d.clone(), *id)),
        Object::Nodes(d, ids, elements) => Some(Target::Nodes(d.clone(), ids.clone(), *elements)),
        _ => None,
    }
}

fn is_element(d: &DocRef, id: u32) -> bool {
    matches!(
        d.borrow().doc.node_kind(id),
        Some(NodeKind::Element | NodeKind::Document)
    )
}

fn add(c: &mut Caller<'_, Host>, object: Object) -> Result<Vec<Val>, wasmi::Error> {
    ret(c.data_mut().descriptors.add(object))
}

fn node_result(c: &mut Caller<'_, Host>, d: DocRef, id: Option<u32>) -> Result<Vec<Val>, wasmi::Error> {
    match id {
        Some(id) => add(c, Object::Node(d, id)),
        None => ret(code::NO_RESULT),
    }
}

fn string_result(c: &mut Caller<'_, Host>, s: Option<String>) -> Result<Vec<Val>, wasmi::Error> {
    match s {
        Some(s) => ret(c.data_mut().descriptors.add_string(&s)),
        None => ret(code::NO_RESULT),
    }
}

fn select(d: &DocRef, ids: &[u32], query: &str) -> Result<Vec<u32>, ()> {
    let doc = &d.borrow().doc;
    let mut out = vec![];
    for id in ids {
        out.extend(doc.select(*id, query).map_err(|_| ())?);
    }
    out.sort_unstable();
    out.dedup();
    Ok(out)
}

/// Applies `edit` to `node` and moves every descriptor of the document to the new ids.
fn edit(c: &mut Caller<'_, Host>, d: &DocRef, node: u32, change: Edit) {
    let (start, end, old_len, html, location) = {
        let doc = &d.borrow().doc;
        (
            node,
            doc.subtree_end(node),
            doc.len() as i64,
            doc.edited_html(node, &change),
            doc.location().to_string(),
        )
    };
    let fresh = Document::parse(&html, &location);
    let delta = fresh.len() as i64 - old_len;
    let remap = |id: u32| -> Option<u32> {
        let shifted = |id: u32| Some((id as i64 + delta).max(0) as u32);
        match &change {
            Edit::SetAttrs(_) => Some(id),
            Edit::Remove if id >= start && id < end => None,
            Edit::Remove if id >= end => shifted(id),
            Edit::ReplaceChildren(_) if id > start && id < end => None,
            Edit::ReplaceChildren(_) | Edit::Append(_) if id >= end => shifted(id),
            Edit::Prepend(_) if id > start => shifted(id),
            _ => Some(id),
        }
    };
    d.borrow_mut().doc = fresh;
    for object in c.data_mut().descriptors.objects.values_mut() {
        match object {
            Object::Node(other, id) if Rc::ptr_eq(other, d) => *id = remap(*id).unwrap_or(u32::MAX),
            Object::Nodes(other, ids, _) if Rc::ptr_eq(other, d) => {
                *ids = ids.iter().filter_map(|id| remap(*id)).collect();
            }
            _ => {}
        }
    }
}

fn escape(text: &str) -> String {
    text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn status(ok: bool) -> Result<Vec<Val>, wasmi::Error> {
    ret(if ok { 0 } else { code::INVALID_DESCRIPTOR })
}

/// Runs a change on the element in `args[0]` (or every element of a list, last first so ids stay valid).
fn change(
    c: &mut Caller<'_, Host>,
    args: &[Val],
    make: impl Fn(&Document, u32) -> Option<Edit>,
) -> Result<Vec<Val>, wasmi::Error> {
    let (d, mut ids) = match target(c, args) {
        Some(Target::Node(d, id)) => (d, vec![id]),
        Some(Target::Nodes(d, ids, _)) => (d, ids),
        None => return status(false),
    };
    ids.sort_unstable();
    let mut any = false;
    for id in ids.into_iter().rev() {
        let e = make(&d.borrow().doc, id);
        if let Some(e) = e {
            edit(c, &d, id, e);
            any = true;
        }
    }
    status(any)
}

fn set_class(doc: &Document, id: u32, f: impl Fn(&mut Vec<String>)) -> Option<Edit> {
    if doc.node_kind(id) != Some(NodeKind::Element) {
        return None;
    }
    let mut attrs = doc.attributes(id);
    let mut classes: Vec<String> = doc.attr(id, "class").split_whitespace().map(String::from).collect();
    f(&mut classes);
    attrs.retain(|(k, _)| k != "class");
    attrs.push(("class".into(), classes.join(" ")));
    Some(Edit::SetAttrs(attrs))
}

fn kind(c: &Caller<'_, Host>, args: &[Val]) -> i32 {
    match target(c, args) {
        Some(Target::Nodes(..)) => 6,
        Some(Target::Node(d, id)) => match d.borrow().doc.node_kind(id) {
            Some(NodeKind::Document) => 7,
            Some(NodeKind::Element) => 5,
            Some(NodeKind::Comment) => 4,
            Some(NodeKind::Data) => 3,
            Some(NodeKind::Text) => 2,
            Some(NodeKind::Doctype) => 1,
            None => 0,
        },
        None => 0,
    }
}

pub fn handler(name: &str) -> Option<Handler> {
    let h: Handler = match name {
        // Documents
        "parse" | "parse_fragment" => |c, a| {
            let text = arg_string(c, a, 0)?;
            let base = arg_string(c, a, 2)?;
            let doc = Rc::new(RefCell::new(HtmlDoc::parse(&text, &base)));
            add(c, Object::Node(doc, 0))
        },
        "escape" => |c, a| {
            let text = arg_string(c, a, 0)?;
            ret(c.data_mut().descriptors.add_string(&escape(&text)))
        },
        "unescape" => |c, a| {
            let text = arg_string(c, a, 0)?;
            let doc = Document::parse(&format!("<body>{}</body>", text.replace('<', "&lt;")), "");
            let body = doc.select_first(0, "body").ok().flatten().unwrap_or(0);
            ret(c.data_mut().descriptors.add_string(&doc.whole_text(body)))
        },
        "kind" => |c, a| ret(kind(c, a)),
        // Navigation
        "select" => |c, a| run_select(c, a, false),
        "select_first" => |c, a| run_select(c, a, true),
        "child_nodes" => |c, a| match target(c, a) {
            Some(Target::Node(d, id)) => {
                let ids = d.borrow().doc.child_nodes(id);
                add(c, Object::Nodes(d, ids, false))
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "children" => |c, a| match target(c, a) {
            Some(Target::Node(d, id)) if is_element(&d, id) => {
                let ids = d.borrow().doc.children(id);
                add(c, Object::Nodes(d, ids, true))
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "parent" => |c, a| match target(c, a) {
            Some(Target::Node(d, id)) => {
                let p = d.borrow().doc.parent(id);
                node_result(c, d, p)
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "siblings" => |c, a| match target(c, a) {
            Some(Target::Node(d, id)) => {
                let element = is_element(&d, id);
                let ids: Vec<u32> = {
                    let doc = &d.borrow().doc;
                    match doc.parent(id) {
                        Some(p) if element => doc.children(p).into_iter().filter(|x| *x != id).collect(),
                        Some(p) => doc.child_nodes(p).into_iter().filter(|x| *x != id).collect(),
                        None => vec![],
                    }
                };
                add(c, Object::Nodes(d, ids, element))
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "next" => |c, a| match target(c, a) {
            Some(Target::Node(d, id)) => {
                let n = if is_element(&d, id) {
                    d.borrow().doc.next_element_sibling(id)
                } else {
                    d.borrow().doc.next_sibling(id)
                };
                node_result(c, d, n)
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "previous" => |c, a| match target(c, a) {
            Some(Target::Node(d, id)) => {
                let n = if is_element(&d, id) {
                    d.borrow().doc.previous_element_sibling(id)
                } else {
                    d.borrow().doc.previous_sibling(id)
                };
                node_result(c, d, n)
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "first" => |c, a| list_item(c, a, |ids| ids.first().copied()),
        "last" => |c, a| list_item(c, a, |ids| ids.last().copied()),
        "get" => |c, a| {
            let index = a.size(1);
            list_item(c, a, move |ids| ids.get(index).copied())
        },
        "size" => |c, a| match target(c, a) {
            Some(Target::Nodes(_, ids, _)) => ret(ids.len() as i32),
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        // Reading
        "text" => |c, a| {
            let s = match target(c, a) {
                Some(Target::Node(d, id)) => Some(d.borrow().doc.text(id)),
                Some(Target::Nodes(d, ids, true)) => Some(join(&d, &ids, " ", |doc, id| doc.text(id))),
                _ => return ret(code::INVALID_DESCRIPTOR),
            };
            string_result(c, s)
        },
        "untrimmed_text" => |c, a| {
            let s = match target(c, a) {
                Some(Target::Node(d, id)) => Some(d.borrow().doc.whole_text(id)),
                Some(Target::Nodes(d, ids, true)) => Some(join(&d, &ids, "", |doc, id| doc.whole_text(id))),
                _ => return ret(code::INVALID_DESCRIPTOR),
            };
            string_result(c, s)
        },
        "own_text" => |c, a| match target(c, a) {
            Some(Target::Node(d, id)) if is_element(&d, id) => {
                let s = d.borrow().doc.own_text(id);
                string_result(c, Some(s))
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "data" => |c, a| match target(c, a) {
            Some(Target::Node(d, id)) => {
                let s = d.borrow().doc.data(id);
                string_result(c, Some(s))
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "html" => |c, a| {
            let s = match target(c, a) {
                Some(Target::Node(d, id)) if is_element(&d, id) => d.borrow().doc.html(id),
                Some(Target::Nodes(d, ids, true)) => join(&d, &ids, "\n", |doc, id| doc.html(id)),
                _ => return ret(code::INVALID_DESCRIPTOR),
            };
            string_result(c, Some(s))
        },
        "outer_html" => |c, a| {
            let s = match target(c, a) {
                Some(Target::Node(d, id)) => d.borrow().doc.outer_html(id),
                Some(Target::Nodes(d, ids, _)) => join(&d, &ids, "\n", |doc, id| doc.outer_html(id)),
                None => return ret(code::INVALID_DESCRIPTOR),
            };
            string_result(c, Some(s))
        },
        "attr" => |c, a| {
            let name = arg_string(c, a, 1)?;
            let s = match target(c, a) {
                Some(Target::Node(d, id)) => d.borrow().doc.attr(id, &name),
                Some(Target::Nodes(d, ids, _)) => {
                    let doc = &d.borrow().doc;
                    ids.iter()
                        .find(|id| doc.has_attr(**id, &name))
                        .map(|id| doc.attr(*id, &name))
                        .unwrap_or_default()
                }
                None => return ret(code::INVALID_DESCRIPTOR),
            };
            string_result(c, Some(s))
        },
        "has_attr" => |c, a| {
            let name = arg_string(c, a, 1)?;
            ret_bool(match target(c, a) {
                Some(Target::Node(d, id)) => d.borrow().doc.has_attr(id, &name),
                Some(Target::Nodes(d, ids, _)) => ids.iter().any(|id| d.borrow().doc.has_attr(*id, &name)),
                None => false,
            })
        },
        "base_uri" => |c, a| match target(c, a) {
            Some(Target::Node(d, _)) => {
                let s = d.borrow().doc.location().to_string();
                string_result(c, Some(s))
            }
            _ => ret(code::INVALID_DESCRIPTOR),
        },
        "id" => |c, a| element_string(c, a, |doc, id| doc.id(id)),
        "tag_name" => |c, a| element_string(c, a, |doc, id| doc.tag_name(id)),
        "class_name" => |c, a| element_string(c, a, |doc, id| doc.attr(id, "class").trim().to_string()),
        "has_class" => |c, a| {
            let name = arg_string(c, a, 1)?;
            ret_bool(match target(c, a) {
                Some(Target::Node(d, id)) => d.borrow().doc.has_class(id, &name),
                _ => false,
            })
        },
        // Changing
        "set_attr" => |c, a| {
            let name = arg_string(c, a, 1)?.to_lowercase();
            let value = arg_string(c, a, 3)?;
            change(c, a, |doc, id| {
                (doc.node_kind(id) == Some(NodeKind::Element)).then(|| {
                    let mut attrs = doc.attributes(id);
                    match attrs.iter_mut().find(|(k, _)| *k == name) {
                        Some(slot) => slot.1 = value.clone(),
                        None => attrs.push((name.clone(), value.clone())),
                    }
                    Edit::SetAttrs(attrs)
                })
            })
        },
        "remove_attr" => |c, a| {
            let name = arg_string(c, a, 1)?.to_lowercase();
            change(c, a, |doc, id| {
                (doc.node_kind(id) == Some(NodeKind::Element)).then(|| {
                    let mut attrs = doc.attributes(id);
                    attrs.retain(|(k, _)| *k != name);
                    Edit::SetAttrs(attrs)
                })
            })
        },
        "set_text" => |c, a| {
            let text = escape(&arg_string(c, a, 1)?);
            change(c, a, |doc, id| {
                element_only(doc, id).then(|| Edit::ReplaceChildren(text.clone()))
            })
        },
        "set_html" => |c, a| {
            let markup = arg_string(c, a, 1)?;
            change(c, a, |doc, id| {
                element_only(doc, id).then(|| Edit::ReplaceChildren(markup.clone()))
            })
        },
        "prepend" => |c, a| {
            let markup = arg_string(c, a, 1)?;
            change(c, a, |doc, id| {
                element_only(doc, id).then(|| Edit::Prepend(markup.clone()))
            })
        },
        "append" => |c, a| {
            let markup = arg_string(c, a, 1)?;
            change(c, a, |doc, id| {
                element_only(doc, id).then(|| Edit::Append(markup.clone()))
            })
        },
        "add_class" => |c, a| {
            let name = arg_string(c, a, 1)?;
            change(c, a, |doc, id| {
                set_class(doc, id, |classes| {
                    if !classes.iter().any(|x| x.eq_ignore_ascii_case(&name)) {
                        classes.push(name.clone());
                    }
                })
            })
        },
        "remove_class" => |c, a| {
            let name = arg_string(c, a, 1)?;
            change(c, a, |doc, id| {
                set_class(doc, id, |classes| classes.retain(|x| !x.eq_ignore_ascii_case(&name)))
            })
        },
        "remove" => |c, a| {
            change(c, a, |doc, id| {
                (id != 0 && doc.node_kind(id).is_some()).then_some(Edit::Remove)
            })
        },
        _ => return None,
    };
    Some(h)
}

fn run_select(c: &mut Caller<'_, Host>, a: &[Val], first: bool) -> Result<Vec<Val>, wasmi::Error> {
    let query = arg_string(c, a, 1)?;
    let (d, ids) = match target(c, a) {
        Some(Target::Node(d, id)) if is_element(&d, id) => (d, vec![id]),
        Some(Target::Nodes(d, ids, true)) => (d, ids),
        _ => return ret(code::INVALID_DESCRIPTOR),
    };
    let Ok(found) = select(&d, &ids, &query) else {
        return ret(code::INVALID_QUERY);
    };
    if first {
        let id = found.first().copied();
        node_result(c, d, id)
    } else {
        add(c, Object::Nodes(d, found, true))
    }
}

fn element_only(doc: &Document, id: u32) -> bool {
    doc.node_kind(id) == Some(NodeKind::Element)
}

fn join(d: &DocRef, ids: &[u32], separator: &str, f: impl Fn(&Document, u32) -> String) -> String {
    let doc = &d.borrow().doc;
    ids.iter()
        .map(|id| f(doc, *id))
        .filter(|s| separator.is_empty() || !s.is_empty())
        .collect::<Vec<_>>()
        .join(separator)
}

fn element_string(
    c: &mut Caller<'_, Host>,
    a: &[Val],
    f: impl Fn(&Document, u32) -> String,
) -> Result<Vec<Val>, wasmi::Error> {
    match target(c, a) {
        Some(Target::Node(d, id)) if is_element(&d, id) => {
            let s = f(&d.borrow().doc, id);
            string_result(c, Some(s))
        }
        _ => ret(code::INVALID_DESCRIPTOR),
    }
}

fn list_item(
    c: &mut Caller<'_, Host>,
    a: &[Val],
    pick: impl Fn(&[u32]) -> Option<u32>,
) -> Result<Vec<Val>, wasmi::Error> {
    match target(c, a) {
        Some(Target::Nodes(d, ids, _)) => {
            let id = pick(&ids);
            node_result(c, d, id)
        }
        _ => ret(code::INVALID_DESCRIPTOR),
    }
}
