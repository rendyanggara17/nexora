import Foundation

/// Lightweight metadata for Settings, available even when a module is turned
/// off and therefore never registered or initialized.
struct ModuleDescriptor: Identifiable, Hashable {
    let identifier: ModuleIdentifier
    let title: String
    let systemImage: String
    let canBeDisabled: Bool

    var id: String { identifier.rawValue }
}

@MainActor
enum ModuleCatalog {
    static var all: [any NexoraModule] {
        [
            DashboardModule(),
            ClipModule(),
            FilesModule(),
            NotesModule(),
            DevicesModule(),
            HomeModule(),
            AIModule(),
            DisplayModule(),
            StockModule()
        ]
    }

    static var descriptors: [ModuleDescriptor] {
        all.map { module in
            ModuleDescriptor(
                identifier: module.identifier,
                title: module.title,
                systemImage: module.systemImage,
                canBeDisabled: module.canBeDisabled
            )
        }
    }
}
