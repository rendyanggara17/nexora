@testable import Nexora
import XCTest

final class NoteContentTransformerTests: XCTestCase {
    func testPlainTextFromHTMLRemovesMarkupAndDecodesEntities() {
        let html = "<div>Hello <b>world</b></div><div>Second&nbsp;line &amp; more</div>"
        let text = NoteContentTransformer.plainText(fromHTML: html)

        XCTAssertTrue(text.contains("Hello world"))
        XCTAssertTrue(text.contains("Second line & more"))
        XCTAssertFalse(text.contains("<b>"))
        XCTAssertFalse(text.contains("&nbsp;"))
    }

    func testPlainTextFromPlainStringIsUnchanged() {
        XCTAssertEqual(NoteContentTransformer.plainText(fromHTML: "Plain text"), "Plain text")
        XCTAssertEqual(NoteContentTransformer.plainText(fromHTML: ""), "")
    }

    func testHTMLFromPlainTextEscapesMarkupAndKeepsLineBreaks() {
        let html = NoteContentTransformer.html(fromPlainText: "<tag> & \"quotes\"\nsecond line")

        XCTAssertEqual(html, "<div>&lt;tag&gt; &amp; &quot;quotes&quot;<br>second line</div>")
    }

    func testRoundTripPreservesVisibleText() {
        let original = "First line\nSecond line & <tag>"
        let html = NoteContentTransformer.html(fromPlainText: original)
        let restored = NoteContentTransformer.plainText(fromHTML: html)

        XCTAssertTrue(restored.contains("First line"))
        XCTAssertTrue(restored.contains("Second line & <tag>"))
    }

    func testSnippetCollapsesWhitespaceAndTruncates() {
        let snippet = NoteContentTransformer.snippet(
            fromPlainText: "  One\n\n  two   three  ",
            limit: 10
        )

        XCTAssertEqual(snippet, "One two th…")
    }
}
