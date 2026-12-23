import AppKit
import EventKit
import ZvodCore

/// Календар macOS (SET-03p / SET-03q): дозвіл, список календарів, події — лише читання. Зміни Календар повідомляє сам
/// (`EKEventStoreChanged`), опитування немає; повернення в аппку — перевірити дозвіл ще раз (заборонили / дозволили в
/// Системних параметрах).
@MainActor
final class MacCalendarStore: ObservableObject {
    static let shared = MacCalendarStore()

    enum Access: Equatable { case notAsked, granted, denied }

    private let store = EKEventStore()
    @Published private(set) var access: Access = .notAsked
    @Published private(set) var calendars: [MacCalendar.CalendarInfo] = []
    @Published private(set) var refreshedAt: Date?
    /// Викликається, коли події могли змінитись (Календар сказав / дозвіл змінився).
    var onChange: (() -> Void)?

    private init() {
        access = Self.read(EKEventStore.authorizationStatus(for: .event))
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let a = Self.read(EKEventStore.authorizationStatus(for: .event))
                if a != self.access { self.access = a; self.onChange?() }
            }
        }
    }

    private static func read(_ s: EKAuthorizationStatus) -> Access {
        switch s {
        case .fullAccess, .authorized: return .granted
        case .denied, .restricted, .writeOnly: return .denied
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    /// Системний запит (після нашої картки-пояснення). Вже заборонено — macOS не спитає, лише Системні параметри.
    func request() {
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.access = Self.read(EKEventStore.authorizationStatus(for: .event))
                    self.store.reset()
                    self.onChange?()
                }
            }
        }
    }

    static func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
    }

    static func openCalendarApp() {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { NSWorkspace.shared.open(u) }
    }

    /// Події як `CalendarFile` (сьогодні + `days`); nil — немає дозволу.
    func file(config: MacCalendar.Config, now: Date = Date()) -> CalendarFile? {
        guard access == .granted else { calendars = []; return nil }
        let cals = store.calendars(for: .event)
        let infos = cals.map(Self.info)
        if infos != calendars { calendars = infos }
        let cal = Calendar.local
        let start = cal.startOfDay(for: now)
        guard let end = cal.date(byAdding: .day, value: max(1, config.days), to: start) else { return nil }
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: cals)
        let events = store.events(matching: pred).map { e -> MacCalendar.Event in
            let me = e.attendees?.first { $0.isCurrentUser }
            var ev = MacCalendar.Event(uid: e.calendarItemExternalIdentifier ?? e.eventIdentifier ?? UUID().uuidString,
                                     title: e.title ?? "без назви", start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                                     calendarKey: Self.info(e.calendar).key,
                                     mine: me != nil || e.organizer?.isCurrentUser == true,
                                     hasAttendees: !(e.attendees ?? []).isEmpty,
                                     declined: me?.participantStatus == .declined,
                                     people: (e.attendees ?? []).filter { !$0.isCurrentUser }.prefix(20).compactMap {
                                         MacCalendar.person(name: $0.name, url: $0.url.absoluteString, isRoom: $0.participantType == .room || $0.participantType == .resource)
                                     })
            ev.link = MacCalendar.callLink(url: e.url?.absoluteString, location: e.location, notes: e.notes)
            ev.about = MacCalendar.about(e.notes)
            return ev
        }
        refreshedAt = now
        return MacCalendar.file(events: events, calendars: infos, config: config, now: now, calendar: cal)
    }

    private static func info(_ c: EKCalendar) -> MacCalendar.CalendarInfo {
        let kind: MacCalendar.CalendarInfo.Kind
        switch c.type {
        case .birthday: kind = .birthdays
        case .subscription: kind = .subscription
        default: kind = .regular
        }
        let source = c.source.map { s -> String in
            switch s.sourceType {
            case .local: return "На Mac"
            case .birthdays: return "Контакти"
            case .subscribed: return "підписка"
            default: return s.title
            }
        } ?? "—"
        let hex: String? = c.cgColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }.map {
            String(format: "#%02X%02X%02X", Int($0.redComponent * 255), Int($0.greenComponent * 255), Int($0.blueComponent * 255))
        }
        return .init(title: c.title, account: source, kind: kind, color: hex)
    }
}
