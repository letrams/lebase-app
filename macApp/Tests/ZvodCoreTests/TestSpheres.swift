import Foundation
@testable import ZvodCore

/// Вигадані сфери — для тестів, що перевіряють назви й аліаси (20.11 зашиті коди прибрано з ядра).
extension ProjectCode {
    static let pd = ProjectCode("pd")
    static let reader = ProjectCode("reader")
    static let sidekick = ProjectCode("sidekick")
    static let home = ProjectCode("home")
    static let lebase = ProjectCode("lebase")
    static let zvod = ProjectCode("zvod")
}

enum OwnerSpheres {
    static let spheres: [(code: String, title: String)] = [
        ("work", "Work"), ("shop", "Shop"), ("reader", "ReaderApp"), ("sidekick", "Sidekick"),
        ("home", "Home"), ("me", "Me"), ("lebase", "Lebase"), ("zvod", "Lebase-app"),
    ]
    /// Ставить ту саму карту щоразу (тести йдуть паралельно — значення однакове, тож гонки не шкодять); не скидається.
    static func install() {
        SphereAliases.current = SphereAliases.build(spheres: spheres, sectionTitles: ["Work", "Shop / PD", "ReaderApp", "zvod"])
    }
}

import Testing

/// Сфери з бази, а не з коду (20.11).
@Suite struct SphereAliasesTests {
    @Test func buildFromConfigAndSections() {
        let m = SphereAliases.build(spheres: OwnerSpheres.spheres, sectionTitles: ["Shop / PD", "ReaderApp — в циклі, не моє"])
        #expect(m["pd"] == "shop" && m["shop / pd"] == "shop")
        #expect(m["readerapp"] == "reader" && m["lebase-app"] == "zvod")
        #expect(m["lebase"] == "lebase", "код важливіший за чужу назву")
    }

    @Test func genericSectionsWithoutConfig() {
        // Без запису в карті — загальний розбір: «A / B» → A, інакше код з назви.
        #expect(TasksSectionKind(sectionTitle: "Garden / Patio") == .project(ProjectCode("garden"), notMine: false))
        #expect(TasksSectionKind(sectionTitle: "Університет") == .project(ProjectCode("universytet"), notMine: false))
    }

    @Test func findsToolsBeyondHomebrew() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let gh = dir.appendingPathComponent("gh")
        try "#!/bin/sh\n".write(to: gh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)
        #expect(Shell.find("gh", in: ["/nonexistent", dir.path]) == gh.path)
        #expect(Shell.searchDirs(env: ["PATH": "/x/bin"], home: "/h").contains("/h/.local/bin"))
        #expect(Shell.searchDirs(env: ["PATH": "/x/bin"], home: "/h").first == "/x/bin")
    }
}
