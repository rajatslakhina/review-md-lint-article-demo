import Foundation

/// The files the linter looks at, keyed by repository-relative path with `/` separators:
/// `REVIEW.md`, the files it includes (`review-ui.md`,
/// `.claude/skills/api-review/SKILL.md`) and any subdirectory `REVIEW.md`
/// (`Sources/Payments/REVIEW.md`). Paths are matched exactly, including case,
/// as Code Review matches include names.
public struct RepositorySnapshot: Sendable, Equatable {
    public let files: [String: String]
    /// Paths of `REVIEW.md` files and included files where the file or a folder in its
    /// path is a symbolic link. `RepositorySnapshot(directory:)` fills this in.
    public let symlinkedPaths: Set<String>

    public init(files: [String: String], symlinkedPaths: Set<String> = []) {
        self.files = files
        self.symlinkedPaths = symlinkedPaths
    }
}

/// What the linter found, plus the budget numbers it computed on the way.
public struct LintReport: Sendable, Equatable {
    /// Sorted: blocking first, then by path, line and code.
    public let findings: [Finding]
    /// Counted Markdown links across the root file and the includes that fit.
    public let countedLinks: Int
    /// Include slots requested, out of eight: each distinct root file once and every skill
    /// line, including lines past the eighth and (a cautious reading) includes that take a
    /// slot but aren't applied: skill lines that are missing, in a code fence or HTML
    /// block, symbolic links or too large; symlinked root includes; and any file skipped
    /// for the byte budget. Above 8 means a
    /// `tooManyIncludes` finding.
    public let includeSlotsUsed: Int
    /// Bytes of the root file plus the includes that fit, out of 150,000. A repeated
    /// include line counts its file again.
    public let combinedBytes: Int
    /// Includes that fit every limit, in the order they first appear, each listed once.
    public let appliedIncludes: [String]

    public var blocking: [Finding] { findings.filter { $0.severity == .blocking } }
    public var advisory: [Finding] { findings.filter { $0.severity == .advisory } }
    /// True when no limit the linter checks would skip anything. Advisory findings don't
    /// count. This assumes `REVIEW.md` is read from a protected branch (severity changes
    /// and exclusions only from a protected default branch): the linter can't see branch
    /// protection.
    public var passes: Bool { blocking.isEmpty }
}

/// Checks a repository's `REVIEW.md` files against the limits Anthropic documents on
/// Customize Code Review (https://code.claude.com/docs/en/code-review-customize) and
/// the Claude Code changelog and troubleshooting pages, plus three house conventions
/// (`vagueRule`, `unscopedRule`, `includeUnderExclusionHeading`).
///
/// The linter reads text only. It can't see your GitHub settings, so it can't tell
/// whether your default branch is protected, and it doesn't run a review.
public struct ReviewMDLinter: Sendable {
    public static let rootPath = "REVIEW.md"
    public static let maxCountedLinks = 64
    public static let maxIncludes = 8
    /// The root file and its includes must stay under this many bytes combined. The docs
    /// separately ask to keep the subdirectory files a pull request touches within the
    /// same number of bytes in total.
    public static let combinedByteLimit = 150_000
    public static let maxSkillBytes = 30_000

    /// Folder names (matched whole, ignoring case, at any depth) whose `REVIEW.md`
    /// Code Review skips, as listed in the docs.
    public static let ignoredDirectoryNames: Set<String> = [
        "test", "tests", "__tests__", "testdata", "fixtures", "__fixtures__", "golden",
        "corpus", "snapshots", "__snapshots__",
        "example", "examples", "sample", "samples", "demo", "demos",
        "generated",
        "vendor", "third_party", "third-party", "thirdparty", "node_modules",
        "bower_components", "external", "extern", "deps", "godeps", "pods", "carthage",
        "site-packages", "contrib"
    ]

    /// Words that make a rule a matter of taste rather than something a reviewer can
    /// check against a diff. Matched as whole words, ignoring case and code spans.
    public static let defaultVagueTerms: [String] = [
        "clean", "cleanly", "properly", "proper", "appropriate", "appropriately",
        "best practice", "best practices", "good", "nice", "readable", "reasonable",
        "where possible", "when possible", "as needed", "elegant", "idiomatic"
    ]

