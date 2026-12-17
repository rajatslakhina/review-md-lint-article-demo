import ReviewMDLint

/// Two versions of one iOS team's review setup: the first draft, and the version after
/// the lint findings were fixed. The demo app and the tests both use these.
public enum SampleRepos {
    public struct Sample: Sendable, Identifiable {
        public let id: String
        public let title: String
        public let snapshot: RepositorySnapshot
    }

    public static let all: [Sample] = [firstDraft, fixed]

    // MARK: - First draft

    public static let firstDraft = Sample(
        id: "first-draft",
        title: "First draft",
        snapshot: RepositorySnapshot(files: [
            "REVIEW.md": """
            # Review instructions

            ## What Important means here

            Important means a crash, a data race, data loss or a privacy leak.
            Style and naming are Nit at most.

            ## Always check

            - No `@MainActor` on types under `Sources/Domain/`
            - SwiftUI views are clean and readable
            - Networking code handles errors properly
            - New screens are accessible

            @docs/review-ui.md
            @review-concurrency.md

            ## Do not report

            - Generated files under `Sources/Generated/`
            """,
            "docs/review-ui.md": """
            - No `URLSession` call inside a type that conforms to `View`
            """,
            "review-concurrency.md": """
            - No `Task.detached` outside `Sources/Infrastructure/`
            - No `nonisolated(unsafe)` without a comment that names the lock or queue guarding it
            """,
            "Example/REVIEW.md": """
            - In `Example/`, only report crashes
            """
        ])
    )

    // MARK: - Fixed

    public static let fixed = Sample(
        id: "fixed",
        title: "Fixed",
        snapshot: RepositorySnapshot(files: [
            "REVIEW.md": """
            # Review instructions

            ## What Important means here

            Important means a crash, a data race, data loss or a privacy leak.
            Style and naming are Nit at most.

            ## Always check

            - No `@MainActor` on types under `Sources/Domain/`
            - A `View` body has no `if`/`switch` deeper than two levels; extract a subview
            - Every `catch` under `Sources/Networking/` rethrows, maps to `NetworkError`, or logs with `Logger`; never an empty `catch {}`
            - Every new icon-only `Button` has a text label (a `Label` title or `accessibilityLabel`); a decorative `Image` uses `accessibilityHidden(true)`

            @review-ui.md
            @review-concurrency.md

            ## Do not report

            - Generated files under `Sources/Generated/`
            - In `Example/`, anything except crashes
            """,
            "review-ui.md": """
            - No `URLSession` call inside a type that conforms to `View`
            """,
            "review-concurrency.md": """
            - No `Task.detached` outside `Sources/Infrastructure/`
            - No `nonisolated(unsafe)` without a comment that names the lock or queue guarding it
            """
        ])
    )
}
