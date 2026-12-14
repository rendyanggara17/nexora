import Foundation
import Observation

/// Tracks registered modules and their lifecycle status.
@MainActor
@Observable
final class ModuleRegistry {
    enum Status: Equatable {
        case registered
        case initializing
        case initialized
        case failed(String)

        var label: String {
            switch self {
            case .registered: return "Registered"
            case .initializing: return "Initializing"
            case .initialized: return "Ready"
            case .failed: return "Failed"
            }
        }

        var isFailure: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    struct Entry: Identifiable {
        let module: any NexoraModule
        var status: Status
        let id: ModuleIdentifier
    }

    private(set) var entries: [Entry] = []

    func register(_ module: some NexoraModule) throws {
        guard !entries.contains(where: { $0.id == module.identifier }) else {
            throw NexoraError.moduleAlreadyRegistered(module.identifier)
        }

        entries.append(Entry(module: module, status: .registered, id: module.identifier))
    }

    func initializeAll(context: ModuleContext) async {
        for index in entries.indices {
            entries[index].status = .initializing

            do {
                try await entries[index].module.initialize(context: context)
                entries[index].status = .initialized
            } catch {
                entries[index].status = .failed(error.localizedDescription)
                context.logger.error(
                    "Module '\(entries[index].id.rawValue)' failed to initialize: \(error.localizedDescription)"
                )
            }
        }
    }

    func status(for identifier: ModuleIdentifier) -> Status? {
        entries.first(where: { $0.id == identifier })?.status
    }
}