    /// The word list this linter uses for `vagueRule`.
    public let vagueTerms: [String]

    public init(vagueTerms: [String] = ReviewMDLinter.defaultVagueTerms) {
        // Normalize terms the same way rule text is normalized in `vagueTerm(in:)`, so
        // "best-practice" or "as  needed" can still match.
        self.vagueTerms = vagueTerms.map(Self.normalized).filter { !$0.isEmpty }
    }

    public func lint(_ snapshot: RepositorySnapshot) -> LintReport {
        // A UTF-8 byte-order mark would hide an `@` line or heading on line 1.
        let repo = RepositorySnapshot(
            files: snapshot.files.mapValues { $0.hasPrefix("\u{FEFF}") ? String($0.dropFirst()) : $0 },
            symlinkedPaths: snapshot.symlinkedPaths)
        var findings: [Finding] = []
        var applied: [String] = []
        var slots = 0
        var combined = 0
        var links = 0

        if let root = repo.files[Self.rootPath] {
            if repo.symlinkedPaths.contains(Self.rootPath) {
                findings.append(Self.symlinkFinding(Self.rootPath))
            }
            findings += Self.exclusionHeadingFindings(in: root)
            combined = root.utf8.count
            links = Markdown.countedLinkTargets(in: root).count
            if combined >= Self.combinedByteLimit {
                findings.append(Finding(
                    code: .rootTooLarge, path: Self.rootPath, line: nil,
                    message: "REVIEW.md alone is \(combined) bytes. The docs say to keep it and its includes under \(Self.combinedByteLimit) bytes combined. Shorten REVIEW.md; included files count toward the same \(Self.combinedByteLimit)-byte total, so moving rules into them won't help."))
            }
            findings += ruleFindings(in: root, path: Self.rootPath)

            var seenRootIncludes = Set<String>()
            // Root files skipped by a limit stay skipped when their line repeats.
            var skippedRootIncludes = Set<String>()
            // Counts includes that aren't applied but took a slot under a cautious
            // reading (a missing, fenced, HTML-blocked, symlinked or too-large skill line; a
            // symlinked root include; any file skipped for the byte budget), so a later
            // tooManyIncludes that only those slots caused is labelled cautious.
            var cautiousSlots = 0
            // Links added by repeated include lines (a cautious reading: a repeat is
            // assumed to paste the file again).
            var cautiousLinks = 0
            for include in Self.includeLines(in: root) {
                let isSkill = include.isSkill
                switch include.kind {
                case .hasSpace:
                    findings.append(Finding(
                        code: .includeHasSpace, path: Self.rootPath, line: include.line,
                        message: isSkill || include.target.hasPrefix(".claude/skills/")
                            ? "`@\(include.target)` has a space in its path, so it stays as plain text. Rename the skill folder without spaces."
                            : "`@\(include.target)` has a space in its name, so it stays as plain text. Rename the file without spaces."))
                case .notAlone:
                    findings.append(Finding(
                        code: .includeNotAlone, path: Self.rootPath, line: include.line,
                        message: "`@\(include.target)` shares its line with other text, so it stays as plain text. Put it on a line of its own, with no list, quote, heading or emphasis marker."))
                case .notAtRoot:
                    findings.append(Finding(
                        code: .includeNotAtRoot, path: Self.rootPath, line: include.line,
                        message: Self.isRelativeSpelling(include.target)
                            ? "`@\(include.target)` isn't a bare file name, so it stays as plain text. Write `@\(include.target.split(separator: "/").last ?? "")` and keep the file beside REVIEW.md."
                            : include.target.hasPrefix(".claude/skills/")
                                ? "`@\(include.target)` isn't a skill path Code Review includes: write `.claude/skills/<folder>/SKILL.md`, with the folder directly under `skills/` and the file named exactly `SKILL.md`."
                                : "`@\(include.target)` points into a subdirectory, so it stays as plain text. Move the file beside REVIEW.md."))
                case .inCodeFence:
                    // The docs say a skill line skipped for the Blocks rule is still
                    // counted; cautiously, it also uses one of the eight slots.
                    if isSkill {
                        slots += 1
                        cautiousSlots += 1
                    }
                    findings.append(Finding(
                        code: .includeInsideCodeFence, path: Self.rootPath, line: include.line,
                        message: isSkill
                            ? "The skill line `@\(include.target)` is inside a code fence, so it isn't included. Move it out of the fence."
                            : "`@\(include.target)` is inside a code fence. The docs don't say whether that line is included; move it out of the fence, or drop the `@` if it's an example.",
                        origin: isSkill ? nil : .cautiousReading))
                case .inHTMLBlock:
                    if isSkill {
                        slots += 1
                        cautiousSlots += 1
                    }
                    findings.append(Finding(
                        code: .includeInsideHTMLBlock, path: Self.rootPath, line: include.line,
                        message: isSkill
                            ? "The skill line `@\(include.target)` is inside a <pre>, <script>, <style> or <textarea> block, or below an HTML comment that never closes, so it's skipped. Close the block above it."
                            : "`@\(include.target)` is inside a <pre>, <script>, <style> or <textarea> block, or below an HTML comment that never closes. The docs only describe skill lines here; move the line out of the block to be safe.",
                        origin: isSkill ? nil : .cautiousReading))
                case .rootFile, .skill:
                    // The docs say an included file's contents replace its `@` line and
                    // are silent on repeats, so a repeated line is assumed to paste the
                    // file again: its bytes and links count every time (cautious).
                    let isRepeat = isSkill
                        ? applied.contains(include.target)
                        : seenRootIncludes.contains(include.target)
                    if !isSkill { seenRootIncludes.insert(include.target) }
                    if !isSkill && isRepeat && skippedRootIncludes.contains(include.target) { continue }
                    guard let content = repo.files[include.target] else {
                        if isRepeat && !isSkill { continue }
                        // Cautious reading: the docs say such a skill line is "skipped and
                        // counted"; the linter assumes it also uses one of the eight.
                        if isSkill {
                            slots += 1
                            cautiousSlots += 1
                        }
                        findings.append(Finding(
                            code: .includeMissing, path: Self.rootPath, line: include.line,
                            message: isSkill
                                ? "`@\(include.target)` matches no file, so the review skips it. Fix the path, including case, or commit the skill."
                                : "`@\(include.target)` matches no file beside REVIEW.md (names are case-sensitive), so it stays as plain text. Fix the name to match the file exactly, or add the file."))
                        continue
                    }
                    // "include at most eight different files"; "The skill file counts
                    // toward the limits of eight files and 150,000 bytes", and a repeated
                    // skill line "counts again toward the eight". So: every skill line
                    // and each different root file uses one of eight shared slots.
                    if isSkill || !isRepeat {
                        slots += 1
                        if slots > Self.maxIncludes {
                            findings.append(Finding(
                                code: .tooManyIncludes, path: Self.rootPath, line: include.line,
                                message: "`@\(include.target)` is include number \(slots); only \(Self.maxIncludes) are applied. Merge rule files.",
                                // Cautious only when this line would fit without the cautiously counted slots.
                                origin: slots - cautiousSlots <= Self.maxIncludes ? .cautiousReading : nil))
                            if !isSkill { skippedRootIncludes.insert(include.target) }
                            continue
                        }
                    }
                    if !isSkill, repo.symlinkedPaths.contains(include.target) {
                        cautiousSlots += 1
                        if !isRepeat {
                            findings.append(Finding(
                                code: .includeIsSymlink, path: Self.rootPath, line: include.line,
                                message: "`\(include.target)` is a symbolic link. The docs only describe links for REVIEW.md and skill files, so commit a copy to be safe.",
                                origin: .cautiousReading))
                        }
                        skippedRootIncludes.insert(include.target)
                        continue
                    }
                    if isSkill, repo.symlinkedPaths.contains(include.target) {
                        cautiousSlots += 1
                        findings.append(Finding(
                            code: .skillIsSymlink, path: Self.rootPath, line: include.line,
                            message: "`\(include.target)` or a folder in its path is a symbolic link, so the review skips it. Commit a copy instead."))
                        continue
                    }
                    let bytes = content.utf8.count
                    if isSkill, bytes > Self.maxSkillBytes {
                        cautiousSlots += 1
                        findings.append(Finding(
                            code: .skillTooLarge, path: Self.rootPath, line: include.line,
                            message: "`\(include.target)` is \(bytes) bytes; skill files over \(Self.maxSkillBytes) bytes are skipped. Trim it, or copy the parts reviews need into a file beside REVIEW.md."))
                        continue
                    }
                    if combined + bytes >= Self.combinedByteLimit {
                        findings.append(Finding(
                            code: .includeOverByteBudget, path: Self.rootPath, line: include.line,
                            message: "`\(include.target)` (\(bytes) bytes) would take the total to \(combined + bytes) bytes, reaching the \(Self.combinedByteLimit)-byte limit, so it is skipped whole. Shorten the rule files or merge them.",
                            origin: isRepeat ? .cautiousReading : nil))
                        // The docs don't say whether a file skipped for size keeps its slot;
                        // assume it does (cautious). A repeat used no slot of its own.
                        if isSkill || !isRepeat { cautiousSlots += 1 }
                        if !isSkill { skippedRootIncludes.insert(include.target) }
                        continue
                    }
                    combined += bytes
                    if !applied.contains(include.target) { applied.append(include.target) }
                    if !isSkill {
                        let added = Markdown.countedLinkTargets(in: content).count
                        links += added
                        if isRepeat { cautiousLinks += added }
                        if !isRepeat {
                            findings += nestedIncludeFindings(in: content, path: include.target, context: "an included file")
                            findings += ruleFindings(in: content, path: include.target)
                        }
                    }
                }
            }

            if links > Self.maxCountedLinks {
                findings.append(Finding(
                    code: .tooManyLinks, path: Self.rootPath, line: nil,
                    message: "\(links) counted links across REVIEW.md and its includes; past \(Self.maxCountedLinks) the review skips the whole root REVIEW.md. Cut links to \(Self.maxCountedLinks) or fewer, or write repository paths as plain text; http, https, mailto and # links don't count.",
                    origin: links - cautiousLinks <= Self.maxCountedLinks ? .cautiousReading : nil))
            }
        }

        var subdirectoryBytes = 0
        for path in repo.files.keys.sorted() where Self.isSubdirectoryReviewFile(path) {
            if let folder = Self.ignoredFolder(in: path) {
                findings.append(Finding(
                    code: .subdirectoryFileIgnored, path: path, line: nil,
                    message: "Code Review skips REVIEW.md files under a folder named `\(folder)`. Put these rules in the root REVIEW.md (exclusions and severity changes count only there) or a parent folder's REVIEW.md."))
                continue
            }
            if repo.symlinkedPaths.contains(path) {
                findings.append(Self.symlinkFinding(path, origin: .cautiousReading))
                continue
            }
            let content = repo.files[path] ?? ""
            subdirectoryBytes += content.utf8.count
            // The docs exempt web, mailto and # links only for the root file and its
            // includes; for a subdirectory file the cautious reading counts every link.
            let allLinks = Markdown.linkTargets(in: content).count
            let countedLinks = Markdown.countedLinkTargets(in: content).count
            if allLinks > Self.maxCountedLinks {
                findings.append(Finding(
                    code: .tooManyLinks, path: path, line: nil,
                    message: "\(allLinks) Markdown links in `\(path)` (\(countedLinks) not counting web, mailto and # links); the troubleshooting docs list more than \(Self.maxCountedLinks) links as a reason a subdirectory REVIEW.md is skipped, and they exempt web links only for the root file and its includes. Cut links to \(Self.maxCountedLinks) or fewer, or write repository paths as plain text.",
                    origin: countedLinks > Self.maxCountedLinks ? nil : .cautiousReading))
            }
            findings += nestedIncludeFindings(in: content, path: path, context: "a subdirectory REVIEW.md")
            findings += ruleFindings(in: content, path: path)
        }
        // The docs count only the subdirectory files a pull request touches. The linter
        // can't know which those are, so it checks the worst case: a PR touching all.
        if subdirectoryBytes > Self.combinedByteLimit {
            findings.append(Finding(
                code: .subdirectoryFilesOverByteBudget, path: "*/REVIEW.md", line: nil,
                message: "Subdirectory REVIEW.md files total \(subdirectoryBytes) bytes. The docs say to keep the ones a pull request touches within \(Self.combinedByteLimit) bytes in total; a PR touching many folders may lose some. Shorten them."))
        }

        findings.sort { lhs, rhs in
            if lhs.severity != rhs.severity { return lhs.severity < rhs.severity }
            if lhs.path != rhs.path { return lhs.path < rhs.path }
            if (lhs.line ?? 0) != (rhs.line ?? 0) { return (lhs.line ?? 0) < (rhs.line ?? 0) }
            return lhs.code.rawValue < rhs.code.rawValue
        }
        return LintReport(
            findings: findings, countedLinks: links, includeSlotsUsed: slots,
            combinedBytes: combined, appliedIncludes: applied)
    }

