import AppKit
import UserNotifications
import ZvodCore

/// Сповіщення macOS: питання агента, падіння запуску, зміни чекають коміту. Працює лише з бандла.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    var onOpen: (() -> Void)?
    /// Клік по сповіщенню треда — відкрити тред у «Хвостах».
    var onOpenThread: ((String) -> Void)?

    private var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return .current()
    }

    func setup() {
        guard let c = center else { return }
        c.delegate = self
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        // OUT-03: дії сповіщень — категорії і кнопки задає ядро (`NoticeCategory`): «Агент питає» — відповідь текстом і
        // «Відкрити тред»; «Агент закінчив» — «Відкрити тред / Відкотити»; «Збір готовий» — «Відкрити / Відкотити»;
        // «Push не пройшов» — «Pull і повторити / Відкрити».
        let cats = NoticeCategory.allCases.map { cat in
            UNNotificationCategory(identifier: cat.rawValue, actions: cat.actions.map { a in
                let opts: UNNotificationActionOptions = a.foreground ? [.foreground] : []
                return a.textInput
                    ? UNTextInputNotificationAction(identifier: a.id, title: a.title, options: opts,
                                                    textInputButtonTitle: "Надіслати", textInputPlaceholder: NoticeCategory.replyPlaceholder)
                    : UNNotificationAction(identifier: a.id, title: a.title, options: opts)
            }, intentIdentifiers: [])
        }
        c.setNotificationCategories(Set(cats))
    }

    nonisolated private static let pushCategory = NoticeCategory.push.rawValue

    /// Push не пройшов (конфлікт rebase, auth): дії «Pull і повторити» і «Відкрити» (історія змін). Офлайн сюди не потрапляє.
    func notifyPushFailed(body: String) {
        guard let c = center else { return }
        let content = UNMutableNotificationContent()
        content.title = "Не вдалося відправити на GitHub"
        content.body = body
        content.sound = .default
        content.categoryIdentifier = Self.pushCategory
        c.add(UNNotificationRequest(identifier: "push-failed", content: content, trigger: nil))
    }

    /// MAIN-01g: «Архів … уже мав прийти» — «Вибрати архів… / Пізніше».
    func notifyImport(title: String, body: String) {
        guard let c = center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = NoticeCategory.importRemind.rawValue
        c.add(UNNotificationRequest(identifier: "import-remind", content: content, trigger: nil))
    }

    /// `category` — кнопки дій (`NoticeCategory`), `commit` — sha запуску для «Відкотити», `module` — клік відкриває його вкладку.
    func notify(title: String, body: String, threadId: String? = nil, category: NoticeCategory? = nil, commit: String? = nil,
                module: String? = nil) {
        guard let c = center else { return }
        // Налаштування → Сфери → «Сповіщення інших сфер»: поки фокус увімкнено — лише від сфери фокусу (треди знають свою сферу).
        let m = AppModel.shared
        if m.onlyFocus, UserDefaults.standard.bool(forKey: "muteOtherSpheres"), let t = threadId,
           let p = m.threads[t]?.project, ProjectCode(p).normalized != m.focusProject.normalized { return }
        let content = UNMutableNotificationContent()
        var info: [String: String] = [:]
        if let t = threadId { info["thread"] = t }
        if let commit { info["commit"] = commit }
        if let module { info["module"] = module }
        if !info.isEmpty { content.userInfo = info }
        if let category { content.categoryIdentifier = category.rawValue }
        content.title = title
        content.body = String(body.prefix(200))
        content.sound = .default
        c.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let r = NoticeCategory.response(category: content.categoryIdentifier, action: response.actionIdentifier,
                                        thread: content.userInfo["thread"] as? String, commit: content.userInfo["commit"] as? String,
                                        text: (response as? UNTextInputNotificationResponse)?.userText,
                                        module: content.userInfo["module"] as? String)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { UsageTracker.shared.hint(.notification); Notifier.shared.perform(r) }
        }
        completionHandler()
    }

    private func perform(_ r: NoticeCategory.Response) {
        let m = AppModel.shared
        switch r {
        case .reply(let thread, let text): m.sendToThread(id: thread, text: text, from: .notification)
        case .openThread(let t): if let open = onOpenThread { open(t) } else { onOpen?() }
        case .revert(let sha): m.revertFromNotice(sha: sha)
        case .pull: m.pullRebaseAndPush()
        case .openHistory: HistoryController.show()
        case .openDefault: onOpen?()
        case .openModule(let id): onOpen?(); m.openModule(id)
        case .pickImport: m.pickImportFromReminder()
        case .none: break
        }
    }
}

extension AppModel {
    /// «Відкотити» зі сповіщення (OUT-03): revert коміту запуску новим комітом і push — як «Відкотити» в «Історії змін»;
    /// потім відкрити історію, щоб було видно, що відкочено.
    func revertFromNotice(sha: String) {
        let repo = lebase.root
        flushCommit()
        Task.detached(priority: .userInitiated) {
            let online = await MainActor.run { AppModel.shared.network.isOnline }
            let res: Result<String, Error> = Result { try Git.revert(sha: sha, repo: repo) }
            let sync = (try? res.get()) != nil ? Git.sync(repo: repo, online: online) : nil
            await MainActor.run {
                let m = AppModel.shared
                switch res {
                case .success(let new):
                    if let sync, !sync.ok, sync != .local { m.handleSync(sync, sha: new) }
                    else { m.showToast("Відкочено \(sha.prefix(7)) → \(new)" + (sync == .local ? "" : ", відправлено на GitHub")) }
                case .failure(let e): m.showToast("Відкат не вдався: \(e.localizedDescription)")
                }
                m.reload()
                HistoryController.show()
            }
        }
    }
}
