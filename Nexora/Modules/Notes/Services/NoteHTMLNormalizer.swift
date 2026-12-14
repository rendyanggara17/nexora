import Foundation

/// Normalizes the HTML that Apple Notes returns so it renders faithfully in a
/// plain web view.
///
/// Apple Notes emits one `<div>` per visual line and wraps editable runs in
/// block-level heading tags. A browser would put each run on its own line, so
/// `1.`, an emoji, and `SAHAM GENERAL` would become three separate paragraphs.
/// The normalizer turns those headings into inline spans and drops the redundant
/// leading title block, which the editor already shows above the preview.
enum NoteHTMLNormalizer {
    static func normalize(_ html: String, title: String) -> String {
        var output = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return "" }

        output = stripLeadingTitleBlock(output, title: title)
        output = unwrapObjects(output)
        output = inlineHeadings(output)
        output = replaceUnsupportedImages(output)
        return output
    }

    // MARK: - Title

    /// Removes leading blank lines and the first block when it repeats the note
    /// title. Apple Notes includes the title as the first body line even though
    /// the editor shows it separately.
    private static func stripLeadingTitleBlock(_ html: String, title: String) -> String {
        var output = html

        while let range = output.range(
            of: "^(?:\\s*<div><br\\s*/?></div>)+",
            options: .regularExpression
        ) {
            output.removeSubrange(range)
        }

        output = output.drop(while: { $0.isWhitespace }).description

        guard let block = leadingSimpleDiv(in: output) else { return output }

        let blockText = collapsed(NoteContentTransformer.plainText(fromHTML: block.inner))
        let target = collapsed(title)
        guard !target.isEmpty, blockText == target else { return output }

        output = String(output[block.range.upperBound...])
        output = output.drop(while: { $0.isWhitespace }).description

        while let range = output.range(
            of: "^(?:<div><br\\s*/?></div>\\s*)+",
            options: .regularExpression
        ) {
            output.removeSubrange(range)
        }

        return output
    }

    /// Returns the first top-level `<div>` and its inner HTML. Bails out when the
    /// block nests another `<div>`, because the title block never does.
    private static func leadingSimpleDiv(
        in html: String
    ) -> (range: Range<String.Index>, inner: String)? {
        guard html.hasPrefix("<div") else { return nil }
        guard let openEnd = html.firstIndex(of: ">") else { return nil }

        let innerStart = html.index(after: openEnd)
        guard let close = html.range(of: "</div>", range: innerStart..<html.endIndex) else {
            return nil
        }
        guard html.range(of: "<div", range: innerStart..<close.lowerBound) == nil else {
            return nil
        }

        return (html.startIndex..<close.upperBound, String(html[innerStart..<close.lowerBound]))
    }

    // MARK: - Structure

    private static func unwrapObjects(_ html: String) -> String {
        html
            .replacingOccurrences(
                of: "(?i)<object[^>]*>",
                with: "<div class=\"table-wrap\">",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: "(?i)</object>",
                with: "</div>",
                options: .regularExpression
            )
    }

    private static func inlineHeadings(_ html: String) -> String {
        html.replacingOccurrences(
            of: "(?is)<h([1-6])(?:\\s[^>]*)?>(.*?)</h\\1>",
            with: "<span class=\"h$1\">$2</span>",
            options: .regularExpression
        )
    }

    // MARK: - Images

    /// Keeps `data:` images (allowed by the preview CSP) and replaces anything
    /// else, such as a local attachment path the sandbox cannot read, with a
    /// readable chip instead of a broken-image icon.
    private static func replaceUnsupportedImages(_ html: String) -> String {
        guard html.contains("<img") else { return html }
        guard let regex = try? NSRegularExpression(pattern: "(?i)<img\\b[^>]*>") else {
            return html
        }

        let source = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return html }

        var output = ""
        var cursor = 0

        for match in matches {
            output += source.substring(with: NSRange(
                location: cursor,
                length: match.range.location - cursor
            ))

            let tag = source.substring(with: match.range)
            if let src = attribute("src", in: tag), src.lowercased().hasPrefix("data:") {
                output += tag
            } else {
                output += chip(for: attribute("alt", in: tag))
            }

            cursor = match.range.location + match.range.length
        }

        output += source.substring(from: cursor)
        return output
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "(?i)\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(location: 0, length: (tag as NSString).length)
        guard let match = regex.firstMatch(in: tag, range: range) else { return nil }

        for index in 1..<match.numberOfRanges {
            let candidate = match.range(at: index)
            if candidate.location != NSNotFound {
                return (tag as NSString).substring(with: candidate)
            }
        }

        return nil
    }

    private static func chip(for alt: String?) -> String {
        let label = escaped(alt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let text = label.isEmpty ? "Attachment" : label
        return "<span class=\"attachment\">\(text)</span>"
    }

    private static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Text

    private static func collapsed(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}
