import SwiftUI
import UserNotifications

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

/// Meine Mitteilungen (Ole, 16.12.2026: „eine eigene Notifications Seite … nicht zu kompliziert“), über das Profilbild oben rechts:
/// zwei Schalter und die Kunden. Der Schalter beim Kunden ist derselbe wie das eigene Gesicht in dessen Einstellungen
struct NotificationsPage: View {
    @State private var store = Store.shared
    @State private var permission: UNAuthorizationStatus = .authorized
    @Environment(\.scenePhase) private var phase

    private var mine: String { store.me?.zugang ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Mitteilungen").font(.pageTitle).tracking(-0.9).foregroundStyle(Palette.text).padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("mitteilungen-titel")
                if permission == .denied { permissionCard }
                if let notify = store.overview?.notify {
                    VStack(alignment: .leading, spacing: 10) {
                        heading("Kommentare")
                        card {
                            row("Von Kunden", on: notify.kunden, id: "schalter-kunden") { store.setNotifySwitch(clients: $0) }
                            line(0)
                            row("Aus dem Team", on: notify.team, id: "schalter-team") { store.setNotifySwitch(team: $0) }
                        }
                        Text("Antworten auf deine eigenen Kommentare kommen immer.").font(.system(size: 13)).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        heading("Kunden")
                        card {
                            ForEach(store.customers) { customer in
                                let on = customer.notified.contains(mine)
                                if customer.id != store.customers.first?.id { line(62) }
                                row(customer.name, avatar: true, on: on, id: "schalter-kunde-\(customer.id)") { store.setNotified(customer, mine, $0) }
                                // Links mit eigener Auswahl, bei denen es für mich anders ist als beim Kunden
                                ForEach(store.projects.filter { p in customer.owns(p) && p.notified.map { $0.contains(mine) != on } == true }) { project in
                                    row(project.title, sub: true, on: !on, id: "schalter-link-\(project.code ?? project.key)") { store.setNotified(project, mine, $0) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(Palette.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task(id: phase) { permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 20, weight: .bold)).tracking(-0.4).foregroundStyle(Palette.text).padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(Palette.field, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 0.5))
    }

    private func line(_ inset: CGFloat) -> some View {
        Palette.line.frame(height: 0.5).padding(.leading, inset == 0 ? 16 : inset)
    }

    private func row(_ title: String, avatar: Bool = false, sub: Bool = false, on: Bool, id: String, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { Haptics.select(); set($0) })) {
            HStack(spacing: 12) {
                if avatar { CustomerAvatar(name: title, size: 34) }
                Text(title).font(.system(size: sub ? 14.5 : 16, weight: sub ? .regular : .medium)).foregroundStyle(sub ? Palette.muted : Palette.text).lineLimit(1)
            }
        }
        .tint(Palette.approved)
        .padding(.leading, sub ? 62 : 16)
        .padding(.trailing, 16)
        .frame(minHeight: sub ? 48 : 56)
        .accessibilityIdentifier(id)
    }

    /// Ohne Erlaubnis von iOS kommt nichts an, egal was hier an ist (wie in der TESS App)
    private var permissionCard: some View {
        Button {
            Haptics.select()
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bell.slash").font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.changesInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mitteilungen sind ausgeschaltet").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text)
                    Text("In den iPhone Einstellungen erlauben").font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.faint)
            }
            .padding(16)
            .background(Palette.changes.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("mitteilungen-erlauben")
    }
}
