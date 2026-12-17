import Testing
@testable import ReviewMDLint

/// Tests for the documented limits (Customize Code Review, the troubleshooting page and
/// the changelog), each at its boundary, and for the cautious readings the README lists.
@Suite("Documented limits")
struct DocumentedLimitTests {
    let linter = ReviewMDLinter()

    private func lint(_ files: [String: String]) -> LintReport {
        linter.lint(RepositorySnapshot(files: files))
    }

    private func lint(_ snapshot: RepositorySnapshot) -> LintReport {
        linter.lint(snapshot)
    }

    private func codes(_ report: LintReport) -> [Finding.Code] {
        report.findings.map(\.code)
    }

    private func links(_ count: Int, scheme: String = "") -> String {
        (0..<count).map { "See [rule \($0)](\(scheme)docs/rule-\($0).md) for `x`." }
            .joined(separator: "\n")
    }

    // MARK: Links

    @Test func sixtyFourLinksPass() {
        let report = lint(["REVIEW.md": links(64)])
        #expect(report.countedLinks == 64)
        #expect(report.passes)
    }

    @Test func sixtyFiveLinksSkipTheWholeRootFile() {
        let report = lint(["REVIEW.md": links(65)])
        #expect(report.countedLinks == 65)
        #expect(codes(report) == [.tooManyLinks])
        #expect(!report.passes)
    }

    @Test func webMailAndAnchorLinksAreNotCounted() {
        let text = [
            links(30, scheme: "https://example.com/"),
            links(30, scheme: "HTTP://example.com/"),
            (0..<30).map { "[a](mailto:dev\($0)@example.com) [b](#rule-\($0))" }.joined(separator: "\n"),
            links(64)
        ].joined(separator: "\n")
        let report = lint(["REVIEW.md": text])
        #expect(report.countedLinks == 64)
        #expect(report.passes)
    }

    @Test func linkFormsThatAreEasyToMissAreCounted() {
        let text = """
        [x]( a.md) and [y](<b c.md>)
        [link text that wraps
        onto a second line](c.md)
        [empty]()
        """
        #expect(lint(["REVIEW.md": text]).countedLinks == 4)
    }

    @Test func referenceUsagesAndLinksOnDefinitionLinesAreCounted() {
        let text = """
        See [the ADR][adr] and [the RFC][rfc].
        [^1]: Background in [ADR 12](docs/adr-12.md).
        """
        // Two `][` usages, the footnote definition, and the inline link after it.
        #expect(lint(["REVIEW.md": text]).countedLinks == 4)
    }

    @Test func linksInsideCodeFencesAreCounted() {
        let text = "```markdown\n[a](a.md)\n[b](b.md)\n```"
        #expect(lint(["REVIEW.md": text]).countedLinks == 2)
    }

    @Test func aSpacedIncludeInsideACodeFenceIsAFenceFinding() {
        let report = lint(["REVIEW.md": "```\n@my rules.md\n```"])
        #expect(codes(report) == [.includeInsideCodeFence])
        #expect(report.findings.first?.origin == .cautiousReading)
    }

    @Test func findingsOnTheSameLineSortByCode() {
        let report = lint(RepositorySnapshot(
            files: ["REVIEW.md": String(repeating: "[x](a.md)\n", count: 15_000)],
            symlinkedPaths: ["REVIEW.md"]))
        #expect(codes(report) == [.reviewFileIsSymlink, .rootTooLarge, .tooManyLinks])
    }

    @Test func aLineStartingWithALinkIsNotADefinition() {
        #expect(lint(["REVIEW.md": "[a](a.md) [b](b.md) note]: x"]).countedLinks == 2)
    }

    @Test func overflowsCausedOnlyByRepeatsAreCautious() {
        let big = String(repeating: "x", count: 80_000)
        var files = ["REVIEW.md": "@big.md\n@big.md\n" + (1...8).map { "@r\($0).md" }.joined(separator: "\n"), "big.md": big]
        for index in 1...8 { files["r\(index).md"] = "- `x`" }
        let report = lint(files)
        #expect(report.findings.map(\.code) == [.includeOverByteBudget, .tooManyIncludes])
        #expect(report.findings.map(\.origin) == [.cautiousReading, .documentedLimit])

        let linky = (0..<40).map { "[l\($0)](docs/l\($0).md)" }.joined(separator: "\n")
        let linkReport = lint(["REVIEW.md": "@links.md\n@links.md", "links.md": linky])
        #expect(linkReport.countedLinks == 80)
        #expect(linkReport.findings.map(\.code) == [.tooManyLinks])
        #expect(linkReport.findings.first?.origin == .cautiousReading)
    }

