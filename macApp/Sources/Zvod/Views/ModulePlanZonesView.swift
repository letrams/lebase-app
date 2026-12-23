import SwiftUI
import ZvodCore

/// MOD-01c «Де з'явиться» у «ПЛАН МОДУЛЯ»: чотири плитки з міні-схемами (як MOD-12) — вкладка, блок на «Сьогодні»,
/// команди в ⌘K, рядок у menu bar. Стани плитки: вибрана (помаранчеве кільце + ✓), не вибрана, наведення, фокус клавіатури
/// (синє кільце), недоступна з причиною. ←→ — між плитками, Пробіл — перемкнути, Tab — далі до «Створити модуль».
/// Вузько — дві плитки в ряд. `active == false` — план уже не поточний: лише показати вибір.
// MOD-01c
struct PlanZoneTiles: View {
    let plan: ModuleChat.Plan
    let selected: Set<ModuleZone>
    let active: Bool
    /// ⌘N, якщо вкладку закріпити зараз («повна панель · ⌘7»).
    var shortcut: Int?
    var toggle: (ModuleZone) -> Void = { _ in }
    @FocusState private var focus: ModuleZone?

    var body: some View {
        let off = ModulePlanZones.unavailable(plan)
        let tiles = ModulePlanZones.offered.map { z in
            PlanZoneTile(zone: z, tile: ModulePlanZones.tile(z, shortcut: shortcut), selected: selected.contains(z),
                         reason: off[z], active: active, focused: focus == z) { toggle(z) }
                .focusable(active && off[z] == nil)
                .focused($focus, equals: z)
                .onKeyPress(.space) { toggle(z); return .handled }
                .onKeyPress(.leftArrow) { focus = ModulePlanZones.step(from: z, by: -1, plan: plan); return .handled }
                .onKeyPress(.rightArrow) { focus = ModulePlanZones.step(from: z, by: 1, plan: plan); return .handled }
        }
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 8) { ForEach(0..<4, id: \.self) { tiles[$0] } }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { tiles[0]; tiles[1] }
                GridRow { tiles[2]; tiles[3] }
            }
        }
    }
}

// MOD-01c: одна плитка — міні-схема зони, назва, підпис (або причина, чому недоступна).
private struct PlanZoneTile: View {
    let zone: ModuleZone
    let tile: ModulePlanZones.Tile
    let selected: Bool
    let reason: String?
    let active: Bool
    let focused: Bool
    let action: () -> Void
    @StateObject private var hover = Flag()

    private var enabled: Bool { active && reason == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PlanZoneScheme(zone: zone, on: selected && reason == nil)
            Text(tile.title).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(reason ?? tile.hint).font(.z(size: 10)).foregroundStyle(Z.muted).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(7)
        .frame(width: 104, alignment: .topLeading)
        .background(hover.on && enabled && !selected ? Z.raised : Z.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(selected && reason == nil ? Z.accent : hover.on && enabled ? Z.line : Z.hairline, lineWidth: selected && reason == nil ? 2 : 1))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Z.blue, lineWidth: 2).padding(-3).opacity(focused ? 1 : 0))
        .overlay(alignment: .topTrailing) {
            if selected && reason == nil {
                Text("✓").font(.z(size: 10, weight: .heavy)).foregroundStyle(Z.onAccent)
                    .frame(width: 18, height: 16).background(Z.accent, in: Capsule()).offset(x: 5, y: -5)
            }
        }
        .opacity(reason != nil ? 0.45 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { if enabled { action() } }
        .onHover { hover.on = $0 }
        .help(reason ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tile.title), \(reason ?? tile.hint)")
        .accessibilityValue(selected ? "вибрано" : "не вибрано")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
    }
}

