import Foundation

/// Query for the cached note list.
struct NoteQuery: Sendable {
    var folderID: String?
    var search: String
    var limit: Int

    init(
        folderID: String? = nil,
        search: String = "",
        limit: Int = 500
    ) {
        self.folderID = folderID
        self.search = search
        self.limit = limit
    }
}