    @Test func referenceDefinitionsAndImagesAreCounted() {
        let text = """
        [style]: docs/style.md
        ![diagram](docs/diagram.png)
        [x](a.md) and [y](b.md "title")
        """
        #expect(lint(["REVIEW.md": text]).countedLinks == 4)
    }

    @Test func eachSubdirectoryFileHasItsOwnLinkLimit() {
        let atLimit = lint(["Sources/Payments/REVIEW.md": links(64), "Sources/App/REVIEW.md": links(64)])
        #expect(atLimit.passes)
        let over = lint(["Sources/Payments/REVIEW.md": links(65)])
        #expect(codes(over) == [.tooManyLinks])
        #expect(over.findings.first?.path == "Sources/Payments/REVIEW.md")
    }

    @Test func aMissingSkillLineStillUsesASlot() {
        var files = ["REVIEW.md": "@.claude/skills/gone/SKILL.md\n" + (1...8).map { "@rules-\($0).md" }.joined(separator: "\n")]
        for index in 1...8 { files["rules-\(index).md"] = "- No `try!` in `Sources/`" }
        let report = lint(files)
        #expect(codes(report) == [.includeMissing, .tooManyIncludes])
        #expect(report.appliedIncludes.count == 7)
        #expect(report.findings.last?.origin == .cautiousReading)
    }

    @Test func htmlTagsInProseDoNotOpenABlock() {
        let report = lint(["REVIEW.md": "- Never use <script> tags in `Resources/Web/`\n@rules.md", "rules.md": "- `x`"])
        #expect(report.findings.isEmpty)
        #expect(report.appliedIncludes == ["rules.md"])
    }

    @Test func linksInIncludedFilesCountTowardTheSameLimit() {
        let report = lint([
            "REVIEW.md": links(40) + "\n@rules.md",
            "rules.md": links(25)
        ])
        #expect(report.countedLinks == 65)
        #expect(codes(report) == [.tooManyLinks])
    }

    @Test func linksInSkillFilesAreNotCounted() {
        let report = lint([
            "REVIEW.md": links(60) + "\n@.claude/skills/api-review/SKILL.md",
            ".claude/skills/api-review/SKILL.md": links(20)
        ])
        #expect(report.countedLinks == 60)
        #expect(report.passes)
    }

    // MARK: Include lines

    @Test func eightIncludesApplyAndTheNinthIsSkipped() {
        var files = ["REVIEW.md": (1...9).map { "@rules-\($0).md" }.joined(separator: "\n")]
        for index in 1...9 { files["rules-\(index).md"] = "- No `try!` in `Sources/`" }
        let report = lint(files)
        #expect(report.appliedIncludes == (1...8).map { "rules-\($0).md" })
        #expect(codes(report) == [.tooManyIncludes])
        #expect(report.findings.first?.line == 9)
        #expect(report.findings.first?.origin == .documentedLimit)
    }

    @Test func anOverflowThatWouldHappenAnywayIsDocumented() {
        var files = ["REVIEW.md": "@.claude/skills/gone/SKILL.md\n" + (1...9).map { "@rules-\($0).md" }.joined(separator: "\n")]
        for index in 1...9 { files["rules-\(index).md"] = "- No `try!` in `Sources/`" }
        let report = lint(files)
        let overflows = report.findings.filter { $0.code == .tooManyIncludes }
        #expect(overflows.map(\.origin) == [.cautiousReading, .documentedLimit])
    }

    @Test func aFencedSkillLineStillUsesASlot() {
        var files = ["REVIEW.md": "```\n@.claude/skills/x/SKILL.md\n```\n" + (1...8).map { "@rules-\($0).md" }.joined(separator: "\n")]
        for index in 1...8 { files["rules-\(index).md"] = "- No `try!` in `Sources/`" }
        files[".claude/skills/x/SKILL.md"] = "x"
        let report = lint(files)
        #expect(report.includeSlotsUsed == 9)
        #expect(codes(report) == [.includeInsideCodeFence, .tooManyIncludes])
        #expect(report.findings.last?.origin == .cautiousReading)
    }

    @Test func aRepeatOfASkippedNinthIncludeStaysSkipped() {
        var files = ["REVIEW.md": (1...9).map { "@rules-\($0).md" }.joined(separator: "\n") + "\n@rules-9.md"]
        for index in 1...9 { files["rules-\(index).md"] = "- No `try!` in `Sources/`" }
        let report = lint(files)
        #expect(report.appliedIncludes.count == 8)
        #expect(!report.appliedIncludes.contains("rules-9.md"))
        #expect(codes(report) == [.tooManyIncludes])
    }

