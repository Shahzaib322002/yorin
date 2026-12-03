//! Right-to-left selector matching over the flattened arena, with Jsoup's scoping rules:
//! a query never looks above the element it runs on (that element itself can match), and a
//! leading combinator is relative to it.

use crate::dom::{Kind, NONE};
use crate::selector::{Comb, Complex, Compound, Group, Key, Simple};
use crate::Document;

/// Where a (sub-)query runs: `boundary` limits ancestor walks, `anchor` is what a leading
/// combinator and `:root` refer to.
#[derive(Clone, Copy)]
pub(crate) struct Ctx {
    pub boundary: u32,
    pub anchor: u32,
}

impl Document {
    fn in_boundary(&self, node: u32, boundary: u32) -> bool {
        node >= boundary && node < self.nodes[boundary as usize].end
    }

    /// Calls `visit` for every node in `start..end` that could match `compound`, in document
    /// order, until it returns `false`.
    pub(crate) fn for_each_candidate(
        &self,
        compound: &Compound,
        start: u32,
        end: u32,
        mut visit: impl FnMut(u32) -> bool,
    ) {
        if compound.match_text {
            for id in start..end {
                if matches!(self.nodes[id as usize].kind, Kind::Text(_)) && !visit(id) {
                    return;
                }
            }
            return;
        }
        let list: &[u32] = match &compound.key {
            Key::Id(id) => self.by_id.get(id).map_or(&[], Vec::as_slice),
            Key::Class(class) => self.by_class.get(class).map_or(&[], Vec::as_slice),
            Key::Tag(tag) => self.by_tag.get(tag).map_or(&[], Vec::as_slice),
            Key::None => &self.elements,
        };
        let from = list.partition_point(|&id| id < start);
        let to = list.partition_point(|&id| id < end);
        for &id in &list[from..to] {
            if !visit(id) {
                return;
            }
        }
    }

    pub(crate) fn matches_complex(&self, complex: &Complex, node: u32, ctx: Ctx) -> bool {
        self.match_at(complex, complex.compounds.len() - 1, node, ctx)
    }

    fn match_at(&self, complex: &Complex, index: usize, node: u32, ctx: Ctx) -> bool {
        if !self.match_compound(&complex.compounds[index], node, ctx) {
            return false;
        }
        if index == 0 {
            return match complex.leading {
                None | Some(Comb::Descendant) => true,
                Some(Comb::Child) => self.nodes[node as usize].parent == ctx.anchor,
                Some(Comb::Adjacent) => self.prev_element(node) == ctx.anchor,
                Some(Comb::Sibling) => {
                    let mut prev = self.prev_element(node);
                    while prev != NONE {
                        if prev == ctx.anchor {
                            return true;
                        }
                        prev = self.nodes[prev as usize].prev_elem;
                    }
                    false
                }
            };
        }
        let next = index - 1;
        match complex.combs[next] {
            Comb::Descendant => {
                if node == ctx.boundary {
                    return false;
                }
                let mut parent = self.nodes[node as usize].parent;
                while parent != NONE && self.in_boundary(parent, ctx.boundary) {
                    if self.match_at(complex, next, parent, ctx) {
                        return true;
                    }
                    parent = self.nodes[parent as usize].parent;
                }
                false
            }
            Comb::Child => {
                let parent = self.nodes[node as usize].parent;
                node != ctx.boundary
                    && parent != NONE
                    && self.in_boundary(parent, ctx.boundary)
                    && self.match_at(complex, next, parent, ctx)
            }
            Comb::Adjacent => {
                if node == ctx.boundary {
                    return false;
                }
                let prev = self.prev_element(node);
                prev != NONE && self.match_at(complex, next, prev, ctx)
            }
            Comb::Sibling => {
                if node == ctx.boundary {
                    return false;
                }
                let mut prev = self.prev_element(node);
                while prev != NONE {
                    if self.match_at(complex, next, prev, ctx) {
                        return true;
                    }
                    prev = self.nodes[prev as usize].prev_elem;
                }
                false
            }
        }
    }

    /// The previous element sibling (also for text nodes, which `:matchText` can select).
    fn prev_element(&self, node: u32) -> u32 {
        let current = &self.nodes[node as usize];
        if matches!(current.kind, Kind::Element(_)) {
            return current.prev_elem;
        }
        let mut prev = current.prev;
        while prev != NONE && !matches!(self.nodes[prev as usize].kind, Kind::Element(_)) {
            prev = self.nodes[prev as usize].prev;
        }
        prev
    }

