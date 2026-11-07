import Foundation
import Testing
@testable import ApolloKitCore

@Suite struct TemporaryItemTests {
    private func age(_ url: URL, hours: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-hours * 60 * 60)], ofItemAtPath: url.path)
    }

    @Test func reportsStoppedEASBuildsAndToolCaches() async throws {
        let tree = try TemporaryTree()
        try tree.file("tmp/eas-build-local-nodejs/stopped/build/ios/app.ipa")
        try tree.file("tmp/eas-build-local-nodejs/running/build/ios/app.o")
        try age(tree.url("tmp/eas-build-local-nodejs/stopped"), hours: 5)
        try tree.file("tmp/node-compile-cache/v22/index")
        try tree.file("tmp/jest_dx/haste-map")
        try tree.file("tmp/com.apple.identityservicesd/cache")

        let report = try await DiskScanner(
            homeDirectory: tree.url("home"),
            tools: ToolEnvironment(runner: FakeToolRunner([:]), xcrun: nil, docker: nil),
            temporaryDirectory: tree.url("tmp")
        ).scan(enabledRuleIDs: ["system.easLocalBuilds", "system.temporaryToolCaches"], projectRoots: [])

        #expect(Set(report.items.map(\.displayName)) == ["EAS local build › stopped", "node-compile-cache", "jest_dx"])
    }

    @Test func largeLeftoversAreOnlyUnexplainedIdleFolders() throws {
        let tree = try TemporaryTree()
        try tree.file("tmp/old-vault/db.sqlite")
        try age(tree.url("tmp/old-vault/db.sqlite"), hours: 24 * 5)
        try age(tree.url("tmp/old-vault"), hours: 24 * 5)
        try tree.file("tmp/busy-vault/db.sqlite")
        try age(tree.url("tmp/busy-vault"), hours: 24 * 5)
        for name in ["metro-cache", "eas-build-local-nodejs", "com.apple.appstorecomponentsd", ".hidden"] {
            try tree.file("tmp/\(name)/data")
            try age(tree.url("tmp/\(name)/data"), hours: 24 * 5)
            try age(tree.url("tmp/\(name)"), hours: 24 * 5)
        }

        let matches = TemporaryItemFinder(temporaryDirectory: tree.url("tmp")).find(.largeLeftovers)
        #expect(matches.map(\.displayName) == ["Temporary › old-vault"])
        #expect(matches.allSatisfy { $0.minimumBytes == TemporaryItemFinder.leftoverMinimumBytes })
    }

    @Test func policyAllowsTemporaryContentsButNeverTheFolderOrItsNeighbours() throws {
        let tree = try TemporaryTree()
        let temporary = try tree.directory("folders/xy/T")
        let policy = SafetyPolicy(homeDirectory: tree.url("home"), temporaryDirectory: temporary)

        try policy.validate(temporary.appendingPathComponent("eas-build-local-nodejs/abc"))
        #expect(throws: SafetyPolicy.Violation.self) { try policy.validate(temporary) }
        #expect(throws: SafetyPolicy.Violation.self) { try policy.validate(tree.url("folders/xy/C/cache")) }
        #expect(throws: SafetyPolicy.Violation.self) { try policy.validate(tree.url("folders/xy")) }
    }
}