    @Test func aSymlinkedRootIncludeIsACautiousFinding() {
        let report = lint(RepositorySnapshot(
            files: ["REVIEW.md": "@review-ui.md\n@review-ui.md", "review-ui.md": "- `x`"],
            symlinkedPaths: ["review-ui.md"]))
        #expect(codes(report) == [.includeIsSymlink])
        #expect(report.findings.first?.origin == .cautiousReading)
        #expect(report.appliedIncludes.isEmpty)
        #expect(report.includeSlotsUsed == 1)
    }

    @Test func aSymlinkedRootIncludeMakesALaterOverflowCautious() {
        var files = ["REVIEW.md": "@linked.md\n" + (1...8).map { "@r\($0).md" }.joined(separator: "\n"), "linked.md": "- `x`"]
        for index in 1...8 { files["r\(index).md"] = "- No `try!` in `Sources/`" }
        let report = lint(RepositorySnapshot(files: files, symlinkedPaths: ["linked.md"]))
        #expect(codes(report) == [.includeIsSymlink, .tooManyIncludes])
        #expect(report.findings.last?.origin == .cautiousReading)
    }

    @Test func aRepeatedRootIncludeUsesOneSlot() {
        let body = "- No `try!` in `Sources/` [ADR](docs/adr.md)"
        let report = lint(["REVIEW.md": "@rules.md\n@rules.md", "rules.md": body])
        #expect(report.includeSlotsUsed == 1)
        #expect(report.appliedIncludes == ["rules.md"])
        // Cautious: a repeated line is assumed to paste the file again.
        #expect(report.combinedBytes == "@rules.md\n@rules.md".utf8.count + 2 * body.utf8.count)
        #expect(report.countedLinks == 2)
        #expect(report.passes)
    }

    @Test func aRepeatedSkillLineUsesAnotherSlot() {
        let skill = ".claude/skills/api-review/SKILL.md"
        let root = Array(repeating: "@" + skill, count: 9).joined(separator: "\n")
        let body = "Check `Endpoint` types."
        let report = lint(["REVIEW.md": root, skill: body])
        #expect(report.includeSlotsUsed == 9)
        #expect(codes(report) == [.tooManyIncludes])
        // Eight lines fit; each repeat pastes the skill again, so its bytes count each time.
        #expect(report.combinedBytes == root.utf8.count + 8 * body.utf8.count)
        #expect(report.appliedIncludes == [skill])
    }

    @Test func includeIntoASubdirectoryStaysPlainText() {
        let report = lint([
            "REVIEW.md": "@docs/review-ui.md",
            "docs/review-ui.md": "- No `URLSession` in a `View`"
        ])
        #expect(codes(report) == [.includeNotAtRoot])
        #expect(report.appliedIncludes.isEmpty)
    }

    @Test func aDotSlashIncludeSaysToUseTheBareName() {
        let report = lint(["REVIEW.md": "@./rules.md", "rules.md": "- `x`"])
        #expect(codes(report) == [.includeNotAtRoot])
        #expect(report.findings.first?.message.contains("Write `@rules.md`") == true)
    }

    @Test func skillPathMustBeDirectlyUnderSkills() {
        #expect(ReviewMDLinter.isSkillPath(".claude/skills/api-review/SKILL.md"))
        #expect(!ReviewMDLinter.isSkillPath(".claude/skills/ios/api-review/SKILL.md"))
        #expect(!ReviewMDLinter.isSkillPath(".claude/skills/api-review/skill.md"))
        #expect(!ReviewMDLinter.isSkillPath(".claude/agents/api-review/SKILL.md"))
        #expect(!ReviewMDLinter.isSkillPath(".claude/skills/../SKILL.md"))
        #expect(!ReviewMDLinter.isSkillPath(".claude/skills/./SKILL.md"))
        let report = lint([
            "REVIEW.md": "@.claude/skills/ios/api-review/SKILL.md",
            ".claude/skills/ios/api-review/SKILL.md": "Check it."
        ])
        #expect(codes(report) == [.includeNotAtRoot])
        #expect(report.findings.first?.message.contains("directly under `skills/`") == true)
        let miscased = lint(["REVIEW.md": "@.claude/skills/x/skill.md", ".claude/skills/x/skill.md": "Check it."])
        #expect(miscased.findings.first?.message.contains("named exactly `SKILL.md`") == true)
    }