    // MARK: - Include lines

    struct IncludeLine: Equatable {
        enum Kind: Equatable { case rootFile, skill, notAtRoot, hasSpace, notAlone, inCodeFence, inHTMLBlock }
        let line: Int
        let target: String
        let kind: Kind
        var isSkill: Bool { ReviewMDLinter.isSkillPath(target) }
    }

    /// Include candidates: lines whose `@` name is a relative file path (segments of
    /// letters, digits, `.`, `_`, `-`, `+`, `~`, ending in an extension). A line with
    /// only that name gets a kind by location: root file, skill, subdirectory path, code
    /// fence, or `<pre>`, `<script>`, `<style>` or `<textarea>` block (or below an HTML
    /// comment that never closes). A name with a space that ends in `.md` is
    /// `.hasSpace`. A `.md` or `/` path sharing its line with a list, quote, heading or
    /// emphasis marker, other words or trailing punctuation is `.notAlone`. `@alice`,
    /// `@MainActor`, `@Environment(\.dismiss)` and `@alice.smith please check` are
    /// ordinary text. Lines inside an HTML comment that closes are commented out.
    static func includeLines(in text: String) -> [IncludeLine] {
        var result: [IncludeLine] = []
        var openBlock: (closer: String, isComment: Bool)?
        var insideOpenComment: [IncludeLine] = []
        for line in Markdown.lines(text) {
            if !line.inCodeFence {
                let lower = Markdown.withoutCodeSpans(line.text).lowercased()
                if let block = openBlock {
                    if let close = lower.range(of: block.closer) {
                        openBlock = nil
                        insideOpenComment.removeAll()
                        // The same line may open a new comment after closing the block.
                        let rest = lower[close.upperBound...]
                        if let reopen = rest.range(of: "<!--", options: .backwards),
                           !rest[reopen.upperBound...].contains("-->") {
                            openBlock = ("-->", true)
                        }
                        continue
                    }
                    if let candidate = includeCandidate(line, kindIfPlain: .inHTMLBlock) {
                        if block.isComment {
                            insideOpenComment.append(candidate)
                        } else {
                            result.append(candidate)
                        }
                    }
                    continue
                }
                if let closer = unclosedHTMLBlock(in: lower) {
                    openBlock = (closer, closer == "-->")
                    continue
                }
            }
            if let candidate = includeCandidate(line, kindIfPlain: nil) {
                result.append(candidate)
            }
        }
        // An HTML comment that never closes swallows every line below it.
        if openBlock?.isComment == true { result += insideOpenComment }
        return result
    }

