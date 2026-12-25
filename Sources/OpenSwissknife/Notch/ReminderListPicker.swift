import SwiftUI

/// Which Reminders lists the notch shows: all of them, or any you pick. Used in the notch's
/// to-do tile and in the settings. Behind each name: how many of its open to-dos the range
/// lets through, so nothing goes missing quietly.
struct ReminderListPicker: View {
    let calendar: CalendarService

    var body: some View {
        let picked = calendar.pickedLists
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 7) {
            row("All lists", color: Theme.accent, on: picked.isEmpty, shown: calendar.reminderLists.reduce(0) { $0 + $1.shown }, open: calendar.reminderLists.reduce(0) { $0 + $1.open }) {
                calendar.pickAllLists()
            }
            ForEach(calendar.reminderLists) { list in
                row(list.title, color: list.color, on: picked.contains(list.id), shown: list.shown, open: list.open) {
                    calendar.toggleList(list.id)
                }
            }
        }
    }

    private func row(_ title: String, color: NSColor, on: Bool, shown: Int, open: Int, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { action() }
            Haptics.tap()
        } label: {
            HStack(spacing: 7) {
                ZStack {
                    Circle().strokeBorder(Color(nsColor: color), lineWidth: 1.5)
                    if on {
                        Circle().fill(Color(nsColor: color))
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Theme.onSolid(color))
                    }
                }
                .frame(width: 14, height: 14)
                Text(title).font(.system(size: 13, weight: on ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 2)
                Text(shown == open ? "\(open)" : "\(shown) of \(open)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize()
            }
            .frame(height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(shown == open ? title : "\(title): \(shown) of \(open) open to-dos are in the picked range")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
