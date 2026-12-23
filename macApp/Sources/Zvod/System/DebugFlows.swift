import Foundation
import Combine
import ZvodCore

/// Dev-маршрути без кліків (лише dev-збірка, `URLRoutePolicy`): «Вивчити агентом» і GitHub-вхід кодом проганяються
/// тим самим кодом, що й кнопки; стан — рядками в `out`.
@MainActor
enum DebugFlows {
    private static var bag = Set<AnyCancellable>()
    private static var sync: BaseSyncModel?

    private static func write(_ out: String?, _ line: String) {
        guard let out else { return }
        let u = URL(fileURLWithPath: out)
        let old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: u, atomically: true, encoding: .utf8)
    }

    static func study(out: String?, path: String? = nil, sync: String? = nil, fresh: Bool = false, run: Bool = true) {
        let m = OnboardingController.shared.model
        if fresh { m.switchToNewBase() }
        else if let path { m.useExistingFolder(path) }
        else { m.draft.basePath = AppModel.shared.lebase.root.path; m.draft.baseExists = true }
        if let s = sync.flatMap(OnboardingDraft.Sync.init(rawValue:)) { m.draft.sync = s }
        guard run else { return }
        bag.removeAll()
        m.$studying.dropFirst().sink { s in write(out, "studying=\(s)") }.store(in: &bag)
        m.$studyError.compactMap { $0 }.sink { e in write(out, "error=\(e)") }.store(in: &bag)
        m.$draft.compactMap(\.existingStudy).removeDuplicates().sink { s in write(out, "result:\n\(s)") }.store(in: &bag)
        m.startStudy()
    }

    static func github(step: String, name: String?, out: String?) {
        if sync == nil {
            let s = BaseSyncModel()
            sync = s
            s.$github.removeDuplicates().sink { g in write(out, "github=\(g)") }.store(in: &bag)
            s.$createError.compactMap { $0 }.sink { e in write(out, "createError=\(e)") }.store(in: &bag)
            s.$repos.dropFirst().sink { r in write(out, "repos=\(r.count) login=\(s.login)") }.store(in: &bag)
        }
        guard let s = sync else { return }
        switch step {
        case "connect":
            s.useExisting = false
            s.createName = name ?? s.createName
            s.connect()
        case "existing":   // підключити наявний «owner/name» (`name`)
            s.useExisting = true
            s.pickExisting = name
            s.connect()
        case "cancel":
            s.cancelGitHub(); sync = nil; bag.removeAll()
        default:
            s.startGitHub()
        }
    }
}