    /// The include line on this line, if any. `kindIfPlain` overrides the kind of a
    /// well-formed include (used for lines inside an HTML block).
    private static func includeCandidate(_ line: MarkdownLine, kindIfPlain: IncludeLine.Kind?) -> IncludeLine? {
        let trimmed = line.text.trimmingCharacters(in: .whitespaces)
        // An include written as a list item (`- @rules.md`) has other text on its line.
        var body = trimmed
        var isBullet = false
        if let bullet = Markdown.bulletText(line.text), bullet.hasPrefix("@") {
            if line.inCodeFence || kindIfPlain != nil { return nil }
            body = bullet.trimmingCharacters(in: .whitespaces)
            isBullet = true
        }
        if !isBullet, !body.hasPrefix("@") {
            // `> @rules.md`, `# @rules.md` and `**@rules.md**` aren't "only `@` and the
            // file name" either: Code Review leaves them as plain text.
            // So is a line that starts with a closed HTML comment: `<!-- UI --> @rules.md`.
            var rest = Substring(body)
            while rest.hasPrefix("<!--"), let end = rest.range(of: "-->") {
                rest = rest[end.upperBound...].drop(while: { $0 == " " || $0 == "\t" })
            }
            let unwrapped = String(rest.drop(while: { ">#*_ \t".contains($0) }))
            guard unwrapped.hasPrefix("@"), unwrapped.count > 1 else { return nil }
            let token = String(unwrapped.dropFirst().prefix(while: { !$0.isWhitespace }))
            guard looksLikeIncludeSharingALine(token), !line.inCodeFence, kindIfPlain == nil else { return nil }
            return IncludeLine(line: line.number, target: trimmingTrailingPunctuation(token), kind: .notAlone)
        }
        guard body.hasPrefix("@"), body.count > 1 else { return nil }
        let target = String(body.dropFirst())
        let kind: IncludeLine.Kind
        if isBullet || target.contains(where: \.isWhitespace) {
            let firstToken = String(target.prefix(while: { !$0.isWhitespace }))
            if looksLikeIncludeSharingALine(firstToken) && (isBullet || !target.lowercased().hasSuffix(".md") || firstToken.lowercased().hasSuffix(".md")) {
                // "with only `@` and the file name on it": anything else on the line
                // leaves it as plain text.
                if line.inCodeFence { return IncludeLine(line: line.number, target: target, kind: .inCodeFence) }
                if let override = kindIfPlain { return IncludeLine(line: line.number, target: target, kind: override) }
                return IncludeLine(line: line.number, target: trimmingTrailingPunctuation(firstToken), kind: .notAlone)
            }
            guard !isBullet, target.lowercased().hasSuffix(".md") else { return nil }
            // A file name with a space has a word or two before `.md`; a longer line
            // that happens to end in `.md` ("@ios-leads approve any change to REVIEW.md")
            // is prose. Skill paths keep their own check.
            let words = target.split(whereSeparator: \.isWhitespace).count
            guard words <= 3 || target.hasPrefix(".claude/skills/") else { return nil }
            kind = kindIfPlain ?? (line.inCodeFence ? .inCodeFence : .hasSpace)
        } else {
            // `@/rules.md` and `@../rules.md` read as paths, not bare names.
            let pathPart = target.hasPrefix("/") ? String(target.drop(while: { $0 == "/" })) : target
            guard looksLikeFileName(pathPart) else {
                // `@review-ui.md.` alone on a line: the name matches no file, so Code
                // Review keeps the line as plain text, and the check run says nothing.
                let core = trimmingTrailingPunctuation(target)
                guard core != target, looksLikeIncludeSharingALine(core),
                      kindIfPlain == nil, !line.inCodeFence else { return nil }
                return IncludeLine(line: line.number, target: core, kind: .notAlone)
            }
            if let override = kindIfPlain {
                kind = override
            } else if line.inCodeFence {
                kind = .inCodeFence
            } else if isSkillPath(target) {
                kind = .skill
            } else if target.contains("/") {
                kind = .notAtRoot
            } else {
                kind = .rootFile
            }
        }
        return IncludeLine(line: line.number, target: target, kind: kind)
    }

