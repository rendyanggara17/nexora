@testable import Nexora
import XCTest

final class NoteHTMLDocumentTests: XCTestCase {
    func testDocumentWrapsNoteHTMLAndSecurityPolicy() {
        let document = NoteHTMLDocument.make(
            contentHTML: "<p>Hello <strong>world</strong></p><table><tr><td>1</td></tr></table>"
        )

        XCTAssertTrue(document.hasPrefix("<!doctype html>"))
        XCTAssertTrue(document.contains("<p>Hello <strong>world</strong></p>"))
        XCTAssertTrue(document.contains("<table><tr><td>1</td></tr></table>"))
        XCTAssertTrue(document.contains("default-src 'none'"))
        XCTAssertTrue(document.contains("img-src data:"))
        XCTAssertTrue(document.contains("style-src 'unsafe-inline'"))
        XCTAssertTrue(document.contains("form-action 'none'"))
        XCTAssertTrue(document.contains("frame-src 'none'"))
    }

    func testDocumentIncludesReadableTableAndDarkModeStyles() {
        let document = NoteHTMLDocument.make(contentHTML: "")

        XCTAssertTrue(document.contains("table {"))
        XCTAssertTrue(document.contains("border-collapse: collapse;"))
        XCTAssertTrue(document.contains("@media (prefers-color-scheme: dark)"))
        XCTAssertTrue(document.contains("font-family: -apple-system"))
        XCTAssertTrue(document.contains(".table-wrap {"))
        XCTAssertTrue(document.contains(".attachment {"))
        XCTAssertTrue(document.contains(".h1, .h2"))
    }

    func testDocumentNormalizesAppleNotesMarkup() {
        let document = NoteHTMLDocument.make(
            contentHTML: """
            <div><br></div>
            <div><b><h1>🏆</h1></b><b><h1> Benchmark</h1></b></div>
            <div><b><h2>1. </h2></b><b><h2>📈</h2></b><b><h2> Section</h2></b></div>
            <object><table><tr><td>1</td></tr></table></object>
            """,
            title: "🏆 Benchmark"
        )

        XCTAssertFalse(document.contains("🏆"))
        XCTAssertFalse(document.contains("<h1>"))
        XCTAssertFalse(document.contains("<object>"))
        XCTAssertTrue(document.contains("<span class=\"h2\">📈</span>"))
        XCTAssertTrue(document.contains("<div class=\"table-wrap\"><table>"))
    }
}