    @Test func anIncludeNameInAnotherScriptIsStillAnInclude() {
        let links = (1...65).map { "[f\($0)](Sources/F\($0).swift)" }.joined(separator: "\n")
        let report = lint(["REVIEW.md": "@règles-ui.md", "règles-ui.md": links])
        #expect(codes(report) == [.tooManyLinks])
        #expect(report.includeSlotsUsed == 1)
        let plus = lint(["REVIEW.md": "@review-c++.md", "review-c++.md": "- `x`"])
        #expect(plus.findings.isEmpty)
        #expect(plus.includeSlotsUsed == 1)
    }

    @Test func webLinksInASubdirectoryFileCountCautiously() {
        let web = (1...65).map { "[d\($0)](https://example.com/\($0))" }.joined(separator: "\n")
        let report = lint(["REVIEW.md": "- `x`", "Sources/A/REVIEW.md": web])
        #expect(codes(report) == [.tooManyLinks])
        #expect(report.findings.first?.origin == .cautiousReading)
        let sixtyFour = (1...64).map { "[d\($0)](https://example.com/\($0))" }.joined(separator: "\n")
        #expect(lint(["REVIEW.md": "- `x`", "Sources/A/REVIEW.md": sixtyFour]).findings.isEmpty)
    }

    @Test func anIncludeSharingItsLineIsReported() {
        for text in ["- @review-ui.md", "@review-ui.md <!-- UI rules -->", "<!-- UI --> @review-ui.md", "@review-ui.md (UI)", "* @review-ui.md"] {
            let report = lint(["REVIEW.md": text, "review-ui.md": "- `x`"])
            #expect(codes(report) == [.includeNotAlone], "\(text)")
            #expect(report.appliedIncludes.isEmpty, "\(text)")
        }
        // Bullets that mention attributes or people are rules, not includes.
        let rules = lint(["REVIEW.md": "- @MainActor types stay out of `Sources/Domain/`\n- Ask @alice about `Payments`"])
        #expect(rules.findings.isEmpty)
    }

    @Test func anIncludeBulletInsideAFenceIsJustAnExample() {
        let report = lint(["REVIEW.md": "```markdown\n- @review-ui.md\n```"])
        #expect(report.findings.isEmpty)
    }

    @Test func includeNameWithASpaceStaysPlainText() {
        let report = lint(["REVIEW.md": "@ui rules.md", "ui rules.md": "- `x`"])
        #expect(codes(report) == [.includeHasSpace])
    }

    @Test func aSkillPathWithASpaceSaysToRenameTheFolder() {
        let report = lint(["REVIEW.md": "@.claude/skills/my skill/SKILL.md"])
        #expect(codes(report) == [.includeHasSpace])
        #expect(report.findings.first?.message.contains("skill folder") == true)
    }

    @Test func includeNamesAreCaseSensitive() {
        let report = lint(["REVIEW.md": "@Rules.md", "rules.md": "- `x`"])
        #expect(codes(report) == [.includeMissing])
        #expect(report.includeSlotsUsed == 0)
    }

    @Test func missingSkillFileIsReported() {
        let report = lint(["REVIEW.md": "@.claude/skills/gone/SKILL.md"])
        #expect(codes(report) == [.includeMissing])
    }

    @Test func mentionsAndAttributesAreNotIncludes() {
        let report = lint(["REVIEW.md": "@alice\n@alice please look at `Sources/`\n@Sendable\n@MainActor"])
        #expect(report.findings.isEmpty)
        #expect(report.includeSlotsUsed == 0)
    }

    @Test func swiftUIAttributesWithDotsAndDottedMentionsAreNotIncludes() {
        let lines = [
            "- @Environment(\\.dismiss) is read only in views under `Sources/UI/`",
            "- @AppStorage(\"onboarding.done\") keys live in `SettingsKeys`",
            "- @Query(sort: \\.date) stays in `Sources/Lists/`",
            "@alice.smith please check `Payments`",
            "@Environment(\\.colorScheme)",
        ]
        for text in lines {
            let report = lint(["REVIEW.md": text])
            #expect(report.findings.isEmpty, "\(text)")
            #expect(report.includeSlotsUsed == 0, "\(text)")
        }
    }

    @Test func anIncludeInsideABlockquoteHeadingOrEmphasisIsReported() {
        for text in ["> @review-ui.md", "**@review-ui.md**", "# @review-ui.md", "_@review-ui.md_"] {
            let report = lint(["REVIEW.md": text, "review-ui.md": "- `x`"])
            #expect(codes(report) == [.includeNotAlone], "\(text)")
            #expect(report.appliedIncludes.isEmpty, "\(text)")
        }
        let rules = lint(["REVIEW.md": "> @MainActor types stay in `Sources/UI/`\n# @alice owns this"])
        #expect(rules.findings.isEmpty)
    }

