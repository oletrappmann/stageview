import SwiftUI

// Pipeline Link und Versionen in der App (Web seit 10.12.2026, App am 10.12.2026 abends, Ole: „alles, was wir gerade im Web
// Dashboard gemacht haben, soll jetzt alles umsetzbar und kontrollierbar in der App sein“): Platzhalter mit dem StageView Zeichen,
// Status in vier Stufen, Posting Datum, Art des Links, neue Version hochladen. Vorlage projekt.html und admin.html im Skill.

/// Ein Video eines Links, für die Fenster Platzhalter, Posting Datum und Neue Version
struct VideoRef: Identifiable, Hashable {
    let id = UUID()
    var projectKey: String
    var videoID: String
}
typealias PlaceholderRequest = VideoRef

extension Store {
    func ref(_ project: Project, _ video: Video) -> VideoRef { VideoRef(projectKey: project.key, videoID: video.id) }
    func resolve(_ ref: VideoRef) -> (Project, Video)? {
        guard let p = project(ref.projectKey), let v = p.videos.first(where: { $0.id == ref.videoID }) else { return nil }
        return (p, v)
    }
}

// MARK: Platzhalter Bild

/// Platzhalter wie im Web (.sv-zeichen, Ole 10.12.2026 abends nach seiner Vorlage „so in der Art, aber im Dark Mode“): dunkle Fläche mit
/// weichem Licht, oben das Stagecraft Logo, in der Mitte groß der Status, ohne Ladekreis und
/// ohne Satz darunter (Ole). Alles wächst mit dem Bild; unter 150 pt ohne Logo, unter 80 pt das Wort klein
struct PlaceholderSign: View {
    var status: ReviewStatus? = nil

    private static let ink = Color(UIColor(hex: 0xF3F2EE))

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                RadialGradient(stops: [.init(color: Color(UIColor(hex: 0x2C2C29)), location: 0),
                                       .init(color: Color(UIColor(hex: 0x1D1D1B)), location: 0.62),
                                       .init(color: Color(UIColor(hex: 0x161615)), location: 1)],
                               center: .center, startRadius: 0, endRadius: max(w, h) * 0.62)
                if w >= 150 {
                    VStack {
                        Image("StagecraftLogo").resizable().renderingMode(.template).scaledToFit()
                            .frame(width: w * 0.44)
                            .foregroundStyle(Self.ink.opacity(0.78))
                            .padding(.top, h * 0.08)
                        Spacer(minLength: 0)
                    }
                }
                VStack(spacing: 0) {
                    // In der Liste (48 pt) klein mit Silbentrennung (Ole: „bei der Liste muss auch der Text stehen“), darunter kein Wort
                    if w >= 36, let status {
                        let size = w < 80 ? 9 : min(40, max(15, w * 0.12))
                        Text(status.title.replacingOccurrences(of: "bearbeit", with: "bear\u{00AD}beit").replacingOccurrences(of: "Bearbeit", with: "Bear\u{00AD}beit").replacingOccurrences(of: "Freigabe", with: "Frei\u{00AD}gabe"))
                            .font(.system(size: size, weight: .bold))
                            .tracking(w < 80 ? -0.1 : -0.035 * size)
                            .foregroundStyle(Self.ink)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.7)
                    }
                }
                .padding(.horizontal, w < 80 ? 3 : w * 0.08)
            }
            .frame(width: w, height: h)
        }
        .accessibilityHidden(true)
    }
}

/// Vorschaubild eines Videos oder die dunkle Vorschau eines Platzhalters (mit Status, wenn das Bild groß genug ist)
struct VideoThumb: View {
    let video: Video
    var width = 360
    var status: ReviewStatus? = nil

    var body: some View {
        if video.placeholder { PlaceholderSign(status: status ?? video.status) } else { RemoteImage(url: video.thumbnail(width: width)) }
    }
}

// MARK: Art und Stand

