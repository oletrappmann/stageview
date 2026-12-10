import AVKit
import SwiftUI

/// Welches Video der Player öffnen soll (von der Liste, der Projektseite oder einem Kommentar)
struct PlayerRequest: Identifiable, Equatable {
    let id = UUID()
    var projectKey: String
    var videoID: String
    var time: Double?
    /// Vorschaubild, aus dem der Player herauswächst (zoom), nil ohne Übergang
    var sourceID: String?
    /// Angetippter Kommentar: Blatt offen, Kommentar hervorgehoben, Video steht an der Stelle
    var comment: Int?
}

/// Stufen des Blatts unter dem Video, wie auf der Videoseite am Handy (projekt.html, BLATT): zu = nur Steuerung (Video am größten),
/// mitte = dazu das einzeilige Kommentarfeld (Standard), offen = Freigabe, Kommentare und „Mehr aus“.
enum SheetStop: CaseIterable { case zu, mitte, offen }

/// Der Player der App, aufgebaut wie die Videoseite am Handy (Ole, 22.11.2026: „so wie beim Web, das Element, das man hochziehen
/// kann und das wieder größer wird, mit dem Licht im Hintergrund“): oben das Video mit Ambient Licht, darunter ein Blatt mit Griff
/// in drei Stufen. Seitlich wischen auf dem Video wechselt das Video, die Nachbarn sind schon geladen. Quer gedreht: Apples Player.
struct PlayerScreen: View {
    let request: PlayerRequest

    @State private var store = Store.shared
    @State private var pool = PlayerPool()
    @State private var currentID: String?
    @State private var started = false
    @State private var scrubbing = false
    @State private var draft = ""
    @State private var attachTime = true
    @State private var replyTo: Comment?
    @State private var editing: Comment?
    @State private var deleting: Comment?
    @State private var renaming: Video?
    @State private var renameText = ""
    @State private var removing: Video?
    @State private var fullscreen = false
    /// Zahnrad Menü wie im Web (offen für dieses Video), Drehung des Zahnrads und wo es steht
    @State private var settingsVideo: Video?
    @State private var gearTurns: Double = 0
    @State private var gearFrame: CGRect = .zero
    @State private var sending = false
    @State private var commentFilter = CommentFilter.all
    /// Kommentar, mit dem der Player geöffnet wurde (Ole, 22.11.2026: „Kommentar antippen: der Kommentar geht auf und ist hervorgehoben“)
    @State private var focusComment: Int?
    /// Zuletzt angetippter Faden: er trägt den grünen Rand, solange das Video in seinem Fenster läuft, auch wenn ein Kommentar
    /// direkt daneben liegt (23.11.2026)
    @State private var tappedThread: Int?
    // Blatt
    @State private var stop: SheetStop = .mitte
    @State private var dragBase: CGFloat?
    @State private var dragY: CGFloat = 0
    @State private var dragSideways = false
    /// Liegt gerade ein Finger auf dem Blatt (setzt sich auch zurück, wenn iOS einen Zug abbricht, onEnded kommt dann nicht).
    /// Ole, 01.12.2026: „wenn man in ein Video reingeht, kann man ab und zu für ein paar Sekunden nicht scrollen“: ein abgebrochener
    /// Zug ließ dragBase stehen, und solange waren Kommentarliste und Wischen gesperrt
    @GestureState private var sheetTouch = false
    @GestureState private var listTouch = false
    @State private var headHeight: CGFloat = 96
    /// Zuletzt berechnete Stufen, für das Ziehen über die Zeitleiste
    @State private var stopsBox = StopsBox()
    @State private var fieldHeight: CGFloat = 50
    /// Wie weit die Tastatur in den Player ragt (selbst verfolgt, damit Blatt und Video in einer Bewegung mitgehen)
    @State private var keyboard: CGFloat = 0
    /// Nach dem Schreiben ist das Blatt offen (Ole, 23.11.2026: „wenn man auf Kommentar schreiben geht, ohne aufzuklappen,
    /// dass es sich dann selbst aufklappt“)
    @State private var stopAfterWriting: SheetStop?
    /// Kommentarliste ganz oben: dann zieht ein Wisch nach unten das Blatt zu (wie bei iOS Blättern)
    @State private var listAtTop = true
    @AppStorage(Timecode.key) private var timecode = false
    /// Versionen (seit 10.12.2026, Ole: „oben die Version auswählen … standardmäßig die neueste“): gewählte frühere Version pro
    /// Video (fehlt = neueste), die Liste kommt aus der öffentlichen projekt.json
    @State private var layouts = ClientLayouts.shared
    @State private var versionChoice: [String: Int] = [:]
    @State private var versionUpload: VideoRef?
    @FocusState private var composing: Bool
    @Environment(\.dismiss) private var dismiss

    private static let headerHeight: CGFloat = 56
    private static let viewer = Color(UIColor(hex: 0x050505))
    private static let panel = Color(UIColor(hex: 0x1E1E1C))
    private static let panel2 = Color(UIColor(hex: 0x2A2A27))
    /// Federkurve des Blatts, nah an Apples Blättern (Web: cubic-bezier(.32,.72,0,1) in 0,52 s)
    private static let sheetSpring = Animation.spring(response: 0.5, dampingFraction: 0.88)

    private var project: Project? { store.project(request.projectKey) }
    /// Nur was sich abspielen lässt (Platzhalter haben keinen Player), jedes in der gewählten Version
    private var videos: [Video] { (project?.playableVideos ?? []).map { $0.showing(versionChoice[$0.id], of: versions($0)) } }
    private var current: Video? { videos.first { $0.id == currentID } ?? videos.first }
    private var index: Int { videos.firstIndex { $0.id == current?.id } ?? 0 }
    private var review: ReviewStore? { project?.code.map(ReviewStore.of) }

    enum CommentFilter: String, CaseIterable { case all = "Alle", open = "Offen", done = "Erledigt" }

    // MARK: Versionen

    private func versions(_ video: Video) -> VideoVersions? {
        guard let code = project?.code, let v = layouts.layout(code)?.versions[video.id], v.numbers.count > 1 else { return nil }
        return v
    }
    /// Laufende Nummer des Videos (aus der Übersicht, sonst aus projekt.json)
    private func newest(_ video: Video) -> Int { versions(video)?.current ?? video.version ?? 1 }
    /// Version, die man gerade sieht
    private func viewed(_ video: Video) -> Int { versionChoice[video.id] ?? newest(video) }
    private func isOlder(_ video: Video) -> Bool { versions(video) != nil && viewed(video) != newest(video) }

    private func chooseVersion(_ n: Int, for video: Video) {
        guard n != viewed(video) else { return }
        Haptics.select()
        let wasPlaying = pool.playing
        if n == newest(video) { versionChoice[video.id] = nil } else { versionChoice[video.id] = n }
        guard let base = project?.videos.first(where: { $0.id == video.id }) else { return }
        pool.reload(base.showing(versionChoice[video.id], of: versions(video)), autoplay: wasPlaying)
    }

