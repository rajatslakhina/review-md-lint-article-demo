import Foundation
import Testing
@testable import ReviewMDLint

@Suite("Reading a checkout from disk")
struct DiskSnapshotTests {
    private func makeCheckout(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "review-md-lint-\(UUID().uuidString)")
        for (path, contents) in files {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
        return root
    }

    @Test func readsRootIncludesSkillsAndSubdirectoryFiles() throws {
        let checkout = try makeCheckout([
            "REVIEW.md": "@review-ui.md\n@.claude/skills/api-review/SKILL.md\n@missing.md\n@docs/x.md",
            "review-ui.md": "- No `URLSession` in a `View`",
            ".claude/skills/api-review/SKILL.md": "Check `Endpoint` types.",
            "docs/x.md": "- not read: the include points into a subdirectory",
            "notes.md": "- not read: nothing includes it",
            "Sources/Payments/REVIEW.md": "- No `Double` for money",
            "Example/REVIEW.md": "- `x`",
            ".git/REVIEW.md": "- skipped folder",
            ".build/checkouts/Some/REVIEW.md": "- skipped folder",
            "build/SourcePackages/checkouts/Dep/REVIEW.md": "- skipped folder\n@x.md",
            "Pods/Alamofire/REVIEW.md": "- skipped folder"
        ])
        defer { try? FileManager.default.removeItem(at: checkout) }

        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.files.keys.sorted() == [
            ".claude/skills/api-review/SKILL.md",
            "Example/REVIEW.md",
            "REVIEW.md",
            "Sources/Payments/REVIEW.md",
            "review-ui.md"
        ])

