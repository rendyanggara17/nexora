import Quartz
import SwiftUI

/// Inline Quick Look preview for the selected file.
///
/// Quick Look renders through its own system agent, so the app never loads the
/// file into its own heap. Only one preview exists at a time (the detail pane),
/// and it is closed when the selection changes or the pane disappears.
struct FileQuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()

        guard let previewView = QLPreviewView(frame: container.bounds, style: .normal) else {
            let label = NSTextField(labelWithString: "Preview unavailable")
            label.font = .preferredFont(forTextStyle: .callout)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
            ])
            return container
        }

        previewView.autostarts = true
        previewView.shouldCloseWithWindow = false
        previewView.previewItem = url as NSURL
        previewView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(previewView)
        NSLayoutConstraint.activate([
            previewView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            previewView.topAnchor.constraint(equalTo: container.topAnchor),
            previewView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        context.coordinator.previewView = previewView
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let previewView = context.coordinator.previewView else { return }
        guard context.coordinator.previewedURL != url else { return }

        context.coordinator.previewedURL = url
        previewView.previewItem = url as NSURL
        previewView.refreshPreviewItem()
    }

    static func dismantleNSView(_ container: NSView, coordinator: Coordinator) {
        coordinator.previewView?.previewItem = nil
        coordinator.previewView?.close()
        coordinator.previewView = nil
    }

    final class Coordinator {
        var previewView: QLPreviewView?
        var previewedURL: URL?
    }
}
