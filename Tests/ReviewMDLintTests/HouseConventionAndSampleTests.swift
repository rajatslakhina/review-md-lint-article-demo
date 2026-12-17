import Testing
@testable import ReviewMDLint
import ReviewMDLintSamples

@Suite("House conventions")
struct HouseConventionTests {
    let linter = ReviewMDLinter()

    private func findings(_ root: String) -> [Finding] {
        linter.lint(RepositorySnapshot(files: ["REVIEW.md": root])).findings
    }

    @Test func vagueWordsAreAdvisoryNotBlocking() {
        let result = findings("- SwiftUI views are clean and readable")
        #expect(result.map(\.code) == [.vagueRule])
        #expect(result.first?.severity == .advisory)
        #expect(result.first?.origin == .houseConvention)
        #expect(linter.lint(RepositorySnapshot(files: ["REVIEW.md": "- Keep it clean"])).passes)
    }

    @Test func vagueMatchingIsWholeWordAndCaseInsensitive() {
        #expect(linter.vagueTerm(in: "Handle errors Properly.") == "properly")
        #expect(linter.vagueTerm(in: "Follow best-practices") == "best practices")
        #expect(linter.vagueTerm(in: "`cleanup()` runs in `deinit`") == nil)
        #expect(linter.vagueTerm(in: "No goodbye screen without `dismiss()`") == nil)
    }

    @Test func theWordListIsConfigurable() {
        let strict = ReviewMDLinter(vagueTerms: ["Should"])
        let report = strict.lint(RepositorySnapshot(files: ["REVIEW.md": "- Views should use `Logger`\n- Keep it clean"]))
        #expect(report.findings.map(\.code) == [.vagueRule, .unscopedRule])
        #expect(report.findings.first?.message.contains("\"should\"") == true)
    }

    @Test func customTermsAreNormalizedLikeRuleText() {
        let custom = ReviewMDLinter(vagueTerms: ["Best-Practice", "as  needed", "  "])
        #expect(custom.vagueTerms == ["best practice", "as needed"])
        #expect(custom.vagueTerm(in: "Follow best practice for `URLSession`") == "best practice")
        #expect(custom.vagueTerm(in: "Retry `fetch()` as needed") == "as needed")
    }

    @Test func vagueWordsInsideCodeSpansDontCount() {
        #expect(findings("- Never call `clean()` from a `View` body").isEmpty)
    }

    @Test func aRuleWithoutACodeSpanIsUnscoped() {
        #expect(findings("- New screens are accessible").map(\.code) == [.unscopedRule])
        #expect(findings("1. New screens are accessible").map(\.code) == [.unscopedRule])
        #expect(findings("- An unclosed `span is not a span").map(\.code) == [.unscopedRule])
    }

    @Test func aVagueUnscopedRuleGetsOneFindingNotTwo() {
        #expect(findings("- Networking code handles errors properly").map(\.code) == [.vagueRule])
    }

    @Test func proseHeadingsAndFencedListsAreNotRules() {
        let text = """
        # Review instructions
        Important means a crash. Keep reviews clean.
        **Bold** text is not a list item.
        ```markdown
        - a fenced example that is clean
        ```
        """
        #expect(findings(text).isEmpty)
    }

    @Test func anIncludeUnderADoNotReportHeadingIsFlagged() {
        let text = "## Always check\n\n- No `try!` in `Sources/`\n\n## Do not report\n\n- Files under `Generated/`\n\n@review-ui.md"
        let report = linter.lint(RepositorySnapshot(files: ["REVIEW.md": text, "review-ui.md": "- No `URLSession` in a `View`"]))
        #expect(report.findings.map(\.code) == [.includeUnderExclusionHeading])
        #expect(report.findings.first?.line == 9)
        #expect(report.findings.first?.severity == .advisory)
        #expect(report.appliedIncludes == ["review-ui.md"])
    }

    @Test func exclusionWordsLaterInAHeadingDontCount() {
        let text = "## Always check (ignore whitespace diffs)\n\n@review-ui.md"
        let report = linter.lint(RepositorySnapshot(files: ["REVIEW.md": text, "review-ui.md": "- No `URLSession` in a `View`"]))
        #expect(report.findings.isEmpty)
    }

