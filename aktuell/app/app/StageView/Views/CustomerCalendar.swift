import SwiftUI

/// Kalenderlink des Kunden auf seiner Seite (Web Dashboard seit 14.12.2026, Ole: „Kalenderlink aufrufen, kopieren, Passwort anzeigen,
/// wie bei Stage Reply“, „größer, mehr Platz, unter dem Namen, die Tools mehr hervorheben“): Salbei Fläche mit Link und Stand,
/// „Kalender öffnen“ (immer im Browser, nie in der App), „Link kopieren“, „Passwort zeigen“ (nur Ole und Jonas). Die
/// Einstellungen des Kunden stehen im eigenen Fenster (CustomerSettingsDialog, Zahnrad neben Bearbeiten)
struct CustomerCalendarBox: View {
    let customer: Customer
    @State private var store = Store.shared
    @State private var state: CalState = .checking
    @State private var showPassword = false

    private enum CalState { case checking, active, missing, offline }
    private static let sage = Color(UIColor(hex: 0x93AA98))

    var body: some View {
        Group {
            if let link = customer.calendarLink { linkCard(link) }
        }
        .task(id: customer.calendarCode) { await check() }
        .fullScreenCover(isPresented: $showPassword) {
            CustomerPasswordDialog(customer: customer) {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { showPassword = false }
            }
            .presentationBackground(.clear)
        }
    }

    private func linkCard(_ link: URL) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "calendar")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Color(UIColor(hex: 0xE3ECE5)))
                    .frame(width: 50, height: 50)
                    .background(LinearGradient(colors: [Self.sage.opacity(0.5), Self.sage.opacity(0.22)], startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Content Kalender").font(.system(size: 18, weight: .semibold)).tracking(-0.3).foregroundStyle(Palette.text)
                    Text(link.absoluteString.replacingOccurrences(of: "https://", with: ""))
                        .font(.system(size: 13.5)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                    stateLine
                }
            }
            HStack(spacing: 8) {
                Button {
                    Haptics.press()
                    // Der Kalenderlink öffnet sich nie in der App (Ole 14.12.2026), die App Link Liste lässt /kalender/* aus
                    UIApplication.shared.open(link)
                } label: { CapsuleButtonLabel(title: "Öffnen", symbol: "safari", primary: true, height: 44) }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("kalender-oeffnen")
                Button {
                    UIPasteboard.general.url = link
                    Haptics.done()
                    store.show("Kalenderlink kopiert", symbol: "doc.on.doc")
                } label: { CapsuleButtonLabel(title: "Kopieren", symbol: "doc.on.doc", height: 44) }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("kalender-kopieren")
            }
            if store.me?.mayShowPassword == true {
                Button {
                    Haptics.select()
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { showPassword = true }
                } label: { CapsuleButtonLabel(title: "Passwort zeigen", symbol: "eye", height: 44) }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("kalender-passwort-zeigen")
            }
        }
        .padding(16)
        .background(LinearGradient(colors: [Self.sage.opacity(0.17), Self.sage.opacity(0.05), .white.opacity(0.025)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Self.sage.opacity(0.3), lineWidth: 0.5))
    }

    @ViewBuilder
    private var stateLine: some View {
        switch state {
        case .checking: dotLine("wird geprüft", Palette.faint, Palette.muted)
        case .active: dotLine("Aktiv", Color(UIColor(hex: 0x8FBF98)), Color(UIColor(hex: 0xA9C7AF)))
        case .missing: dotLine("Noch nicht verbunden", Palette.pending, Palette.pending)
        case .offline: dotLine("Gerade nicht erreichbar", Palette.faint, Palette.muted)
        }
    }

    private func dotLine(_ text: String, _ dot: Color, _ ink: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(ink)
        }
        .padding(.top, 1)
    }

    /// Stand wie im Dashboard (kalPruefen): 200 oder 401 = Kalender läuft, 404 = noch kein StageBoard mit Metricool
    private func check() async {
        guard let code = customer.calendarCode, let url = URL(string: "https://videos.stagecraft.media/kalender/\(code)/api/kalender") else { return }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { state = .offline; return }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        state = status == 200 || status == 401 ? .active : status == 404 ? .missing : .offline
    }
}

