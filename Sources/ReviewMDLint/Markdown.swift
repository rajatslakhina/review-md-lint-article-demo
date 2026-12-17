import Foundation

/// One line of a Markdown file, with whether it sits inside a fenced code block.
struct MarkdownLine: Sendable, Equatable {
    let number: Int
    let text: String
    /// True for fence lines themselves and for every line between them.
    let inCodeFence: Bool
    /// True for lines that open, sit inside or close an HTML comment or a `<pre>`,
    /// `<script>`, `<style>` or `<textarea>` block.
    var inHTMLBlock = false
}

/// The small slice of Markdown this linter needs. Not a full CommonMark parser.
enum Markdown {
    /// Splits text into lines and tracks ``` and ~~~ fences. A fence closes only on the
    /// same character it opened with, repeated at least as many times.
    static func lines(_ text: String) -> [MarkdownLine] {
        var result: [MarkdownLine] = []
        var openFence: (char: Character, count: Int)?
        // Split on any newline Character. "\r\n" is a single Character in Swift, so
        // splitting on "\n" alone would leave Windows files as one long line.
        let rawLines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // Inside an HTML comment or a <pre>, <script>, <style> or <textarea> block,
        // fence markers are block text, not fences.
        var openHTMLCloser: String?
        for (index, raw) in rawLines.enumerated() {
            let line = String(raw)
            if openFence == nil {
                let visible = withoutCodeSpans(line).lowercased()
                if let closer = openHTMLCloser {
                    if let close = visible.range(of: closer) {
                        openHTMLCloser = opensComment(visible[close.upperBound...]) ? "-->" : nil
                    }
                    result.append(MarkdownLine(number: index + 1, text: line, inCodeFence: false, inHTMLBlock: true))
                    continue
                }
                if let closer = ReviewMDLinter.unclosedHTMLBlock(in: visible) {
                    openHTMLCloser = closer
                    result.append(MarkdownLine(number: index + 1, text: line, inCodeFence: false, inHTMLBlock: true))
                    continue
                }
            }
            let marker = fenceMarker(line)
            if let current = openFence {
                result.append(MarkdownLine(number: index + 1, text: line, inCodeFence: true))
                // A closing fence is the same character, at least as long, followed
                // only by spaces (CommonMark); "```swift" inside a fence is content.
                if let marker, marker.char == current.char, marker.count >= current.count,
                   marker.trailing.allSatisfy({ $0 == " " || $0 == "\t" }) {
                    openFence = nil
                }
            } else if let marker {
                openFence = (marker.char, marker.count)
                result.append(MarkdownLine(number: index + 1, text: line, inCodeFence: true))
            } else {
                result.append(MarkdownLine(number: index + 1, text: line, inCodeFence: false))
            }
        }
        return result
    }

    /// True when the text opens an HTML comment it doesn't close.
    static func opensComment(_ text: Substring) -> Bool {
        guard let open = text.range(of: "<!--", options: .backwards) else { return false }
        return !text[open.upperBound...].contains("-->")
    }

    /// A fence is up to three spaces, then three or more ` or ~ characters.
    /// The fence character, its run length and the text after the run. A backtick
    /// opener's info string can't contain a backtick (CommonMark), so "```x```" at the
    /// start of a line is an inline code span, not a fence.
    private static func fenceMarker(_ line: String) -> (char: Character, count: Int, trailing: Substring)? {
        let indent = line.prefix(while: { $0 == " " }).count
        guard indent <= 3 else { return nil }
        let rest = line.dropFirst(indent)
        guard let first = rest.first, first == "`" || first == "~" else { return nil }
        let run = rest.prefix(while: { $0 == first }).count
        guard run >= 3 else { return nil }
        let trailing = rest.dropFirst(run)
        if first == "`", trailing.contains("`") { return nil }
        return (first, run, trailing)
    }

    /// Link targets this linter counts toward the 64-link limit. It errs toward counting
    /// too many: every `](` on a line counts as an inline link or image (even where the
    /// link text started on an earlier line), every `][` counts as a reference link, and
    /// every reference or footnote definition `[label]: target` counts too, so a
    /// reference link is counted twice. Targets starting with http:, https:, mailto: or
    /// # are not counted, matching the docs. Links inside code blocks count too, because
    /// the docs don't say code blocks are exempt. Not recognized: autolinks with a non-web
    /// scheme (`<file:docs/rules.md>`), HTML `<a href>`, and shortcut references written as
    /// a bare `[label]`.
    static func countedLinkTargets(in text: String) -> [String] {
        linkTargets(in: text).filter(isCounted)
    }

    /// Every link target `countedLinkTargets` sees, web, mailto and `#` links included.
    static func linkTargets(in text: String) -> [String] {
        var targets: [String] = []
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            var rest = Substring(line)[...]
            // A definition is `[label]: target` at the start of the line, with no `](`
            // before the `]:`. Every `](` on the line still counts, definition or not.
            if trimmed.hasPrefix("["), let close = trimmed.range(of: "]:"),
               !trimmed[..<close.lowerBound].contains("]("),
               !trimmed[trimmed.index(after: trimmed.startIndex)..<close.lowerBound].contains("]") {
                targets.append(target(after: trimmed[close.upperBound...]))
            }
            while let marker = rest.range(of: "](") {
                targets.append(target(after: rest[marker.upperBound...]))
                rest = rest[marker.upperBound...]
            }
            // A reference usage `[text][label]` has no target of its own; it counts as
            // one link to a repository file, the cautious reading.
            targets += Array(repeating: "[reference]", count: line.components(separatedBy: "][").count - 1)
        }
        return targets
    }

    /// The destination that starts `text`, skipping leading spaces and an opening `<`.
    /// An empty destination comes back as "" and still counts.
    private static func target(after text: Substring) -> String {
        let start = text.drop(while: { $0 == " " || $0 == "\t" || $0 == "<" })
        return String(start.prefix(while: { $0 != ")" && $0 != ">" && !$0.isWhitespace }))
    }

    static func isCounted(_ target: String) -> Bool {
        let lower = target.lowercased()
        return !(lower.hasPrefix("http:") || lower.hasPrefix("https:")
            || lower.hasPrefix("mailto:") || lower.hasPrefix("#"))
    }

    /// The text of a list item (`-`, `*`, `+` or `1.`), or nil if the line isn't one.
    static func bulletText(_ line: String) -> String? {
        let body = line.drop(while: { $0 == " " || $0 == "\t" })
        for bullet in ["- ", "* ", "+ "] where body.hasPrefix(bullet) {
            return String(body.dropFirst(2))
        }
        let digits = body.prefix(while: \.isNumber)
        if !digits.isEmpty, body.dropFirst(digits.count).hasPrefix(". ") {
            return String(body.dropFirst(digits.count + 2))
        }
        return nil
    }

    /// True when the text has at least one `code span`.
    static func hasCodeSpan(_ text: String) -> Bool {
        text.split(separator: "`", omittingEmptySubsequences: false).count >= 3
    }

    /// The text with every `code span` removed.
    static func withoutCodeSpans(_ text: String) -> String {
        text.split(separator: "`", omittingEmptySubsequences: false)
            .enumerated()
            .filter { $0.offset.isMultiple(of: 2) }
            .map { String($0.element) }
            .joined(separator: " ")
    }
}
