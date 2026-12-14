import Foundation
import OSLog

enum LogLevel: Int, CaseIterable, Comparable, Sendable {
    case debug = 0
    case info
    case notice
    case warning
    case error
    case fault

    var label: String {
        switch self {
        case .debug: return "debug"
        case .info: return "info"
        case .notice: return "notice"
        case .warning: return "warning"
        case .error: return "error"
        case .fault: return "fault"
        }
    }

    var osLogType: OSLogType {
        switch self {
        case .debug: return .debug
        case .info: return .info
        case .notice: return .default
        case .warning: return .default
        case .error: return .error
        case .fault: return .fault
        }
    }

    static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum LogCategory: String, Sendable {
    case app
    case configuration
    case database
    case modules
    case lan
    case iot
    case ai
    case ui
}

/// Structured logging contract.
///
/// Implementations must never log passwords, tokens, clipboard contents,
/// or other sensitive personal data.
protocol Logging {
    func log(_ level: LogLevel, message: String, metadata: [String: String])
}

extension Logging {
    func debug(_ message: String, metadata: [String: String] = [:]) {
        log(.debug, message: message, metadata: metadata)
    }

    func info(_ message: String, metadata: [String: String] = [:]) {
        log(.info, message: message, metadata: metadata)
    }

    func notice(_ message: String, metadata: [String: String] = [:]) {
        log(.notice, message: message, metadata: metadata)
    }

    func warning(_ message: String, metadata: [String: String] = [:]) {
        log(.warning, message: message, metadata: metadata)
    }

    func error(_ message: String, metadata: [String: String] = [:]) {
        log(.error, message: message, metadata: metadata)
    }

    func fault(_ message: String, metadata: [String: String] = [:]) {
        log(.fault, message: message, metadata: metadata)
    }
}

/// OSLog-backed logger.
///
/// Message text is emitted publicly, so it must never contain sensitive values.
/// Metadata values are emitted privately.
final class AppLogger: Logging {
    private let logger: Logger
    private let minimumLevel: LogLevel

    init(subsystem: String, category: LogCategory, minimumLevel: LogLevel = .info) {
        self.logger = Logger(subsystem: subsystem, category: category.rawValue)
        self.minimumLevel = minimumLevel
    }

    func log(_ level: LogLevel, message: String, metadata: [String: String]) {
        guard level >= minimumLevel else { return }

        let line = "[\(level.label)] \(message)"

        guard !metadata.isEmpty else {
            logger.log(level: level.osLogType, "\(line, privacy: .public)")
            return
        }

        let context = metadata
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ", ")

        logger.log(level: level.osLogType, "\(line, privacy: .public) {\(context, privacy: .private)}")
    }
}