/// „Passwort zeigen“: fragt Stage Reply mit der eigenen Anmeldung (nur Ole und Jonas, steht dort im Protokoll), zeigt das Passwort und
/// einen fertigen Text zum Schicken. StageView speichert es nie. Mittig wie die Rückfragen
struct CustomerPasswordDialog: View {
    let customer: Customer
    let finish: () -> Void

    @State private var store = Store.shared
    @State private var shown = false
    @State private var result: CustomerPassword?
    @State private var error: String?

    private static let panel = Color(UIColor(hex: 0x1E1E1C))
    private static let panel2 = Color(UIColor(hex: 0x2A2A27))
    private static let ink = Color(UIColor(hex: 0xF3F2EE))

    private var message: String {
        guard let r = result, let link = customer.calendarLink else { return "" }
        return "Hier ist dein Content Kalender: \(link.absoluteString)\nDein Passwort: \(r.password)\n(Das Passwort aus deinem Onboarding, dasselbe wie in allen unseren Apps.)"
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).opacity(shown ? 0.85 : 0)
                .overlay(Color.black.opacity(shown ? 0.4 : 0))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
            card.opacity(shown ? 1 : 0).scaleEffect(shown ? 1 : 0.94)
        }
        .environment(\.colorScheme, .dark)
        .onAppear { withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.26)) { shown = true } }
        .task { await load() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text([customer.name, customer.company].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Self.ink.opacity(0.55))
            Text("Zugang zum Kalender").font(.system(size: 20, weight: .semibold)).foregroundStyle(Self.ink).padding(.top, 2)
            if let error {
                Text(error).font(.system(size: 14)).foregroundStyle(Self.ink.opacity(0.6)).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            } else if let r = result {
                if !r.saved {
                    Text("Das Passwort von \(r.firstName.isEmpty ? customer.firstName : r.firstName) lässt sich nicht anzeigen. Es wurde angelegt, bevor Stage Reply Passwörter zum Anzeigen gespeichert hat. Ein neues gibt es im Reply Admin unter „Neues Passwort“, danach steht es auch hier.")
                        .font(.system(size: 14)).foregroundStyle(Self.ink.opacity(0.6)).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
                } else {
                    Text("Der Kalender fragt zuerst nach diesem Passwort, danach merkt sich der Browser es 30 Tage. Es ist das Passwort aus dem Onboarding, dasselbe wie bei Stage Reply. Das Anzeigen steht im Reply Protokoll.")
                        .font(.system(size: 13.5)).foregroundStyle(Self.ink.opacity(0.58)).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                    HStack(spacing: 10) {
                        Text(r.password)
                            .font(.system(size: 19, weight: .semibold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(Self.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        copyButton("Kopieren") { UIPasteboard.general.string = r.password; store.show("Passwort kopiert", symbol: "doc.on.doc") }
                    }
                    .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
                    .background(Self.panel2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.top, 14)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Zum Schicken an \(r.firstName.isEmpty ? customer.firstName : r.firstName)").font(.system(size: 12)).foregroundStyle(Self.ink.opacity(0.36))
                        Text(message).font(.system(size: 14)).foregroundStyle(Self.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        copyButton("Text kopieren") { UIPasteboard.general.string = message; store.show("Text kopiert", symbol: "doc.on.doc") }
                            .padding(.top, 4)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Self.panel2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.top, 12)
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Einen Moment, Stage Reply wird gefragt …").font(.system(size: 14)).foregroundStyle(Self.ink.opacity(0.6))
                }
                .padding(.top, 16)
            }
            Button { close() } label: {
                Text("Schließen").font(.system(size: 16, weight: .semibold)).foregroundStyle(Self.ink)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(Self.panel2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .padding(.top, 20)
        }
        .padding(.horizontal, 22)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: 400)
        .background(Self.panel, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 40, y: 26)
        .padding(.horizontal, 22)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("kalender-passwort-fenster")
    }

    private func copyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.done()
            action()
        } label: {
            Label(title, systemImage: "doc.on.doc")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Self.ink)
                .padding(.horizontal, 14).frame(height: 36)
                .background(.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.96))
    }

    private func load() async {
        do { result = try await store.customerPassword(customer.id) } catch { self.error = error.localizedDescription }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.16)) { shown = false }
        Task {
            try? await Task.sleep(for: .milliseconds(170))
            finish()
        }
    }
}

