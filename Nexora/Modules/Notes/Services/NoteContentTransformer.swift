import Foundation

/// Converts between the HTML that Apple Notes returns and the plain text the
/// Nexora editor works with.
///
/// Apple Notes is the source of truth for rich formatting. Nexora preserves the
/// original HTML as long as a note is not edited. Saving an edit writes plain
/// text converted back to simple HTML, which intentionally replaces rich
/// formatting.
///
/// The converter is deliberately pure Swift: the previous implementation used
/// AppKit's HTML importer, which must run on the main actor and is expensive for
/// large libraries. This version can run on any thread, so sync converts note
/// bodies off the main actor.
enum NoteContentTransformer {
    static func plainText(fromHTML html: String) -> String {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        return normalize(htmlToText(trimmed))
    }

    /// Runs the HTML-to-text conversion on a utility thread. Used by sync so a
    /// large library does not block the UI.
    static func plainTextOffMain(fromHTML html: String) async -> String {
        await Task.detached(priority: .utility) {
            plainText(fromHTML: html)
        }.value
    }

    static func html(fromPlainText text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let escaped = escapeHTML(normalized)
        let body = escaped.replacingOccurrences(of: "\n", with: "<br>")
        return "<div>\(body)</div>"
    }

    static func snippet(fromPlainText text: String, limit: Int = 160) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")

        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: - Private

    private static func htmlToText(_ html: String) -> String {
        var text = html

        // Drop non-content blocks outright.
        text = text.replacingOccurrences(
            of: "(?is)<(script|style)[^>]*>.*?</\\1>",
            with: " ",
            options: .regularExpression
        )

        // Explicit line breaks.
        text = text.replacingOccurrences(
            of: "(?i)<\\s*br\\s*/?\\s*>",
            with: "\n",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "(?i)<\\s*/\\s*(p|div|li|tr|h[1-6]|blockquote|pre|section|article)\\s*>",
            with: "\n",
            options: .regularExpression
        )

        // Lists keep a visible bullet, table cells keep a tab separator.
        text = text.replacingOccurrences(
            of: "(?i)<\\s*li[^>]*>",
            with: "\n• ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "(?i)<\\s*/?\\s*(td|th)[^>]*>",
            with: "\t",
            options: .regularExpression
        )

        // Everything else is markup.
        text = text.replacingOccurrences(
            of: "<[^>]+>",
            with: "",
            options: .regularExpression
        )

        text = decodeEntities(text)

        // HTML collapses runs of horizontal whitespace.
        text = text.replacingOccurrences(
            of: "[\\t ]+",
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: " *\\n *",
            with: "\n",
            options: .regularExpression
        )

        return text
    }

    private static func normalize(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacingOccurrences(
                of: "\\n{3,}",
                with: "\n\n",
                options: .regularExpression
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ value: String) -> String {
        guard value.contains("&") else { return value }

        var result = ""
        result.reserveCapacity(value.count)

        var index = value.startIndex
        while index < value.endIndex {
            guard value[index] == "&" else {
                result.append(value[index])
                index = value.index(after: index)
                continue
            }

            let remainder = value[index...]
            if let semicolon = remainder.firstIndex(of: ";"),
               value.distance(from: index, to: semicolon) <= 10 {
                let body = String(value[value.index(after: index)..<semicolon])
                if let decoded = decodeEntity(body) {
                    result.append(decoded)
                    index = value.index(after: semicolon)
                    continue
                }
            }

            result.append(value[index])
            index = value.index(after: index)
        }

        return result
    }

    private static func decodeEntity(_ body: String) -> String? {
        if body.hasPrefix("#") {
            let digits = body.dropFirst()
            let scalarValue: UInt32?
            if digits.first == "x" || digits.first == "X" {
                scalarValue = UInt32(digits.dropFirst(), radix: 16)
            } else {
                scalarValue = UInt32(digits, radix: 10)
            }
            guard let value = scalarValue, let scalar = Unicode.Scalar(value) else {
                return nil
            }
            return String(Character(scalar))
        }

        return namedEntities[body.lowercased()]
    }

    private static let namedEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": " ",
        "ndash": "–",
        "mdash": "—",
        "hellip": "…",
        "bull": "•",
        "lsquo": "‘",
        "rsquo": "’",
        "ldquo": "“",
        "rdquo": "”",
        "copy": "©",
        "reg": "®",
        "trade": "™"
    ]

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