    /// True for a relative file path such as `rules.md` or `.claude/skills/api/SKILL.md`:
    /// path segments of letters (any script), digits, `.`, `_`, `-`, `+` and `~`, ending
    /// in an extension.
    /// `@Environment(\.dismiss)`, `@AppStorage("a.b")` and `@Query(sort: \.date)` fail it.
    static func looksLikeFileName(_ token: String) -> Bool {
        let allowed: (Character) -> Bool = { $0.isLetter || $0.isNumber || "._-+~".contains($0) }
        let segments = token.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.isEmpty, segments.allSatisfy({ !$0.isEmpty && $0.allSatisfy(allowed) }),
              let last = segments.last, let dot = last.lastIndex(of: ".") else { return false }
        let ext = last[last.index(after: dot)...]
        return !ext.isEmpty && ext.allSatisfy { $0.isLetter || $0.isNumber }
    }

    /// True for the first word of a line that reads as an include sharing its line with
    /// other text: a file name (trailing punctuation aside) that ends in `.md` or holds
    /// a `/`. `@alice.smith please check` is a mention, so it stays a rule.
    static func looksLikeIncludeSharingALine(_ token: String) -> Bool {
        let core = trimmingTrailingPunctuation(token)
        return looksLikeFileName(core) && (core.lowercased().hasSuffix(".md") || core.contains("/"))
    }

