import SwiftUI

/// Wer bekommt Mitteilungen? (Ole, 16.12.2026: „mit diesen Profilbildern, an denen man dann auswählt“, wie beim Zuteilen in StageHub).
/// Dieselben Gesichter beim Kunden und im Link: Tippen schaltet um, der Haken zeigt, wer gewählt ist
struct NotifyPicker: View {
    let note: String
    let selected: [String]
    var reset: (() -> Void)?
    let toggle: (String, Bool) -> Void

    @State private var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Wer bekommt Mitteilungen?").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text)
                    Text(note).font(.system(size: 13)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let reset {
                    Button {
                        Haptics.select()
                        reset()
                    } label: {
                        Text("Zurücksetzen").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Palette.text)
                            .padding(.horizontal, 13).frame(height: 36).background(Palette.surface, in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("mitteilung-zuruecksetzen")
                    .transition(.opacity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: min(5, max(1, store.people.count))), spacing: 12) {
                ForEach(store.people) { person in face(person) }
            }
            if let hint {
                Text(hint.text).font(.system(size: 13)).foregroundStyle(hint.urgent ? Palette.changesInk : Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("mitteilung-hinweis")
            }
        }
    }

    private func face(_ person: NotifyPerson) -> some View {
        let on = selected.contains(person.id)
        return Button {
            Haptics.select()
            toggle(person.id, !on)
        } label: {
            VStack(spacing: 9) {
                TeamAvatar(access: person.access, size: 46)
                    .grayscale(on ? 0 : 1)
                    .opacity(on ? 1 : 0.5)
                    .padding(2.5)
                    .overlay { Circle().strokeBorder(Palette.approved, lineWidth: 2.5).padding(-2.5).opacity(on ? 1 : 0) }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(Color(UIColor(hex: 0x161615)))
                            .frame(width: 20, height: 20).background(Palette.approved, in: Circle())
                            .overlay(Circle().strokeBorder(Color(UIColor(hex: 0x232320)), lineWidth: 2).padding(-2))
                            .offset(x: 3, y: 2)
                            .scaleEffect(on ? 1 : 0.2)
                            .opacity(on ? 1 : 0)
                    }
                Text(person.name).font(.system(size: 13, weight: on ? .semibold : .medium))
                    .foregroundStyle(on ? Palette.text : Palette.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .accessibilityLabel(person.name)
        .accessibilityValue(on ? "bekommt Mitteilungen" : "bekommt keine")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("mitteilung-\(person.id)")
    }

    /// Wie mitHinweis() im Dashboard: niemand gewählt, kein iPhone, selbst ausgeschaltet. Ist niemand erreichbar, springen Ole und Jonas ein
    private var hint: (text: String, urgent: Bool)? {
        let chosen = store.people.filter { selected.contains($0.id) }, admins = store.people.filter { $0.access.role == "admin" }
        let stepIn = admins.filter(\.reachable), fallback = "Kommentare von Kunden gehen deshalb an \(names(stepIn.isEmpty ? admins : stepIn))."
        if chosen.isEmpty { return ("Niemand gewählt. " + fallback, true) }
        let noPhone = chosen.filter { !$0.hasPhone }, off = chosen.filter { $0.hasPhone && !$0.fromClients && !$0.fromTeam }
        var parts: [String] = []
        if !noPhone.isEmpty { parts.append("\(names(noPhone)) \(noPhone.count > 1 ? "haben" : "hat") noch kein iPhone in StageView angemeldet.") }
        if !off.isEmpty { parts.append("\(names(off)) \(off.count > 1 ? "haben" : "hat") Mitteilungen in den eigenen Einstellungen aus.") }
        let nobody = !chosen.contains(where: \.reachable)
        if nobody { parts.append(fallback) }
        return parts.isEmpty ? nil : (parts.joined(separator: " "), nobody)
    }

    private func names(_ list: [NotifyPerson]) -> String {
        let all = list.map(\.name)
        return all.count < 2 ? all.joined() : all.dropLast().joined(separator: ", ") + " und " + all[all.count - 1]
    }
}