    fn match_compound(&self, compound: &Compound, node: u32, ctx: Ctx) -> bool {
        // `el` provides tag, attributes and position; `subject` provides text. They differ only
        // for `:matchText`, whose subject is a text node posing as a copy of its parent.
        let el = match &self.nodes[node as usize].kind {
            Kind::Element(_) | Kind::Document if !compound.match_text => node,
            Kind::Text(text) if compound.match_text && !text.data => {
                let parent = self.nodes[node as usize].parent;
                if parent == NONE || !matches!(self.nodes[parent as usize].kind, Kind::Element(_)) {
                    return false;
                }
                parent
            }
            _ => return false,
        };
        compound
            .simples
            .iter()
            .all(|simple| self.match_simple(simple, el, node, ctx))
    }

    fn match_group(&self, group: &Group, node: u32, ctx: Ctx) -> bool {
        group.0.iter().any(|complex| self.matches_complex(complex, node, ctx))
    }

    fn has_match(&self, complex: &Complex, node: u32) -> bool {
        if let Some(found) = self.memoised_has(complex, node) {
            return found;
        }
        let current = &self.nodes[node as usize];
        let (start, end, boundary) = match complex.leading {
            Some(Comb::Adjacent | Comb::Sibling) => {
                if current.parent == NONE {
                    return false;
                }
                (current.end, self.nodes[current.parent as usize].end, current.parent)
            }
            _ => (node + 1, current.end, node),
        };
        let ctx = Ctx { boundary, anchor: node };
        let mut found = false;
        self.for_each_candidate(complex.compounds.last().expect("compound"), start, end, |candidate| {
            found = self.matches_complex(complex, candidate, ctx);
            !found
        });
        found
    }

    /// `:has(x)` for a single context-free compound `x`: its matches in the running query's
    /// range are collected once, then each `:has` is a binary search. `None` when not applicable.
    fn memoised_has(&self, complex: &Complex, node: u32) -> Option<bool> {
        let (start, end) = self.select_range.get();
        if complex.leading.is_some() || complex.compounds.len() != 1 || node < start || node >= end {
            return None;
        }
        let compound = &complex.compounds[0];
        let context_free = compound
            .simples
            .iter()
            .all(|simple| !matches!(simple, Simple::Root | Simple::Not(_) | Simple::Is(_)));
        if !context_free {
            return None;
        }
        let key = compound as *const Compound as usize;
        let cached = self.has_memo.borrow().iter().any(|(k, _)| *k == key);
        if !cached {
            let ctx = Ctx {
                boundary: NONE,
                anchor: NONE,
            };
            let mut matches = Vec::new();
            self.for_each_candidate(compound, start, end, |candidate| {
                if self.match_compound(compound, candidate, ctx) {
                    matches.push(candidate);
                }
                true
            });
            self.has_memo.borrow_mut().push((key, matches));
        }
        let memo = self.has_memo.borrow();
        let matches = &memo.iter().find(|(k, _)| *k == key)?.1;
        let index = matches.partition_point(|&id| id <= node);
        Some(matches.get(index).is_some_and(|&id| id < self.nodes[node as usize].end))
    }

    fn element_parent(&self, el: u32) -> Option<u32> {
        let parent = self.nodes[el as usize].parent;
        (parent != NONE && matches!(self.nodes[parent as usize].kind, Kind::Element(_))).then_some(parent)
    }

    fn type_position(&self, el: u32, last: bool) -> (i64, i64) {
        let name = self.tag_str(el);
        let parent = self.nodes[el as usize].parent;
        let (mut before, mut total) = (0, 0);
        let mut seen = false;
        let mut child = self.nodes[parent as usize].first_child;
        while child != NONE {
            if self.tag_str(child) == name && matches!(self.nodes[child as usize].kind, Kind::Element(_)) {
                total += 1;
                if child == el {
                    seen = true;
                }
                if !seen {
                    before += 1;
                }
            }
            child = self.nodes[child as usize].next;
        }
        let position = if last { total - before } else { before + 1 };
        (position, total)
    }