    var body: some View {
        GeometryReader { geo in
            let stops = sheetStops(total: geo.size.height)
            // Beim Schreiben: Blatt mit Griff, Steuerung und großem Feld direkt über der Tastatur, das Video bekommt den Rest
            let writing = composing && keyboard > 0
            let sheetContent = writing ? (stops[.mitte] ?? 0) : liveHeight(stops)
            let sheetHeight = sheetContent + (composing ? keyboard : 0)
            let _ = updateStops(stops)
            // Das Blatt ist ein festes Stück (Ole, 10.12.2026: Zeitleiste und Uhrzeit bewegten sich beim schnellen Ziehen „komisch
            // unparallel“ zum Blatt): es hat immer dieselbe Höhe und wird nur verschoben. Vorher wuchs sein Rahmen, und alles, was sich
            // währenddessen neu zeichnete (Zeit, Zeitleiste), sprang ohne die Bewegung an den Zielort
            let full = max(stops[.offen] ?? 0, (stops[.mitte] ?? 0) + keyboard, 1)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    header
                        .frame(height: Self.headerHeight)
                        .zIndex(2)
                    if videos.isEmpty {
                        empty.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        pager(width: geo.size.width, height: max(90, geo.size.height - Self.headerHeight - sheetHeight), stops: stops)
                            .zIndex(0)
                        Spacer(minLength: 0)
                    }
                }
                if !videos.isEmpty {
                    sheet(full: full, content: sheetContent, stops: stops)
                        .frame(height: full, alignment: .top)
                        .offset(y: geo.size.height - sheetHeight)
                }
            }
        }
        // Die Tastatur schiebt nichts von selbst, das macht keyboard (sonst sprang alles auf einmal, Ole: „leicht verbackt“)
        .ignoresSafeArea(.keyboard)
        .onChange(of: sheetTouch || listTouch) { _, touching in
            guard !touching else { return }
            // Kurz warten: endet der Zug normal, hat onEnded schon aufgeräumt (mit Schwung), sonst hier zur nächsten Stufe
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                guard !sheetTouch && !listTouch else { return }
                dragSideways = false
                if dragBase != nil { sheetDragEnded(dragY, 0, stops: lastStops) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification), perform: keyboardMoves)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification), perform: keyboardMoves)
        .background(Self.viewer.ignoresSafeArea())
        // Teilen Fenster über dem Player
        .overlay {
            if let request = store.share {
                ShareDialog(request: request) { store.share = nil }
            }
        }
        .overlay {
            if let video = settingsVideo { settingsLayer(video) }
        }
        // Hinweise (kopiert, Fehler beim Senden) auch im Player, MainView zeigt sie nur ohne Player
        .overlay(alignment: .top) {
            if let notice = store.notice {
                NoticeCapsule(notice: notice)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation(.easeOut(duration: 0.25)) { store.notice = nil } }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.notice?.id)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .onAppear(perform: start)
        .onDisappear {
            // Apples Vollbild Player legt sich über die Seite, dann meldet SwiftUI sie als verschwunden: dabei nichts freigeben
            guard !fullscreen else { return }
            pool.stopAll()
            review?.unwatch()
        }
        .onChange(of: currentID) { old, new in
            settingsVideo = nil
            guard old != nil, let video = videos.first(where: { $0.id == new }) else { return }
            Haptics.swap()
            replyTo = nil
            focusComment = nil
            // Neues Video: offenes Blatt zurück auf die Mitte, zu bleibt zu (wie auf der Videoseite)
            if stop == .offen { withAnimation(Self.sheetSpring) { stop = .mitte } }
            show(video, autoplay: true)
        }
        .onChange(of: composing) { _, now in
            // Beim Schreiben hält das Video an. Die Zeitmarke folgt immer der Abspielposition (Spulen, ein Bild vor oder zurück, Abspielen),
            // gespeichert wird die Stelle beim Senden (Ole, 23.11.2026). Danach steht das Blatt offen
            if now {
                // Anhalten und genau auf das Bild der Zeitmarke springen: was man sieht, ist die Stelle des Kommentars
                pool.pause()  // hält genau auf einem ganzen Bild
                stopAfterWriting = .offen
            } else if let after = stopAfterWriting {
                stopAfterWriting = nil
                withAnimation(Self.sheetSpring) { stop = after }
            }
        }
        // iPhone quer gedreht: Apples Player im Vollbild (die App selbst bleibt hochkant)
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            if UIDevice.current.orientation.isLandscape { openFullscreen() }
        }
        .alert("Titel ändern", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Titel", text: $renameText)
            Button("Abbrechen", role: .cancel) {}
            Button("Speichern") {
                guard let video = renaming, let project else { return }
                Task { await store.renameVideo(project, video, to: renameText) }
            }
        }
        .centerConfirm("Kommentar löschen?", item: $deleting, action: "Löschen",
                       message: { _ in "Der Kommentar und seine Antworten verschwinden für alle." }) { comment in
            guard let review else { return }
            Haptics.cancel()
            Task { await review.delete(comment) }
        }
        .centerConfirm("Von der Seite nehmen?", item: $removing, action: "Von der Seite nehmen", symbol: "rectangle.badge.minus",
                       message: { video in
                           "„\(video.title)“ verschwindet von der Seite. Das Video im Drive, bei Mux und alle Kommentare bleiben, die Nummer wird nie neu vergeben."
                       }) { video in
            guard let project else { return }
            Haptics.cancel()
            Task {
                if await store.removeVideo(project, video) { if videos.count <= 1 { dismiss() } }
            }
        }
        #if DEBUG
        .task {
            // Vorführung: Blatt in einer bestimmten Stufe (SV_BLATT = zu, mitte, offen)
            switch ProcessInfo.processInfo.environment["SV_BLATT"] {
            case "zu": stop = .zu
            case "offen": stop = .offen
            default: break
            }
        }
        #endif
    }

    // MARK: Start und Wechsel

    private func start() {
        guard !started else { return }
        started = true
        let first = videos.first { $0.id == request.videoID } ?? videos.first
        currentID = nil
        if let comment = request.comment {
            // Von einem Kommentar aus: Blatt offen, alle Kommentare, das Video steht an der Stelle
            focusComment = comment
            commentFilter = .all
            stop = .offen
        }
        if let first {
            show(first, autoplay: request.comment == nil, at: request.time)
            DispatchQueue.main.async { currentID = first.id }
        }
        review?.watch()
        if let code = project?.code { Task { await layouts.load(code) } }
    }

    /// Aktuelles Video spielen, Nachbarn vorladen, alles andere freigeben
    private func show(_ video: Video, autoplay: Bool, at time: Double? = nil) {
        guard let i = videos.firstIndex(of: video) else { return }
        let neighbours = [i - 1, i, i + 1].filter { videos.indices.contains($0) }.map { videos[$0] }
        pool.keep(neighbours)
        pool.activate(video, autoplay: autoplay, at: time)
    }

    private func close() {
        Haptics.select()
        pool.pause()
        dismiss()
    }

    private func go(to video: Video) {
        withAnimation(.timingCurve(0.2, 0.9, 0.25, 1, duration: 0.4)) { currentID = video.id }
    }

    // MARK: Kopf (wie die Videoseite: zurück, Titel, Link, mehr)

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: close) { GlassCircle(symbol: "chevron.left", size: 42, symbolSize: 16, tint: .white) }
                .buttonStyle(.plain)
                .accessibilityLabel("Schließen")
                .accessibilityIdentifier("player-schliessen")
            Spacer(minLength: 0)
            if let video = current, versions(video) != nil { versionMenu(video) }
            linkMenu
            moreMenu
        }
        .overlay {
            VStack(spacing: 1) {
                Text(current?.title ?? "")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                if let video = current {
                    // „2 von 14 · Zur Freigabe · 3 offen“: Stand des Videos auch bei zugeklapptem Blatt (Review 22.11.2026). Status nur
                    // im Pipeline Link (die Galerie zeigt keinen), mit Versionen die gerade gezeigte
                    let status = review?.status(of: video) ?? video.status
                    let open = review.map { r in r.threads(for: video.id).filter { !$0.root.done }.count } ?? video.open
                    HStack(spacing: 5) {
                        if videos.count > 1 { Text("\(index + 1) von \(videos.count)") }
                        if project?.isPipeline == true {
                            if videos.count > 1 { Text("·") }
                            Circle().fill(status.color).frame(width: 6, height: 6)
                            Text(status.title)
                        }
                        if open > 0 { Text((videos.count > 1 || project?.isPipeline == true ? "· " : "") + "\(open) offen") }
                    }
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 62)
            .padding(.trailing, current.map { versions($0) != nil } == true ? 112 : 50)
            .animation(.easeOut(duration: 0.2), value: currentID)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("player-titel")
        }
        .padding(.horizontal, 14)
    }

    /// Version wählen (seit 10.12.2026, wie #vf im Web): Glaskapsel „V3“, Menü mit allen Versionen, neueste zuerst
    private func versionMenu(_ video: Video) -> some View {
        let all = versions(video)?.numbers ?? []
        let now = viewed(video), top = newest(video)
        return Menu {
            Section("Version") {
                ForEach(all, id: \.self) { n in
                    Button { chooseVersion(n, for: video) } label: {
                        // Datum gleich im Titel: Untertitel zeigt iOS in diesem Menü nicht
                        let when = versions(video)?.updated(n).flatMap { PostingDay.text($0) }
                        let title = "V\(n) · " + (n == top ? "Neueste" : "Frühere Version") + (when.map { " · " + $0 } ?? "")
                        if n == now { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                    .accessibilityIdentifier("version-\(n)")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("V\(now)").font(.system(size: 15, weight: .semibold).monospacedDigit())
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).opacity(0.7)
            }
            .foregroundStyle(now == top ? Color.white : Palette.pending)
            .padding(.horizontal, 13)
            .frame(height: 42)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .menuOrder(.fixed)
        .simultaneousGesture(TapGesture().onEnded { Haptics.select() })
        .accessibilityLabel("Version \(now) von \(all.count), wählen")
        .accessibilityIdentifier("player-version")
    }

    /// Link Knopf wie auf der Videoseite (Ole, 22.11.2026: „wie im Web das Popup“): öffnet das Teilen Fenster mit dem Link zum
    /// Video, auf Wunsch ab der Stelle. Das Video hält dabei an und bleibt danach angehalten
    private var linkMenu: some View {
        Button {
            guard let project, let video = current, let link = project.videoLink(video) else { return }
            Haptics.select()
            pool.pause()
            store.share = ShareRequest(title: "Video teilen", subtitle: video.title, url: link, time: Int(pool.time))
        } label: {
            GlassCircle(symbol: "link", size: 42, symbolSize: 16, tint: .white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Video teilen")
        .accessibilityIdentifier("player-link")
    }

    private var moreMenu: some View {
        Menu {
            if let video = current {
                Section {
                    // Aus dem Player zur Seite des Links (Kundenansicht), etwa wenn man von einem Kommentar kam
                    Button {
                        Haptics.select()
                        let key = request.projectKey
                        pool.pause()
                        store.playing = nil
                        store.jump = [.client(key)]
                    } label: { Label("Zum Projekt", systemImage: "rectangle.grid.2x2") }
                    if let project, let page = project.link {
                        Button {
                            UIPasteboard.general.url = page
                            store.show("Link zur ganzen Seite kopiert", symbol: "doc.on.doc")
                        } label: { Label("Link zur ganzen Seite kopieren", systemImage: "doc.on.doc") }
                    }
                    if let project, let link = project.videoLink(video) {
                        Link(destination: link) { Label("In Safari öffnen", systemImage: "safari") }
                    }
                }
                Section {
                    // Neue Version auf denselben Platz (10.12.2026), herunterladen immer die gerade gezeigte Version
                    if let project {
                        Button { versionUpload = store.ref(project, video) } label: { Label("Neue Version hochladen", systemImage: "square.stack.3d.up") }
                    }
                    if let download = versions(video)?.download(viewed(video)) ?? layouts.layout(project?.code ?? "")?.versions[video.id]?.download {
                        Link(destination: download) {
                            Label { Text("Herunterladen"); Text(versions(video) != nil ? "V\(viewed(video))" : "Original aus dem Drive") } icon: { Image(systemName: "arrow.down.circle") }
                        }
                    }
                    if let drive = video.driveURL { Link(destination: drive) { Label("Im Drive öffnen", systemImage: "folder") } }
                    Button {
                        renameText = video.title
                        renaming = video
                    } label: { Label("Titel ändern", systemImage: "pencil") }
                }
                Section {
                    Button(role: .destructive) { removing = video } label: { Label("Von der Seite nehmen", systemImage: "rectangle.badge.minus") }
                }
            }
        } label: {
            GlassCircle(symbol: "ellipsis", size: 42, symbolSize: 17, tint: .white)
        }
        .simultaneousGesture(TapGesture().onEnded { Haptics.select() })
        .accessibilityLabel("Mehr")
        .accessibilityIdentifier("player-mehr")
    }

    // MARK: Video oben: seitlich wischen wechselt das Video

    private func pager(width: CGFloat, height: CGFloat, stops: [SheetStop: CGFloat]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(videos) { video in
                    stagePage(video, area: CGSize(width: width, height: height))
                        .containerRelativeFrame(.horizontal)
                        .id(video.id)
                }
            }
            .scrollTargetLayout()
        }
        .frame(height: height)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $currentID)
        .scrollIndicators(.hidden)
        // Das Licht läuft nach oben unter den Kopf und nach unten unter das Blatt (seitlich schneidet jede Seite selbst ab)
        .scrollClipDisabled()
        .scrollDisabled(scrubbing || composing || dragBase != nil)
        // Senkrecht auf dem Video wischen zieht das Blatt (nur App, Ole 23.11.2026: „nicht nur am kleinen Balken, auch am Video“),
        // seitlich wechselt weiter das Video
        .simultaneousGesture(sheetDrag(stops))
        // Ältere Version: oben ein Hinweis, Tipp springt zur neuesten (wie #alt-hinweis im Web)
        .overlay(alignment: .top) {
            if let video = current, isOlder(video) {
                Button { chooseVersion(newest(video), for: video) } label: {
                    HStack(spacing: 8) {
                        Text("Ältere Version V\(viewed(video))").foregroundStyle(Color.white.opacity(0.75))
                        Text("Zur neuesten (V\(newest(video)))").fontWeight(.semibold).foregroundStyle(.white)
                    }
                    .font(.system(size: 13.5))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(PressStyle())
                .padding(.top, 12)
                .transition(.opacity.combined(with: .offset(y: -6)))
                .accessibilityIdentifier("alt-hinweis")
            }
        }
        .animation(.easeOut(duration: 0.2), value: current.map { isOlder($0) } ?? false)
        .sheet(item: $versionUpload) { VersionSheet(ref: $0).presentationDetents([.medium, .large]) }
        .accessibilityIdentifier("player-seiten")
    }

    /// Eine Seite: Video so groß wie möglich (Rand 6 oben, 14 seitlich, 16 unten wie auf der Videoseite), dahinter das Licht
    private func stagePage(_ video: Video, area: CGSize) -> some View {
        let active = video.id == current?.id
        let box = CGSize(width: max(area.width - 28, 1), height: max(area.height - 22, 1))
        let scale = min(box.width / video.aspect, box.height) // Höhe des Videos
        let size = CGSize(width: scale * video.aspect, height: scale)
        return ZStack {
            AmbientLight(video: video, time: active ? pool.time : nil, size: size)
            Stage(video: video, active: active, pool: pool, size: size, next: next(after: video), go: go)
        }
        .offset(y: -5)
        .frame(width: area.width, height: area.height)
        .mask(Rectangle().padding(.vertical, -320))
    }

    private func next(after video: Video) -> Video? {
        guard let i = videos.firstIndex(of: video), i + 1 < videos.count else { return nil }
        return videos[i + 1]
    }

    // MARK: Blatt

    /// Höhen der drei Stufen aus dem, was gerade drin steht (Web: blattMessen). Offen lässt dem Video mindestens 30 % oder 150 pt.
    private func sheetStops(total: CGFloat) -> [SheetStop: CGFloat] {
        let room = total - Self.headerHeight
        let zu = headHeight
        let mitte = headHeight + fieldHeight
        let offen = min(room - 90, max(mitte + 140, room - max(150, room * 0.3)))
        return [.zu: zu, .mitte: mitte, .offen: max(offen, mitte)]
    }

    /// Über die Grenzen hinaus gibt das Blatt nur noch zäh nach (wie bei iOS, Web: gummi)
    private func liveHeight(_ stops: [SheetStop: CGFloat]) -> CGFloat {
        guard let base = dragBase else { return stops[stop] ?? 0 }
        let h = base - dragY
        let low = stops[.zu] ?? 0, high = stops[.offen] ?? 0
        let rubber = { (d: CGFloat) in 90 * (1 - 1 / (d / 90 * 0.55 + 1)) }
        return h > high ? high + rubber(h - high) : h < low ? low - rubber(low - h) : h
    }

    private func sheetDrag(_ stops: [SheetStop: CGFloat]) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($sheetTouch) { _, touch, _ in touch = true }
            .onChanged { value in
                if dragBase == nil {
                    guard !dragSideways else { return }
                    // Erst klar senkrecht wird gezogen, seitlich gehört der Finger der Zeitleiste oder dem Wischen
                    guard abs(value.translation.height) > abs(value.translation.width) else { dragSideways = true; return }
                }
                sheetDragChanged(value.translation.height, stops: stops)
            }
            .onEnded { value in
                dragSideways = false
                sheetDragEnded(value.translation.height, value.velocity.height, stops: stops)
            }
    }

    private func sheetDragChanged(_ dy: CGFloat, stops: [SheetStop: CGFloat]) {
        if dragBase == nil {
            if composing {
                stopAfterWriting = nil
                composing = false
            }
            dragBase = stops[stop]
        }
        dragY = dy
    }

    /// Mit Schwung gerechnet zur nächsten Stufe (Web: blattLoslassen, 220 ms). Seit 10.12.2026 feiner (Ole: „wie es auf mein Scroll
    /// reagiert, noch ein bisschen einfacher und intuitiver“): ein kurzer Schwung reicht für eine Stufe, ein kräftiger geht bis ganz
    /// auf oder zu, und das Blatt übernimmt beim Loslassen das Tempo des Fingers, statt neu anzufahren
    private func sheetDragEnded(_ dy: CGFloat, _ vy: CGFloat, stops: [SheetStop: CGFloat]) {
        guard let base = dragBase else { return }
        let here = liveHeight(stops)
        let target = base - dy - vy * 0.22
        var best = SheetStop.allCases.min { abs((stops[$0] ?? 0) - target) < abs((stops[$1] ?? 0) - target) } ?? stop
        // Klarer Schwung geht immer mindestens eine Stufe in seine Richtung (Ole, 23.11.2026: „deutlich einfacher runterswipen,
        // um es wieder zu schließen“), wie bei iOS Blättern
        let order = SheetStop.allCases, from = order.firstIndex(of: stop) ?? 1, there = order.firstIndex(of: best) ?? from
        if vy > 220, there >= from, from > 0 { best = order[from - 1] }
        if vy < -220, there <= from, from < order.count - 1 { best = order[from + 1] }
        if vy > 1500 { best = .zu }
        if vy < -1500 { best = .offen }
        if best != stop { Haptics.select() }
        // Feder mit dem Tempo des Fingers (relativ zur Strecke, nach oben heißt das Blatt wächst)
        let distance = (stops[best] ?? here) - here
        let speed = abs(distance) > 4 ? max(-12, min(12, -vy / distance)) : 0
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 190, damping: 25, initialVelocity: speed)) {
            stop = best
            dragBase = nil
            dragY = 0
        }
    }

    /// Ziehen an der Kommentarliste: nur wenn sie ganz oben steht und der Finger klar nach unten geht, sonst scrollt sie
    private var listDrag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($listTouch) { _, touch, _ in touch = true }
            .onChanged { value in
                if dragBase == nil {
                    guard !dragSideways, listAtTop, value.translation.height > 0,
                          value.translation.height > abs(value.translation.width) else { dragSideways = true; return }
                }
                sheetDragChanged(value.translation.height, stops: lastStops)
            }
            .onEnded { value in
                dragSideways = false
                if dragBase != nil { sheetDragEnded(value.translation.height, value.velocity.height, stops: lastStops) }
            }
    }

    /// Tastatur kommt oder geht: mit ihrer eigenen Dauer, Blatt und Video gehen in derselben Bewegung mit
    private func keyboardMoves(_ note: Notification) {
        let info = note.userInfo ?? [:]
        let end = (info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let screen = window?.bounds.height ?? end.maxY
        let bottomInset = window?.safeAreaInsets.bottom ?? 0
        let hiding = note.name == UIResponder.keyboardWillHideNotification || end.minY >= screen
        let overlap = hiding ? 0 : max(0, screen - end.minY - bottomInset)
        guard abs(overlap - keyboard) > 0.5 else { return }
        withAnimation(.spring(duration: max(duration, 0.25), bounce: 0)) { keyboard = overlap }
    }

    private var lastStops: [SheetStop: CGFloat] { stopsBox.value }
    private func updateStops(_ stops: [SheetStop: CGFloat]) { stopsBox.value = stops }

    private func toggleSheet() {
        Haptics.select()
        // Wie im Web (griffTippen): von der Mitte auf, sonst zurück auf die Mitte
        withAnimation(Self.sheetSpring) { stop = stop == .mitte ? .offen : .mitte }
    }

    private func sheet(full: CGFloat, content: CGFloat, stops: [SheetStop: CGFloat]) -> some View {
        let zu = stops[.zu] ?? 0, mitte = stops[.mitte] ?? 0
        // Feld und Liste blenden mit der Höhe ein, wie im Web (zu: kein Feld, mitte: keine Liste). Die Tastatur zählt nicht mit
        let fieldShown = composing ? 1 : min(max((content - zu) / max(mitte - zu, 1), 0), 1)
        let listShown = composing ? 0 : min(max((content - mitte - 10) / 70, 0), 1)
        return VStack(spacing: 0) {
            sheetHead
                .contentShape(Rectangle())
                .gesture(sheetDrag(stops))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headHeight = $0 }
            composer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fieldHeight = $0 }
                .opacity(fieldShown)
                .allowsHitTesting(fieldShown > 0.5)
            if let video = current {
                sheetList(video)
                    .frame(maxHeight: .infinity)
                    .opacity(listShown)
                    .animation(.easeOut(duration: 0.18), value: composing)
                    .allowsHitTesting(listShown > 0.5)
            }
        }
        .frame(height: full, alignment: .top)
        .frame(maxWidth: .infinity)
        // Unsichtbarer Streifen über der Kante: der Daumen trifft das Blatt auch knapp darüber (Ole, 22.11.2026)
        .overlay(alignment: .top) {
            Color.clear
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(sheetDrag(stops))
                .onTapGesture(perform: toggleSheet)
                .offset(y: -18)
                .accessibilityHidden(true)
        }
        .background(alignment: .top) {
            // Reicht weit unter den Rand: beim Hochziehen über die oberste Stufe hinaus bleibt unten nie eine Lücke
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous)
                .fill(Self.panel)
                .padding(.bottom, -220)
                .shadow(color: .black.opacity(0.22), radius: 16, y: -6)
        }
    }

    /// Griff, Zeitleiste und Steuerung: daran zieht man das Blatt
    private var sheetHead: some View {
        VStack(spacing: 0) {
            // Griff höher und leichter zu treffen (Ole, 22.11.2026: „die Fläche zum Hochziehen leicht größer, für den Daumen“):
            // 28 pt Streifen, dazu 16 pt über der Kante des Blatts
            // Eigenes, festes Element (Ole, 10.12.2026: der Griff „bewegt sich ganz komisch, wenn man daran zieht“, mit eigener Kurve):
            // keine eigene Animation, Größe und Helligkeit bleiben gleich, er fährt nur mit dem Blatt mit
            SheetGrip(active: dragBase != nil)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .padding(.bottom, 13)
                .contentShape(Rectangle())
                .onTapGesture(perform: toggleSheet)
                .accessibilityElement()
                .accessibilityLabel("Kommentare auf oder zu klappen")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { toggleSheet() }
                .accessibilityIdentifier("griff")
            if let video = current { controls(video) }
        }
    }

    // MARK: Steuerung (wie im Web: Zeitleiste, Abspielen, Ton, Zeit, Zahnrad, Vollbild)

    private func controls(_ video: Video) -> some View {
        let threads = review?.threads(for: video.id) ?? []
        let duration = pool.duration > 0 ? pool.duration : video.duration
        return VStack(spacing: 0) {
            Scrubber(time: pool.time, duration: duration,
                     // Marker nur der gesehenen Version (ältere Kommentare ohne Angabe überall, wie im Web)
                     markers: threads.filter { t in versions(video) == nil || t.root.version == nil || t.root.version == viewed(video) }
                         .compactMap { t in t.root.time.map { ($0, !t.root.done) } },
                     video: video,
                     seek: { t, exact in pool.seek(to: t, exact: exact) },
                     scrubbing: $scrubbing,
                     vertical: { dy, vy, ended in
                         ended ? sheetDragEnded(dy, vy, stops: lastStops) : sheetDragChanged(dy, stops: lastStops)
                     })
            HStack(spacing: 2) {
                Button {
                    Haptics.select()
                    pool.toggle()
                } label: {
                    Image(systemName: pool.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(pool.playing ? "Anhalten" : "Abspielen")
                .accessibilityIdentifier("abspielen")
                Button {
                    Haptics.select()
                    pool.muted.toggle()
                } label: {
                    Image(systemName: pool.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 17, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 42, height: 44)
                }
                .accessibilityLabel(pool.muted ? "Ton an" : "Ton aus")
                // Timecode für alle (01.12.2026), Tippen kopiert die Stelle für DaVinci
                Text(video.fps != nil ? Timecode.text(pool.time, fps: video.fps) : "\(Clock.text(pool.time)) / \(Clock.text(duration))")
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.leading, 4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentShape(Rectangle())
                    .onTapGesture { Timecode.copy(pool.time, fps: video.fps) }
                    .accessibilityIdentifier("player-timecode")
                Spacer(minLength: 4)
                settingsMenu(video)
                Button {
                    Haptics.select()
                    openFullscreen()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 42, height: 44)
                }
                .accessibilityLabel("Vollbild")
                .accessibilityIdentifier("vollbild")
            }
            .foregroundStyle(.white)
            .buttonStyle(PressStyle(scale: 0.88))
            .padding(.bottom, 4)
        }
        .padding(.horizontal, 16)
    }

    /// Zahnrad wie auf der Videoseite: öffnet das eigene Menü (SettingsPanel), dreht sich bei jedem Drücken ein Stück weiter
    /// mit leichtem Nachfedern (Web: 120 Grad, das Rad hat sechs Zähne)
    private func settingsMenu(_ video: Video) -> some View {
        Button {
            Haptics.select()
            withAnimation(.spring(response: 0.62, dampingFraction: 0.62)) { gearTurns += 1 }
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.2)) { settingsVideo = settingsVideo == nil ? video : nil }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18, weight: .medium))
                    .rotationEffect(.degrees(gearTurns * 120))
                    .frame(width: 42, height: 44)
                if pool.speed != 1 {
                    Text(PlayerPool.speedText(pool.speed))
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(Palette.stage)
                        .padding(.horizontal, 3)
                        .background(Palette.approved, in: Capsule())
                        .offset(x: 2, y: 6)
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { gearFrame = $0 }
        .accessibilityLabel("Einstellungen")
        .accessibilityIdentifier("einstellungen")
    }

    /// Das offene Menü über dem Zahnrad, dahinter abgedunkelt (Tipp daneben schließt)
    private func settingsLayer(_ video: Video) -> some View {
        GeometryReader { g in
            let origin = g.frame(in: .global).origin
            let right = g.size.width - 12  // rechts 12 Punkte vom Rand wie im Web (right: 12px)
            let bottom = gearFrame.minY - origin.y - 6
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.28)
                    .contentShape(Rectangle())
                    .onTapGesture { closeSettings() }
                    .accessibilityHidden(true)
                SettingsPanel(pool: pool, video: video)
                    .frame(width: min(300, g.size.width - 24))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: right, height: max(bottom, 0), alignment: .bottomTrailing)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottomTrailing)).combined(with: .offset(y: 8)))
            }
        }
        .ignoresSafeArea()
    }

    private func closeSettings() {
        Haptics.select()
        withAnimation(.easeOut(duration: 0.16)) { settingsVideo = nil }
    }

    /// Vollbild über Apples eigenen Player (Ole, 22.11.2026), auch wenn man das iPhone quer dreht
    private func openFullscreen() {
        guard !fullscreen, let player = pool.activePlayer else { return }
        fullscreen = true
        Fullscreen.present(player) { fullscreen = false }
    }

    // MARK: Kommentarfeld (Web seit 17.11.2026: eine Zeile, angetippt groß mit Zeitmarke und Senden)

    private var composerOpen: Bool { composing || replyTo != nil || editing != nil || !draft.isEmpty }
    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let editing {
                HStack(spacing: 6) {
                    Image(systemName: "pencil").font(.system(size: 11, weight: .bold))
                    Text("Kommentar von \(editing.name) bearbeiten").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        Haptics.select()
                        withAnimation(.easeOut(duration: 0.2)) {
                            self.editing = nil
                            draft = ""
                            composing = false
                        }
                    } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 24) }
                        .accessibilityLabel("Bearbeiten abbrechen")
                }
                .foregroundStyle(Color.white.opacity(0.65))
                .padding(.horizontal, 4)
                .transition(.opacity)
            }
            if let replyTo {
                HStack(spacing: 6) {
                    Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 11))
                    Text("Antwort an \(replyTo.name)").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        Haptics.select()
                        withAnimation(.easeOut(duration: 0.2)) { self.replyTo = nil }
                    } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 24) }
                        .accessibilityLabel("Antwort abbrechen")
                }
                .foregroundStyle(Color.white.opacity(0.65))
                .padding(.horizontal, 4)
                .transition(.opacity)
            }
            VStack(alignment: .leading, spacing: 4) {
                TextField("", text: $draft, prompt: Text(replyTo == nil ? "Kommentar schreiben …" : "Antwort schreiben …")
                    .foregroundStyle(Color.white.opacity(0.42)), axis: .vertical)
                    .lineLimit(composerOpen ? 1...6 : 1...1)
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .focused($composing)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(minHeight: 40)
                    .accessibilityIdentifier("kommentar-feld")
                if composerOpen {
                    HStack {
                        if replyTo == nil && editing == nil { timeChip }
                        Spacer()
                        sendButton
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
                    .transition(.opacity)
                }
            }
            .background(Self.panel2, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if composerOpen && editing == nil {
                // Kommentare aus dem Team stehen auch beim Kunden (Review 22.11.2026)
                Text(replyTo == nil ? "Sieht auch der Kunde. Pausier an der Stelle, die du meinst, die Zeit geht mit." : "Sieht auch der Kunde.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 8)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: composerOpen)
        .animation(.easeOut(duration: 0.2), value: replyTo)
        .animation(.easeOut(duration: 0.2), value: editing)
    }

    /// Zeit am Kommentar (seit 01.12.2026 wie im Web, Ole: „mit/ohne Zeit, dass man raufdrückt, irgendwie anders“): Tippen auf die Zeit
    /// kopiert den Timecode für DaVinci, das kleine Kreuz schickt ohne Zeit, „Ohne Zeit“ antippen hängt sie wieder an
    private var timeChip: some View {
        HStack(spacing: 6) {
            Button {
                if attachTime, current?.fps != nil { Timecode.copy(pool.time, fps: current?.fps) } else { Haptics.select(); attachTime = true }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "timer").font(.system(size: 12, weight: .semibold))
                    // Folgt immer der Abspielposition, auch beim Spulen mit offenem Feld (Ole, 23.11.2026)
                    Text(attachTime ? Timecode.display(pool.time, fps: current?.fps) : "Ohne Zeit")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(attachTime ? "Timecode kopieren" : "Zeit anhängen")
            .accessibilityIdentifier("zeit-chip")
            if attachTime {
                Button {
                    Haptics.select()
                    attachTime = false
                } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .frame(width: 18, height: 18)
                        .background(Palette.stage.opacity(0.14), in: Circle())
                        .contentShape(Circle().inset(by: -8))
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Ohne Zeit schicken")
                .accessibilityIdentifier("zeit-weg")
            }
        }
        .foregroundStyle(attachTime ? Palette.stage : Color.white.opacity(0.6))
        .padding(.leading, 11).padding(.trailing, attachTime ? 7 : 11)
        .frame(height: 32)
        .background(attachTime ? Palette.pending : Color.white.opacity(0.1), in: Capsule())
    }

    private var sendButton: some View {
        Button(action: send) {
            ZStack {
                if sending { ProgressView().tint(.white) } else {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 36, height: 36)
            .background(Palette.forest.opacity(canSend ? 1 : 0.35), in: Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .disabled(!canSend)
        .accessibilityLabel("Senden")
        .accessibilityIdentifier("senden")
    }

    private func send() {
        guard let review, let video = current, canSend else { return }
        let text = draft
        sending = true
        if let comment = editing {
            Task {
                let ok = await review.edit(comment, text: text)
                sending = false
                if ok {
                    Haptics.sent()
                    draft = ""
                    editing = nil
                    composing = false
                } else {
                    Haptics.error()
                }
            }
            return
        }
        Task {
            let ok = await review.add(video: video.id, text: text, time: attachTime ? pool.time : nil, replyTo: replyTo?.id, fps: video.fps,
                                      version: video.version == nil && versions(video) == nil ? nil : viewed(video))
            sending = false
            if ok {
                Haptics.sent()
                draft = ""
                replyTo = nil
                composing = false
            } else {
                Haptics.error()
            }
        }
    }

    // MARK: Aufgezogen: Freigabe, Kommentare, Mehr aus

    private func sheetList(_ video: Video) -> some View {
        let threads = review?.threads(for: video.id) ?? []
        let shown = threads.filter { t in
            switch commentFilter {
            case .all: true
            case .open: !t.root.done
            case .done: t.root.done
            }
        }
        let activeThread = highlighted(in: threads.filter { !$0.root.done })
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Status als Zeile mit dem Stand als Pille, nur im Pipeline Link (die Galerie zeigt keinen Status)
                    if project?.isPipeline == true {
                        HStack {
                            Text("Status").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            Spacer()
                            if let review {
                                StatusMenu(status: review.status(of: video), entry: review.statusEntry(of: video)) { status in
                                    status == .online ? Haptics.check() : Haptics.select()
                                    Task { await review.setStatus(status, for: video) }
                                }
                            }
                        }
                        .padding(.vertical, 8)
                        .overlay(alignment: .top) { line }
                        .overlay(alignment: .bottom) { line }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                    }

                    // Kommentare mit Filter Alle, Offen, Erledigt
                    HStack {
                        Text("Kommentare").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        filterSwitch
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 10)

                    if shown.isEmpty {
                        Text(review?.loaded == false ? "Kommentare laden …"
                             : threads.isEmpty ? "Noch keine Kommentare.\nPausier an der Stelle, die du ändern willst, und schreib es oben rein. Die Zeit wird mitgeschickt."
                             : commentFilter == .open ? "Alles erledigt." : "Noch nichts erledigt.")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 22)
                            .padding(.horizontal, 18)
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                            .padding(.horizontal, 16)
                    }
                    VStack(spacing: 8) {
                        ForEach(shown) { thread in
                            let focused = focusThread(in: shown) == thread.id
                            threadView(thread, highlighted: thread.id == activeThread)
                                .background(focused ? Palette.approved.opacity(0.16) : Self.panel2,
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Palette.approved.opacity(focused ? 0.75 : 0), lineWidth: 1.5))
                                .animation(.easeOut(duration: 0.3), value: focused)
                                .id(thread.id)
                                .accessibilityAddTraits(focused ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 12)

                    moreFrom(video)
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y + $0.contentInsets.top <= 2 }) { _, top in listAtTop = top }
            // Ganz oben nach unten wischen zieht das Blatt zu (wie bei iOS), sonst scrollt die Liste
            .scrollDisabled(dragBase != nil)
            .simultaneousGesture(listDrag)
            .onChange(of: activeThread) { _, id in
                // Angetippt heißt: er ist schon zu sehen, die Liste bleibt dann stehen
                guard let id, id != tappedThread, !composing, stop == .offen, focusComment == nil else { return }
                withAnimation(.easeOut(duration: 0.35)) { proxy.scrollTo(id, anchor: .center) }
            }
            // Angetippter Kommentar: hinscrollen, sobald das Blatt offen und die Kommentare da sind
            .task(id: "\(focusThread(in: shown) ?? -1)-\(review?.loaded ?? false)") {
                guard let target = focusThread(in: shown) else { return }
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeOut(duration: 0.4)) { proxy.scrollTo(target, anchor: .center) }
            }
        }
    }

    private var line: some View { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }

    private var filterSwitch: some View {
        HStack(spacing: 2) {
            ForEach(CommentFilter.allCases, id: \.self) { filter in
                let chosen = commentFilter == filter
                Button {
                    Haptics.select()
                    withAnimation(.easeOut(duration: 0.2)) { commentFilter = filter }
                } label: {
                    Text(filter.rawValue)
                        .font(.system(size: 13, weight: chosen ? .semibold : .medium))
                        .foregroundStyle(chosen ? Color.white : Color.white.opacity(0.55))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(chosen ? Color.white.opacity(0.14) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("kommentare-\(filter.rawValue.lowercased())")
            }
        }
        .padding(3)
        .background(Self.panel2, in: Capsule())
    }

    /// „Mehr aus …“: die übrigen Videos ab dem nächsten, das erste mit „Als Nächstes“ (wie auf der Videoseite)
    @ViewBuilder
    private func moreFrom(_ video: Video) -> some View {
        let i = videos.firstIndex(of: video) ?? 0
        let others = Array(videos[(i + 1)...] + videos[..<i])
        if !others.isEmpty, let project {
            VStack(alignment: .leading, spacing: 12) {
                Text("Mehr aus \(project.title)").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), alignment: .leading, spacing: 14) {
                    ForEach(Array(others.enumerated()), id: \.element.id) { n, other in
                        Button {
                            Haptics.press()
                            go(to: other)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.clear
                                    .aspectRatio(3 / 4, contentMode: .fit)
                                    .overlay { RemoteImage(url: other.thumbnail(width: 360), placeholder: Self.panel2) }
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(alignment: .topLeading) {
                                        if n == 0 {
                                            Text("Als Nächstes").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white)
                                                .padding(.horizontal, 7).frame(height: 20)
                                                .background(.black.opacity(0.55), in: Capsule())
                                                .padding(6)
                                        }
                                    }
                                HStack(alignment: .top, spacing: 5) {
                                    if project.isPipeline {
                                        Circle().fill((review?.status(of: other) ?? other.status).color).frame(width: 7, height: 7).padding(.top, 5)
                                    }
                                    Text(other.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                }
                            }
                        }
                        .buttonStyle(PressStyle(scale: 0.96))
                        .accessibilityIdentifier("mehr-\(other.nr)")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 26)
        }
    }


    /// Faden des angetippten Kommentars (er kann auch eine Antwort sein)
    private func focusThread(in threads: [CommentThread]) -> Int? {
        guard let focusComment else { return nil }
        return threads.first { $0.root.id == focusComment || $0.replies.contains { $0.id == focusComment } }?.id
    }

    /// Der Kommentar, an dessen Stelle das Video gerade läuft (bis 4 s danach hervorgehoben, wie auf der Videoseite)
    private func highlighted(in threads: [CommentThread]) -> Int? {
        let inWindow = { (t: CommentThread) -> Bool in guard let s = t.root.time else { return false }; return pool.time >= s - 0.2 && pool.time < s + 4 }
        if let tapped = tappedThread, let t = threads.first(where: { $0.id == tapped }), inWindow(t) { return tapped }
        return threads.last(where: inWindow)?.id
    }

    private func threadView(_ thread: CommentThread, highlighted: Bool) -> some View {
        ThreadView(thread: thread, highlighted: highlighted, fps: current?.fps,
                   // Tipp auf einen Kommentar: genau auf sein Bild, Abspielen oder Pause bleiben, wie sie waren (Ole, 23.11.2026: „bitte
                   // unbedingt nicht den Video Player stoppen“, „davor schon in Pause, dann unbedingt die Pause auch beibehalten“)
                   jump: { time in
                       tappedThread = thread.id
                       // Pausiert gesprungen: kein großer Play Knopf, wie bei Videoplayern üblich (Ole, 23.11.2026)
                       if !pool.playing { withAnimation(.easeOut(duration: 0.2)) { pool.quietPause = true } }
                       pool.seek(to: time)
                   },
                   reply: { comment in replyTo = comment; composing = true },
                   toggleDone: { comment in
                       comment.done ? Haptics.select() : Haptics.check()
                       Task { await review?.setDone(comment, !comment.done) }
                   },
                   edit: { comment in
                       // Bearbeiten im selben Feld wie Antworten (Review 22.11.2026: vorher ein einzeiliges Systemfenster)
                       replyTo = nil
                       editing = comment
                       draft = comment.text
                       composing = true
                   },
                   delete: { comment in deleting = comment },
                   showsVersion: current.map { versions($0) != nil } ?? false)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Text("Hier gibt es noch keine Videos").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            Button(action: close) { CapsuleButtonLabel(title: "Schließen").frame(width: 160) }.buttonStyle(PressStyle())
        }
    }
}

// MARK: Bühne

/// Das Video mit Standbild davor, bis das erste Bild da ist, runde Ecken wie auf der Videoseite. Tippen hält an oder spielt,
/// am Ende kommt der Knopf zum nächsten Video.
private struct Stage: View {
    let video: Video
    let active: Bool
    let pool: PlayerPool
    let size: CGSize
    let next: Video?
    let go: (Video) -> Void

    @State private var ready = false
    @State private var flash: String?
    /// Nach dem Halten kommt bei iOS noch ein Tipp an, der darf nicht anhalten
    @State private var heldUntil = Date.distantPast

    var body: some View {
        ZStack {
            RemoteImage(url: video.thumbnail(width: 480), placeholder: Color.white.opacity(0.05))
                .opacity(ready ? 0 : 1)
            VideoSurface(player: pool.players[video.id]) { now in
                withAnimation(.easeOut(duration: 0.2)) { ready = now }
            }
            if active {
                overlays
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .contentShape(Rectangle())
        .onTapGesture {
            guard active, Date() > heldUntil else { return }
            Haptics.select()
            pool.toggle()
            flash(pool.playing ? "pause.fill" : "play.fill")
        }
        // Gedrückt halten: 2× (Ole, 23.11.2026), Wischen zum nächsten Video und das Blatt bleiben (wer sich bewegt, hält nicht)
        .gesture(HoldGesture { pressing in
            guard active else { return }
            if pressing {
                Haptics.press()
                withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22)) { pool.boost(true) }
            } else {
                heldUntil = Date().addingTimeInterval(0.35)
                withAnimation(.easeOut(duration: 0.18)) { pool.boost(false) }
            }
        })
        .overlay(alignment: .top) {
            if active && pool.boosting {
                HStack(spacing: 6) {
                    Text("2×").font(.system(size: 14, weight: .semibold).monospacedDigit())
                    Image(systemName: "forward.fill").font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .glassEffect(.regular, in: .capsule)
                .padding(.top, 12)
                .transition(.opacity.combined(with: .offset(y: -6)).combined(with: .scale(scale: 0.92)))
                .allowsHitTesting(false)
                .accessibilityIdentifier("zweifach")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(video.title)
        .accessibilityIdentifier("buehne-\(video.nr)")
    }

    @ViewBuilder
    private var overlays: some View {
        if !pool.playing && !pool.ended && !pool.quietPause && !pool.hasPlayed && ready {
            PlayDisc(size: 56).allowsHitTesting(false).transition(.opacity.combined(with: .scale(scale: 0.85)))
        }
        if pool.buffering && pool.playing {
            ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false)
        }
        if let flash {
            Image(systemName: flash)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .glassEffect(.regular, in: .circle)
                .transition(.opacity.combined(with: .scale(scale: 1.2)))
                .allowsHitTesting(false)
        }
        if pool.ended, let next {
            Button {
                Haptics.press()
                go(next)
            } label: {
                HStack(spacing: 10) {
                    RemoteImage(url: next.thumbnail(width: 240), placeholder: Color.white.opacity(0.1))
                        .frame(width: next.portrait ? 30 : 48, height: next.portrait ? 48 : 27)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Als Nächstes").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white.opacity(0.6))
                        Text(next.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                }
                .padding(.leading, 8)
                .padding(.trailing, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(PressStyle())
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 14)
            .padding(.horizontal, 10)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .accessibilityIdentifier("als-naechstes")
        }
    }

    private func flash(_ symbol: String) {
        withAnimation(.easeOut(duration: 0.12)) { flash = symbol }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.easeOut(duration: 0.3)) { flash = nil }
        }
    }
}

/// Griff des Blatts: feste Kapsel 44 × 5, beim Ziehen nur heller, ohne eigene Animation (vorher wurde er beim Anfassen mit eigener
/// Kurve breiter und lief damit gegen das Blatt). Er bewegt sich nur mit dem Blatt
private struct SheetGrip: View {
    let active: Bool
    var body: some View {
        Capsule()
            .fill(Color.white.opacity(active ? 0.55 : 0.38))
            .frame(width: 44, height: 5)
    }
}

/// Ablage der Stufen ohne neues Zeichnen (eine Klasse, SwiftUI beobachtet sie nicht)
final class StopsBox { var value: [SheetStop: CGFloat] = [:] }

/// Langes Drücken über UIKit: meldet Anfang und Ende (SwiftUIs onLongPressGesture meldet das Loslassen nicht verlässlich). Läuft
/// neben Tippen, Wischen und Blatt, bricht ab, sobald sich der Finger mehr als 12 pt bewegt, bevor es losgeht
struct HoldGesture: UIGestureRecognizerRepresentable {
    let changed: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.35
        recognizer.allowableMovement = 12
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: changed(true)
        case .ended, .cancelled, .failed: changed(false)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
