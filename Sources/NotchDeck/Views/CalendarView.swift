import NotchDeckCore
import SwiftUI

/// Calendar tab: week strip (today highlighted) + selected day's events
/// from EventKit, with the same permission flow as the Home strip.
struct CalendarView: View {
    @Bindable var calendar: CalendarService
    var liquidGlassEnabled: Bool = true

    // Manual State backing (no @State macro — CLT build note).
    private var _selectedDay: State<Date>

    init(calendar: CalendarService, liquidGlassEnabled: Bool = true) {
        self.calendar = calendar
        self.liquidGlassEnabled = liquidGlassEnabled
        _selectedDay = State(initialValue: Calendar.current.startOfDay(for: Date()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            weekStrip
            switch calendar.permission {
            case .granted:
                eventsList
            case .unknown:
                permissionPrompt(title: "Allow calendar access to see your events here",
                                 buttonTitle: "Allow Calendar Access")
            case .denied:
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("Calendar access denied — enable NotchDeck in System Settings → Privacy → Calendars.")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer()
                    Button("Open Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { calendar.refresh() }
    }

    private var weekStrip: some View {
        HStack(spacing: 6) {
            ForEach(calendar.weekDays, id: \.self) { day in
                let cal = Calendar.current
                let isToday = cal.isDateInToday(day)
                let isSelected = cal.isDate(day, inSameDayAs: _selectedDay.wrappedValue)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { _selectedDay.wrappedValue = day }
                } label: {
                    VStack(spacing: 2) {
                        Text(day, format: .dateTime.weekday(.narrow))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.white.opacity(isSelected ? 0.85 : 0.55))
                        Text(day, format: .dateTime.day())
                            .font(.system(size: 14, weight: isSelected ? .bold : .regular, design: .monospaced))
                            .foregroundStyle(isSelected ? Color.black : Color.white)
                    }
                    .frame(width: 34, height: 40)
                    .background {
                        if isSelected {
                            Capsule().fill(isToday ? Color.accentColor : Color.white.opacity(0.85))
                        } else if isToday {
                            Capsule().fill(Color.white.opacity(0.14))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
                        } else {
                            Capsule().fill(Color.white.opacity(0.06))
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month()))
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var eventsList: some View {
        let events = calendar.events(on: _selectedDay.wrappedValue)
        if events.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(Calendar.current.isDateInToday(_selectedDay.wrappedValue) ? "No events today" : "No events this day")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .padding(.top, 4)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(events, id: \.startDate) { event in
                        HStack(alignment: .top, spacing: 9) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(event.color)
                                .frame(width: 4, height: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(event.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(Self.timeRange(event))
                                    if let location = event.location, !location.isEmpty {
                                        Text("· \(location)")
                                    }
                                }
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.6))
                                .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .notchGlass(cornerRadius: 10, enabled: liquidGlassEnabled)
                    }
                }
            }
        }
    }

    private func permissionPrompt(title: String, buttonTitle: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.75))
            Button(buttonTitle) {
                Task { await calendar.requestAccess() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Spacer()
        }
        .padding(.top, 6)
    }

    private static func timeRange(_ event: NextEventInfo) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return "\(f.string(from: event.startDate))–\(f.string(from: event.endDate))"
    }
}