    @Test func aSkillLineInASubdirectoryFileIsACautiousNestedInclude() {
        let report = lint(["REVIEW.md": "- `x`", "Sources/App/REVIEW.md": "@.claude/skills/x/SKILL.md"])
        #expect(codes(report) == [.nestedInclude])
        #expect(report.findings.first?.origin == .cautiousReading)
        let plain = lint(["REVIEW.md": "- `x`", "Sources/App/REVIEW.md": "@rules.md"])
        #expect(plain.findings.first?.origin == .documentedLimit)
    }

    @Test func rootRelativeAndParentPathsAreNotBareNames() {
        for (text, fix) in [("@/review-ui.md", "`@review-ui.md`"), ("@../review-ui.md", "`@review-ui.md`")] {
            let report = lint(["REVIEW.md": text, "review-ui.md": "- `x`"])
            #expect(codes(report) == [.includeNotAtRoot], "\(text)")
            #expect(report.findings.first?.message.contains("isn't a bare file name") == true, "\(text)")
            #expect(report.findings.first?.message.contains(fix) == true, "\(text)")
        }
    }

    @Test func anIncludeNotAloneInsideAnIncludedOrSubdirectoryFileIsNested() {
        let included = lint(["REVIEW.md": "@rules.md", "rules.md": "- `x`\n- @more.md", "more.md": "- `y`"])
        #expect(codes(included) == [.nestedInclude])
        let subdirectory = lint(["REVIEW.md": "- `x`", "Sources/App/REVIEW.md": "> @more.md"])
        #expect(codes(subdirectory) == [.nestedInclude])
    }

    @Test func aProseLineEndingInDotMdIsNotASpacedInclude() {
        let line = "@ios-leads approve any change to REVIEW.md"
        #expect(lint(["REVIEW.md": line]).findings.isEmpty)
        #expect(lint(["REVIEW.md": "- `x`", "Sources/App/REVIEW.md": line]).findings.isEmpty)
        #expect(codes(lint(["REVIEW.md": "@ui rules.md"])) == [.includeHasSpace])
        #expect(codes(lint(["REVIEW.md": "@my ui rules.md"])) == [.includeHasSpace])
    }

    @Test func aBarePreTagAtTheEndOfALineOpensABlock() {
        let skill = ".claude/skills/x/SKILL.md"
        let report = lint(["REVIEW.md": "<pre\n@\(skill)\n</pre>", skill: "x"])
        #expect(codes(report) == [.includeInsideHTMLBlock])
    }

    @Test func aByteOrderMarkDoesNotHideTheFirstLine() {
        let report = lint(["REVIEW.md": "\u{FEFF}@rules.md", "rules.md": "- `x`"])
        #expect(report.appliedIncludes == ["rules.md"])
        #expect(report.findings.isEmpty)
    }

    @Test func aLoneIncludeWithTrailingPunctuationIsReported() {
        for text in ["@review-ui.md.", "@review-ui.md,", "@docs/review-ui.md;"] {
            let report = lint(["REVIEW.md": text, "review-ui.md": "- `x`"])
            #expect(codes(report) == [.includeNotAlone], "\(text)")
            #expect(report.appliedIncludes.isEmpty, "\(text)")
        }
        #expect(lint(["REVIEW.md": "@Sendable."]).findings.isEmpty)
    }

    @Test func anIncludeFollowedByPunctuationIsStillReported() {
        let report = lint(["REVIEW.md": "- @review-ui.md, then the API rules", "review-ui.md": "- `x`"])
        #expect(codes(report) == [.includeNotAlone])
    }

    @Test func skillLineInsideACodeFenceIsReported() {
        let text = """
        ```markdown
        @.claude/skills/api-review/SKILL.md
        ```
        """
        let report = lint(["REVIEW.md": text, ".claude/skills/api-review/SKILL.md": "x"])
        #expect(codes(report) == [.includeInsideCodeFence])
        #expect(report.findings.first?.line == 2)
    }

    @Test func anInlineCodeSpanAtLineStartIsNotAFence() {
        let skill = ".claude/skills/x/SKILL.md"
        let text = "```swift``` is inline code\n```\n@\(skill)\n```"
        let report = lint(["REVIEW.md": text, skill: "x"])
        #expect(codes(report) == [.includeInsideCodeFence])
        #expect(report.findings.first?.line == 3)
    }

