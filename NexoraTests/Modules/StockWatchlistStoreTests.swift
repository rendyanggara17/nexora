@testable import Nexora
import XCTest

final class StockWatchlistStoreTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = try TestSupport.makeTemporaryDirectory()
        fileURL = directory.appendingPathComponent("stock-watchlists.json")
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func testFirstLoadWritesTheDefaultTemplate() throws {
        let store = StockWatchlistStore(fileURL: fileURL)

        let document = try store.load()

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(document.orderedPortfolioIDs.count, 12)

        let text = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"portfolios\""))
        XCTAssertTrue(text.contains("\"IHSG_WATCHLIST\""))
        XCTAssertTrue(text.contains("\"symbol_convention\""))
    }

    func testHandWrittenFileLoadsWithOnlyPortfolios() throws {
        let json = """
        {
          "portfolios": {
            "MY_LIST": [" aapl ", "MSFT", "aapl", "BAD/SYM"],
            "EMPTY": []
          }
        }
        """
        try json.data(using: .utf8)!.write(to: fileURL)

        let document = try StockWatchlistStore(fileURL: fileURL).load()

        XCTAssertEqual(document.orderedPortfolioIDs, ["MY_LIST"])
        XCTAssertEqual(document.portfolio(id: "MY_LIST")?.symbols, ["AAPL", "MSFT"])
        XCTAssertEqual(document.portfolio(id: "MY_LIST")?.name, "My List")
    }

    func testCustomNamesAndOrderAreHonored() throws {
        let json = """
        {
          "order": ["SECOND", "FIRST"],
          "names": {"SECOND": "Second Portfolio"},
          "portfolios": {
            "FIRST": ["A"],
            "SECOND": ["B"]
          }
        }
        """
        try json.data(using: .utf8)!.write(to: fileURL)

        let document = try StockWatchlistStore(fileURL: fileURL).load()

        XCTAssertEqual(document.orderedPortfolioIDs, ["SECOND", "FIRST"])
        XCTAssertEqual(document.portfolio(id: "SECOND")?.name, "Second Portfolio")
        XCTAssertEqual(document.portfolio(id: "FIRST")?.name, "First")
    }

    func testMalformedFileReportsAReadError() throws {
        try "{ not json".data(using: .utf8)!.write(to: fileURL)

        XCTAssertThrowsError(try StockWatchlistStore(fileURL: fileURL).load()) { error in
            guard case .service(let message) = error as? StockError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(message.contains("stock-watchlists.json"))
        }
    }

    func testSavedDocumentRoundTrips() throws {
        let store = StockWatchlistStore(fileURL: fileURL)
        var document = StockWatchlistDocument.default
        document.portfolios["EXTRA"] = ["NVDA", "nvda"]
        try store.save(document)

        let reloaded = try store.load()

        XCTAssertEqual(reloaded.portfolio(id: "EXTRA")?.symbols, ["NVDA"])
        XCTAssertEqual(reloaded.orderedPortfolioIDs.last, "EXTRA")
    }
}
