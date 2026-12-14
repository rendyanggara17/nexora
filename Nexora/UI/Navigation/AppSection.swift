import Foundation

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case clip
    case files
    case notes
    case devices
    case home
    case ai
    case display
    case stock
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .clip: return "Clip"
        case .files: return "Files"
        case .notes: return "Notes"
        case .devices: return "Devices"
        case .home: return "Home"
        case .ai: return "AI"
        case .display: return "Display"
        case .stock: return "Stock"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .clip: return "doc.on.clipboard"
        case .files: return "folder"
        case .notes: return "note.text"
        case .devices: return "desktopcomputer"
        case .home: return "house"
        case .ai: return "sparkles"
        case .display: return "display"
        case .stock: return "chart.line.uptrend.xyaxis"
        case .settings: return "gear"
        }
    }

    var summary: String {
        switch self {
        case .overview:
            return "System status, module health, and recent activity for your Nexora ecosystem."
        case .clip:
            return "Local clipboard history with search, pinning, and fast paste."
        case .files:
            return "Unified file browsing over Google Drive for Desktop with metadata indexing."
        case .notes:
            return "Read and edit Apple Notes from any device through the Nexora bridge."
        case .devices:
            return "Pair trusted devices and manage per-device access."
        case .home:
            return "Control MQTT-connected lights, fans, and sensors on your local network."
        case .ai:
            return "Local AI assistance powered by Ollama."
        case .display:
            return "Resolution presets and a low-footprint warm night filter for connected displays."
        case .stock:
            return "Watchlist quotes and charts from Yahoo Finance, kept informational and local."
        case .settings:
            return "Application preferences and module configuration."
        }
    }

    /// Module that owns this section. Overview and Settings are core UI.
    var moduleIdentifier: ModuleIdentifier? {
        switch self {
        case .overview, .settings: return nil
        case .clip: return .clipboard
        case .files: return .files
        case .notes: return .notes
        case .devices: return .devices
        case .home: return .home
        case .ai: return .ai
        case .display: return .display
        case .stock: return .stock
        }
    }

    var plannedPhase: Int? {
        switch self {
        case .overview, .clip, .files, .notes, .devices, .home, .ai, .display, .stock, .settings: return nil
        }
    }

    var navigationGroup: NavigationGroup? {
        switch self {
        case .overview: return nil
        case .clip, .files, .notes: return .workspace
        case .devices: return .ecosystem
        case .home: return .ecosystem
        case .ai: return .intelligence
        case .display: return .system
        case .stock: return .intelligence
        case .settings: return .system
        }
    }
}

enum NavigationGroup: String, CaseIterable, Identifiable {
    case workspace
    case ecosystem
    case intelligence
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .workspace: return "Workspace"
        case .ecosystem: return "Ecosystem"
        case .intelligence: return "Intelligence"
        case .system: return "System"
        }
    }

    var sections: [AppSection] {
        AppSection.allCases.filter { $0.navigationGroup == self }
    }
}
