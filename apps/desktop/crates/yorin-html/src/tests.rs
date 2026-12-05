use std::time::Instant;

use crate::{Document, NodeId};

fn doc(html: &str) -> Document {
    Document::parse(html, "https://example.com/dir/page.html")
}

/// The ids of matches, as their `id` attributes.
fn ids(document: &Document, node: NodeId, css: &str) -> Vec<String> {
    document
        .select(node, css)
        .unwrap()
        .into_iter()
        .map(|n| document.id(n))
        .collect()
}

fn sel(document: &Document, css: &str) -> Vec<String> {
    ids(document, document.root(), css)
}

fn texts(document: &Document, css: &str) -> Vec<String> {
    document
        .select(document.root(), css)
        .unwrap()
        .into_iter()
        .map(|n| document.text(n))
        .collect()
}

fn first(document: &Document, css: &str) -> NodeId {
    document.select_first(document.root(), css).unwrap().expect(css)
}

const LIST: &str = r#"
<div id="main" class="Container Main">
  <h1 id="title" class="Title">Hello <b id="b1">World</b></h1>
  <ul id="list">
    <li id="l1" class="item first" data-index="1">One</li>
    <li id="l2" class="item" data-index="2"><a id="a2" href="/two" rel="next nofollow">Two</a></li>
    <li id="l3" class="item" data-index="3"><span id="s3">Three</span></li>
    <li id="l4" class="item last" data-index="4">Four</li>
  </ul>
  <p id="p1">Para <span id="ps">one</span></p>
  <p id="p2"></p>
  <p id="p3"> <!-- c --> </p>
</div>
"#;

// Basic selectors.

#[test]
fn universal_tag_id_class() {
    let d = doc(LIST);
    assert_eq!(sel(&d, "li"), ["l1", "l2", "l3", "l4"]);
    assert_eq!(sel(&d, "LI"), ["l1", "l2", "l3", "l4"]);
    assert_eq!(sel(&d, "#l3"), ["l3"]);
    assert_eq!(sel(&d, "#L3"), Vec::<String>::new());
    assert_eq!(sel(&d, ".item.last"), ["l4"]);
    assert_eq!(sel(&d, "li.first"), ["l1"]);
    let all = d.select(d.root(), "*").unwrap();
    assert_eq!(all[0], d.root());
    assert_eq!(d.tag_name(all[1]), "html");
    assert_eq!(sel(&d, "ul > *"), ["l1", "l2", "l3", "l4"]);
}

#[test]
fn class_is_case_insensitive() {
    let d = doc(LIST);
    assert_eq!(sel(&d, ".container"), ["main"]);
    assert_eq!(sel(&d, ".MAIN"), ["main"]);
    assert_eq!(sel(&d, "div.cOnTaInEr"), ["main"]);
    let main = first(&d, "#main");
    assert!(d.has_class(main, "container"));
    assert!(d.has_class(main, "CONTAINER"));
    assert!(!d.has_class(main, "contain"));
}

#[test]
fn attribute_selectors() {
    let d = doc(LIST);
    assert_eq!(sel(&d, "[data-index]"), ["l1", "l2", "l3", "l4"]);
    assert_eq!(sel(&d, "[DATA-INDEX=2]"), ["l2"]);
    assert_eq!(sel(&d, "[data-index='3']"), ["l3"]);
    assert_eq!(sel(&d, "[data-index=\"4\"]"), ["l4"]);
    assert_eq!(sel(&d, "a[href^=/tw]"), ["a2"]);
    assert_eq!(sel(&d, "a[href$=WO]"), ["a2"]);
    assert_eq!(sel(&d, "a[href*=W]"), ["a2"]);
    assert_eq!(sel(&d, "[class=ITEM]"), ["l2", "l3"]);
    assert_eq!(sel(&d, "li[class!=item]"), ["l1", "l4"]);
    assert_eq!(sel(&d, "[^data-]"), ["l1", "l2", "l3", "l4"]);
    assert_eq!(sel(&d, "[^DATA]"), ["l1", "l2", "l3", "l4"]);
    assert_eq!(sel(&d, "a[rel~=nofollow]"), ["a2"]);
    // SwiftSoup compiles the raw value: quotes are part of the pattern.
    assert_eq!(sel(&d, "a[rel~=\"nofollow\"]"), Vec::<String>::new());
    assert_eq!(sel(&d, "li[class!=nope]"), ["l1", "l2", "l3", "l4"]);
    assert_eq!(
        sel(&d, "li[title!=x]"),
        ["l1", "l2", "l3", "l4"],
        "a missing attribute is != anything"
    );
    assert_eq!(sel(&d, "li[title^='']"), Vec::<String>::new());
    assert_eq!(sel(&d, "li[data-index~=^[23]$]"), ["l2", "l3"]);
    // Regex values are case-sensitive unless flagged.
    assert_eq!(sel(&d, "a[rel~=NOFOLLOW]"), Vec::<String>::new());
    assert_eq!(sel(&d, "a[rel~=(?i)NOFOLLOW]"), ["a2"]);
}

