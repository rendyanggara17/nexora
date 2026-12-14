import AppKit

/// Reads supported content from a pasteboard and converts it into a record.
///
/// Injected with a pasteboard so tests can use a private pasteboard instead of
/// the user's general clipboard.
struct ClipboardCaptureService {
    static let maxTextBytes = 1_000_000
    static let maxRichTextBytes = 1_000_000
    static let maxImageBytes = 25_000_000
    static let maxFileCount = 50

    /// Password managers and Nexora's own credential sheet mark secrets with
    /// these pasteboard types so history never stores them.
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    let pasteboard: NSPasteboard
    let attachmentStore: ClipboardAttachmentStore
    let logger: Logging

    init(
        pasteboard: NSPasteboard = .general,
        attachmentStore: ClipboardAttachmentStore,
        logger: Logging
    ) {
        self.pasteboard = pasteboard
        self.attachmentStore = attachmentStore
        self.logger = logger
    }

    func capture(sourceApplication: NSRunningApplication? = nil) -> ClipboardItem? {
        if isMarkedConcealed() {
            logger.debug("Skipped concealed clipboard content.")
            return nil
        }

        let sourceName = sourceApplication?.localizedName
        let sourceBundleID = sourceApplication?.bundleIdentifier
        let now = Date()

        if let urls = readFileURLs() {
            return ClipboardItem(
                kind: .files,
                text: urls.map(\.lastPathComponent).joined(separator: "\n"),
                filePaths: urls.map(\.path),
                sourceAppName: sourceName,
                sourceAppBundleID: sourceBundleID,
                createdAt: now
            )
        }

        if let string = pasteboard.string(forType: .string),
           !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let data = string.data(using: .utf8), data.count <= Self.maxTextBytes else {
                logger.debug("Skipped oversized clipboard text.")
                return nil
            }

            if Self.isSupportedURLString(string) {
                return ClipboardItem(
                    kind: .url,
                    text: string,
                    byteSize: data.count,
                    sourceAppName: sourceName,
                    sourceAppBundleID: sourceBundleID,
                    createdAt: now
                )
            }

            if let rtf = pasteboard.data(forType: .rtf), rtf.count <= Self.maxRichTextBytes {
                return ClipboardItem(
                    kind: .richText,
                    text: string,
                    richTextRTF: rtf,
                    byteSize: data.count,
                    sourceAppName: sourceName,
                    sourceAppBundleID: sourceBundleID,
                    createdAt: now
                )
            }

            return ClipboardItem(
                kind: .text,
                text: string,
                byteSize: data.count,
                sourceAppName: sourceName,
                sourceAppBundleID: sourceBundleID,
                createdAt: now
            )
        }

        if let color = NSColor(from: pasteboard),
           let hex = Self.hexString(from: color) {
            return ClipboardItem(
                kind: .color,
                text: hex,
                colorHex: hex,
                sourceAppName: sourceName,
                sourceAppBundleID: sourceBundleID,
                createdAt: now
            )
        }

        if let png = imagePNGData() {
            guard png.count <= Self.maxImageBytes else {
                logger.debug("Skipped oversized clipboard image.")
                return nil
            }

            do {
                let fileName = try attachmentStore.savePNG(png)
                return ClipboardItem(
                    kind: .image,
                    attachmentFileName: fileName,
                    byteSize: png.count,
                    sourceAppName: sourceName,
                    sourceAppBundleID: sourceBundleID,
                    createdAt: now
                )
            } catch {
                logger.error("Failed to store clipboard image: \(error.localizedDescription)")
                return nil
            }
        }

        return nil
    }

    // MARK: - Helpers

    private func isMarkedConcealed() -> Bool {
        guard let types = pasteboard.types else { return false }
        return types.contains(Self.concealedType) || types.contains(Self.transientType)
    }

    static func isSupportedURLString(_ string: String) -> Bool {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == string, !trimmed.contains(" "),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased() else {
            return false
        }
        return ["http", "https", "mailto", "file"].contains(scheme)
    }

    static func hexString(from color: NSColor) -> String? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }

        let red = Int((srgb.redComponent * 255).rounded())
        let green = Int((srgb.greenComponent * 255).rounded())
        let blue = Int((srgb.blueComponent * 255).rounded())

        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    private func readFileURLs() -> [URL]? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]

        guard let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: options) else {
            return nil
        }

        let urls: [URL] = objects.compactMap { object in
            if let url = object as? URL { return url }
            if let url = object as? NSURL { return url as URL }
            return nil
        }

        guard !urls.isEmpty else { return nil }
        return Array(urls.prefix(Self.maxFileCount))
    }

    private func imagePNGData() -> Data? {
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            return png
        }

        guard let tiff = pasteboard.data(forType: .tiff),
              let representation = NSBitmapImageRep(data: tiff) else {
            return nil
        }

        return representation.representation(using: .png, properties: [:])
    }
}