/// Kleines Etikett „Pipeline Link“ bzw. „Galerie Link“ über dem Titel (wie im Dashboard)
struct KindTag: View {
    let kind: LinkKind
    var body: some View {
        Label(kind.title, systemImage: kind.symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(kind == .pipeline ? Palette.accent : Palette.muted)
            .labelStyle(.titleAndIcon)
            .accessibilityIdentifier("art-\(kind.rawValue)")
    }
}

/// Stand eines Pipeline Links als Punkt und Text (Noch nicht bearbeitet, In Bearbeitung, Bearbeitet, Alles online)
struct StageLabel: View {
    let stage: LinkStage
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(stage.color).frame(width: 7, height: 7)
            Text(stage.title)
        }
        .foregroundStyle(stage == .gallery ? Palette.faint : Palette.muted)
        .accessibilityElement(children: .combine)
    }
}

/// Großer Glas Schalter „Pipeline Link | Galerie Link“ mit Symbol und Erklärung (Einstellungen und Neuer Link), gleitender Daumen
struct KindSwitch: View {
    let selection: LinkKind
    let choose: (LinkKind) -> Void
    @Namespace private var space

    var body: some View {
        HStack(spacing: 4) {
            ForEach(LinkKind.allCases) { kind in
                let on = kind == selection
                Button {
                    guard !on else { return }
                    Haptics.select()
                    choose(kind)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: kind.symbol).font(.system(size: 17, weight: .semibold)).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(kind.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            Text(kind.help).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(on ? Palette.text : Palette.muted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                                .matchedGeometryEffect(id: "daumen", in: space)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("art-wahl-\(kind.rawValue)")
            }
        }
        .padding(4)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: selection)
    }
}

// MARK: Posting Datum

extension PostingDay {
    /// „Mo 14.12. · 17:00“ (00:00 heißt nur Datum)
    static func long(_ value: String?) -> String? {
        guard let day = text(value) else { return nil }
        guard let value, value.count >= 16 else { return day }
        let time = String(value.dropFirst(11).prefix(5))
        return time == "00:00" ? day : "\(day) · \(time)"
    }
}

/// „Posting Mo 14.12. · 17:00“ unter Kacheln und Zeilen der Kundenansicht, mit grünem Kalender Haken, wenn der Termin aus
/// Metricool kommt (wie im Web .geplant)
struct PostingLine: View {
    let posting: String?
    var planned = false

    var body: some View {
        HStack(spacing: 5) {
            Text(PostingDay.long(posting).map { "Posting " + $0 } ?? "Posting noch offen").lineLimit(1)
            if planned {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.approved)
                    .accessibilityLabel("In Metricool geplant")
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(posting == nil ? Palette.faint : Palette.muted)
    }
}

/// Posting Datum als kleine Kapsel (nur Pipeline Links). Tipp öffnet das Fenster zum Ändern
struct PostingChip: View {
    let posting: String?
    var compact = false
    /// In Metricool geplant: Kalender mit Haken in Grün (seit 12.12.2026 abends)
    var planned = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.select()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: planned ? "calendar.badge.checkmark" : "calendar").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(planned ? Palette.approved : (posting == nil ? Palette.faint : Palette.muted))
                Text(PostingDay.long(posting).map { compact ? $0 : "Posting " + $0 } ?? (compact ? "Posting offen" : "Posting noch offen"))
                    .lineLimit(1)
            }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(posting == nil ? Palette.faint : Palette.muted)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Palette.surface.opacity(posting == nil ? 0.5 : 0.8), in: Capsule())
            .fixedSize()
        }
        .buttonStyle(PressStyle(scale: 0.94))
        .accessibilityLabel(posting == nil ? "Posting Datum setzen" : "Posting \(PostingDay.long(posting) ?? "")\(planned ? ", in Metricool geplant" : ""), ändern")
        .accessibilityIdentifier("posting-knopf")
    }
}

