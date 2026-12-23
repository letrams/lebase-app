import Foundation
import Testing
@testable import ZvodCore

@Suite struct GitCommitTests {
    @Test func commitsOnlyGivenPathsAndNothingIsNotAnError() throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repo) }
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        for a in [["init", "-q"], ["config", "user.email", "t@t"], ["config", "user.name", "t"]] { _ = try Shell.run(["git"] + a, cwd: repo) }
        try "a".write(to: repo.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        try "b".write(to: repo.appendingPathComponent("b.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["a.md", "b.md"], message: "init", repo: repo)
        try "a2".write(to: repo.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        try "b2".write(to: repo.appendingPathComponent("b.md"), atomically: true, encoding: .utf8)
        _ = try Shell.run(["git", "add", "b.md"], cwd: repo)          // чуже в індексі
        try Git.commit(paths: ["a.md"], message: "лише a", repo: repo)
        let st = try Shell.run(["git", "status", "--porcelain"], cwd: repo).stdout
        #expect(st.contains("b.md") && !st.contains("a.md"))
        #expect(throws: GitError.self) { try Git.commit(paths: ["a.md"], message: "ще раз", repo: repo) }
    }

    @Test func skipsPathsThatDoNotExistAnywhere() throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repo) }
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        for a in [["init", "-q"], ["config", "user.email", "t@t"], ["config", "user.name", "t"]] { _ = try Shell.run(["git"] + a, cwd: repo) }
        try "a".write(to: repo.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        try "b".write(to: repo.appendingPathComponent("b.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["a.md", "b.md", ".lebase/today.json"], message: "init", repo: repo)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("b.md"))   // видалений відстежуваний — комітиться
        try Git.commit(paths: ["b.md", ".lebase/today.json"], message: "геть b", repo: repo)
        #expect(try Shell.run(["git", "ls-files"], cwd: repo).stdout.trimmed == "a.md")
        #expect(throws: GitError.self) { try Git.commit(paths: [".lebase/today.json"], message: "нічого", repo: repo) }
    }
}