    @Test func aFenceLineWithAnInfoStringDoesNotCloseAFence() {
        let skill = ".claude/skills/x/SKILL.md"
        let text = "```markdown\n```swift\n@\(skill)\n```"
        let report = lint(["REVIEW.md": text, skill: "x"])
        #expect(codes(report) == [.includeInsideCodeFence])
        #expect(report.findings.first?.line == 3)
    }

    @Test func rootIncludeInsideACodeFenceIsReportedToo() {
        let text = """
        ~~~
        @rules.md
        ```
        @still-in-the-fence.md
        ~~~
        """
        let report = lint(["REVIEW.md": text, "rules.md": "- `x`"])
        #expect(codes(report) == [.includeInsideCodeFence, .includeInsideCodeFence])
        #expect(report.findings.map(\.line) == [2, 4])
        #expect(report.appliedIncludes.isEmpty)
    }

    @Test func skillLineBelowAnUnclosedHTMLBlockIsReported() {
        let skill = ".claude/skills/api-review/SKILL.md"
        for opener in ["<!-- draft rules", "<pre>", "<SCRIPT type=\"x\">", "<style>", "<textarea>"] {
            let report = lint(["REVIEW.md": "\(opener)\n- `x`\n@\(skill)", skill: "Check it."])
            #expect(codes(report) == [.includeInsideHTMLBlock], "\(opener)")
            #expect(report.appliedIncludes.isEmpty, "\(opener)")
        }
    }

    @Test func aClosedHTMLBlockAboveDoesNotBlockTheInclude() {
        let skill = ".claude/skills/api-review/SKILL.md"
        let text = "<!-- note -->\n<pre>\ntext\n</pre>\n<preview-note>\n@\(skill)"
        let report = lint(["REVIEW.md": text, skill: "Check it."])
        #expect(report.findings.isEmpty)
        #expect(report.appliedIncludes == [skill])
    }

    @Test func htmlTagsInsideCodeSpansDoNotOpenABlock() {
        let skill = ".claude/skills/web-review/SKILL.md"
        let text = "- No inline `<script>` in `Resources/Web/`\n- No `<!--` comments in `Resources/Web/`\n@\(skill)"
        let report = lint(["REVIEW.md": text, skill: "Check it."])
        #expect(report.findings.isEmpty)
        #expect(report.appliedIncludes == [skill])
    }

    @Test func aCommentReopenedOnAClosingLineStillBlocksTheSkill() {
        let skill = ".claude/skills/api-review/SKILL.md"
        let report = lint(["REVIEW.md": "<pre>\nx\n</pre> <!-- todo\n@\(skill)", skill: "Check it."])
        #expect(codes(report) == [.includeInsideHTMLBlock])
        #expect(report.appliedIncludes.isEmpty)
    }

    @Test func includeLinesInsideAClosedPreBlockAreReported() {
        let report = lint(["REVIEW.md": "<pre>\n@rules.md\n</pre>", "rules.md": "- `x`"])
        #expect(codes(report) == [.includeInsideHTMLBlock])
        #expect(report.findings.first?.line == 2)
    }

    @Test func aFenceLineInsideAnHTMLCommentIsCommentText() {
        let report = lint(["REVIEW.md": "<!--\n```\n-->\n@rules.md", "rules.md": "- `x`"])
        #expect(report.findings.isEmpty)
        #expect(report.appliedIncludes == ["rules.md"])
    }

    @Test func aFenceLineInsideAPreBlockIsBlockText() {
        let skill = ".claude/skills/x/SKILL.md"
        let report = lint(["REVIEW.md": "<pre>\n```\n</pre>\n@\(skill)", skill: "x"])
        #expect(report.findings.isEmpty)
        #expect(report.appliedIncludes == [skill])
    }

    @Test func aSymlinkedSkillLineStillUsesASlot() {
        let skill = ".claude/skills/linked/SKILL.md"
        var files = ["REVIEW.md": "@\(skill)\n" + (1...8).map { "@rules-\($0).md" }.joined(separator: "\n"), skill: "x"]
        for index in 1...8 { files["rules-\(index).md"] = "- No `try!` in `Sources/`" }
        let report = lint(RepositorySnapshot(files: files, symlinkedPaths: [skill]))
        #expect(codes(report) == [.skillIsSymlink, .tooManyIncludes])
        #expect(report.findings.last?.origin == .cautiousReading)
    }

    @Test func includeLinesInsideAClosedHTMLCommentAreCommentedOut() {
        let report = lint(["REVIEW.md": "<!--\n@old-rules.md\n-->\n@rules.md", "rules.md": "- `x`"])
        #expect(report.findings.isEmpty)
        #expect(report.appliedIncludes == ["rules.md"])
    }