/// Posting Datum setzen, ändern oder entfernen. Uhrzeit als Rad im Viertelstundentakt (Ole: „wie bei Apple … so ein Scrollrad“)
struct PostingSheet: View {
    let ref: VideoRef
    @State private var store = Store.shared
    @State private var day = Date.now
    @State private var withTime = false
    @State private var slot = 68  // 17:00
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        c.locale = Locale(identifier: "de_DE")
        c.firstWeekday = 2
        return c
    }()

    var body: some View {
        let found = store.resolve(ref)
        SheetFrame(title: "Posting Datum", action: "Sichern", busy: busy, perform: save) {
            if let pair = found {
                let video = pair.1
                HStack(spacing: 12) {
                    VideoThumb(video: video, width: 160)
                        .frame(width: 40, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(2)
                        Text(PostingDay.long(video.posting).map { "Bisher \($0)" } ?? "Noch ohne Posting Datum")
                            .font(.system(size: 13)).foregroundStyle(Palette.muted)
                    }
                }
                .padding(.horizontal, 4)
            }
            CardBox(padding: 8) {
                DatePicker("Tag", selection: $day, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.locale, Locale(identifier: "de_DE"))
                    .environment(\.calendar, Self.calendar)
                    .tint(Palette.accent)
            }
            CardBox(padding: 0) {
                VStack(spacing: 0) {
                    Toggle(isOn: $withTime.animation(.spring(response: 0.35, dampingFraction: 0.86))) {
                        Text("Mit Uhrzeit").font(.system(size: 16)).foregroundStyle(Palette.text)
                    }
                    .tint(Palette.forest)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    if withTime {
                        Picker("Uhrzeit", selection: $slot) {
                            ForEach(0..<96, id: \.self) { i in Text(String(format: "%02d:%02d", i / 4, i % 4 * 15)).tag(i) }
                        }
                        .pickerStyle(.wheel)
                        .frame(height: 150)
                        .transition(.opacity)
                        .accessibilityIdentifier("posting-uhrzeit")
                    }
                }
            }
            if found?.1.posting != nil {
                Button {
                    Haptics.cancel()
                    guard let pair = store.resolve(ref) else { return }
                    let (p, v) = pair
                    busy = true
                    Task { await store.setPosting(p, v, nil); busy = false; dismiss() }
                } label: { CapsuleButtonLabel(title: "Posting Datum entfernen", symbol: "calendar.badge.minus", destructive: true) }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("posting-weg")
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard let value = store.resolve(ref)?.1.posting, let date = When.date(String(value.prefix(10))) else { return }
        day = date
        if value.count >= 16 {
            let h = Int(value.dropFirst(11).prefix(2)) ?? 0, m = Int(value.dropFirst(14).prefix(2)) ?? 0
            if h != 0 || m != 0 { withTime = true; slot = h * 4 + m / 15 }
        }
    }

    private func save() {
        guard let pair = store.resolve(ref) else { return dismiss() }
        let (p, v) = pair
        let c = Self.calendar.dateComponents([.year, .month, .day], from: day)
        var value = String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        if withTime { value += String(format: "T%02d:%02d", slot / 4, slot % 4 * 15) }
        busy = true
        Haptics.done()
        Task { await store.setPosting(p, v, value); busy = false; dismiss() }
    }
}

// MARK: Neue Version

/// Neue Version hochladen (Ole, 10.12.2026: „drei Punkte, neue Version hochladen, Link einfügen, als V2 auf demselben Platz“).
/// Bei einem Platzhalter wird daraus das Video
struct VersionSheet: View {
    let ref: VideoRef
    @State private var store = Store.shared
    @State private var source = ""
    @State private var busy = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let found = store.resolve(ref)
        let placeholder = found?.1.placeholder ?? false
        SheetFrame(title: placeholder ? "Video hochladen" : "Neue Version") {
            if let pair = found {
                let video = pair.1
                HStack(spacing: 12) {
                    VideoThumb(video: video, width: 160)
                        .frame(width: 40, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(video.nr) · \(video.title)").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(2)
                        Text(placeholder ? "Platzhalter" : "Jetzt \(video.versionLabel ?? "V1")").font(.system(size: 13)).foregroundStyle(Palette.muted)
                    }
                }
                .padding(.horizontal, 4)
                DriveField(text: $source, placeholder: "Drive Link zur Videodatei", focus: $focused)
                    .onSubmit(send)
                Text(help(video))
                    .font(.system(size: 13.5))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                Button(action: send) {
                    CapsuleButtonLabel(title: busy ? "Startet …" : "Hochladen", symbol: busy ? nil : "arrow.up.circle", primary: true, height: 50)
                }
                .buttonStyle(PressStyle())
                .disabled(busy || source.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(source.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
                .accessibilityIdentifier("version-hochladen")
                Link(destination: URL(string: "https://videos.stagecraft.media/benennung")!) {
                    Label("So benennen Editoren neue Versionen", systemImage: "text.badge.checkmark")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.accent)
                }
                .padding(.horizontal, 4)
            }
        }
        .onAppear { focused = true }
    }

    private func help(_ v: Video) -> String {
        if v.placeholder {
            return "Das Video nimmt den Platz des Platzhalters ein. Nummer, Link, Posting Datum und Kommentare bleiben, der Status geht auf Zur Freigabe."
        }
        let now = v.version ?? 1
        return "Sie wird die neueste Version auf demselben Platz (V\(now + 1), oder die Nummer aus dem Dateinamen). Nummer, Link, Status und Kommentare bleiben, V\(now) bleibt auf der Seite wählbar. Bis Mux fertig ist, läuft die bisherige."
    }

    private func send() {
        guard !busy, let (p, v) = store.resolve(ref) else { return }
        busy = true
        Task {
            let ok = await store.uploadVersion(p, v, source: source)
            busy = false
            if ok { dismiss() }
        }
    }
}

// MARK: Platzhalter

/// Platzhalter dazu: eine Zeile = ein Platzhalter (wie „Platzhalter dazu“ im Dashboard und „Videos aus der Timeline“)
struct PlaceholderAddBox: View {
    let project: Project
    var done: () -> Void = {}
    @State private var store = Store.shared
    @State private var text = ""
    @State private var busy = false
    @FocusState private var focused: Bool

    private var lines: [String] { text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    var body: some View {
        CardBox {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Ein Titel pro Zeile, so wie in der Rohschnitt Timeline")
                            .font(.system(size: 16)).foregroundStyle(Palette.faint)
                            .padding(.horizontal, 14).padding(.vertical, 13)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $text)
                        .font(.system(size: 16))
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .frame(minHeight: 110)
                        .accessibilityIdentifier("platzhalter-feld")
                }
                .background(Palette.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text((lines.isEmpty ? "" : Plural.count(lines.count, "Platzhalter", "Platzhalter") + ". ")
                     + "Kommt später eine fertige Datei mit gleichem Namen, ersetzt sie ihn. „3. Kurztitel“ aus StageCut geht auch.")
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    busy = true
                    Haptics.sent()
                    Task {
                        if await store.addPlaceholders(project, titles: lines) { text = ""; focused = false; done() }
                        busy = false
                    }
                } label: {
                    CapsuleButtonLabel(title: busy ? "Legt an …" : "Platzhalter dazu", symbol: busy ? nil : "plus", primary: true)
                }
                .buttonStyle(PressStyle())
                .disabled(lines.isEmpty || busy)
                .opacity(lines.isEmpty ? 0.5 : 1)
                .accessibilityIdentifier("platzhalter-dazu")
            }
        }
    }
}

