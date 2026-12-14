import Foundation

enum SQLiteValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

typealias SQLiteRow = [String: SQLiteValue]