    static func trimmingTrailingPunctuation(_ token: String) -> String {
        var core = Substring(token)
        while let last = core.last, ",;:!?).*_".contains(last) { core = core.dropLast() }
        return String(core)
    }

    /// True for `./rules.md`, `/rules.md` or a path with a `..` segment: spellings of a
    /// file that aren't a bare name.
    static func isRelativeSpelling(_ target: String) -> Bool {
        target.hasPrefix("./") || target.hasPrefix("/")
            || target.split(separator: "/").contains("..")
    }

    /// True for a list item that starts with an `@name.ext` include written as a bullet.
    static func isBulletedInclude(_ rule: String) -> Bool {
        guard rule.hasPrefix("@") else { return false }
        return looksLikeIncludeSharingALine(String(rule.dropFirst().prefix(while: { !$0.isWhitespace })))
    }

    /// If the line opens an HTML comment or a `<pre>`, `<script>`, `<style>` or
    /// `<textarea>` block without closing it, the text that closes it. The caller strips
    /// code spans first, so `` `<script>` `` in a rule doesn't open a block.
    static func unclosedHTMLBlock(in lowercasedLine: String) -> String? {
        if let open = lowercasedLine.range(of: "<!--", options: .backwards),
           !lowercasedLine[open.upperBound...].contains("-->") {
            return "-->"
        }
        // A tag opens a block only at the start of a line (up to three spaces in), as
        // in CommonMark, so "never use <script> tags" in prose doesn't open one.
        let start = lowercasedLine.drop(while: { $0 == " " })
        guard lowercasedLine.count - start.count <= 3 else { return nil }
        for tag in ["pre", "script", "style", "textarea"] where start.hasPrefix("<\(tag)") {
            guard let open = lowercasedLine.range(of: "<\(tag)", options: .backwards) else { continue }
            let after = lowercasedLine[open.upperBound...]
            // CommonMark: the tag name ends with `>`, whitespace or the end of the line.
            guard after.first.map({ $0 == ">" || $0.isWhitespace }) ?? true else { continue }
            if !after.contains("</\(tag)") { return "</\(tag)" }
        }
        return nil
    }