/// Fenster eines Platzhalters, wie die Platzhalter Seite im Web (/<code>/<nr>): großes StageView Zeichen, Titel, Status, Posting,
/// Hinweis. Fürs Team dazu Video hochladen, Titel ändern, Platzhalter löschen
struct PlaceholderSheet: View {
    let ref: VideoRef
    @State private var store = Store.shared
    @State private var choosingStatus: Video?
    @State private var posting: VideoRef?
    @State private var upload: VideoRef?
    @State private var renaming = false
    @State private var renameText = ""
    @State private var deleting: Video?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let found = store.resolve(ref)
        SheetFrame(title: "Platzhalter") {
            if let pair = found {
                let (project, video) = pair
                let review = project.code.map(ReviewStore.of)
                let status = review?.status(of: video) ?? video.status
                VStack(spacing: 16) {
                    PlaceholderSign(status: status)
                        .aspectRatio(video.portrait ? 4 / 5 : 16 / 9, contentMode: .fit)
                        .frame(maxWidth: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
                        .padding(.top, 6)
                    VStack(spacing: 6) {
                        Text("\(project.customerName) · \(project.title)").font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(1)
                        Text(video.title).font(.system(size: 24, weight: .bold)).tracking(-0.5).foregroundStyle(Palette.text)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("platzhalter-titel")
                    }
                    HStack(spacing: 8) {
                        StatusPill(status: status) { choosingStatus = video }
                        PostingChip(posting: video.posting, planned: video.showsPlanned(status)) { posting = store.ref(project, video) }
                    }
                    Text([.pending, .online].contains(status)
                         ? "Das Video ist hier noch nicht hochgeladen. Sobald es da ist, kann der Kunde es ansehen."
                         : "Noch in Bearbeitung. Sobald das Video fertig ist, kann der Kunde es hier ansehen.")
                        .font(.system(size: 14)).foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                }
                .frame(maxWidth: .infinity)
                VStack(spacing: 8) {
                    Button { upload = store.ref(project, video) } label: {
                        CapsuleButtonLabel(title: "Video hochladen", symbol: "arrow.up.circle", primary: true, height: 50)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("platzhalter-video")
                    HStack(spacing: 8) {
                        Button {
                            renameText = video.title
                            renaming = true
                        } label: { CapsuleButtonLabel(title: "Titel ändern", symbol: "pencil") }
                            .buttonStyle(PressStyle())
                        Button { deleting = video } label: { CapsuleButtonLabel(title: "Löschen", symbol: "trash", destructive: true) }
                            .buttonStyle(PressStyle())
                            .accessibilityIdentifier("platzhalter-loeschen")
                    }
                }
                .padding(.top, 8)
                .statusChooser($choosingStatus, current: { review?.status(of: $0) ?? $0.status }) { v, s in
                    s == .online ? Haptics.check() : Haptics.select()
                    Task { await review?.setStatus(s, for: v) }
                }
            } else {
                Text("Diesen Platzhalter gibt es nicht mehr. Vielleicht ist das Video schon da.")
                    .font(.system(size: 15)).foregroundStyle(Palette.muted)
            }
        }
        .sheet(item: $posting) { PostingSheet(ref: $0) }
        .sheet(item: $upload) { VersionSheet(ref: $0).presentationDetents([.medium, .large]) }
        .alert("Titel ändern", isPresented: $renaming) {
            TextField("Titel", text: $renameText)
            Button("Abbrechen", role: .cancel) {}
            Button("Speichern") {
                guard let pair = store.resolve(ref) else { return }
                let (p, v) = pair
                Task { await store.renameVideo(p, v, to: renameText) }
            }
        } message: { Text("Kommt später eine Datei mit diesem Namen, ersetzt sie den Platzhalter.") }
        .centerConfirm("Platzhalter löschen?", item: $deleting, action: "Löschen", symbol: "trash", message: { v in
            "„\(v.title)“ verschwindet von der Seite, mit Status und Posting Datum. Die Nummer \(v.nr) wird nie neu vergeben."
        }) { v in
            guard let pair = store.resolve(ref) else { return }
            let p = pair.0
            Haptics.cancel()
            Task { if await store.removeVideo(p, v) { dismiss() } }
        }
        .task {
            if let code = found?.0.code { await ReviewStore.of(code).load() }
        }
    }
}

// MARK: Version im Raster

/// „Neue Version V3“ oben links im Vorschaubild (bis 7 Tage nach dem Hochladen), danach leise „V3“ (wie .v-neu im Web)
struct VersionBadge: View {
    let versions: VideoVersions?
    let video: Video

    var body: some View {
        let n = versions?.current ?? video.version ?? 1
        if !video.placeholder && n >= 2 {
            let fresh = versions?.isFresh ?? false
            HStack(spacing: 6) {
                if fresh {
                    Circle().fill(Palette.approved).frame(width: 7, height: 7)
                        .background(Circle().fill(Palette.approved.opacity(0.25)).padding(-3))
                    Text("Neue Version")
                }
                Text("V\(n)").fontWeight(.bold).opacity(fresh ? 0.7 : 1)
            }
            .font(.system(size: fresh ? 12.5 : 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, fresh ? 10 : 8)
            .frame(height: fresh ? 26 : 22)
            .background(Color(UIColor(hex: 0x121211)).opacity(0.74), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
            .accessibilityLabel(fresh ? "Neue Version V\(n)" : "Version \(n)")
            .accessibilityIdentifier("versions-marke")
        }
    }
}
