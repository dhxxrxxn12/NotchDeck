import EventKit
import Foundation
import Observation
import SwiftUI

/// The next upcoming calendar event, for the Home strip.
struct NextEventInfo: Equatable {
    var title: String
    var startDate: Date
    var endDate: Date
    var location: String?
    var color: Color
}

/// EventKit wrapper with a proper permission flow:
/// status is read at launch, access is requested only when the user
/// taps "Allow Calendar Access" in Home (never on first launch), and
/// denial degrades to an inline message in the strip.
@MainActor
@Observable
final class CalendarService {
    enum Permission: Equatable {
        case unknown
        case granted
        case denied
    }

    private(set) var permission: Permission = .unknown
    private(set) var nextEvent: NextEventInfo?

    private let store = EKEventStore()
    private var changeToken: NSObjectProtocol?

    init() {
        refreshPermissionFromStore()
        changeToken = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        if permission == .granted { refresh() }
    }

    /// Called from AppDelegate.applicationWillTerminate (deinit of a
    /// @MainActor class is nonisolated and cannot touch this state).
    func tearDown() {
        if let changeToken {
            NotificationCenter.default.removeObserver(changeToken)
            self.changeToken = nil
        }
    }

    private func refreshPermissionFromStore() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            permission = .granted
        case .denied, .restricted:
            permission = .denied
        case .notDetermined:
            permission = .unknown
        @unknown default:
            permission = .unknown
        }
    }

    /// User-initiated permission request (button in Home strip).
    func requestAccess() async {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        permission = granted ? .granted : .denied
        if granted { refresh() }
    }

    /// The 7 days starting today (week strip in the Calendar tab).
    var weekDays: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<7).map { cal.date(byAdding: .day, value: $0, to: today) ?? today }
    }

    /// All events on a given day (sorted, include in-progress), or [] without access.
    func events(on day: Date) -> [NextEventInfo] {
        guard permission == .granted else { return [] }
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                NextEventInfo(
                    title: event.title ?? "Untitled Event",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    location: event.location,
                    color: event.calendar.cgColor != nil ? Color(cgColor: event.calendar.cgColor!) : .accentColor
                )
            }
    }

    /// Today's events (for the Calendar tab's initial selection).
    var todaysEvents: [NextEventInfo] { events(on: Date()) }

    func refresh() {
        guard permission == .granted else { nextEvent = nil; return }
        let now = Date()
        let windowEnd = now.addingTimeInterval(7 * 24 * 3600)
        let predicate = store.predicateForEvents(withStart: now, end: windowEnd, calendars: nil)
        let upcoming = store.events(matching: predicate)
            .filter { $0.endDate >= now }
            .sorted { $0.startDate < $1.startDate }
        guard let event = upcoming.first else { nextEvent = nil; return }
        let cgColor = event.calendar.cgColor
        nextEvent = NextEventInfo(
            title: event.title ?? "Untitled Event",
            startDate: event.startDate,
            endDate: event.endDate,
            location: event.location,
            color: cgColor != nil ? Color(cgColor: cgColor!) : .accentColor
        )
    }
}
