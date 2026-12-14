import Foundation

/// A folder cached from Apple Notes.
///
/// `id` is Apple Notes' folder identifier (`x-coredata://…`), which is also the
/// value stored in `Note.folderID`.
struct NoteFolder: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let accountName: String?
    let noteCount: Int

    var displayName: String {
        guard let accountName, !accountName.isEmpty else { return name }
        return "\(name) · \(accountName)"
    }
}