#[test]
fn attribute_equals_trims_value() {
    let d = doc(r#"<a id="x" title="  Hello ">t</a>"#);
    assert_eq!(sel(&d, "[title=hello]"), ["x"]);
    assert_eq!(sel(&d, "[title^=hel]"), Vec::<String>::new());
}

#[test]
fn abs_attribute_selector() {
    let d = doc(r#"<a id="r" href="/x">r</a><a id="a" href="https://other.org/y">a</a><a id="n">n</a>"#);
    assert_eq!(sel(&d, "[abs:href]"), ["r", "a"]);
    assert_eq!(sel(&d, "[abs:href^=https://example.com]"), ["r"]);
    assert_eq!(sel(&d, "a[abs:href*=other]"), ["a"]);
}

#[test]
fn combinators() {
    let d = doc(LIST);
    assert_eq!(sel(&d, "div li"), ["l1", "l2", "l3", "l4"]);
    assert_eq!(sel(&d, "ul>li>a"), ["a2"]);
    assert_eq!(sel(&d, "div > a"), Vec::<String>::new());
    assert_eq!(sel(&d, "#l1 + li"), ["l2"]);
    assert_eq!(sel(&d, "#l2 ~ li"), ["l3", "l4"]);
    assert_eq!(sel(&d, "h1 ~ p"), ["p1", "p2", "p3"]);
    assert_eq!(sel(&d, "h1 + p"), Vec::<String>::new());
    assert_eq!(sel(&d, "div  ul   >  li  +  li"), ["l2", "l3", "l4"]);
}

#[test]
fn comma_groups_are_in_document_order_without_duplicates() {
    let d = doc(LIST);
    assert_eq!(sel(&d, "#l4, #l1, li.first"), ["l1", "l4"]);
    assert_eq!(sel(&d, "p#p1, h1"), ["title", "p1"]);
    assert_eq!(d.id(d.select_first(d.root(), "#l4, #l2").unwrap().unwrap()), "l2");
}

#[test]
fn structural_pseudos() {
    let d = doc(LIST);
    assert_eq!(sel(&d, "li:first-child"), ["l1"]);
    assert_eq!(sel(&d, "li:last-child"), ["l4"]);
    // Text does not count: <b> is the only element child of the <h1>.
    assert_eq!(sel(&d, "b:only-child"), ["b1"]);
    assert_eq!(sel(&d, "span:only-child"), ["s3", "ps"]);
    assert_eq!(sel(&d, "p:first-of-type"), ["p1"]);
    assert_eq!(sel(&d, "p:last-of-type"), ["p3"]);
    assert_eq!(sel(&d, "ul:only-of-type"), ["list"]);
    assert_eq!(sel(&d, "li:nth-child(2)"), ["l2"]);
    assert_eq!(sel(&d, "li:nth-child(odd)"), ["l1", "l3"]);
    assert_eq!(sel(&d, "li:nth-child(even)"), ["l2", "l4"]);
    assert_eq!(sel(&d, "li:nth-child(2n+1)"), ["l1", "l3"]);
    assert_eq!(sel(&d, "li:nth-child(-n+2)"), ["l1", "l2"]);
    assert_eq!(sel(&d, "li:nth-last-child(1)"), ["l4"]);
    assert_eq!(sel(&d, "li:nth-last-child(-n+2)"), ["l3", "l4"]);
    assert_eq!(sel(&d, "p:nth-of-type(2)"), ["p2"]);
    assert_eq!(sel(&d, "p:nth-last-of-type(3)"), ["p1"]);
    // SwiftSoup: comments do not count, any text (even blank) does.
    assert_eq!(sel(&d, "p:empty"), ["p2"]);
    assert_eq!(sel(&doc("<p id='c'><!-- x --></p>"), "p:empty"), ["c"]);
    assert_eq!(d.tag_name(first(&d, ":root")), "html");
    // Children of the document node are not :first-child in Jsoup.
    assert!(d.select(d.root(), "html:first-child").unwrap().is_empty());
}

#[test]
fn root_is_the_element_select_runs_on() {
    let d = doc(LIST);
    let list = first(&d, "#list");
    assert_eq!(ids(&d, list, ":root"), ["list"]);
    assert_eq!(ids(&d, list, ":root > li:last-child"), ["l4"]);
    // SwiftSoup: :first-child/:last-child never match the element the query runs on.
    let l1 = first(&d, "#l1");
    assert!(d.select(l1, ":first-child").unwrap().is_empty());
    assert_eq!(ids(&d, list, "li:first-child"), ["l1"]);
}

#[test]
fn eq_lt_gt_are_element_sibling_indexes() {
    let d = doc(LIST);
    assert_eq!(sel(&d, "li:eq(0)"), ["l1"]);
    assert_eq!(sel(&d, "li:eq(2)"), ["l3"]);
    assert_eq!(sel(&d, "li:lt(2)"), ["l1", "l2"]);
    assert_eq!(sel(&d, "li:gt(1)"), ["l3", "l4"]);
    // Sibling index, not a position in the results: every first child matches.
    assert_eq!(sel(&d, "div :eq(0)"), ["title", "b1", "l1", "a2", "s3", "ps"]);
    assert_eq!(sel(&d, "p:eq(2)"), ["p1"]);
}

#[test]
fn text_pseudos() {
    let d = doc(LIST);
    assert_eq!(sel(&d, "li:contains(two)"), ["l2"]);
    assert_eq!(sel(&d, "h1:contains(HELLO world)"), ["title"]);
    // SwiftSoup does not normalise the search text's whitespace.
    assert_eq!(sel(&d, "h1:contains(HELLO   world)"), Vec::<String>::new());
    assert_eq!(sel(&d, "h1:containsOwn(world)"), Vec::<String>::new());
    assert_eq!(sel(&d, "h1:containsOwn(hello)"), ["title"]);
    assert_eq!(sel(&d, "li:matches(^T)"), ["l2", "l3"]);
    assert_eq!(sel(&d, "li:matches((?i)^t)"), ["l2", "l3"]);
    assert_eq!(sel(&d, "li:matches(\\d|Four)"), ["l4"]);
    assert_eq!(sel(&d, "h1:matchesOwn(^Hello$)"), ["title"]);
    assert_eq!(sel(&d, "h1:matchesWholeText(Hello World)"), ["title"]);
    assert_eq!(sel(&d, "p:containsWholeText(Para one)"), ["p1"]);
    assert_eq!(sel(&d, "p:containsWholeText(para)"), Vec::<String>::new());
    assert_eq!(sel(&d, "p:containsWholeOwnText(Para )"), ["p1"]);
    assert_eq!(sel(&d, "p:matchesWholeOwnText(^Para $)"), ["p1"]);
    assert_eq!(
        sel(&d, "li:matches(^O(?=n))"),
        ["l1"],
        "lookahead falls back to fancy-regex"
    );
    // The argument is unescaped and keeps nested parentheses.
    let d2 = doc("<p id='x'>a (b) c</p><p id='y'>f(x)</p>");
    assert_eq!(sel(&d2, "p:contains(\\(b\\))"), ["x"]);
    assert_eq!(sel(&d2, "p:contains(f(x))"), ["y"]);
}

#[test]
fn contains_data() {
    let d = doc(
        "<script id='s1'>var chapters = [1];</script><script id='s2'>eval(function(p,a,c,k,e,d){})</script>\
         <div id='d'><!-- secret --><style>.x{}</style></div>",
    );
    assert_eq!(sel(&d, "script:containsData(var chapters)"), ["s1"]);
    assert_eq!(sel(&d, "script:containsData(function(p,a,c,k,e,d))"), ["s2"]);
    assert_eq!(sel(&d, "div:containsData(secret)"), ["d"]);
    assert_eq!(sel(&d, "div:containsData(.x{})"), ["d"]);
    // SwiftSoup compares data case-insensitively.
    assert_eq!(sel(&d, "script:containsData(VAR CHAPTERS)"), ["s1"]);
    assert_eq!(d.data(first(&d, "#d")), " secret .x{}");
    assert_eq!(d.text(first(&d, "#s1")), "");
}

#[test]
fn has_not_is_where() {
    let d = doc(LIST);
    assert_eq!(sel(&d, "li:has(a)"), ["l2"]);
    assert_eq!(sel(&d, "li:has(a, span)"), ["l2", "l3"]);
    assert_eq!(sel(&d, "ul:has(> li > span)"), ["list"]);
    assert_eq!(sel(&d, "div:has(> li)"), Vec::<String>::new());
    assert_eq!(sel(&d, "div:has(> ul > li)"), ["main"]);
    assert_eq!(sel(&d, "li:has(+ li > span)"), ["l2"]);
    assert_eq!(sel(&d, "li:has(~ .last)"), ["l1", "l2", "l3"]);
    assert_eq!(sel(&d, "li:not(.item)"), Vec::<String>::new());
    assert_eq!(sel(&d, "li:not(:has(a)):not(.first)"), ["l3", "l4"]);
    assert_eq!(sel(&d, "li:not(:first-child, :last-child)"), ["l2", "l3"]);
    assert_eq!(sel(&d, ":is(h1, p) > span"), ["ps"]);
    assert_eq!(sel(&d, ":where(#l1, #l4)"), ["l1", "l4"]);
    assert_eq!(sel(&d, "div:not([class])"), Vec::<String>::new());
    // Nested :has with :contains, as the extensions use it.
    let d2 = doc(
        "<ul><li id='x'><strong>Author</strong><span><a id='au'>Name</a></span></li>\
         <li id='y'><strong>Status</strong><a id='st'>Ongoing</a></li>\
         <li id='z'><strong>Type</strong><a id='ty'>Manga</a></li></ul>",
    );
    assert_eq!(sel(&d2, "ul > li:has(strong:contains(Author)) > span > a"), ["au"]);
    assert_eq!(sel(&d2, "ul > li:has(strong:contains(Status)) > a"), ["st"]);
    assert_eq!(
        sel(&d2, "ul > li:has(strong:contains(Tag),strong:contains(Type)) a"),
        ["ty"]
    );
    // :has looks at descendants only, and the scope element counts as an ancestor.
    let d3 = doc("<div id='o'><p id='p'>x</p></div>");
    assert_eq!(sel(&d3, "div:has(div p)"), ["o"]);
    assert_eq!(sel(&d3, "p:has(p)"), Vec::<String>::new());
}

#[test]
fn has_memo_matches_direct_evaluation() {
    let d = doc(
        "<div id='x'><ul id='u1'><li id='i1'><a>a</a></li><li id='i2'>b</li></ul></div>\
         <div id='y'><ul id='u2'><li id='i3'>c</li></ul></div><div id='z'><p><a>q</a></p></div>",
    );
    assert_eq!(sel(&d, "div:has(li:has(a))"), ["x"]);
    assert_eq!(sel(&d, "li:has(a)"), ["i1"]);
    assert_eq!(sel(&d, "div:has(a):not(:has(ul))"), ["z"]);
    assert_eq!(sel(&d, "*:has(a:first-child)"), ["", "", "", "x", "u1", "i1", "z", ""]);
    // Per-element queries see only their own subtree.
    let u2 = first(&d, "#u2");
    assert!(d.select(u2, "li:has(a)").unwrap().is_empty());
    let x = first(&d, "#x");
    assert_eq!(ids(&d, x, "li:has(a)"), ["i1"]);
    assert_eq!(
        d.id(d.select_first(d.root(), "li:has(a), div:has(a)").unwrap().unwrap()),
        "x"
    );
}

#[test]
fn has_with_nested_relative_selector() {
    let d = doc(
        "<div id='wrap'><div id='syn'><div><h3>Synopsis</h3></div><div><p id='text'>Story</p></div></div>\
         <div id='other'><div><h3>Other</h3></div><div><p id='nope'>No</p></div></div></div>",
    );
    assert_eq!(sel(&d, "div:has(> div > h3:contains(Synopsis)) > div > p"), ["text"]);
}

#[test]
fn select_includes_self_and_stops_at_scope() {
    let d = doc(LIST);
    let list = first(&d, "#list");
    assert_eq!(ids(&d, list, "ul"), ["list"]);
    assert_eq!(ids(&d, list, "li"), ["l1", "l2", "l3", "l4"]);
    // Ancestors above the scope element are invisible.
    assert!(d.select(list, "div li").unwrap().is_empty());
    assert!(d.select(list, "div ul").unwrap().is_empty());
    // The scope element itself can be an ancestor.
    assert_eq!(ids(&d, list, "ul a"), ["a2"]);
    // Siblings of the scope element are invisible too.
    let l2 = first(&d, "#l2");
    assert!(d.select(l2, "li + li").unwrap().is_empty());
    assert_eq!(ids(&d, l2, "li a"), ["a2"]);
}

#[test]
fn leading_combinator_is_relative_to_the_element() {
    let d = doc("<div id='a'><p id='p1'><span id='s1'>x</span></p><span id='s2'>y</span></div>");
    let a = first(&d, "#a");
    assert_eq!(ids(&d, a, "> span"), ["s2"]);
    assert_eq!(ids(&d, a, "span"), ["s1", "s2"]);
    assert_eq!(ids(&d, a, "> p > span"), ["s1"]);
    assert_eq!(ids(&d, a, "> p span, > span"), ["s1", "s2"]);
    assert!(d.select(a, "+ div").unwrap().is_empty());
}

#[test]
fn match_text_selects_text_nodes() {
    let d = doc("<div class='desc'>Line one<br>Line two<br> <b>bold</b>Line three</div>");
    let found = d.select(d.root(), "div.desc:matchText").unwrap();
    let texts: Vec<String> = found.iter().map(|&n| d.text(n)).collect();
    assert_eq!(texts, ["Line one", "Line two", "", "Line three"]);
    assert_eq!(d.tag_name(found[0]), "div");
    assert!(d.has_class(found[0], "desc"));
    assert_eq!(d.outer_html(found[0]), "<div class=\"desc\">Line one</div>");
    let filtered = d.select(d.root(), "div:matchText:matches(two)").unwrap();
    assert_eq!(filtered.len(), 1);
    assert_eq!(d.text(filtered[0]), "Line two");
    assert_eq!(d.tag_name(d.parent(filtered[0]).unwrap()), "div");
    // Script contents are data, not text.
    let d2 = doc("<script>var a</script><p>x</p>");
    assert!(d2.select(d2.root(), "script:matchText").unwrap().is_empty());
}

#[test]
fn namespaces_and_escapes() {
    let d = doc(r#"<div id="a" class="md:flex w-1/2">x</div><div id="b" class="2col">y</div>"#);
    assert_eq!(sel(&d, ".md\\:flex"), ["a"]);
    assert_eq!(sel(&d, ".w-1\\/2"), ["a"]);
    assert_eq!(sel(&d, ".\\32 col"), ["b"]);
    let svg = doc("<svg><circle id='c'/></svg><p id='p'>x</p>");
    assert_eq!(sel(&svg, "svg circle"), ["c"]);
    assert_eq!(sel(&svg, "*|circle"), ["c"]);
}

#[test]
fn invalid_selectors_are_errors() {
    let d = doc(LIST);
    for bad in [
        "",
        "   ",
        "li:unknown",
        "li:contains()",
        "li:eq(x)",
        "li:eq(-1)",
        "a[",
        "a,",
        "> ",
        "li:nth-child(x)",
        "a[=b]",
        "#",
    ] {
        let error = d.select(d.root(), bad).expect_err(bad).to_string();
        assert!(!error.is_empty());
        if !bad.trim().is_empty() {
            assert!(
                error.starts_with(&format!("Could not parse query '{bad}'")),
                "{bad}: {error}"
            );
        }
    }
    let error = d.select(d.root(), "li:bogus").unwrap_err().to_string();
    assert_eq!(error, "Could not parse query 'li:bogus': unexpected token at ':bogus'");
    assert!(d.select(d.root(), "a[href~=(]").is_err());
}

// Text normalisation.

#[test]
fn text_blocks_br_nbsp_and_scripts() {
    let d = doc(
        "<div id='d'><p>One</p><p>Two\n  lines</p>Three<br>Four&nbsp;&nbsp;Five<script>var x</script>\
         <style>.a{}</style><span>Six</span> <span>Seven</span></div>",
    );
    let div = first(&d, "#d");
    // No space after a block that is followed by text (SwiftSoup 2.x has no tail rule).
    assert_eq!(d.text(div), "One Two linesThree Four Five Six Seven");
    assert_eq!(d.own_text(div), "Three Four Five");
    let d2 = doc("<p id='p'>  Hello   <b> big </b>  world  </p>");
    assert_eq!(d2.text(first(&d2, "#p")), "Hello big world");
    assert_eq!(d2.own_text(first(&d2, "#p")), "Hello world");
    assert_eq!(d2.whole_text(first(&d2, "#p")), "  Hello    big   world  ");
}

#[test]
fn text_inline_tags_do_not_add_spaces() {
    let d = doc("<p id='p'>Chap<b>ter</b> <i>1</i></p><div id='d'><span>a</span><span>b</span><div>c</div></div>");
    assert_eq!(d.text(first(&d, "#p")), "Chapter 1");
    assert_eq!(d.text(first(&d, "#d")), "ab c");
}

#[test]
fn text_preserves_pre() {
    let d = doc("<div id='d'><pre id='pre'>  a\n   b  </pre><p>x   y</p></div>");
    assert_eq!(d.text(first(&d, "#pre")), "a\n   b");
    assert_eq!(d.whole_text(first(&d, "#pre")), "  a\n   b  ");
    assert_eq!(d.text(first(&d, "#d")), "a\n   b  x y");
}

#[test]
fn whole_text_spaces_blocks() {
    let d = doc("<div id='d'>a<p>b</p><br>c</div>");
    assert_eq!(d.whole_text(first(&d, "#d")), "a b c");
    assert_eq!(d.text(first(&d, "#d")), "a b c");
}

#[test]
fn document_text_and_title() {
    let d = doc("<html><head><title> My  Title </title></head><body><h1>Head</h1><p>Body</p></body></html>");
    assert_eq!(d.text(d.root()), "My  Title Head Body");
    assert_eq!(d.text(first(&d, "title")), "My  Title");
    assert_eq!(d.tag_name(d.root()), "#root");
    assert_eq!(d.parent(d.root()), None);
}

#[test]
fn val_and_textarea() {
    let d = doc("<input id='i' value='abc'><textarea id='t'>  some\ntext </textarea><select id='s'></select>");
    assert_eq!(d.val(first(&d, "#i")), "abc");
    assert_eq!(d.val(first(&d, "#t")), "some\ntext");
    assert_eq!(d.val(first(&d, "#s")), "");
}

// Attributes and URLs.

#[test]
fn attributes() {
    let d = doc(r#"<a id="x" HREF="/a?b=1" Data-Foo="Bar">t</a>"#);
    let a = first(&d, "a");
    assert_eq!(d.attr(a, "href"), "/a?b=1");
    assert_eq!(d.attr(a, "HREF"), "/a?b=1");
    assert_eq!(d.attr(a, "data-foo"), "Bar");
    assert_eq!(d.attr(a, "missing"), "");
    assert!(d.has_attr(a, "Data-Foo"));
    assert!(!d.has_attr(a, "title"));
    assert_eq!(d.id(a), "x");
    assert_eq!(d.tag_name(a), "a");
    assert_eq!(d.attr(a, "abs:href"), "https://example.com/a?b=1");
    assert_eq!(d.abs_url(a, "href"), "https://example.com/a?b=1");
    assert!(d.has_attr(a, "abs:href"));
    assert!(!d.has_attr(a, "abs:title"));
    assert_eq!(d.attr(a, "abs:title"), "");
}

#[test]
fn abs_urls() {
    let d = doc(
        r#"<a id="rel" href="next.html">1</a><a id="root" href="/x">2</a><a id="proto" href="//cdn.org/i.png">3</a>
           <a id="abs" href="https://a.org/b">4</a><a id="ws" href=" /space ">5</a><a id="empty" href="">6</a>
           <img id="img" data-src="../img/p.jpg">"#,
    );
    let abs = |id: &str, attr: &str| d.abs_url(first(&d, &format!("#{id}")), attr);
    assert_eq!(abs("rel", "href"), "https://example.com/dir/next.html");
    assert_eq!(abs("root", "href"), "https://example.com/x");
    assert_eq!(abs("proto", "href"), "https://cdn.org/i.png");
    assert_eq!(abs("abs", "href"), "https://a.org/b");
    assert_eq!(
        abs("ws", "href"),
        "",
        "surrounding whitespace gives \"\" as in SwiftSoup"
    );
    assert_eq!(abs("empty", "href"), "https://example.com/dir/page.html");
    assert_eq!(abs("img", "data-src"), "https://example.com/img/p.jpg");
    let none = Document::parse("<a href='/x'>x</a><a id='a' href='https://a.org/'>y</a>", "");
    assert_eq!(none.attr(first(&none, "a"), "abs:href"), "");
    assert_eq!(none.attr(first(&none, "#a"), "abs:href"), "https://a.org/");
    assert_eq!(none.location(), "");
}

#[test]
fn base_href() {
    let d = Document::parse(
        r#"<html><head><base href="/sub/"><base href="https://ignored.org/"></head><body><a href="x.html">x</a></body></html>"#,
        "https://site.org/a/b",
    );
    let a = first(&d, "a");
    assert_eq!(d.attr(a, "abs:href"), "https://site.org/sub/x.html");
    assert_eq!(d.location(), "https://site.org/a/b");
}

// Tree navigation and serialisation.

#[test]
fn navigation() {
    let d = doc(LIST);
    let list = first(&d, "#list");
    let children = d.children(list);
    assert_eq!(
        children.iter().map(|&n| d.id(n)).collect::<Vec<_>>(),
        ["l1", "l2", "l3", "l4"]
    );
    assert_eq!(d.parent(children[0]), Some(list));
    assert_eq!(d.next_element_sibling(children[0]), Some(children[1]));
    assert_eq!(d.previous_element_sibling(children[1]), Some(children[0]));
    assert_eq!(d.previous_element_sibling(children[0]), None);
    assert_eq!(d.next_element_sibling(children[3]), None);
    let html = d.children(d.root());
    assert_eq!(html.len(), 1);
    assert_eq!(d.tag_name(html[0]), "html");
    assert_eq!(d.parent(html[0]), Some(d.root()));
    // Out-of-range handles are harmless.
    assert_eq!(d.text(99_999), "");
    assert!(d.select(99_999, "a").unwrap().is_empty());
}

#[test]
fn serialisation() {
    let d = doc(
        r#"<div id="d" title="a&quot;b"><p>x &amp; y&nbsp;&lt;</p><br><img src="i.png"><!--c--><script>if (a < b) {}</script></div>"#,
    );
    let div = first(&d, "#d");
    assert_eq!(
        d.html(div),
        r#"<p>x &amp; y&nbsp;&lt;</p><br><img src="i.png"><!--c--><script>if (a < b) {}</script>"#
    );
    assert_eq!(d.outer_html(first(&d, "p")), "<p>x &amp; y&nbsp;&lt;</p>");
    assert!(d.outer_html(div).starts_with(r#"<div id="d" title="a&quot;b">"#));
    let full = Document::parse("<!DOCTYPE html><title>t</title>", "");
    assert_eq!(
        full.outer_html(full.root()),
        "<!DOCTYPE html><html><head><title>t</title></head><body></body></html>"
    );
    assert_eq!(full.html(full.root()), full.outer_html(full.root()));
}

#[test]
fn template_contents_are_children() {
    let d = doc("<template id='t'><div id='inner'>x</div></template>");
    assert_eq!(sel(&d, "template > div"), ["inner"]);
    assert_eq!(d.text(first(&d, "#t")), "x");
}

#[test]
fn noscript_is_parsed_as_markup() {
    let d = doc("<body><noscript><img id='n' src='a.png'></noscript></body>");
    assert_eq!(sel(&d, "noscript img"), ["n"]);
}

#[test]
fn texts_helper_and_document_select() {
    let d = doc(LIST);
    assert_eq!(texts(&d, "li"), ["One", "Two", "Three", "Four"]);
    assert_eq!(texts(&d, "h1"), ["Hello World"]);
}

#[test]
fn document_is_send() {
    fn assert_send<T: Send>() {}
    assert_send::<Document>();
}

// Real fixtures and performance.

#[test]
fn extension_fixtures_parse() {
    // An extension repository's `src` checkout; skipped without one.
    let Some(root) = std::env::var_os("YORIN_EXTENSIONS_SRC").map(std::path::PathBuf::from) else {
        return;
    };
    let Ok(languages) = std::fs::read_dir(&root) else {
        return;
    };
    let mut parsed = 0;
    for language in languages.flatten() {
        let Ok(sources) = std::fs::read_dir(language.path()) else {
            continue;
        };
        for source in sources.flatten() {
            let Ok(fixtures) = std::fs::read_dir(source.path().join("fixtures")) else {
                continue;
            };
            for fixture in fixtures.flatten() {
                let path = fixture.path();
                if path.extension().is_none_or(|ext| ext != "html") {
                    continue;
                }
                let Ok(html) = std::fs::read_to_string(&path) else {
                    continue;
                };
                let d = Document::parse(&html, "https://example.com/");
                for css in [
                    "a[href]",
                    "img",
                    "div:has(> a)",
                    "script:containsData(var)",
                    "li:eq(0)",
                    "p:contains(a)",
                ] {
                    for node in d.select(d.root(), css).unwrap() {
                        let _ = (d.text(node), d.attr(node, "abs:href"), d.outer_html(node));
                    }
                }
                parsed += 1;
            }
        }
    }
    eprintln!("parsed {parsed} fixtures");
}

#[test]
fn bench_large_document() {
    let mut html = String::from("<html><head><title>Bench</title></head><body><div id='list'>");
    let mut i = 0;
    while html.len() < 500_000 {
        html.push_str(&format!(
            "<div class='item Card' data-id='{i}'><a href='/manga/{i}' class='title'>Title {i}</a>\
             <img src='/img/{i}.jpg' alt='cover'><ul><li><strong>Author</strong> <span>Name {i}</span></li>\
             <li><strong>Status</strong> <span>Ongoing</span></li></ul><p>Some description text here.</p></div>"
        ));
        i += 1;
    }
    html.push_str("</div></body></html>");

    let started = Instant::now();
    let d = Document::parse(&html, "https://example.com/");
    let parse = started.elapsed();

    let started = Instant::now();
    let mut total = 0;
    for round in 0..50 {
        total += d.select(d.root(), "div.item > a.title").unwrap().len();
        total += d.select(d.root(), "img[src]").unwrap().len();
        total += d
            .select(d.root(), "li:has(strong:contains(Author)) > span")
            .unwrap()
            .len();
        total += d.select(d.root(), "#list > div:eq(5)").unwrap().len();
        total += d
            .select_first(d.root(), &format!("div[data-id={round}] a"))
            .unwrap()
            .map_or(0, |_| 1);
        total += d.select(d.root(), ".card p").unwrap().len();
    }
    let selects = started.elapsed();
    for css in [
        "div.item > a.title",
        "img[src]",
        "li:has(strong:contains(Author)) > span",
        "#list > div:eq(5)",
        "div[data-id=7] a",
        ".card p",
    ] {
        let t = Instant::now();
        let n = d.select(d.root(), css).unwrap().len();
        eprintln!("  {css}: {:?} ({n})", t.elapsed());
    }
    let items = d.select(d.root(), "div.item").unwrap();
    let started = Instant::now();
    for &item in &items {
        let _ = d
            .select_first(item, "a.title")
            .unwrap()
            .map(|a| (d.text(a), d.attr(a, "abs:href")));
        let _ = d.select_first(item, "img").unwrap().map(|img| d.attr(img, "abs:src"));
    }
    let per_item = started.elapsed();
    eprintln!(
        "bench: {} KB, {} items, parse {:?}, 300 document selects {:?} ({total} results), {} per-item selects {:?}",
        html.len() / 1024,
        items.len(),
        parse,
        selects,
        items.len() * 2,
        per_item
    );
    assert!(total > 0);
}

#[test]
fn edited_html_applies_one_change() {
    use crate::Edit;
    let d = doc("<div id=a class=x><p>One</p><span>Two</span></div><p>Three</p>");
    let div = d.select_first(0, "#a").unwrap().unwrap();
    let span = d.select_first(0, "span").unwrap().unwrap();
    let removed = doc(&d.edited_html(span, &Edit::Remove));
    assert_eq!(removed.text(0), "One Three");
    let appended = doc(&d.edited_html(div, &Edit::Append("<b>Four</b>".into())));
    assert_eq!(appended.text(0), "OneTwoFour Three");
    let prepended = doc(&d.edited_html(div, &Edit::Prepend("<i>Zero</i>".into())));
    assert_eq!(prepended.text(0), "Zero OneTwo Three");
    let replaced = doc(&d.edited_html(div, &Edit::ReplaceChildren("new".into())));
    assert_eq!(replaced.text(0), "new Three");
    let attrs = doc(&d.edited_html(div, &Edit::SetAttrs(vec![("id".into(), "b".into())])));
    assert!(attrs.select_first(0, "#b").unwrap().is_some());
    assert_eq!(attrs.len(), d.len());
    assert_eq!(d.child_nodes(div).len(), 2);
    assert_eq!(d.node_kind(span), Some(crate::NodeKind::Element));
}
