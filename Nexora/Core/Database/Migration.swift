import Foundation

struct Migration: Sendable, Identifiable, Equatable {
    let version: Int32
    let name: String
    let statements: [String]

    var id: Int32 { version }
}
