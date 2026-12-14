import Foundation
import SwiftUI

extension IndexedFile {
    var sizeDescription: String {
        guard !isDirectory else { return "—" }
        return ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }

    var modifiedDescription: String {
        modifiedAt.formatted(date: .abbreviated, time: .shortened)
    }

    var typeDescription: String {
        if let fileExtension {
            return "\(kind.title) · \(fileExtension.uppercased())"
        }
        return kind.title
    }

    var availabilityColor: Color {
        switch availability {
        case .local: return .secondary
        case .cloud: return .blue
        case .unknown: return .secondary
        }
    }
}

extension FilesSection {
    var emptyTitle: String {
        switch self {
        case .overview: return "No files indexed yet"
        case .shared: return "No Shared files"
        case .personal: return "No Personal files"
        case .devices: return "No Device files"
        case .recent: return "No recent files"
        case .favorites: return "No favorites"
        }
    }

    var emptyDescription: String {
        switch self {
        case .overview:
            return "Index the selected folder to build the local metadata catalog."
        case .shared, .personal, .devices:
            return "No indexed entries match this section of the PEB folder structure."
        case .recent:
            return "Files will appear here after the first index run."
        case .favorites:
            return "Star a file to keep it in this list."
        }
    }
}