    @Test func rulesInIncludedAndSubdirectoryFilesAreChecked() {
        let report = linter.lint(RepositorySnapshot(files: [
            "REVIEW.md": "@rules.md", "rules.md": "- Keep views clean",
            "Sources/App/REVIEW.md": "- New screens are accessible"]))
        #expect(report.findings.map { "\($0.code) \($0.path)" } == ["unscopedRule Sources/App/REVIEW.md", "vagueRule rules.md"])
    }

    @Test func headingWordsMatchWholeWordsOnly() {
        let text = "## Ignored errors must be logged\n\n@review-ui.md\n\n## Skip: generated code\n\n@review-gen.md"
        let report = linter.lint(RepositorySnapshot(files: ["REVIEW.md": text, "review-ui.md": "- `x`", "review-gen.md": "- `y`"]))
        #expect(report.findings.map(\.code) == [.includeUnderExclusionHeading])
        #expect(report.findings.first?.line == 7)
    }

    @Test func headingsInsideHTMLCommentsDontCount() {
        let text = "## Always check\n\n<!--\n## Do not report\n-->\n@rules.md"
        let report = linter.lint(RepositorySnapshot(files: ["REVIEW.md": text, "rules.md": "- `x`"]))
        #expect(report.findings.isEmpty)
    }

    @Test func commonExclusionHeadingsAreRecognized() {
        for heading in ["## Exclusions", "## Excluded paths", "## Skipped", "## Don\u{2019}t report", "## Out of scope"] {
            let text = "\(heading)\n\n@rules.md"
            let report = linter.lint(RepositorySnapshot(files: ["REVIEW.md": text, "rules.md": "- `x`"]))
            #expect(report.findings.map(\.code) == [.includeUnderExclusionHeading], "\(heading)")
        }
    }

    @Test func anIncludeUnderAChecksHeadingIsFine() {
        let text = "## Skip\n\n- Files under `Generated/`\n\n## UI checks\n\n@review-ui.md"
        let report = linter.lint(RepositorySnapshot(files: ["REVIEW.md": text, "review-ui.md": "- No `URLSession` in a `View`"]))
        #expect(report.findings.isEmpty)
    }

    @Test func lineNumbersAreOneBased() {
        let result = findings("# Rules\n\n- Be nice")
        #expect(result.first?.line == 3)
    }

    @Test func windowsLineEndingsWork() {
        let result = findings("# Rules\r\n- Be nice\r\n@docs/x.md\r\n")
        #expect(result.map(\.code) == [.includeNotAtRoot, .vagueRule])
    }
}

@Suite("Demo samples")
struct SampleTests {
    let linter = ReviewMDLinter()

    @Test func firstDraftFindsExactlyWhatTheArticleDescribes() throws {
        let report = linter.lint(SampleRepos.firstDraft.snapshot)
        let summary = report.findings.map { "\($0.code.rawValue) \($0.path):\($0.line.map(String.init) ?? "-")" }
        #expect(summary == [
            "subdirectoryFileIgnored Example/REVIEW.md:-",
            "includeNotAtRoot REVIEW.md:15",
            "vagueRule REVIEW.md:11",
            "vagueRule REVIEW.md:12",
            "unscopedRule REVIEW.md:13"
        ])
        #expect(report.blocking.count == 2)
        #expect(report.advisory.count == 3)
        #expect(!report.passes)
        #expect(report.appliedIncludes == ["review-concurrency.md"])
    }

    @Test func fixedVersionIsClean() {
        let report = linter.lint(SampleRepos.fixed.snapshot)
        #expect(report.findings.isEmpty)
        #expect(report.passes)
        #expect(report.appliedIncludes == ["review-ui.md", "review-concurrency.md"])
        #expect(report.includeSlotsUsed == 2)
        #expect(report.countedLinks == 0)
    }

    @Test func everySampleIsListed() {
        #expect(SampleRepos.all.map(\.id) == ["first-draft", "fixed"])
    }
}