        let report = ReviewMDLinter().lint(snapshot)
        #expect(report.blocking.map(\.code) == [.subdirectoryFileIgnored, .includeMissing, .includeNotAtRoot])
    }

    @Test func includeNamesAreMatchedWithExactCaseEvenOnACaseInsensitiveDisk() throws {
        let checkout = try makeCheckout([
            "REVIEW.md": "@Rules.md\n@.claude/skills/API-review/SKILL.md",
            "rules.md": "- `x`",
            ".claude/skills/api-review/SKILL.md": "Check it."
        ])
        defer { try? FileManager.default.removeItem(at: checkout) }
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.files.keys.sorted() == ["REVIEW.md"])
        let report = ReviewMDLinter().lint(snapshot)
        #expect(report.findings.map(\.code) == [.includeMissing, .includeMissing])
    }

    @Test func symlinkedSkillFoldersAreRecorded() throws {
        let checkout = try makeCheckout([
            "REVIEW.md": "@.claude/skills/linked/SKILL.md",
            "shared-skills/linked/SKILL.md": "Check it."
        ])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try FileManager.default.createDirectory(
            at: checkout.appending(path: ".claude/skills"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: checkout.appending(path: ".claude/skills/linked"),
            withDestinationURL: checkout.appending(path: "shared-skills/linked"))
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.symlinkedPaths == [".claude/skills/linked/SKILL.md"])
        #expect(ReviewMDLinter().lint(snapshot).findings.map(\.code) == [.skillIsSymlink])
    }

    @Test func aSymlinkedSubdirectoryReviewFileIsReportedWhereItSits() throws {
        let checkout = try makeCheckout(["shared/review-payments.md": "- No `Double` for money"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try FileManager.default.createDirectory(
            at: checkout.appending(path: "Sources/Payments"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: checkout.appending(path: "Sources/Payments/REVIEW.md"),
            withDestinationURL: checkout.appending(path: "shared/review-payments.md"))
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.files.keys.sorted() == ["Sources/Payments/REVIEW.md"])
        #expect(snapshot.symlinkedPaths == ["Sources/Payments/REVIEW.md"])
        #expect(ReviewMDLinter().lint(snapshot).findings.map(\.code) == [.reviewFileIsSymlink])
    }

    @Test func aSymlinkedRootReviewFileIsReported() throws {
        let checkout = try makeCheckout(["shared/review.md": "- No `try!` in `Sources/`"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try FileManager.default.createSymbolicLink(
            at: checkout.appending(path: "REVIEW.md"),
            withDestinationURL: checkout.appending(path: "shared/review.md"))
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.symlinkedPaths == ["REVIEW.md"])
        #expect(ReviewMDLinter().lint(snapshot).findings.map(\.code) == [.reviewFileIsSymlink])
    }

    @Test func aSymlinkedRootIncludeIsRecorded() throws {
        let checkout = try makeCheckout(["REVIEW.md": "@review-ui.md", "shared/ui.md": "- No `URLSession` in a `View`"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try FileManager.default.createSymbolicLink(
            at: checkout.appending(path: "review-ui.md"),
            withDestinationURL: checkout.appending(path: "shared/ui.md"))
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.symlinkedPaths == ["review-ui.md"])
        #expect(ReviewMDLinter().lint(snapshot).findings.map(\.code) == [.includeIsSymlink])
    }

    @Test func aReviewFileInsideASymlinkedFolderIsReported() throws {
        let checkout = try makeCheckout(["shared/payments/REVIEW.md": "- No `Double` for money"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try FileManager.default.createDirectory(
            at: checkout.appending(path: "Sources"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: checkout.appending(path: "Sources/Payments"),
            withDestinationURL: checkout.appending(path: "shared/payments"))
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.symlinkedPaths == ["Sources/Payments/REVIEW.md"])
        let report = ReviewMDLinter().lint(snapshot)
        #expect(report.findings.map(\.code) == [.reviewFileIsSymlink])
        #expect(report.findings.first?.origin == .cautiousReading)
    }

    @Test func aLinkOutsideTheCheckoutIsRecordedNotRead() throws {
        let outside = FileManager.default.temporaryDirectory.appending(path: "outside-\(UUID().uuidString).md")
        try "secret".write(to: outside, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outside) }
        let checkout = try makeCheckout(["REVIEW.md": "@review-ui.md"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try FileManager.default.createSymbolicLink(
            at: checkout.appending(path: "review-ui.md"), withDestinationURL: outside)
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.symlinkedPaths == ["review-ui.md"])
        #expect(snapshot.files["review-ui.md"] == "")
    }

    @Test func danglingLinksAreRecordedAsLinks() throws {
        let checkout = try makeCheckout(["REVIEW.md": "@review-ui.md"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try FileManager.default.createDirectory(
            at: checkout.appending(path: "Sources/Payments"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: checkout.appending(path: "Sources/Payments/REVIEW.md").path,
            withDestinationPath: "/nonexistent/review-payments.md")
        try FileManager.default.createSymbolicLink(
            atPath: checkout.appending(path: "review-ui.md").path,
            withDestinationPath: "/nonexistent/review-ui.md")
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.symlinkedPaths == ["review-ui.md", "Sources/Payments/REVIEW.md"])
        #expect(ReviewMDLinter().lint(snapshot).findings.map(\.code) == [.includeIsSymlink, .reviewFileIsSymlink])
    }

    @Test func aReviewFileSavedWithAByteOrderMarkStillIncludes() throws {
        let checkout = try makeCheckout(["rules.md": "- `x`"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try (Data([0xEF, 0xBB, 0xBF]) + Data("@rules.md".utf8)).write(to: checkout.appending(path: "REVIEW.md"))
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.files.keys.sorted() == ["REVIEW.md", "rules.md"])
        #expect(ReviewMDLinter().lint(snapshot).appliedIncludes == ["rules.md"])
    }

    @Test func aFixtureUnderASkippedFolderIsReportedNotRead() throws {
        let checkout = try makeCheckout(["REVIEW.md": "- `x`"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try FileManager.default.createDirectory(
            at: checkout.appending(path: "Tests/Fixtures"), withIntermediateDirectories: true)
        try Data([0xFF, 0xFE, 0x40, 0x00]).write(to: checkout.appending(path: "Tests/Fixtures/REVIEW.md"))
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(ReviewMDLinter().lint(snapshot).findings.map(\.code) == [.subdirectoryFileIgnored])
    }

    @Test func aFileAtTheReadCapIsRead() throws {
        let checkout = try makeCheckout(["REVIEW.md": "@rules.md"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try Data(repeating: 0x61, count: RepositorySnapshot.maxFileBytes)
            .write(to: checkout.appending(path: "rules.md"))
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.files["rules.md"]?.utf8.count == RepositorySnapshot.maxFileBytes)
    }

    @Test func aFileOverTheReadCapThrowsWithItsPath() throws {
        let checkout = try makeCheckout(["REVIEW.md": "@rules.md"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try Data(repeating: 0x61, count: RepositorySnapshot.maxFileBytes + 1)
            .write(to: checkout.appending(path: "rules.md"))
        #expect(throws: SnapshotReadError(path: "rules.md", reason: .tooLarge)) {
            try RepositorySnapshot(directory: checkout)
        }
    }

    @Test func aFileThatIsNotUTF8ThrowsWithItsPath() throws {
        let checkout = try makeCheckout(["REVIEW.md": "@rules.md"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: checkout.appending(path: "rules.md"))
        #expect(throws: SnapshotReadError(path: "rules.md")) {
            try RepositorySnapshot(directory: checkout)
        }
    }

    @Test func skippingFoldersCanBeChanged() throws {
        let checkout = try makeCheckout([
            "build/Gen/REVIEW.md": "- `x`",
            "Vendor/X/REVIEW.md": "- `y`"
        ])
        defer { try? FileManager.default.removeItem(at: checkout) }
        let none = try RepositorySnapshot(directory: checkout, skippingFolders: [])
        #expect(none.files.keys.sorted() == ["Vendor/X/REVIEW.md", "build/Gen/REVIEW.md"])
        let vendor = try RepositorySnapshot(directory: checkout, skippingFolders: ["Vendor"])
        #expect(vendor.files.keys.sorted() == ["build/Gen/REVIEW.md"])
    }

    @Test func nestedCheckoutsAreNotWalked() throws {
        let checkout = try makeCheckout([
            "REVIEW.md": "- `x`",
            ".claude/worktrees/w/.git": "gitdir: x",
            ".claude/worktrees/w/REVIEW.md": "@rules.md",
            ".claude/worktrees/w/Example/REVIEW.md": "- `y`",
            "Modules/Sub/.git": "gitdir: y",
            "Modules/Sub/Docs/REVIEW.md": "- Keep it clean"
        ])
        defer { try? FileManager.default.removeItem(at: checkout) }
        let snapshot = try RepositorySnapshot(directory: checkout)
        #expect(snapshot.files.keys.sorted() == ["REVIEW.md"])
        #expect(ReviewMDLinter().lint(snapshot).passes)
    }

    @Test func aCheckoutWithoutReviewFilesIsEmpty() throws {
        let checkout = try makeCheckout(["README.md": "# Hello"])
        defer { try? FileManager.default.removeItem(at: checkout) }
        #expect(try RepositorySnapshot(directory: checkout).files.isEmpty)
    }

    /// The same check the README suggests adding to your own test target, run against
    /// this repository's own REVIEW.md.
    @Test func thisRepositorysOwnReviewFilePasses() throws {
        let repoRoot = URL(filePath: #filePath)
            .deletingLastPathComponent()   // ReviewMDLintTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repository root
        let snapshot = try RepositorySnapshot(directory: repoRoot)
        #expect(snapshot.files["REVIEW.md"] != nil, "No REVIEW.md at \(repoRoot.path)")
        let report = ReviewMDLinter().lint(snapshot)
        #expect(report.findings.isEmpty, "\(report.findings.map(\.message))")
        #expect(report.appliedIncludes == ["review-house-rules.md"])
    }
}
