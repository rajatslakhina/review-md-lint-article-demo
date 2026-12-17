# Review instructions for ReviewMDLint

## What Important means here

Important means a change that makes the linter miss a documented limit, report a limit
the docs don't state without saying so in its doc comment and the README (the cautious
readings are listed there), or crash on any input text. Wording and naming are Nit at most.

## Always check

- Every new `Finding.Code` has a test in `Tests/ReviewMDLintTests/` on each side of its boundary
- A change to `maxCountedLinks`, `maxIncludes`, `combinedByteLimit` or `maxSkillBytes` in `ReviewMDLinter` cites the Code Review docs page in the PR description and updates `README.md`
- No `split(separator: "\n")` in `Sources/`; use `whereSeparator: \.isNewline`, because `"\r\n"` is one `Character`

@review-house-rules.md

## Do not report

- Anything under `Demo/Screenshots/`
