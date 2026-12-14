@testable import Nexora
import XCTest

final class NoteHTMLNormalizerTests: XCTestCase {
    func testRemovesLeadingBlankBlocksAndDuplicateTitle() {
        let html = """
        <div><br></div>
        <div><b><h1>🏆</h1></b><b><h1> LOCAL LLM — MASTER BENCHMARK</h1></b></div>
        <div><b>Mac mini M4 Pro</b><br></div>
        """

        let output = NoteHTMLNormalizer.normalize(
            html,
            title: "🏆 LOCAL LLM — MASTER BENCHMARK"
        )

        XCTAssertFalse(output.hasPrefix("<div><br>"))
        XCTAssertFalse(output.contains("MASTER BENCHMARK"))
        XCTAssertTrue(output.contains("Mac mini M4 Pro"))
    }

    func testKeepsFirstBlockWhenItDoesNotRepeatTheTitle() {
        let html = "<div><b>Opening thought</b></div><div>Body</div>"

        let output = NoteHTMLNormalizer.normalize(html, title: "A different title")

        XCTAssertTrue(output.contains("Opening thought"))
        XCTAssertTrue(output.contains("Body"))
    }

    func testInlinesHeadingFragmentsThatAppleNotesSplitsAcrossTags() {
        let html = """
        <div><b><h2>1. </h2></b><b><h2>📈</h2></b><b><h2> SAHAM GENERAL — NARRATIVE</h2></b></div>
        """

        let output = NoteHTMLNormalizer.normalize(html, title: "")

        XCTAssertFalse(output.contains("<h2"))
        XCTAssertFalse(output.contains("</h2>"))
        XCTAssertTrue(output.contains("<span class=\"h2\">1. </span>"))
        XCTAssertTrue(output.contains("<span class=\"h2\">📈</span>"))
        XCTAssertTrue(output.contains("<span class=\"h2\"> SAHAM GENERAL — NARRATIVE</span>"))
    }

    func testUnwrapsObjectWrappedTables() {
        let html = "<object><table><tr><td>1</td></tr></table></object>"

        let output = NoteHTMLNormalizer.normalize(html, title: "")

        XCTAssertFalse(output.contains("<object"))
        XCTAssertTrue(output.contains("<div class=\"table-wrap\"><table>"))
        XCTAssertTrue(output.contains("</table></div>"))
    }

    func testKeepsDataImagesAndReplacesUnreadableOnesWithChips() {
        let html = """
        <div><img src="data:image/png;base64,AAAA"><img src="file:///private/tmp/photo.png" alt="photo.png"></div>
        """

        let output = NoteHTMLNormalizer.normalize(html, title: "")

        XCTAssertTrue(output.contains("src=\"data:image/png;base64,AAAA\""))
        XCTAssertFalse(output.contains("file:///private/tmp/photo.png"))
        XCTAssertTrue(output.contains("<span class=\"attachment\">photo.png</span>"))
    }

    func testEscapesAltTextInsideChips() {
        let html = "<div><img src=\"x-apple:attachment\" alt=\"a &lt;b&gt;\"></div>"

        let output = NoteHTMLNormalizer.normalize(html, title: "")

        XCTAssertTrue(output.contains("&amp;lt;"))
        XCTAssertFalse(output.contains("class=\"attachment\">a <b>"))
    }
}