    /// `.claude/skills/<folder>/SKILL.md`, with the folder directly under `skills/`.
    static func isSkillPath(_ target: String) -> Bool {
        let parts = target.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == ".claude" && parts[1] == "skills"
            && !parts[2].isEmpty && parts[2] != "." && parts[2] != ".."
            && !parts[2].contains(where: \.isWhitespace)
            && parts[3] == "SKILL.md"
    }

    private func nestedIncludeFindings(in text: String, path: String, context: String) -> [Finding] {
        Self.includeLines(in: text)
            .filter { $0.kind != .inCodeFence && $0.kind != .inHTMLBlock }
            .map { include in
                // The docs say only that skill files "differ" here, so a skill line is
                // reported as a cautious reading.
                Finding(
                    code: .nestedInclude, path: path, line: include.line,
                    message: "`@\(include.target)` is in \(context), and includes are one level deep, so it stays as plain text. List it in the root REVIEW.md.",
                    origin: include.kind == .skill ? .cautiousReading : nil)
            }
    }

    /// The changelog describes a symlinked root REVIEW.md; for a subdirectory file the
    /// caller passes `.cautiousReading`.
    static func symlinkFinding(_ path: String, origin: Origin? = nil) -> Finding {
        Finding(
            code: .reviewFileIsSymlink, path: path, line: nil,
            message: "`\(path)` is a symbolic link; the Code Review check run reports that a symlinked REVIEW.md wasn't applied. Commit the file itself.",
            origin: origin)
    }