    fn match_simple(&self, simple: &Simple, el: u32, subject: u32, ctx: Ctx) -> bool {
        let node = &self.nodes[el as usize];
        let element = node.kind.element();
        match simple {
            Simple::Any => true,
            Simple::Tag(tag) => element.is_some_and(|e| e.name == *tag),
            Simple::TagAnyNs(tag) => element.is_some_and(|e| {
                e.name == *tag || (e.name.ends_with(&**tag) && e.name[..e.name.len() - tag.len()].ends_with(':'))
            }),
            Simple::Id(id) => element.is_some_and(|e| self.raw_attr(e, "id") == Some(&**id)),
            Simple::Class(class) => element.is_some_and(|e| e.classes.iter().any(|c| c == class)),
            Simple::AttrHas(key) => self.has_attr_inner(el, key),
            Simple::AttrPrefix(prefix) => {
                element.is_some_and(|e| e.attrs.iter().any(|(k, _)| k.starts_with(&**prefix)))
            }
            Simple::AttrEq(key, value) => self
                .selector_attr(el, key)
                .is_some_and(|v| with_lower(crate::text::trim(&v), |v| v == &**value)),
            Simple::AttrNe(key, value) => self
                .selector_attr(el, key)
                .is_none_or(|v| with_lower(&v, |v| v != &**value)),
            Simple::AttrStarts(key, value) => {
                !value.is_empty()
                    && self
                        .selector_attr(el, key)
                        .is_some_and(|v| !v.is_empty() && with_lower(&v, |v| v.starts_with(&**value)))
            }
            Simple::AttrEnds(key, value) => {
                !value.is_empty()
                    && self
                        .selector_attr(el, key)
                        .is_some_and(|v| !v.is_empty() && with_lower(&v, |v| v.ends_with(&**value)))
            }
            Simple::AttrContains(key, value) => {
                !value.is_empty()
                    && self
                        .selector_attr(el, key)
                        .is_some_and(|v| !v.is_empty() && with_lower(&v, |v| v.contains(&**value)))
            }
            Simple::AttrRegex(key, regex) => self.selector_attr(el, key).is_some_and(|v| regex.find(&v)),
            // SwiftSoup: never the element the query runs on.
            Simple::FirstChild => el != ctx.boundary && self.element_parent(el).is_some() && node.elem_index == 0,
            Simple::LastChild => {
                el != ctx.boundary
                    && self
                        .element_parent(el)
                        .is_some_and(|p| node.elem_index + 1 == self.nodes[p as usize].elem_children)
            }
            Simple::OnlyChild => self
                .element_parent(el)
                .is_some_and(|p| self.nodes[p as usize].elem_children == 1),
            Simple::OnlyOfType => self.element_parent(el).is_some() && self.type_position(el, false).1 == 1,
            Simple::Nth { a, b, last, of_type } => {
                let Some(parent) = self.element_parent(el) else {
                    return false;
                };
                let position = if *of_type {
                    self.type_position(el, *last).0
                } else if *last {
                    i64::from(self.nodes[parent as usize].elem_children - node.elem_index)
                } else {
                    i64::from(node.elem_index) + 1
                };
                if *a == 0 {
                    position == *b
                } else {
                    (position - b) * a >= 0 && (position - b) % a == 0
                }
            }
            Simple::Empty => {
                let mut child = node.first_child;
                while child != NONE {
                    match &self.nodes[child as usize].kind {
                        Kind::Comment(_) | Kind::Doctype(_) => {}
                        Kind::Text(text) if text.text.is_empty() => {}
                        _ => return false,
                    }
                    child = self.nodes[child as usize].next;
                }
                true
            }
            Simple::Root => {
                let root = if matches!(self.nodes[ctx.boundary as usize].kind, Kind::Document) {
                    self.children(ctx.boundary).first().copied().unwrap_or(NONE)
                } else {
                    ctx.boundary
                };
                el == root
            }
            Simple::Eq(index) => i64::from(node.elem_index) == *index,
            Simple::Lt(index) => i64::from(node.elem_index) < *index,
            Simple::Gt(index) => i64::from(node.elem_index) > *index,
            Simple::Contains(search) => self.lower_text(subject).contains(&**search),
            // SwiftSoup lower-cases both sides (Jsoup only the search text).
            Simple::ContainsOwn(search) => with_lower(&self.own_text(subject), |t| t.contains(&**search)),
            Simple::ContainsWholeText(search) => self.whole_text(subject).contains(&**search),
            Simple::ContainsWholeOwnText(search) => {
                crate::text::whole_own_text(&self.nodes, subject).contains(&**search)
            }
            Simple::ContainsData(search) => with_lower(&self.data(subject), |t| t.contains(&**search)),
            Simple::Matches(regex) => regex.find(self.cached_text(subject)),
            Simple::MatchesOwn(regex) => regex.find(&self.own_text(subject)),
            Simple::MatchesWholeText(regex) => regex.find(&self.whole_text(subject)),
            Simple::MatchesWholeOwnText(regex) => regex.find(&crate::text::whole_own_text(&self.nodes, subject)),
            Simple::MatchText => subject != el,
            Simple::Has(group) => group.0.iter().any(|complex| self.has_match(complex, subject)),
            Simple::Not(group) => !self.match_group(group, subject, ctx),
            Simple::Is(group) => self.match_group(group, subject, ctx),
        }
    }
}

/// Runs `f` on `text` lower-cased, without allocating when it already is (the common case).
fn with_lower(text: &str, f: impl FnOnce(&str) -> bool) -> bool {
    if text.is_ascii() {
        if text.bytes().any(|b| b.is_ascii_uppercase()) {
            f(&text.to_ascii_lowercase())
        } else {
            f(text)
        }
    } else {
        f(&text.to_lowercase())
    }
}
