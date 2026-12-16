import SwiftUI
import UserNotifications

/// Einstellungen (Ole, 16.12.2026: „Mitteilungen in einem großen Widget … oder so Kategorien wie in der StageHub App Einstellung“,
/// dann „das genau jetzt so bitte auf der iPhone App“): Tipp aufs Profilbild oben rechts. Aufbau wie SettingsView der TESS App und
/// EINSTELLUNGEN im Dashboard (admin.html): Symbol auf Waldgrün, großer Titel, darunter ein großes Widget.
/// Neue Kategorie = ein Fall in Category (vor konto) und ihr Widget in content(_:)
struct SettingsPage: View {
    @State private var store = Store.shared
    @State private var permission: UNAuthorizationStatus = .authorized
    @State private var confirmSignOut = false
    @State private var customersOpen = false
    @Environment(\.scenePhase) private var phase

    private enum Category: String, CaseIterable, Identifiable {
        case mitteilungen, stageview, konto
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .mitteilungen: "bell.badge"
            case .stageview: "play.rectangle"
            case .konto: "person"
            }
        }
        var title: String {
            switch self {
            case .mitteilungen: "Mitteilungen"
            case .stageview: "StageView"
            case .konto: "Konto"
            }
        }
    }

    /// Ein Server ohne Mitteilungen Schalter blendet die Kategorie aus
    private var categories: [Category] { Category.allCases.filter { $0 != .mitteilungen || store.overview?.notify != nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                Text("Einstellungen").font(.pageTitle).tracking(-0.9).foregroundStyle(Palette.text).padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("einstellungen-titel")
                ForEach(categories) { category in
                    VStack(alignment: .leading, spacing: 14) {
                        header(category)
                        content(category)
                    }
                }
                Text("StageView \(AppInfo.version) · \(AppInfo.built)").font(.system(size: 13)).foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(Palette.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $customersOpen) { CustomersSheet() }
        .centerConfirm("Abmelden?", isPresented: $confirmSignOut, action: "Abmelden", symbol: "rectangle.portrait.and.arrow.right",
                       message: { "Dieses iPhone wird auch in der TESS App abgemeldet. Danach braucht es wieder Name und Passwort." }) {
            Task { await store.signOut() }
        }
        .task(id: phase) { permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    }

    @ViewBuilder
    private func content(_ category: Category) -> some View {
        switch category {
        case .mitteilungen: notifications
        case .stageview: general
        case .konto: account
        }
    }

    // MARK: Mitteilungen

    /// Zwei Schalter und die Kunden in einem Widget. Der Schalter beim Kunden ist derselbe wie das eigene Gesicht in dessen Einstellungen
    @ViewBuilder
    private var notifications: some View {
        let mine = store.me?.zugang ?? ""
        if permission == .denied { permissionCard }
        if let notify = store.overview?.notify {
            widget {
                label("Kommentare aufs iPhone")
                toggle("Von Kunden", on: notify.kunden, id: "schalter-kunden") { store.setNotifySwitch(clients: $0) }
                line()
                toggle("Aus dem Team", on: notify.team, id: "schalter-team") { store.setNotifySwitch(team: $0) }
                Text("Antworten auf deine eigenen Kommentare kommen immer.").font(.system(size: 13)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 16)
                line(0)
                label("Kunden")
                ForEach(store.customers) { customer in
                    let on = customer.notified.contains(mine)
                    if customer.id != store.customers.first?.id { line(62) }
                    toggle(customer.name, avatar: true, on: on, id: "schalter-kunde-\(customer.id)") { store.setNotified(customer, mine, $0) }
                    // Links mit eigener Auswahl, bei denen es für mich anders ist als beim Kunden
                    ForEach(store.projects.filter { p in customer.owns(p) && p.notified.map { $0.contains(mine) != on } == true }) { project in
                        toggle(project.title, sub: true, on: !on, id: "schalter-link-\(project.code ?? project.key)") { store.setNotified(project, mine, $0) }
                    }
                }
                Color.clear.frame(height: 6)
            }
        }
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
                chevron("chevron.right")
            }
            .padding(16)
            .background(Palette.changes.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("mitteilungen-erlauben")
    }

    // MARK: StageView und Konto (standen bis 16.12.2026 im Menü am Profilbild)

    private var general: some View {
        widget {
            Button {
                Haptics.select()
                customersOpen = true
            } label: { link("Kunden verwalten", "chevron.right") }
                .buttonStyle(PressStyle(scale: 0.98))
                .accessibilityIdentifier("kunden-verwalten")
            line()
            Link(destination: URL(string: "https://videos.stagecraft.media/admin")!) { link("Dashboard im Browser", "arrow.up.right") }
                .buttonStyle(PressStyle(scale: 0.98))
        }
    }

    private var account: some View {
        widget {
            HStack(spacing: 14) {
                if let access = store.me.flatMap({ Access(rawValue: $0.zugang) }) { TeamAvatar(access: access, size: 48) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.me?.name ?? "").font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    Text("Auf diesem iPhone").font(.system(size: 14)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                Button {
                    Haptics.select()
                    confirmSignOut = true
                } label: {
                    Text("Abmelden").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
                        .padding(.horizontal, 16).frame(height: 40).background(Palette.surface, in: Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("abmelden")
            }
            .padding(16)
        }
    }

    // MARK: Bausteine

    private func header(_ category: Category) -> some View {
        HStack(spacing: 10) {
            Image(systemName: category.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Palette.forest, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(category.title).font(.system(size: 24, weight: .bold)).tracking(-0.5).foregroundStyle(Palette.text)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("kategorie-\(category.id)")
    }

    private func widget<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(Palette.field, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 0.5))
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.label).foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 2)
    }

    private func line(_ inset: CGFloat = 16) -> some View {
        Palette.line.frame(height: 0.5).padding(.leading, inset)
    }

    private func chevron(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.faint)
    }

    private func link(_ title: String, _ symbol: String) -> some View {
        HStack {
            Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Palette.text)
            Spacer(minLength: 8)
            chevron(symbol)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    private func toggle(_ title: String, avatar: Bool = false, sub: Bool = false, on: Bool, id: String, _ set: @escaping (Bool) -> Void) -> some View {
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
}
