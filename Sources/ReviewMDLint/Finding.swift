/// How much a finding matters.
public enum Severity: String, Sendable, Codable, CaseIterable, Comparable {
    /// Code Review would skip or ignore something you wrote, going by the limits
    /// Anthropic documents for `REVIEW.md` (or, where the docs are silent, the cautious
    /// reading of them). Fail CI on these.
    case blocking
    /// The file still applies, but a rule is hard for any reviewer, human or model,
    /// to check against a diff. Worth fixing; not worth failing a build over.
    case advisory

    public static func < (lhs: Severity, rhs: Severity) -> Bool {
        lhs == .blocking && rhs == .advisory
    }
}

/// Where the rule behind a finding comes from.
public enum Origin: String, Sendable, Codable {
    /// A limit Anthropic documents: on Customize Code Review, the Code Review
    /// troubleshooting page, or the Claude Code changelog.
    case documentedLimit
    /// This package's own convention for writing checkable rules.
    /// Not an Anthropic requirement.
    case houseConvention
    /// The docs are silent on this case, or the linter can't see what the docs condition
    /// on (such as which files a pull request changes); it takes the cautious reading of a
    /// nearby documented limit (for example `rootTooLarge`, or a non-skill include
    /// line inside a code fence).
    case cautiousReading
}

/// One problem in a `REVIEW.md` setup.
public struct Finding: Sendable, Hashable, Codable {
    public enum Code: String, Sendable, Codable, CaseIterable {
        /// More than 64 counted Markdown links across the root file and its includes
        /// (the docs say the review then skips the whole root `REVIEW.md`), or in one
        /// subdirectory `REVIEW.md` (the troubleshooting docs list too many links as a
        /// reason a subdirectory file is skipped).
        case tooManyLinks
        /// The root file alone is 150,000 bytes or more. The docs only describe the
        /// combined limit; this is the case where no include could ever fit.
        case rootTooLarge
        /// An included file would bring the combined size to 150,000 bytes or more.
        /// The docs say such a file is skipped whole.
        case includeOverByteBudget
        /// An include line past the eighth include slot.
        case tooManyIncludes
        /// `@docs/rules.md`: only files beside `REVIEW.md` (or skill files) are included.
        case includeNotAtRoot
        /// `@my rules.md`: a name with a space stays as plain text.
        case includeHasSpace
        /// `- @rules.md` or `@rules.md (UI)`: the docs want "a line … with only `@` and
        /// the file name on it", so other text leaves it as plain text.
        case includeNotAlone
        /// The named file isn't in the repository snapshot.
        case includeMissing
        /// An include line inside a code fence. The docs say a skill line there is
        /// skipped; for other include lines they don't say, so this is reported too.
        case includeInsideCodeFence
        /// An include line inside a `<pre>`, `<script>`, `<style>` or `<textarea>` block,
        /// or below an HTML comment that never closes (documented for skill lines).
        case includeInsideHTMLBlock
        /// An included `SKILL.md`, or a folder in its path, is a symbolic link.
        case skillIsSymlink
        /// An included rules file beside `REVIEW.md` is a symbolic link. The docs only
        /// describe links for `REVIEW.md` and skill files; cautious reading.
        case includeIsSymlink
        /// A `REVIEW.md` is a symbolic link. The Code Review check run reports that a
        /// symlinked REVIEW.md wasn't applied (Claude Code changelog, 2.1.285). For a
        /// subdirectory file this is a cautious reading.
        case reviewFileIsSymlink
        /// An included `SKILL.md` over 30,000 bytes.
        case skillTooLarge
        /// An `@` line inside an included file or a subdirectory `REVIEW.md`:
        /// includes are one level deep.
        case nestedInclude
        /// A subdirectory `REVIEW.md` under a folder Code Review skips
        /// (`Tests`, `Example`, `Pods`, `Carthage`, `__Snapshots__` and others).
        case subdirectoryFileIgnored
        /// Subdirectory `REVIEW.md` files over 150,000 bytes in total. The docs count
        /// only the files a pull request touches; this checks the worst case.
        case subdirectoryFilesOverByteBudget
        /// A rule that leans on a word like "clean" or "properly".
        case vagueRule
        /// A rule that names no path, type or symbol in backticks.
        case unscopedRule
        /// An include line under a heading like "Do not report". Code Review puts the
        /// file's contents in place of the line, so its rules land in that section.
        case includeUnderExclusionHeading

        public var severity: Severity {
            switch self {
            case .vagueRule, .unscopedRule, .includeUnderExclusionHeading: .advisory
            default: .blocking
            }
        }

        /// The usual origin of this code. A `Finding` can override it with
        /// `.cautiousReading`: fence and HTML-block findings on non-skill include lines,
        /// a symlinked subdirectory `REVIEW.md`, a `tooManyIncludes` reached only
        /// because slots were counted under a cautious reading, and an
        /// `includeOverByteBudget` or `tooManyLinks` caused only by a repeated include line,
        /// a subdirectory `tooManyLinks` reached only because web, mailto and `#` links
        /// were counted, and a `nestedInclude` for a skill line.
        public var origin: Origin {
            switch self {
            case .vagueRule, .unscopedRule, .includeUnderExclusionHeading: .houseConvention
            case .rootTooLarge, .includeIsSymlink, .subdirectoryFilesOverByteBudget: .cautiousReading
            default: .documentedLimit
            }
        }
    }

    public let code: Code
    /// Repository-relative path of the file the finding is about.
    public let path: String
    /// 1-based line number, when the finding points at one line.
    public let line: Int?
    public let message: String

    /// Where the rule behind this finding comes from.
    public let origin: Origin
    public var severity: Severity { code.severity }

    public init(code: Code, path: String, line: Int?, message: String, origin: Origin? = nil) {
        self.code = code
        self.path = path
        self.line = line
        self.message = message
        self.origin = origin ?? code.origin
    }
}