/// Einstellungen eines Kunden als Fenster in der Mitte (Ole, 14.12.2026: „einen extra Einstellungsbutton, dann ein Popup … in Zukunft
/// kommen noch mehr Einstellungen für einzelne Kundenseiten“, wie das Zahnrad beim Kunden im Dashboard). Bisher ein Schalter: neue
/// Pipeline Links bekommen den Content Kalender gleich mit. Neue Einstellungen kommen als weitere Zeile in `rows` dazu
struct CustomerSettingsDialog: View {
    let id: String
    let finish: () -> Void

    @State private var store = Store.shared
    @State private var shown = false

    private static let panel = Color(UIColor(hex: 0x1E1E1C))
    private static let panel2 = Color(UIColor(hex: 0x2A2A27))
    private static let ink = Color(UIColor(hex: 0xF3F2EE))

    private var customer: Customer? { store.customers.first { $0.id == id } }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).opacity(shown ? 0.85 : 0)
                .overlay(Color.black.opacity(shown ? 0.4 : 0))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
            card.opacity(shown ? 1 : 0).scaleEffect(shown ? 1 : 0.94)
        }
        .environment(\.colorScheme, .dark)
        .onAppear { withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.26)) { shown = true } }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text([customer?.name ?? "", customer?.company ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Self.ink.opacity(0.55))
                    Text("Einstellungen").font(.system(size: 20, weight: .semibold)).foregroundStyle(Self.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                Button { close() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Self.ink)
                        .frame(width: 38, height: 38).background(Self.panel2, in: Circle())
                }
                .buttonStyle(PressStyle(scale: 0.94))
                .accessibilityLabel("Schließen")
                .accessibilityIdentifier("kunde-einstellungen-zu")
            }
            if let customer { rows(customer).padding(.top, 18) }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 20)
        .frame(maxWidth: 400)
        .background(Self.panel, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 40, y: 26)
        .padding(.horizontal, 22)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("kunde-einstellungen-fenster")
    }

    private func rows(_ customer: Customer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !store.people.isEmpty {
                NotifyPicker(note: "Gilt für alle Links, auch für neue.", selected: customer.notified) { person, on in
                    store.setNotified(customer, person, on)
                }
                .padding(16)
                .background(Self.panel2.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            Toggle(isOn: Binding(get: { customer.calendarDefault }, set: { on in
                Haptics.select()
                Task { await store.setCalendarDefault(customer, on) }
            })) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Content Kalender in neuen Pipeline Links").font(.system(size: 16, weight: .semibold)).foregroundStyle(Self.ink)
                    Text(customer.calendarDefault
                         ? "An. Jeder neue Pipeline Link von \(customer.name) bekommt den Content Kalender gleich mit. Bestehende Links stellst du im Link unter Einstellungen."
                         : "Aus (Standard). Neue Pipeline Links starten ohne Content Kalender, du kannst ihn pro Link unter Einstellungen einschalten.")
                        .font(.system(size: 13)).foregroundStyle(Self.ink.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Palette.approved)
            .disabled(store.isBusy("kalender-standard-\(customer.id)"))
            .padding(16)
            .background(Self.panel2.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityIdentifier("kalender-standard")
        }
    }

    private func close() {
        Haptics.select()
        withAnimation(.easeOut(duration: 0.16)) { shown = false }
        Task {
            try? await Task.sleep(for: .milliseconds(170))
            finish()
        }
    }
}
