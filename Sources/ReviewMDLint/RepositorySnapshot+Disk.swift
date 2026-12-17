import Foundation

/// A file the linter needed couldn't be read as text.
public struct SnapshotReadError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Reason: Sendable, Equatable { case notUTF8, tooLarge }
    public let path: String
    public let reason: Reason
    public init(path: String, reason: Reason = .notUTF8) {
        self.path = path
        self.reason = reason
    }
    public var description: String {
        switch reason {
        case .notUTF8: "\(path) is not valid UTF-8 text"
        case .tooLarge: "\(path) is larger than \(RepositorySnapshot.maxFileBytes) bytes"
        }
    }
}

extension RepositorySnapshot {
    /// Folders `init(directory:)` doesn't walk into by default: version control, build
    /// output and dependency checkouts that Code Review wouldn't treat as your rules.
    public static let defaultSkippedFolders: Set<String> = [
        ".git", ".build", ".swiftpm", "build", "DerivedData", "SourcePackages",
        "Pods", "Carthage", "node_modules"
    ]

    /// The largest file `init(directory:)` reads, far above any limit Code Review
    /// documents; a bigger file throws instead of filling memory.
    public static let maxFileBytes = 10_000_000

    /// Reads what the linter needs from a checkout on disk: the root `REVIEW.md`, every
    /// file it includes that exists with exactly that name (case included, even on a
    /// case-insensitive disk), and every subdirectory `REVIEW.md` outside
    /// `skippingFolders`. `REVIEW.md` files and included files whose path holds a
    /// symbolic link are recorded in `symlinkedPaths` with empty text: it never reads
    /// through a link (the changelog and docs say Code Review doesn't apply a linked
    /// REVIEW.md or skill; for other includes the linter assumes the same, a cautious
    /// reading), so a link to
    /// `/dev/zero` or outside the checkout can't hang or leak into the snapshot. Only
    /// regular files are read, up to `maxFileBytes`.
    ///
    /// It reads the working tree, not git: an untracked or gitignored include passes
    /// here but is plain text to Code Review, so run it on a clean CI checkout.
    ///
    /// Lint the branch you're about to merge: Code Review reads `REVIEW.md` from the
    /// default branch (or a protected base branch) after it merges.
    ///
    /// - Throws: `SnapshotReadError` if a file it reads isn't UTF-8 or is larger than
    ///   `maxFileBytes`, or the file system
    ///   error if a file can't be read at all.
    public init(directory: URL, skippingFolders: Set<String> = RepositorySnapshot.defaultSkippedFolders) throws {
        let fileManager = FileManager.default
        let base = directory.resolvingSymlinksInPath().standardizedFileURL
        var files: [String: String] = [:]
        var symlinked: Set<String> = []

        /// True when every component of the path exists with exactly this spelling.
        func existsWithExactName(_ relativePath: String) -> Bool {
            var folder = base
            for component in relativePath.split(separator: "/").map(String.init) {
                guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path),
                      names.contains(component) else { return false }
                folder = folder.appending(path: component)
            }
            return true
        }

        func hasSymlink(_ relativePath: String) -> Bool {
            var path = base
            for component in relativePath.split(separator: "/").map(String.init) {
                path = path.appending(path: component)
                if (try? fileManager.destinationOfSymbolicLink(atPath: path.path)) != nil { return true }
            }
            return false
        }

        func read(_ relativePath: String) throws {
            let url = base.appending(path: relativePath)
            guard existsWithExactName(relativePath) else { return }
            // Checked before following the link, so a dangling link is recorded too.
            if hasSymlink(relativePath) {
                files[relativePath] = ""
                symlinked.insert(relativePath)
                return
            }
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { return }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { return }
            if (values.fileSize ?? 0) > RepositorySnapshot.maxFileBytes {
                throw SnapshotReadError(path: relativePath, reason: .tooLarge)
            }
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) else {
                throw SnapshotReadError(path: relativePath)
            }
            files[relativePath] = text
        }

        try read(ReviewMDLinter.rootPath)
        if files[ReviewMDLinter.rootPath] != nil, hasSymlink(ReviewMDLinter.rootPath) {
            symlinked.insert(ReviewMDLinter.rootPath)
        }
        if let root = files[ReviewMDLinter.rootPath] {
            let rootText = root.hasPrefix("\u{FEFF}") ? String(root.dropFirst()) : root
            for include in ReviewMDLinter.includeLines(in: rootText)
            where include.kind == .rootFile || include.kind == .skill {
                try read(include.target)
                if files[include.target] != nil, hasSymlink(include.target) {
                    symlinked.insert(include.target)
                }
            }
        }

        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        if let walker = fileManager.enumerator(
            at: base, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            for case let url as URL in walker {
                if skippingFolders.contains(url.lastPathComponent) {
                    walker.skipDescendants()
                    continue
                }
                // A nested checkout (a Claude Code worktree under .claude/worktrees/,
                // another git worktree, or a submodule) has its own .git; Code Review
                // never reads it as part of this repository.
                if fileManager.fileExists(atPath: url.appending(path: ".git").path) {
                    walker.skipDescendants()
                    continue
                }
                // The walker doesn't descend into a symlinked folder, so look for a
                // REVIEW.md inside it directly; it's recorded (not read) as a symlinked file.
                var isDirectory: ObjCBool = false
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true,
                   fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    let inside = url.appending(path: ReviewMDLinter.rootPath)
                    let path = url.standardizedFileURL.path
                    if fileManager.fileExists(atPath: inside.path), path.hasPrefix(prefix) {
                        let relative = String(path.dropFirst(prefix.count)) + "/" + ReviewMDLinter.rootPath
                        try read(relative)
                        if files[relative] != nil { symlinked.insert(relative) }
                    }
                    continue
                }
                guard url.lastPathComponent == ReviewMDLinter.rootPath else { continue }
                // Keep the link's own path (not its target's), so a symlinked
                // REVIEW.md is reported where it sits. Standardize the folder, which
                // exists, so a dangling link gets the same `/private` handling as `base`.
                let path = url.deletingLastPathComponent().standardizedFileURL
                    .appending(path: url.lastPathComponent).path
                guard path.hasPrefix(prefix) else { continue }
                let relative = String(path.dropFirst(prefix.count))
                if ReviewMDLinter.isSubdirectoryReviewFile(relative) {
                    // Under a folder Code Review skips, only the path matters: record it
                    // without reading, so a fixture that isn't UTF-8 can't throw.
                    if ReviewMDLinter.ignoredFolder(in: relative) != nil {
                        files[relative] = ""
                        continue
                    }
                    try read(relative)
                    if files[relative] != nil, hasSymlink(relative) { symlinked.insert(relative) }
                }
            }
        }
        self.init(files: files, symlinkedPaths: symlinked)
    }
}