// MOD-12 (міні-схема зони): пунктиром — місце модуля; вибрана — помаранчевим.
private struct PlanZoneScheme: View {
    let zone: ModuleZone
    let on: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Z.well)
            switch zone {
            case .tab:
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in block().frame(width: 14, height: 8) }
                    slot(2).frame(width: 16, height: 8)
                }
                .padding(.leading, 6).padding(.top, 6)
                slot(4).padding(EdgeInsets(top: 18, leading: 6, bottom: 6, trailing: 6))
            case .today:
                HStack(alignment: .top, spacing: 4) {
                    VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in block(3) } }.frame(width: 42)
                    VStack(spacing: 3) { slot(3).frame(height: 20); block(3) }
                }
                .padding(6)
            case .commands:
                VStack(alignment: .leading, spacing: 3) {
                    block(2).frame(height: 6)
                    slot(2).frame(height: 10).overlay(alignment: .leading) {
                        Text("Додати · модуль").font(.z(size: 6)).foregroundStyle(on ? Z.accentText : Z.faint).lineLimit(1).padding(.leading, 3)
                    }
                    block(2).frame(height: 6)
                }
                .padding(4)
                .background(Z.surface, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Z.line))
                .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
            case .menubar, .quick:
                HStack(spacing: 3) {
                    Spacer()
                    ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 1).fill(Z.track).frame(width: 5, height: 5) }
                    RoundedRectangle(cornerRadius: 2).fill(on ? Z.accent : Z.faint).frame(width: 6, height: 6)
                }
                .padding(.trailing, 6).frame(height: 9).background(Z.raised)
                VStack(spacing: 3) {
                    block(2).frame(height: 5)
                    slot(2).frame(height: 9).overlay(alignment: .leading) {
                        Text("10 слів").font(.z(size: 5)).foregroundStyle(on ? Z.accentText : Z.faint).lineLimit(1).padding(.leading, 2)
                    }
                    block(2).frame(height: 5)
                }
                .padding(3)
                .background(Z.surface, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Z.line))
                .frame(width: 52)
                .padding(EdgeInsets(top: 12, leading: 32, bottom: 4, trailing: 4))
            }
        }
        .frame(width: 88, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Z.hairline))
        .accessibilityHidden(true)
    }

    private func block(_ r: CGFloat = 2) -> some View { RoundedRectangle(cornerRadius: r).fill(Z.raised) }

    private func slot(_ r: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: r)
            .fill(on ? Z.accent.opacity(0.16) : Z.text.opacity(0.05))
            .overlay(RoundedRectangle(cornerRadius: r).strokeBorder(on ? Z.accent : Z.faint.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
    }
}

extension AppModel {
    /// MOD-01c «Створити модуль»: вибрані місця йдуть агенту (без блоку — без widget.html, з menu bar — поле `menubar`)
    /// і запамʼятовуються для картки підключення (MOD-02c «як у плані»).
    func acceptModulePlan(_ p: ModuleChat.Plan, withoutData: Bool = false) {
        guard var c = moduleCreation else { return }
        let zones = ModulePlanZones.resolve(p, choice: c.zones)
        guard !zones.isEmpty else { return }
        c.acceptedAt = Date()
        c.acceptedZones = zones
        moduleCreation = c
        let head = withoutData ? "Створюй модуль без даних — джерело підключу потім. Порожній стан має казати, що підключити."
            : "Так, створюй модуль за цим планом."
        // Ключі скрипта: під яким id вони лежать і яких ще немає («або без ключа»).
        let missing = p.moduleId.map { id in ModuleSecrets.missing(module: id, p.neededSecrets).map(\.id) } ?? []
        let secrets = ModuleCreate.secretsLine(p, missing: missing).map { "\n" + $0 } ?? ""
        sendModuleCreate(head + "\n" + ModulePlanZones.buildLine(zones) + secrets, build: true)
    }

    /// MOD-02c: що людина вибрала в плані для щойно створеного модуля і коли — nil, якщо модуль не з цієї розмови.
    func planChoice(for m: ModuleManifest) -> (zones: Set<ModuleZone>, at: Date)? {
        guard createdModule?.id == m.id, let c = moduleCreation, let z = c.acceptedZones, let at = c.acceptedAt else { return nil }
        return (z, at)
    }
}
