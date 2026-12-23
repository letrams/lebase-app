import SwiftUI
import AppKit
import ZvodCore

/// lebase://debug/snapshot?view=splash&out=/abs/path.png — рендер view у PNG без знімка екрана (для перевірки макетів).
@MainActor
enum DebugSnapshot {
    static func render(_ name: String, to out: URL, dark: Bool = true) {
        if name.hasPrefix("module-diff:") {   // MOD-07c: знімок видимої панелі превʼю з позначками змін
            ModuleDiffController.shared.debugSnapshot(String(name.dropFirst("module-diff:".count)), to: out)
            return
        }
        if name == "quick", let v = QuickPanelController.shared.panel?.contentView,   // ⌥Space-панель як є
           let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out)
            return
        }
        if name == "window" || name == "key" || name == "notch" || name == "settings" || name == "onboarding" {   // вікно аппки як є: головне, ключове, налаштування або шторка «Біля камери»
            let w = name == "notch" ? NSApp.windows.first { $0 is NotchPanel && $0.isVisible }
                : name == "settings" ? NSApp.windows.first { $0.title == "Налаштування" && $0.isVisible }
                : name == "onboarding" ? NSApp.windows.first { $0.title == "Налаштування Lebase" }   // майстер, навіть на іншому Space
                : name == "key" ? (NSApp.keyWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.contentView != nil }) : NSApp.windows.first { $0.title == "Lebase" && $0.isVisible }
            guard let v = w?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out)
            return
        }
        let view: AnyView
        switch name {
        case "splash":
            let s = SplashView(status: "Збираю базу…", still: true)
            view = AnyView(s)
        case "week-card":   // FB-02 «Тиждень з Lebase»
            view = AnyView(WeekFeedbackCard(store: .shared).environmentObject(AppModel.shared).frame(width: 520).padding(20).background(Z.window))
        case "proposal-one", "proposal-multi", "proposal-similar", "proposal-added", "proposal-hidden":   // MAIN-40a
            let tasks: [String] = name == "proposal-multi"
                ? ["Надіслати Андрію дату релізу 2.4 до пт", "Оцінка PORT-214: кеш каталогу до пн", "Подякувати Ігорю за хотфікс"]
                : name == "proposal-similar" ? [AppModel.shared.tasks?.openItems.first?.text ?? "Підготувати план релізу"]
                : ["Надіслати Андрію дату релізу 2.4 до пт"]
            let key = "debug-" + name
            if name == "proposal-added" { TaskProposalStore.shared.set(key, .added([.init(text: tasks[0], sphere: "Робота", deadline: "пт 21.11")])) }
            else if name == "proposal-hidden" { TaskProposalStore.shared.set(key, .hidden) }
            else { TaskProposalStore.shared.set(key, nil) }
            view = AnyView(TaskProposalCard(key: key, tasks: tasks, project: AppModel.shared.focusProject, threadTitle: "Реліз 2.4")
                .environmentObject(AppModel.shared).frame(width: 640).padding(20).background(Z.window))
        case "toast-similar":   // MAIN-41b
            view = AnyView(Toast(text: "Задача → Фриланс", action: ToastAction(title: "Коментарем туди") {},
                                 extra: ToastExtra(pillAction: true, secondary: ToastAction(title: "Скасувати ⌘Z") {},
                                                   subtitle: "Схоже, вже є «Скинути клієнту Acme рахунок за жовтень»", mark: "≈", duration: 8))
                .frame(width: 600).padding(20).background(Z.window))
        case "base-move":   // SET-05a (2) перенос між дисками
            let st = BaseSyncModel(); st.moving = true; st.movingToICloud = true; st.moveProgress = (840, 1240)
            view = AnyView(BaseMoveProgress(st: st).padding(20).frame(width: 480).background(Z.window))
        case "skill-card":   // SET-04d «Скіл збору» з поточним станом бази (чернетка правки, оновлення)
            view = AnyView(ZvodkaSkillCard().environmentObject(AppModel.shared).frame(width: 760).padding(20).background(Z.window))
        case "rec-meetings":   // SET-13 «Запис мітів» — ідея
            view = AnyView(RecMeetingsIdea {}.frame(width: 740).padding(24).background(Z.window))
        case "channels":   // SET-03j: поповер «вибрати…» з файлом каналів
            let row = SourceRow(id: "claude.ai Slack", kind: .claude, title: "Slack", origin: "", role: "chats", state: .collecting, lastLine: "", server: "claude.ai Slack")
            let snap = SourceChannels.Snapshot(server: "claude.ai Slack", fetchedAt: "2026-11-20T10:00",
                                               items: ["#team-dev", "#releases", "#client-acme", "#design", "#random"].map { .init(name: $0, kind: "channel") } + [.init(name: "особисті повідомлення", kind: "dm")])
            view = AnyView(ChannelPicker(row: row, server: "claude.ai Slack", only: .constant("#team-dev, #releases, #old-chan"), snapshot: snap, find: {}, done: {})
                .environmentObject(AppModel.shared).background(Z.surface))
        case "source-tools":   // SET-03b: «Що вміє сервер»
            let tools = [("list_deals", "List deals in the pipeline"), ("get_deal", "Get one deal by id"), ("search_contacts", "Search contacts"),
                         ("create_deal", "Create a new deal"), ("update_deal", "Update deal fields"), ("list_users", "List CRM users"), ("send_email", "Send email to a contact")]
                .map { McpProbe.Tool(name: $0.0, summary: $0.1, writes: SourceToolGuard.blocks("mcp__x__" + $0.0)) }
            view = AnyView(ProbeToolsView(tools: tools, take: .constant(Set(tools.filter(McpProbe.defaultTake).map(\.name)))).frame(width: 600).padding(16).background(Z.window))
        case "channels-empty":
            let row = SourceRow(id: "claude.ai Slack", kind: .claude, title: "Slack", origin: "", role: "chats", state: .collecting, lastLine: "", server: "claude.ai Slack")
            view = AnyView(ChannelPicker(row: row, server: "claude.ai Slack", only: .constant(nil), snapshot: nil, find: {}, done: {})
                .environmentObject(AppModel.shared).background(Z.surface))
        case "module-intro":   // ST-03a: порожній стан модуля з шаблону / імпорту (manifest.intro)
            let json = #"{"id":"sprint","name":"Спринт","version":1,"apiVersion":1,"icon":"square.grid.2x2","origin":"import","description":"Завантаження команди на 2 тижні в годинах.","intro":["Налаштуй команду в ⚙ модуля","Клік на людину — її задачі"],"placement":{"tab":true},"reads":[],"writes":[],"settings":[{"key":"team","title":"Команда","type":"text"}],"sync":{"by":"script","every":"1d"}}"#
            let m = try! JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
            view = AnyView(ModulePanelStateView(manifest: m, state: .empty).environmentObject(AppModel.shared).frame(width: 640, height: 420).padding(20).background(Z.window))
        case "help-popover":   // ST-03b «?» з «Поясни цей розділ»
            view = AnyView(SectionHelpPopover(intro: .tails) {}.environmentObject(AppModel.shared).background(Z.surface))
        case "splash-module":   // BR-05a: модуль не пройшов перевірку
            view = AnyView(SplashView(status: "Оновлено до 0.9", detail: SplashPlan.disabledLine(["Спринт"]), warn: true, still: true))
        case "whatsnew": view = AnyView(WhatsNewView(previous: "0.1.0", modules: WhatsNewController.modulesLine) {})
        // ST-22: діалоги підтвердження.
        case "confirm-module":
            view = AnyView(ConfirmDialog(title: "Видалити модуль «Англійська»?",
                                         message: "Папка модуля і його скіл зникнуть з бази. Дані в english/ лишаться — їх можна видалити окремо. Відновити — з історії змін.",
                                         option: "видалити і дані модуля (english/, 184 записи)", confirm: "Видалити", cancel: {}) { _ in })
        case "confirm-reset":
            view = AnyView(ConfirmDialog(title: "Скинути всі налаштування?",
                                         message: "Сфери, джерела, клавіші, вигляд і розклад повернуться до стандартних. Файли бази, модулі і підключені акаунти не зміняться.",
                                         option: "спершу експортувати налаштування", confirm: "Скинути", cancel: {}) { _ in })
        case "confirm-module-agent", "confirm-module-agent-import":   // MOD-21a
            view = AnyView(ModuleAgentAskDialog(request: ModuleAgentRequest(module: "Спринт", icon: "square.grid.2x2", imported: name.hasSuffix("-import"),
                                                                            canTrust: !name.hasSuffix("-import"),
                                                                            text: "Запропонуй, як розвантажити людей у спринті «Спринт 12» (розділ «Пропозиції розвантаження»). Спершу прочитай .lebase/modules/sprint-plan/skill/SKILL.md. Файл плану: projects/shop/sprint/plan.md.") { _, _ in },
                                                cancel: {}) { _ in })
        case "confirm-module-link", "confirm-module-mail":   // MOD-22
            view = AnyView(ModuleLinkAskDialog(module: "Code Review", icon: "checkmark",
                                               url: URL(string: name == "confirm-module-mail" ? "mailto:andriy@acme.com?subject=PR%20%23482&body=%D0%9F%D1%80%D0%B8%D0%B2%D1%96%D1%82!" : "https://example-forms.com/s?email=olena%40acme.com&pr=482")!,
                                               target: name == "confirm-module-mail" ? "лист" : "example-forms.com", cancel: {}) {})
        case "zvodka-rules":   // SET-04c — список правил «куди класти» з rules.md поточної бази
            view = AnyView(ZvodkaRulesList().environmentObject(AppModel.shared).frame(width: 760).padding(20).background(Z.surface))
        case "lab-invite":   // MAIN-01j: «Спробуй …» за поточним станом (порожньо — запрошення зараз немає)
            view = AnyView(LabInviteCard().environmentObject(AppModel.shared).frame(width: 420).padding(20).background(Z.window))
        case "tidy":   // MAIN-01h: картка «Порядок» і «усі ›» (без фільтра фокусу)
            view = AnyView(VStack(alignment: .leading, spacing: 16) {
                TidyCard(ignoreFocus: true)
                TidyAllList(focus: nil).surface()
            }
            .environmentObject(AppModel.shared).frame(width: 480).padding(20).background(Z.window))
        case "focus":   // MAIN-01i: пункти «Фокусу» з index.md поточної бази
            view = AnyView(VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(AppModel.shared.focus.enumerated()), id: \.offset) { _, line in
                    let it = IndexFocus.item(line)
                    VStack(alignment: .leading, spacing: 2) {
                        if let l = it.label { Text(l).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.accentText) }
                        FocusLineText(text: it.text, key: line)
                    }
                }
            }
            .environmentObject(AppModel.shared).frame(width: 560).padding(20).background(Z.surface))
        case "mark": view = AnyView(LebaseWordmark(size: 64).padding(40).background(Z.window))
        case "menuicons":
            let states: [MenuBarIcon.State] = [.idle, .running, .attention, .paused, .offline, .error, .focus, .noAgent]
            view = AnyView(HStack(spacing: 18) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                    Image(nsImage: MenuBarIcon.image(s)).resizable().frame(width: 54, height: 54)
                }
                // Лічильник Inbox (BR-04): ширша іконка.
                let wide = MenuBarIcon.image(.idle, badge: "3")
                Image(nsImage: wide).resizable().frame(width: wide.size.width * 3, height: 54)
            }.padding(20).background(Color(hex: 0x2A2C33)))
        default:
            view = AnyView(Text("невідомий view: \(name)").padding())
        }
        let r = ImageRenderer(content: view.environment(\.colorScheme, dark ? .dark : .light))
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: out)
    }
}