    /// Heading openings that mark a section of things not to flag.
    static let exclusionHeadingWords = [
        "do not report", "don't report", "dont report", "do not flag", "don't flag",
        "never report", "out of scope", "skip", "skipped", "ignore", "exclude",
        "excluded", "exclusion", "exclusions"
    ]

    /// Include lines whose nearest heading above is an exclusion section.
    static func exclusionHeadingFindings(in root: String) -> [Finding] {
        var heading = ""
        var result: [Finding] = []
        let includes = Dictionary(
            includeLines(in: root).filter { $0.kind == .rootFile || $0.kind == .skill }.map { ($0.line, $0) },
            uniquingKeysWith: { first, _ in first })
        for line in Markdown.lines(root) where !line.inCodeFence {
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            // A heading inside an HTML comment or block is not a heading.
            if trimmed.hasPrefix("#"), !line.inHTMLBlock {
                // Curly apostrophes (pasted from Notion or Docs) match straight ones.
                heading = trimmed.drop(while: { $0 == "#" || $0 == " " }).lowercased()
                    .replacingOccurrences(of: "\u{2019}", with: "'")
                continue
            }
            guard let include = includes[line.number],
                  let word = exclusionHeadingWords.first(where: { Self.startsWithWord(heading, $0) }) else { continue }
            result.append(Finding(
                code: .includeUnderExclusionHeading, path: rootPath, line: line.number,
                message: "`@\(include.target)` sits under a heading with \"\(word)\", and its contents replace the line, so its rules read as things not to report. Move it under the section it belongs to."))
        }
        return result
    }

    /// True when `text` starts with `word` followed by the end or a non-letter, so
    /// "skip" matches "Skip" and "Skip these" but not "Skipping tests".
    static func startsWithWord(_ text: String, _ word: String) -> Bool {
        guard text.hasPrefix(word) else { return false }
        return text.dropFirst(word.count).first.map { !$0.isLetter } ?? true
    }

    // MARK: - Subdirectory files

    static func isSubdirectoryReviewFile(_ path: String) -> Bool {
        path != rootPath && path.hasSuffix("/" + rootPath)
    }

    /// The first folder in the path whose name Code Review skips, if any.
    static func ignoredFolder(in path: String) -> String? {
        path.split(separator: "/").dropLast()
            .first { ignoredDirectoryNames.contains($0.lowercased()) }
            .map(String.init)
    }

    // MARK: - House conventions

    /// One advisory finding at most per list item: vague beats unscoped.
    private func ruleFindings(in text: String, path: String) -> [Finding] {
        Markdown.lines(text).compactMap { line in
            guard !line.inCodeFence, let rule = Markdown.bulletText(line.text),
                  !Self.isBulletedInclude(rule) else { return nil }
            if let term = vagueTerm(in: rule) {
                return Finding(
                    code: .vagueRule, path: path, line: line.number,
                    message: "\"\(term)\" is taste, not a check. Say what a violating diff looks like.")
            }
            if !Markdown.hasCodeSpan(rule) {
                return Finding(
                    code: .unscopedRule, path: path, line: line.number,
                    message: "Name the path, type or symbol in backticks so the rule can be checked against a diff.")
            }
            return nil
        }
    }

    func vagueTerm(in rule: String) -> String? {
        let padded = " " + Self.normalized(Markdown.withoutCodeSpans(rule)) + " "
        return vagueTerms.first { padded.contains(" \($0) ") }
    }

    /// Lowercased letters and digits, with every run of anything else as one space.
    static func normalized(_ text: String) -> String {
        String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " })
            .split(separator: " ").joined(separator: " ")
    }
}
