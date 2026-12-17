import ReviewMDLint
import ReviewMDLintSamples
import SwiftUI

/// Launch with `-sample fixed` to open the fixed version; anything else opens the first
/// draft. The segmented control switches between them.
@main
struct DemoApp: App {
    var body: some Scene {
        WindowGroup {
            RootView(sampleID: UserDefaults.standard.string(forKey: "sample") ?? SampleRepos.firstDraft.id)
        }
    }
}

struct RootView: View {
    @State var sampleID: String
    private let linter = ReviewMDLinter()

    private var sample: SampleRepos.Sample {
        SampleRepos.all.first { $0.id == sampleID } ?? SampleRepos.firstDraft
    }

    var body: some View {
        let report = linter.lint(sample.snapshot)
        NavigationStack {
            List {
                Section {
                    SummaryCard(report: report)
                }
                if report.findings.isEmpty {
                    Section {
                        // Primary-colour text for contrast; only the icon is green.
                        Label {
                            Text("No limit the linter checks would skip anything, and every rule passes the advisory heuristics. Assumes REVIEW.md is read from a protected default branch.")
                        } icon: {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        }
                    }
                }
                if !report.blocking.isEmpty {
                    Section("Blocking: fails CI") {
                        ForEach(report.blocking, id: \.self) { FindingRow(finding: $0) }
                    }
                }
                if !report.advisory.isEmpty {
                    Section("Advisory: hard to check against a diff") {
                        ForEach(report.advisory, id: \.self) { FindingRow(finding: $0) }
                    }
                }
                Section("Files in this sample") {
                    ForEach(sample.snapshot.files.keys.sorted(), id: \.self) { path in
                        Text(path).font(.footnote.monospaced())
                    }
                }
            }
            .navigationTitle("REVIEW.md Lint")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top) {
                Picker("Sample", selection: $sampleID) {
                    ForEach(SampleRepos.all) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 6)
                .background(.bar)
            }
        }
    }
}

struct SummaryCard: View {
    let report: LintReport

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: report.passes ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(report.passes ? .green : .red)
                Text(report.passes ? "Passes: CI stays green" : "Fails: CI goes red")
                    .font(.headline)
            }
            Text("\(report.blocking.count) blocking · \(report.advisory.count) advisory")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    Text("Counted links").foregroundStyle(.secondary)
                    Text(verbatim: "\(report.countedLinks) / \(ReviewMDLinter.maxCountedLinks)")
                }
                GridRow {
                    Text("Include slots").foregroundStyle(.secondary)
                    Text(verbatim: "\(report.includeSlotsUsed) / \(ReviewMDLinter.maxIncludes)")
                }
                GridRow {
                    Text("Bytes").foregroundStyle(.secondary)
                    // Fixed en_US grouping so the screenshot reads the same in every locale.
                    Text(verbatim: "\(grouped(report.combinedBytes)) / \(grouped(ReviewMDLinter.combinedByteLimit))")
                }
            }
            .font(.footnote.monospacedDigit())
        }
        .padding(.vertical, 4)
    }

    private func grouped(_ value: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US")))
    }
}

struct FindingRow: View {
    let finding: Finding

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(finding.code.rawValue)
                    .font(.caption.monospaced().bold())
                Spacer()
                Text(originLabel)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (finding.origin == .houseConvention ? Color.orange : Color.red).opacity(0.15),
                        in: Capsule())
            }
            Text(location)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            // LocalizedStringKey renders the `code spans` in the message as code.
            Text(LocalizedStringKey(finding.message))
                .font(.footnote)
        }
        .padding(.vertical, 2)
    }

    private var originLabel: String {
        switch finding.origin {
        case .documentedLimit: "Documented limit"
        case .cautiousReading: "Cautious reading"
        case .houseConvention: "House convention"
        }
    }

    private var location: String {
        finding.line.map { "\(finding.path):\($0)" } ?? finding.path
    }
}
