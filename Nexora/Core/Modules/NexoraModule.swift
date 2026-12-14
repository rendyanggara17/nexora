import Foundation

/// Shared dependencies handed to modules during initialization.
struct ModuleContext {
    let logger: Logging
    let database: DatabaseManager
    let configuration: ConfigurationManager
}

/// A Nexora domain module.
///
/// Phase 1 registers metadata and lifecycle hooks only; feature logic belongs
/// to the module's own development phase.
@MainActor
protocol NexoraModule {
    var identifier: ModuleIdentifier { get }
    var title: String { get }
    var systemImage: String { get }
    var availability: ModuleAvailability { get }

    /// Whether the user may turn the module off in Settings. Overview stays on
    /// because it hosts app-wide health information.
    var canBeDisabled: Bool { get }

    func initialize(context: ModuleContext) async throws
    func shutdown() async
}

extension NexoraModule {
    var canBeDisabled: Bool { true }

    func shutdown() async {}
}
