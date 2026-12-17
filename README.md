# ReviewMDLint

A small Swift package that lints a repository's `REVIEW.md` files, the review rules Claude Code's `/code-review` follows since v2.1.333, before you merge them.

Independent project; not affiliated with or endorsed by Anthropic. This repository is the runnable demo for an article. It's tagged, tested and usable as-is; depend on a release (`from: "1.0.0"`) rather than tracking `main`.

- **Blocking** findings: a limit documented on [Customize Code Review](https://code.claude.com/docs/en/code-review-customize) (the page for the managed GitHub service) means something you wrote would be skipped or left as plain text. Fail CI on these. The [local review docs](https://code.claude.com/docs/en/code-review-local) share the subdirectory skip list but say nothing about includes or links, and [Claude Code 2.1.337](https://code.claude.com/docs/en/changelog) fixed local `/code-review` skipping rules past 150,000 bytes. One file feeds both, so the linter checks the service's documented limits.
- **Advisory** findings: my own house convention, not Anthropic's. A rule that leans on a word like "clean" or "properly", or names no path, type or symbol in backticks, is hard for any reviewer to check against a diff. These never fail CI.

Article: [Claude Code Now Follows Your REVIEW.md. Lint It Like Code.](https://medium.com/@er.rajatlakhina/claude-code-now-follows-your-review-md-lint-it-like-code-33d948600d44)

![Two iPhone Simulator screenshots of the demo app. Left, the first draft fails with 2 blocking and 3 advisory findings. Right, the fixed version passes with none.](docs/simulator.png)

The same screens, straight from the Simulator run: [first draft](Demo/Screenshots/first-draft.png), [fixed](Demo/Screenshots/fixed.png).

![Diagram of what reaches Claude Code's reviewer from REVIEW.md: five documented gates (include lines, include count, bytes, links, subdirectory files) and what ReviewMDLint flags.](docs/diagram.png)

## What it checks

Every blocking check maps to a documented sentence, on [Customize Code Review](https://code.claude.com/docs/en/code-review-customize) unless the row names another source or says the docs are silent. Findings where the docs are silent (including byte or link overflows caused only by a repeated include line) carry the origin `.cautiousReading` (the demo app labels them "Cautious reading"):

| `Finding.Code` | Documented limit |
|---|---|
| `includeNotAtRoot` | "a path into a subdirectory such as `@docs/review-rules.md` isn't included" (skill files excepted) |
| `includeHasSpace` | "use a name without spaces" |
| `includeNotAlone` | The docs define an include as "a line … with only `@` and the file name on it" and don't say what happens otherwise; the linter treats `- @rules.md`, `> @rules.md`, `**@rules.md**` or `@rules.md (UI)` as plain text |
| `includeMissing` | "A line whose name matches no file beside `REVIEW.md` stays in `REVIEW.md` as plain text"; names must match "exactly, including case" (checked against the real directory listing, so it works on a case-insensitive Mac disk too) |
| `nestedInclude` | "An `@` line in an included file or in a subdirectory `REVIEW.md` stays as plain text". A skill line there is reported as a cautious reading; the docs say only that skill files differ |
| `tooManyIncludes` | "include at most eight different files"; "The skill file counts toward the limits of eight files and 150,000 bytes", and a repeated skill line "counts again toward the eight". A skill line that matches no file is "skipped and counted"; the linter assumes (cautious reading) that it also uses a slot, as does a skill line skipped for sitting in a code fence or HTML block, being a symbolic link or being too large, a symlinked root include, and any file skipped for the byte budget, and labels a `tooManyIncludes` that only those slots caused `.cautiousReading` |
| `includeOverByteBudget` | "keep `REVIEW.md` and the files it includes under 150,000 bytes combined. A file that would reach the byte limit is skipped whole" |
| `rootTooLarge` | The same limit when `REVIEW.md` alone reaches 150,000 bytes (the docs don't describe this case; no include could fit) |
| `skillTooLarge` | "keep `SKILL.md` at 30,000 bytes or less" |
| `skillIsSymlink` | "If the file or a folder in its path is a symbolic link, replace the link with a copy" |
| `includeIsSymlink` | Not described by the docs (cautious reading): an included rules file beside `REVIEW.md` that is a symbolic link. The docs describe links only for `REVIEW.md` and skill files, so commit a copy |
| `reviewFileIsSymlink` | [Changelog 2.1.285](https://code.claude.com/docs/en/changelog): the Code Review check run says "when REVIEW.md is a symbolic link" that it wasn't applied (root file per the changelog; subdirectory files reported as a cautious reading) |
| `includeInsideCodeFence` | For skill lines: "keep the `@` line out of code fences". Reported for other include lines too, since the docs don't say what happens to them |
| `includeInsideHTMLBlock` | For skill lines: "Close every HTML comment and every `<pre>`, `<script>`, `<style>`, or `<textarea>` block above it". Reported for other include lines too |
| `tooManyLinks` | "keep Markdown links at 64 or fewer across `REVIEW.md` and the files it includes … Past that limit, the review skips your whole root `REVIEW.md`". Also checked per subdirectory `REVIEW.md`, since the [troubleshooting page](https://code.claude.com/docs/en/code-review-troubleshooting#the-check-run-mentions-review-md) lists too many links as a reason a subdirectory file is skipped; there every link counts, web, mailto and `#` included, because the docs state that exemption only for the root and its includes (`.cautiousReading` when only those push it over) |
| `subdirectoryFileIgnored` | A subdirectory `REVIEW.md` under `Tests`, `Example`, `Demo`, `Pods`, `Carthage`, `Generated`, `__Snapshots__` and the rest of the documented list is skipped (whole folder names, any case: `Tests/` matches, `MyAppTests/` doesn't) |
| `subdirectoryFilesOverByteBudget` | "keep the subdirectory `REVIEW.md` files within 150,000 bytes in total" for the paths a pull request changes. The linter can't know those paths, so it checks all of them together (cautious reading) |

Not checked, because the linter can't see them:

- Whether your branch is protected. The docs say includes and subdirectory files apply only from a protected branch, that lowering severity, excluding paths and capping nits are honored only from the root file (or a file beside it) on a protected default branch, and that no `REVIEW.md` is read when protection can't be confirmed. That includes a pull request into a branch protected only by a classic rule (a common setup for `release/*`) while the default branch is unprotected: nothing is read. Code Review counts a classic rule or a ruleset on the default branch, and only a ruleset on other branches; a ruleset must restrict updates, or require pull requests with at least one approval that is dismissed on a new push or must come after the last push ([What counts as branch protection](https://code.claude.com/docs/en/code-review-customize#what-counts-as-branch-protection)).
- On an unprotected default branch, an `@` line naming a file the pull request changes: "the line is left out".
- A link to a file or folder the pull request changes. The [troubleshooting page](https://code.claude.com/docs/en/code-review-troubleshooting#the-check-run-mentions-review-md) says the review then skips the whole `REVIEW.md` if it can't leave out only the lines with that link. Writing repository paths as plain text instead of links avoids it.
- A very large pull request. [Changelog 2.1.285](https://code.claude.com/docs/en/changelog) says the check run reports when `REVIEW.md` wasn't applied "on a very large pull request"; the docs give no size, so the linter can't predict it.
- A malformed Markdown link, which the same page says makes the review skip the file. The linter doesn't parse Markdown strictly enough to spot one.

The advisory checks are `vagueRule`, `unscopedRule` and `includeUnderExclusionHeading` (an `@` line under a heading like "Do not report": Code Review "puts the file's contents in place of that line", so its rules would land in that section). The word list is `ReviewMDLinter.defaultVagueTerms`; pass your own with `ReviewMDLinter(vagueTerms:)`.

## Use it in your app

Add the package to a test target. The library needs Swift 6 tools (Xcode 16 or later) and iOS 16 or macOS 13; the demo app needs iOS 18. It's tested with Xcode 27.3 (Swift 6.4.4) on macOS 27.3 locally, and in CI on GitHub's `macos-26` image with Xcode 26.6; it's untested below Xcode 26.6. In `Package.swift`:

```swift
.package(url: "https://github.com/rajatslakhina/review-md-lint-article-demo", from: "1.0.0"),
// and in your test target's dependencies:
.product(name: "ReviewMDLint", package: "review-md-lint-article-demo")
```

In an Xcode app project: File > Add Package Dependencies, paste the URL, and add only the `ReviewMDLint` product to your unit test target. (`ReviewMDLintSamples` holds the demo data; SwiftPM builds only the products you add.)

Then add one test. Adjust the `deletingLastPathComponent()` calls to how deep the test file sits:

```swift
import Foundation
import Testing
import ReviewMDLint

@Test func reviewRulesReachTheReviewer() throws {
    let repoRoot = URL(filePath: #filePath)
        .deletingLastPathComponent()   // AppTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // repository root
    let snapshot = try RepositorySnapshot(directory: repoRoot)
    // Guards against a miscounted path: an empty snapshot would pass silently.
    #expect(snapshot.files["REVIEW.md"] != nil, "No REVIEW.md at \(repoRoot.path)")
    let report = ReviewMDLinter().lint(snapshot)
    #expect(report.blocking.isEmpty, "\(report.blocking.map(\.message))")
}
```

`RepositorySnapshot(directory:)` reads the root `REVIEW.md`, every file it includes (matched with exact case), and every subdirectory `REVIEW.md`. By default it doesn't walk into `.git`, `.build`, `.swiftpm`, `build`, `DerivedData`, `SourcePackages`, `Pods`, `Carthage` or `node_modules`, so build output and dependency checkouts don't fail your CI; pass `skippingFolders:` to change that. It also skips any folder with its own `.git`, such as Claude Code worktrees and submodules. Files must be UTF-8; anything else throws `SnapshotReadError` naming the file. A `REVIEW.md` under a folder Code Review skips (a test fixture under `Tests/`, say) is reported as `subdirectoryFileIgnored` without being read; pass its folder in `skippingFolders:` if it's deliberate.

`#filePath` points at your source checkout, so run this test with `swift test`, `xcodebuild test` or on a Simulator, not on a physical device. This repository runs the same check on its own [`REVIEW.md`](REVIEW.md) in `DiskSnapshotTests`.

## Run the demo

1. Clone the repo and open `Demo.xcodeproj`.
2. Pick an iPhone Simulator and press Build & Run.

No other setup. The app lints two versions of one iOS team's review setup (`Sources/ReviewMDLintSamples/SampleRepos.swift`): a first draft and the fixed version. Launch with `-sample fixed` to open the second one; the segmented control switches between them.

To run what the "Verification status" below reports: `bash Scripts/verify.sh` (it deletes `.build` and `build`, creates and deletes a Simulator device, and overwrites `Demo/Screenshots/`).

## Honest limits

- It reads text only. It can't see whether your default branch is protected or which files a pull request changes (see "Not checked" above), and it doesn't run a review. A lint with no findings means no limit it checks would skip anything, assuming a protected branch (severity changes and exclusions only from a protected default branch), and every list item passes the advisory heuristics (a code span, none of the listed vague words). It doesn't mean the reviewer will follow your rules.
- It doesn't read through symbolic links or non-regular files: a linked `REVIEW.md`, include or skill is recorded with empty text, and a file over 10,000,000 bytes throws `SnapshotReadError`, so a link to `/dev/zero` or outside the checkout can't hang the test or leak into the snapshot.
- A UTF-8 byte-order mark at the start of a file is dropped before linting, so it can't hide an `@` line or heading on line 1; its 3 bytes aren't counted toward 150,000.
- A code span that wraps onto a second line isn't recognized as one: an `<!--` or `<pre>` inside it is read as opening a block, which can hide include lines below it or report them as inside a block. Keep backticked HTML on one line.
- Names that differ only in Unicode normalization (`é` precomposed vs `e` plus a combining accent) are treated as the same file; Code Review, which matches names exactly, may not.
- Link counting errs toward too many: every `](` and every `][` on a line counts, links in code blocks count, and so do reference and footnote definitions. Links in included skill files don't count, as the docs say. It doesn't recognize autolinks with a non-web scheme (`<file:docs/rules.md>`), HTML `<a href>` or shortcut references written as a bare `[label]`, which could make it count too few if you use those.
- A line counts as an include when `@` is followed by a relative file path: segments of letters (any script), digits, `.`, `_`, `-`, `+` and `~`, ending in an extension such as `.md`. So `@alice`, `@MainActor` and `@Environment(\.dismiss)` stay ordinary text. A lone include with trailing punctuation (`@rules.md.`) is reported as not alone. An include path inside a blockquote, heading or emphasis (`> @rules.md`, `# @rules.md`, `**@rules.md**`) is reported as not alone, since Code Review leaves those lines as plain text. When other words follow on the same line, the path must end in `.md` or contain a `/` to be reported as an include that isn't alone, so `@alice.smith please check` stays a rule. Include lines inside an HTML comment that closes are assumed to be commented out and take no slot; the docs don't say so, so this and extensionless names (`@rules`, see the next bullet) are the places the linter may count too few include slots; inside a `<pre>`, `<script>`, `<style>` or `<textarea>` block they're reported. Those tags open a block only at the start of a line, so `<script>` mentioned in prose doesn't; an HTML comment opens one anywhere.
- Small heuristics: any line starting with `#` counts as a heading for the exclusion-heading check (setext headings, text underlined with `===` or `---`, aren't recognized), and a heading counts as an exclusion when it starts with one of these whole words or phrases (any case, curly apostrophes allowed): "Do not report", "Don't report", "Dont report", "Do not flag", "Don't flag", "Never report", "Out of scope", "Skip", "Skipped", "Ignore", "Exclude", "Excluded", "Exclusion", "Exclusions" (so "Ignored errors must be logged" doesn't count); rule and link checks also run on lines inside HTML comments; an `@` line with no `.` in the name (`@rules`, `@docs/review-rules`) is treated as a mention, not an include; and a name with a space that doesn't end in `.md` (`@ui rules.txt`), or a line of more than three words that ends in `.md` (`@ios-leads approve any change to REVIEW.md`), is treated as prose and not reported.
- Link counting counts every `][`, so a Swift subscript like `grid[i][j]` inside a code span counts as a link; and the default `skippingFolders` includes any folder named `build`, where Code Review would still read a `REVIEW.md`. Pass your own `skippingFolders` if that matters to you. The default also skips `Pods` and `Carthage`, so a `REVIEW.md` you put there isn't reported (Code Review skips it too); pass `skippingFolders:` without them to catch one.
- A folder with its own `.git` (a Claude Code worktree under `.claude/worktrees/`, another git worktree, or a submodule) isn't walked, because Code Review never reads it as part of this repository. A `REVIEW.md` in vendored code committed directly (for example `Vendor/`, `third_party/`, `External/`) is reported as `subdirectoryFileIgnored` and fails CI; pass those folders in `skippingFolders:` (exact name, case-sensitive).
- It doesn't follow headings through included files. If an included file ends under a heading like "Do not report", root rules after its `@` line land in that section once pasted, and the linter doesn't flag it. End included files without an exclusion section, or put a heading right after each `@` line.
- An `@` line indented four or more spaces after a blank line (a CommonMark indented code block) is treated as a live include. Fence markers inside an HTML comment or a `<pre>`, `<script>`, `<style>` or `<textarea>` block are treated as block text, and headings there don't count.
- A `REVIEW.md` directly inside a symlinked folder is reported as `reviewFileIsSymlink`; one nested deeper inside that folder isn't found, and Code Review won't see it either, because git stores the folder as a link. Commit real folders.
- It reads the working tree, not git. An untracked or gitignored include passes locally but is plain text to Code Review, so run the test on a clean CI checkout.
- It doesn't flag exclusions, severity lowering or nit caps written in a subdirectory `REVIEW.md`; the docs honor those only from the root file.
- It doesn't check what an included skill loses on the way. The docs say only the body of `SKILL.md` reaches the review, `!` commands and `$ARGUMENTS` aren't run or filled in, some characters are rewritten, and exclusions or Nit caps written in a skill aren't honored; scripts, linked files and `@file` references in a skill aren't followed, and links to repository files arrive as plain text or a placeholder, so state in words what they point to. Keep those in `REVIEW.md` or a file beside it.
- It looks for files named exactly `REVIEW.md`. The docs don't say whether `Review.md` counts, so a file with other capitalization isn't linted.
- The limits are the ones documented on 17 December 2026. If Anthropic changes them, the constants in `ReviewMDLinter` and their boundary tests change together.
- The advisory checks are a heuristic. A word list can't judge whether a rule is right, and a precise rule about the wrong thing is still the wrong thing. Anthropic's own sample rules ("New API routes have an integration test") get an `unscopedRule` note, which is the point of the convention: say which folder.

## Questions you might have

**How is this different from SwiftLint or Danger?** Those check your code. This checks the rule file that steers the reviewer, which nothing else looks at until a review quietly ignores part of it.

**Why not put review rules in CLAUDE.md?** Locally, a broken `CLAUDE.md` rule is reported as a Nit, and below `max` effort on Fable models and Claude Opus 5.5 or later `/code-review` hides nits by default (in the terminal; from 2.1.347 also in `claude -p` and the Agent SDK; from 2.1.348 in VS Code, the desktop app and cloud sessions); a finding marked as a REVIEW.md violation still shows ([local review docs](https://code.claude.com/docs/en/code-review-local#show-nits-and-pre-existing-bugs)). Customize Code Review also documents escalating from REVIEW.md ("treating any `CLAUDE.md` violation as Important"); the local review docs don't say whether that brings a `CLAUDE.md` finding back from the hidden Nits, so keep rules you need enforced in REVIEW.md. Lowering severity, exclusions and nit caps go in `REVIEW.md` too (honored from a protected default branch).

**What does it cost?** One unit test. This repository's 115 tests run in under two seconds; the disk walk grows with the checkout, so a large repo adds time. No network, no model calls.

**Doesn't the Code Review check run report this already?** Only some of it. [Customize Code Review](https://code.claude.com/docs/en/code-review-customize#include-other-files-in-review-md) says a line whose name matches no file "stays in `REVIEW.md` as plain text, and the check run doesn't report it as a skipped include", and the same goes for a skill path with a space (`.claude/skills/my skill/SKILL.md`). A local `/code-review` has no check run; it can print "REVIEW.md wasn't followed" ([changelog 2.1.335](https://code.claude.com/docs/en/changelog)), but the docs don't say it names a missing or skipped include. And the check run only tells you after the rules have merged.

**Does it catch a REVIEW.md that turns review off?** No. It doesn't judge what your exclusions or severity changes say; a "Do not report" line covering `Sources/` passes. Treat these files like CI config: add a CODEOWNERS entry for `REVIEW.md`, every file it includes, any included `.claude/skills/*/SKILL.md`, your `CLAUDE.md` files (Code Review also reads them as project context), and the test and CI workflow that run this lint (a bare `REVIEW.md` pattern in CODEOWNERS already covers subdirectory files). Then turn on "Require review from Code Owners" in the default branch's ruleset or protection rule, or the entry only requests a review.

**Why not ask Claude to check REVIEW.md?** These limits are exact counts and file locations: 64 links, 8 slots, 150,000 bytes, which folder a file sits in. A deterministic test gives the same answer on every run, costs nothing, runs in CI before merge, and needs no model or network. Use `/eval-builder` for the part a model is good at: whether a rule changes what the reviewer catches.

**Do precise rules actually change what the reviewer flags?** I haven't measured it. `/eval-builder` (beta on paid Claude plans, [changelog](https://code.claude.com/docs/en/changelog)) runs `/code-review` on your past pull requests, so you can compare a vague and a precise `REVIEW.md` on your own history ([requirements](https://code.claude.com/docs/en/eval-builder#requirements): Claude Code v2.1.346 or later (the changelog lists it under 2.1.347), a Claude subscription rather than an API key, telemetry on, a full clone with bug-fix history, a session model other than Claude Opus 5, Git Bash on native Windows; not available to HIPAA-enabled organizations; runs count toward your usage). Scores are for local `/code-review`; the GitHub service runs its own review, so its results can differ.

**Why a Swift package and not a script?** iOS teams already run `swift test` or `xcodebuild test` in CI, so the check lands in an existing job with no new runtime. The logic is plain string handling you could port.

**Does it run on Xcode Cloud?** It needs the source checkout, because `#filePath` points into it. Run it in a step that has the clone, for example `swift test --package-path "$CI_PRIMARY_REPOSITORY_PATH/<folder with the Package.swift that holds this test>"` in an Xcode Cloud `ci_scripts/ci_post_clone.sh`, or in a separate CI job. If a test action runs somewhere without the checkout, the guard `#expect` on `REVIEW.md` fails loudly instead of passing.

**Does it run on Linux CI?** It uses only Foundation and Swift Testing, but it's verified only on macOS; Linux is untested.

**Can I run it without a test target, as a CLI or a GitHub Action?** Not out of the box: the package ships a library only. Any Swift test target works, including a tiny package that exists just to hold this test, and `swift test` in CI runs it.

**Does it check CLAUDE.md?** No. The Code Review docs give include, link and byte limits only for `REVIEW.md`; `CLAUDE.md` is read as project context.

**We're on GitLab or Bitbucket. Does this apply?** Partly. A local `/code-review` follows the root `REVIEW.md` from your `origin` remote's default branch ([local review docs](https://code.claude.com/docs/en/code-review-local#what-the-review-reads-and-edits)), and `--comment` can post to a [GitLab merge request](https://code.claude.com/docs/en/code-review-local#post-findings-to-a-gitlab-merge-request); the docs don't mention Bitbucket. The local docs don't say whether a local review expands includes or limits links, so the include and link findings describe the GitHub service's documented behaviour; the byte limit was fixed locally in 2.1.337. Branch protection and the check run belong to the managed GitHub service.

**Do I need the Code Review service?** Not for local reviews: `/code-review` "works on any plan" ([local review docs](https://code.claude.com/docs/en/code-review-local)) and follows the root `REVIEW.md` from v2.1.333. The managed GitHub service is for Team and Enterprise plans and isn't available with Zero Data Retention, the HIPAA configuration or customer-managed encryption keys ([Code Review](https://code.claude.com/docs/en/code-review#availability)).

**We run Claude in our own CI with the GitHub Action. Does REVIEW.md apply?** The docs describe `REVIEW.md` for the managed Code Review service and local `/code-review`; the [GitHub Actions page](https://code.claude.com/docs/en/github-actions) doesn't mention it, so don't assume a workflow follows it or its limits.

**Does it work in cloud sessions?** `/code-review` in cloud sessions follows `REVIEW.md` since 2.1.341 ([changelog](https://code.claude.com/docs/en/changelog)); local terminal reviews since 2.1.333.

**Does `/code-review ultra` follow REVIEW.md?** The [ultrareview docs](https://code.claude.com/docs/en/ultrareview) don't mention `REVIEW.md`, and the local review docs describe it only for the local review, so don't assume ultrareview applies it or its limits.

**Our app lives in `ios/` inside a monorepo. Where do I point it?** At the git repository root, not `ios/`. Code Review's root `REVIEW.md` and its includes sit at the git root; `ios/REVIEW.md` is a subdirectory file (it can't include files, and its exclusions and severity changes aren't honored). Count `deletingLastPathComponent()` up to the folder that holds `.git`.

**Which branch should I lint?** Code Review reads `REVIEW.md` from the default branch (or a protected base branch), never from the pull request's own changes, so a PR that edits `REVIEW.md` isn't reviewed by its own new rules. Run the test in CI on pull requests and make it a required status check in your branch ruleset, so a rule file with a blocking finding can't merge (the cases under "Not checked" still can).

**Can I turn the advisory checks off, or change the word list?** Assert on `report.blocking`, as the snippet does, and advisory findings never fail the test. To change what counts as vague, pass `ReviewMDLinter(vagueTerms:)`.

**Does local `/code-review` still say "Important"?** Not since 2.1.347: "Important" is gone from local findings, because any finding with no label is important ([changelog](https://code.claude.com/docs/en/changelog)). The docs pages, the local review page included, still list the label, and the Code Review service uses it, which is why this repo's `REVIEW.md` keeps a "What Important means here" section.

## Verification status

Verified on macOS 27.3 with Xcode 27.3 (Swift 6.4.4) by `bash Scripts/verify.sh`, for the source tree whose `bash Scripts/source-hash.sh` is `ea0f23fa1ed24399d4e9491dec4ae8fdccf6426ffcbde68e999804419dfdd037` (Package.swift, Sources, Tests, Demo app, project, scripts and this repo's REVIEW.md files; not README, docs or screenshots). That tree is what v1.0.0 tags.

- `rm -rf .build && swift build -Xswiftc -warnings-as-errors`: succeeded; `swift build --build-tests -Xswiftc -warnings-as-errors`: succeeded.
- `swift test --no-parallel`: 115 tests in 4 suites passed.
- `Demo.xcodeproj` built for a new iPhone 18 Pro Simulator (iOS 27.3); both samples launched, the app was still running after each launch, and the screenshots in `Demo/Screenshots/` come from that run. The device was deleted afterwards.
- CI: passed on GitHub's `macos-26` image with Xcode 26.6 (Swift 6.3.3): build with warnings as errors, 115 tests, and the demo app built and launched on the iOS Simulator ([run 50107008376](https://github.com/rajatslakhina/review-md-lint-article-demo/actions/runs/50107008376)).
- Full log: `verify.log`, attached to the v1.0.0 release.

## Sources

- [Claude Code changelog, v2.1.333](https://code.claude.com/docs/en/changelog): "Added REVIEW.md support to `/code-review`: local reviews now follow the root REVIEW.md on your repository's default branch"
- [Customize Code Review](https://code.claude.com/docs/en/code-review-customize): most limits in the table above (rows citing another source, or saying the docs are silent, are marked)
- [/eval-builder docs](https://code.claude.com/docs/en/eval-builder): what it needs to run
- [Review locally with /code-review](https://code.claude.com/docs/en/code-review-local): which copy a local review reads (subdirectory files since v2.1.334), and how nits and REVIEW.md violations are shown
- [Claude Code changelog, v2.1.347](https://code.claude.com/docs/en/changelog): "Important" removed from local findings; `/eval-builder` (beta on paid Claude plans)
- [Claude Code changelog, v2.1.285, v2.1.335, v2.1.337 and v2.1.341](https://code.claude.com/docs/en/changelog): the check run reports a symlinked REVIEW.md as not applied; local `/code-review` can print "REVIEW.md wasn't followed"; cloud sessions follow REVIEW.md since v2.1.341; local `/code-review` stopped skipping rules past 150,000 bytes
- [Code Review troubleshooting](https://code.claude.com/docs/en/code-review-troubleshooting#the-check-run-mentions-review-md): too many links, a malformed link, or a link to a changed file can make the review skip a REVIEW.md

## License

MIT. See [LICENSE](LICENSE).
