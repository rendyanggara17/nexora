import Foundation

struct ModuleIdentifier: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    let rawValue: String

    init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    init(stringLiteral value: String) {
        self.rawValue = value
    }

    var description: String { rawValue }
}

extension ModuleIdentifier {
    static let dashboard: ModuleIdentifier = "dashboard"
    static let clipboard: ModuleIdentifier = "clipboard"
    static let files: ModuleIdentifier = "files"
    static let notes: ModuleIdentifier = "notes"
    static let devices: ModuleIdentifier = "devices"
    static let home: ModuleIdentifier = "home"
    static let ai: ModuleIdentifier = "ai"
    static let display: ModuleIdentifier = "display"
    static let stock: ModuleIdentifier = "stock"
}