    @Test func includeNamesNeedNotEndInMd() {
        let report = lint(["REVIEW.md": "@rules.txt", "rules.txt": links(65)])
        #expect(report.appliedIncludes == ["rules.txt"])
        #expect(codes(report) == [.tooManyLinks])
    }

    @Test func symlinkedReviewFilesAreReported() {
        let report = lint(RepositorySnapshot(
            files: ["REVIEW.md": "- `x`", "Sources/Payments/REVIEW.md": "- Keep it clean", "Sources/App/REVIEW.md": "- `y`"],
            symlinkedPaths: ["REVIEW.md", "Sources/Payments/REVIEW.md"]))
        #expect(codes(report) == [.reviewFileIsSymlink, .reviewFileIsSymlink])
        #expect(report.findings.map(\.path) == ["REVIEW.md", "Sources/Payments/REVIEW.md"])
        #expect(report.findings.map(\.origin) == [.documentedLimit, .cautiousReading])
    }

    @Test func symlinkedSkillIsSkipped() {
        let skill = ".claude/skills/api-review/SKILL.md"
        let report = lint(RepositorySnapshot(
            files: ["REVIEW.md": "@" + skill, skill: "Check it."], symlinkedPaths: [skill]))
        #expect(codes(report) == [.skillIsSymlink])
        #expect(report.appliedIncludes.isEmpty)
    }

    @Test func includesAreOneLevelDeep() {
        let report = lint([
            "REVIEW.md": "@rules.md",
            "rules.md": "- No `try!`\n@more-rules.md",
            "more-rules.md": "- `x`"
        ])
        #expect(codes(report) == [.nestedInclude])
        #expect(report.findings.first?.path == "rules.md")
        #expect(report.appliedIncludes == ["rules.md"])
    }

    // MARK: Bytes

    @Test func combinedBytesMustStayUnderTheLimit() {
        let root = "@a.md\n@b.md"
        let rootBytes = root.utf8.count
        let fits = String(repeating: "x", count: ReviewMDLinter.combinedByteLimit - rootBytes - 1)
        let report = lint(["REVIEW.md": root, "a.md": fits, "b.md": "y"])
        #expect(report.combinedBytes == ReviewMDLinter.combinedByteLimit - 1)
        #expect(report.appliedIncludes == ["a.md"])
        #expect(codes(report) == [.includeOverByteBudget])
        #expect(report.findings.first?.line == 2)
    }

    @Test func anIncludeThatReachesTheLimitExactlyIsSkippedWhole() {
        let root = "@a.md"
        let exact = String(repeating: "x", count: ReviewMDLinter.combinedByteLimit - root.utf8.count)
        let report = lint(["REVIEW.md": root, "a.md": exact])
        #expect(codes(report) == [.includeOverByteBudget])
        #expect(report.combinedBytes == root.utf8.count)
    }

    @Test func bytesAreUTF8NotCharacters() {
        let root = "@a.md"
        // "é" is 2 bytes in UTF-8, so this reaches the limit with half as many characters.
        let accented = String(repeating: "é", count: (ReviewMDLinter.combinedByteLimit - root.utf8.count) / 2 + 1)
        let report = lint(["REVIEW.md": root, "a.md": accented])
        #expect(codes(report) == [.includeOverByteBudget])
    }

    @Test func rootFileAtTheLimitIsReportedAndJustUnderItIsNot() {
        let under = lint(["REVIEW.md": String(repeating: "x", count: ReviewMDLinter.combinedByteLimit - 1)])
        #expect(under.passes)
        let atLimit = lint(["REVIEW.md": String(repeating: "x", count: ReviewMDLinter.combinedByteLimit)])
        #expect(codes(atLimit) == [.rootTooLarge])
    }

    @Test func skillFilesHaveTheirOwnThirtyThousandByteLimit() {
        let skill = ".claude/skills/api-review/SKILL.md"
        let atLimit = lint(["REVIEW.md": "@" + skill, skill: String(repeating: "x", count: 30_000)])
        #expect(atLimit.passes)
        #expect(atLimit.appliedIncludes == [skill])
        let over = lint(["REVIEW.md": "@" + skill, skill: String(repeating: "x", count: 30_001)])
        #expect(codes(over) == [.skillTooLarge])
        #expect(over.appliedIncludes.isEmpty)
    }

    // MARK: Subdirectory files

    @Test func subdirectoryFilesUnderIOSFolderNamesAreSkipped() {
        let skipped = [
            "Example/REVIEW.md", "Pods/Alamofire/REVIEW.md", "Carthage/Checkouts/REVIEW.md",
            "Tests/SnapshotTests/__Snapshots__/REVIEW.md", "Sources/App/Generated/REVIEW.md",
            "Demo/REVIEW.md", "Modules/Feature/Tests/REVIEW.md"
        ]
        for path in skipped {
            let report = lint([path: "- `x`"])
            #expect(codes(report) == [.subdirectoryFileIgnored], "\(path)")
        }
    }

