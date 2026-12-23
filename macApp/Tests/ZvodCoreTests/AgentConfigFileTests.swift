import Foundation
import Testing
@testable import ZvodCore

/// ST-41a: перелік налаштувань Claude Code у базі — дата, хто змінив, «Пізніше» до зміни файлів.
@Suite struct AgentConfigFileTests {
    @Test func author() {
        typealias F = AgentConfigFile
        #expect(F.author(subject: "агент 17.11: додай хук") == .agent)
        #expect(F.author(subject: "тред «x»: відповідь агента") == .agent)
        #expect(F.author(subject: "зводка 17.11 вручну: 2 задачі") == .agent)
        #expect(F.author(subject: "зводка 17.11") == .agent)
        #expect(F.author(subject: "модуль eng: зміна від агента") == .agent)
        #expect(F.author(subject: "хвости: закрито 2") == .me)
        #expect(F.author(subject: "налаштування claude") == .me)
        // Папка хуків: хоч один коміт агента — «агент»; без історії чи брудна без агента — невідомо.
        #expect(F.author(subjects: ["налаштування claude", "агент 17.11: додай хук"], dirty: false) == .agent)
        #expect(F.author(subjects: ["агент 17.11: додай хук"], dirty: true) == .agent)
        #expect(F.author(subjects: ["налаштування claude"], dirty: false) == .me)
        #expect(F.author(subjects: ["налаштування claude"], dirty: true) == nil)
        #expect(F.author(subjects: [], dirty: false) == nil)
    }

    @Test func noteAndStamp() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let d = cal.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 12))!
        #expect(AgentConfigFile(path: ".claude/settings.json", modified: d, author: .agent).note == "змінено 17.11 · агент")
        #expect(AgentConfigFile(path: ".mcp.json", modified: d).note == "змінено 17.11")
        let hooks = AgentConfigFile(path: ".claude/hooks", isDirectory: true, fileCount: 2, modified: d)
        #expect(hooks.label == ".claude/hooks/" && hooks.note == "2 файли · змінено 17.11")
        #expect(AgentConfigFile(path: ".claude/hooks", isDirectory: true, fileCount: 2, modified: d, author: .agent).note == "2 файли · змінено 17.11 · агент")
        #expect(AgentConfigFile(path: ".claude/hooks", isDirectory: true, fileCount: 5).note == "5 файлів")
        #expect(hooks.stamp != AgentConfigFile(path: ".claude/hooks", isDirectory: true, fileCount: 3, modified: d).stamp)
    }

    @Test func gatherAndSnooze() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("acf-\(UUID().uuidString)")
        try fm.createDirectory(at: base.appendingPathComponent(".claude/hooks"), withIntermediateDirectories: true)
        try "{}".write(to: base.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
        try "#!/bin/sh".write(to: base.appendingPathComponent(".claude/hooks/a.sh"), atomically: true, encoding: .utf8)
        try "#!/bin/sh".write(to: base.appendingPathComponent(".claude/hooks/b.sh"), atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: base) }
        let files = AgentConfigFile.gather(root: base, git: false)
        #expect(files.map(\.path) == [".claude/settings.json", ".claude/hooks"], "лише ті, що є")
        #expect(files[1].fileCount == 2 && files[0].modified != nil && files[0].author == nil)

        var f = HealthFacts()
        f.agentConfig = files.map(\.path)
        f.agentConfigFiles = files
        let item = try #require(HealthCheck.evaluate(f).first { $0.id == "agent-config" })
        #expect(item.level == .warning && item.fix == nil && item.configFiles == files)
        let today = "2026-11-19"
        let sn = HealthSnooze().snoozing(item, .week, now: DateFormats.isoDay.date(from: today)!)
        #expect(sn.hides(item, today: today))
        // Файл змінився — попередження повертається.
        f.agentConfigFiles[0].modified = Date(timeIntervalSince1970: 0)
        let changed = try #require(HealthCheck.evaluate(f).first { $0.id == "agent-config" })
        #expect(!sn.hides(changed, today: today))
    }

    @Test func ruleToastTexts() {
        #expect(ZvodkaRuns.ruleRememberTitle(source: "#client-acme") == "Запамʼятати: з «#client-acme» — сюди")
        #expect(ZvodkaRuns.ruleRememberedText(source: "#client-acme", sphereTitle: "Фриланс") == "Запамʼятав: з «#client-acme» → Фриланс")
        let long = ZvodkaRuns.ruleButtonFragment("міт: Weekly sync з Acme про демо і бюджет")
        #expect(long.count == 30 && long.hasSuffix("…"))
        #expect(ZvodkaRuns.ruleButtonFragment("«Slack» · #x") == "Slack · #x", "без «» — як у правилі")
    }
}
