import Testing
@testable import SourceRuntime

// swiftlint:disable line_length
struct JavaScriptEvaluatorTests {
    /// A script in Dean Edwards' packer format, the shape MangaHere serves:
    /// `eval(function(p,a,c,k,e,d){…}('<template>',radix,count,'<words>'.split('|'),0,{}))`.
    /// The unpacker body is the packer's standard one.
    static let packed = #"""
    eval(function(p,a,c,k,e,d){e=function(c){return(c<a?'':e(parseInt(c/a)))+((c=c%a)>35?String.fromCharCode(c+29):c.toString(36))};if(!''.replace(/^/,String)){while(c--)d[e(c)]=k[c]||e(c);k=[function(e){return d[e]}];e=function(){return'\\w+'};c=1};while(c--)if(k[c])p=p.replace(new RegExp('\\b'+e(c)+'\\b','g'),k[c]);return p}('0 1=[\'//2.3/4/5.6\',\'//2.3/4/7.6\'];',8,8,'var|newImgs|zjcdn|net|store|001|jpg|002'.split('|'),0,{}))
    """#
    // swiftlint:enable line_length

    @Test func unpacksAPackedScript() throws {
        let source = try JavaScriptEvaluator.unpack(Self.packed)
        #expect(source == "var newImgs=['//zjcdn.net/store/001.jpg','//zjcdn.net/store/002.jpg'];")
    }

    @Test func returnsTheCompletionValueAsAString() throws {
        #expect(try JavaScriptEvaluator.evaluate("1 + 2") == "3")
        #expect(try JavaScriptEvaluator.evaluate("'a' + 'b'") == "ab")
        #expect(try JavaScriptEvaluator.evaluate("[1, 2].join('|')") == "1|2")
    }

    @Test func undefinedAndNullBecomeNil() throws {
        #expect(try JavaScriptEvaluator.evaluate("var x = 1;") == nil)
        #expect(try JavaScriptEvaluator.evaluate("null") == nil)
    }

    @Test func globalsPersistWithinOneEvaluator() throws {
        // MangaHere evaluates a packed script, then a second script that uses its result.
        let js = JavaScriptEvaluator()
        _ = try js.evaluate("var key = 'abc' + 'def';")
        #expect(try js.evaluate("key.toUpperCase()") == "ABCDEF")
        #expect(try JavaScriptEvaluator.evaluate("typeof key") == "undefined")
    }

    @Test func thrownErrorsAndSyntaxErrorsThrow() throws {
        #expect(throws: JavaScriptError.exception("Error: boom")) {
            try JavaScriptEvaluator.evaluate("throw new Error('boom')")
        }
        #expect(throws: JavaScriptError.self) {
            try JavaScriptEvaluator.evaluate("function (")
        }
    }

    @Test func anErrorDoesNotPoisonTheNextEvaluation() throws {
        let js = JavaScriptEvaluator()
        _ = try? js.evaluate("undefinedFunction()")
        #expect(try js.evaluate("40 + 2") == "42")
    }

    @Test func hasNoBrowserGlobals() throws {
        #expect(try JavaScriptEvaluator.evaluate("typeof document + typeof window + typeof fetch")
            == "undefinedundefinedundefined")
    }
}
