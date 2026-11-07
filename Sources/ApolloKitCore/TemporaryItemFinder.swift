import Foundation

/// What a rule looks for in the per-user temporary folder (`$TMPDIR`), which lives outside the home folder.
public enum TemporaryItems: Sendable, Hashable {
    /// Working copies of `eas build --local`. EAS removes them only when a build finishes, so an
    /// interrupted build leaves a full copy of the project and its build output behind.
    case easLocalBuilds
    /// Caches that Node, Metro and Jest keep in the temporary folder and recreate on demand.
    case toolCaches
    /// Large folders no other rule explains, untouched for days.
    case largeLeftovers
}

/// Finds dev-tool leftovers in the temporary folder. Only direct children are considered, and only
/// real directories or files, so a symlink never leads a cleanup elsewhere.
struct TemporaryItemFinder: Sendable {
    struct Match: Sendable {
        let url: URL
        let displayName: String
        var minimumBytes: Int64 = 1
    }

    static let easWorkingDirectoryName = "eas-build-local-nodejs"
    static let toolCacheNames: Set<String> = ["node-compile-cache", "metro-cache"]
    /// Jest keeps `jest_<hash>`, Metro's file map `haste-map-*`.
    static let toolCachePrefixes = ["jest_", "haste-map-"]
    /// A build still running writes its top level every few minutes; an hour without changes means it stopped.
    static let easBuildIdleInterval: TimeInterval = 60 * 60
    static let leftoverMinimumBytes: Int64 = 1_000_000_000
    static let leftoverIdleInterval: TimeInterval = 3 * 24 * 60 * 60
    /// Folders macOS and the system's own services keep here.
    private static let systemOwnedPrefixes = ["com.apple.", "TemporaryItems"]
    private static let maximumActivityEntries = 20_000

    let temporaryDirectory: URL
    var now = Date()

    func find(_ kind: TemporaryItems) -> [Match] {
        switch kind {
        case .easLocalBuilds:
            let builds = temporaryDirectory.appendingPathComponent(Self.easWorkingDirectoryName)
            return entries(in: builds)
                .filter { isDirectory($0) && modificationDate(of: $0) < now.addingTimeInterval(-Self.easBuildIdleInterval) }
                .map { Match(url: $0, displayName: "EAS local build › \($0.lastPathComponent)") }
        case .toolCaches:
            return entries(in: temporaryDirectory)
                .filter { Self.isToolCache($0.lastPathComponent) }
                .map { Match(url: $0, displayName: $0.lastPathComponent) }
        case .largeLeftovers:
            return entries(in: temporaryDirectory)
                .filter { isDirectory($0) && !Self.isExplained($0.lastPathComponent) && !wasWrittenRecently($0) }
                .map { Match(url: $0, displayName: "Temporary › \($0.lastPathComponent)", minimumBytes: Self.leftoverMinimumBytes) }
        }
    }

    static func isToolCache(_ name: String) -> Bool {
        toolCacheNames.contains(name) || toolCachePrefixes.contains(where: name.hasPrefix)
    }

    /// Names another rule reports, or that belong to macOS, are never reported as unexplained leftovers.
    private static func isExplained(_ name: String) -> Bool {
        name.hasPrefix(".") || name == easWorkingDirectoryName || isToolCache(name)
            || systemOwnedPrefixes.contains(where: name.hasPrefix)
    }

    private func entries(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey]
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return children
            .filter { (try? $0.resourceValues(forKeys: Set(keys)))?.isSymbolicLink != true }
            .map(\.standardizedFileURL)
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private func modificationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
    }

    /// A folder too large to check fully counts as recent, so an unexplained folder is only listed when it is surely idle.
    private func wasWrittenRecently(_ folder: URL) -> Bool {
        let cutoff = now.addingTimeInterval(-Self.leftoverIdleInterval)
        if modificationDate(of: folder) > cutoff { return true }
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return true }
        var visited = 0
        while let url = enumerator.nextObject() as? URL {
            visited += 1
            if visited > Self.maximumActivityEntries { return true }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            if let modified = values.contentModificationDate, modified > cutoff { return true }
        }
        return false
    }
}