    @Test func ignoredFolderNamesMatchTheDocsListExactly() {
        // Copied from "When a subdirectory REVIEW.md doesn't apply" on Customize Code Review.
        let docs: Set<String> = [
            "test", "tests", "__tests__", "testdata", "fixtures", "__fixtures__", "golden", "corpus", "snapshots", "__snapshots__",
            "example", "examples", "sample", "samples", "demo", "demos",
            "generated",
            "vendor", "third_party", "third-party", "thirdparty", "node_modules", "bower_components", "external", "extern",
            "deps", "godeps", "pods", "carthage", "site-packages", "contrib"
        ]
        #expect(ReviewMDLinter.ignoredDirectoryNames == docs)
    }

    @Test func cautiousReadingsAreLabelledAsSuch() {
        let fenced = lint(["REVIEW.md": "```\n@rules.md\n```", "rules.md": "- `x`"])
        #expect(fenced.findings.map(\.origin) == [.cautiousReading])
        let skill = ".claude/skills/api-review/SKILL.md"
        let fencedSkill = lint(["REVIEW.md": "```\n@\(skill)\n```", skill: "x"])
        #expect(fencedSkill.findings.map(\.origin) == [.documentedLimit])
        let inPre = lint(["REVIEW.md": "<pre>\n@rules.md\n</pre>", "rules.md": "- `x`"])
        #expect(inPre.findings.map(\.origin) == [.cautiousReading])
        let skillInPre = lint(["REVIEW.md": "<pre>\n@\(skill)\n</pre>", skill: "x"])
        #expect(skillInPre.findings.map(\.origin) == [.documentedLimit])
        let large = lint(["REVIEW.md": String(repeating: "x", count: ReviewMDLinter.combinedByteLimit)])
        #expect(large.findings.map(\.origin) == [.cautiousReading])
    }

    @Test func folderNamesMatchWholeNamesOnly() {
        let kept = [
            "integration-tests/REVIEW.md", "Sources/Payments/REVIEW.md",
            "DemoKit/REVIEW.md", "Sources/Examples-Shared/REVIEW.md"
        ]
        for path in kept {
            #expect(lint([path: "- `x`"]).findings.isEmpty, "\(path)")
        }
    }

    @Test func subdirectoryFilesShareOneByteBudget() {
        let half = String(repeating: "x", count: 75_000)
        let within = lint(["Sources/A/REVIEW.md": half, "Sources/B/REVIEW.md": half])
        #expect(within.passes)
        let over = lint(["Sources/A/REVIEW.md": half, "Sources/B/REVIEW.md": half + "x"])
        #expect(codes(over) == [.subdirectoryFilesOverByteBudget])
        #expect(over.findings.first?.origin == .cautiousReading)
        let ignoredDontCount = lint(["Sources/A/REVIEW.md": half, "Tests/REVIEW.md": half + "x", "Sources/B/REVIEW.md": half])
        #expect(codes(ignoredDontCount) == [.subdirectoryFileIgnored])
    }

    @Test func fencedOrBlockedAtLinesInIncludedFilesAreNotNested() {
        let report = lint([
            "REVIEW.md": "@rules.md",
            "rules.md": "- `x`\n```\n@example.md\n```\n<pre>\n@other.md\n</pre>",
            "Sources/App/REVIEW.md": "- `y`\n```\n@z.md\n```"
        ])
        #expect(report.findings.isEmpty)
    }

    @Test func subdirectoryFilesCannotInclude() {
        let report = lint([
            "Sources/Payments/REVIEW.md": "- No `Double` for money\n@payments-rules.md",
            "payments-rules.md": "- `x`"
        ])
        #expect(codes(report) == [.nestedInclude])
    }

    @Test func findingsSortBlockingFirst() {
        let report = lint([
            "REVIEW.md": "- Keep it clean\n@docs/x.md",
            "Pods/REVIEW.md": "- `x`"
        ])
        #expect(report.findings.map(\.severity) == [.blocking, .blocking, .advisory])
        #expect(report.findings.map(\.path) == ["Pods/REVIEW.md", "REVIEW.md", "REVIEW.md"])
    }

    @Test func emptySnapshotIsClean() {
        let report = lint([:])
        #expect(report.findings.isEmpty)
        #expect(report.combinedBytes == 0)
    }
}
