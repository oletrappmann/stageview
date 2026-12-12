import SwiftUI

/// Sortierung der Kundenansicht wie auf der Videoseite (projekt.html, SORT_PIPELINE und SORT_GALERIE), gemerkt pro Gerät.
/// Galerie Links haben weder Posting noch Status
enum ClientSort: String, CaseIterable {
    case posting, reihe, neu, name, status
    var title: String {
        switch self {
        case .posting: "Posting Datum"
        case .reihe: "Reihenfolge"
        case .neu: "Zuletzt hinzugefügt"
        case .name: "Name"
        case .status: "Status"
        }
    }
    var help: String {
        switch self {
        case .posting: "So, wie die Videos rausgehen"
        case .reihe: "So, wie die Videos im Link stehen"
        case .neu: "Neue Videos zuerst"
        case .name: "Von A bis Z"
        case .status: "Zur Freigabe zuerst, Unfertiges am Ende"
        }
    }
    /// Bedeutung der beiden Pfeile (Ole, 12.12.2026): von oben nach unten = so wie beschrieben, von unten nach oben = umgekehrt
    var directions: (down: String, up: String) {
        switch self {
        case .posting: ("Frühestes Posting oben", "Spätestes Posting oben")
        case .reihe: ("Wie im Link", "Umgekehrt")
        case .neu: ("Neue Videos oben", "Ältere Videos oben")
        case .name: ("Von A bis Z", "Von Z bis A")
        case .status: ("Zur Freigabe oben", "Online oben")
        }
    }
    static func options(_ kind: LinkKind) -> [ClientSort] { kind == .pipeline ? [.status, .posting, .neu, .name] : [.reihe, .neu, .name] }
}

/// Ansichten der Übersicht (Ole, 10.12.2026): Raster und Liste, im Pipeline Link dazu der Kalender
enum ClientView: String, CaseIterable {
    case raster, liste, kalender
    var title: String {
        switch self {
        case .raster: "Raster"
        case .liste: "Liste"
        case .kalender: "Kalender"
        }
    }
    var symbol: String {
        switch self {
        case .raster: "square.grid.2x2"
        case .liste: "list.bullet"
        case .kalender: "calendar"
        }
    }
}

/// Kundenansicht eines Links, so wie der Kunde videos.stagecraft.media/<code> sieht (Ole, 22.11.2026: „Projektlinks mit mehreren
/// Videos in der App in der Client View öffnen“). Seit 10.12.2026 im neuen Glas Look der Videoseite (Ole: „die Projektlinks ein
/// bisschen anpassen nach dem neuen CI“): im Kopf nur Kunde und Headline, darunter der Glas Umschalter Raster, Liste, Kalender
/// (Kalender nur Pipeline) mit gleitendem Daumen. Standard: sobald ein fertiges Video drin ist Raster, nur Platzhalter Liste, die Wahl
/// wird nicht gemerkt. Raster mit Status und Posting unter jeder Kachel (Pipeline), Platzhalter mit dem StageView Zeichen, „Neue
/// Version“ oben links im Bild. Liste mit Kategorien als Karten. Kalender als Tagesliste wie im Web am Handy. Das Team ändert den
/// Status direkt an der Pille. YouTube Video groß und Shorts zum Wischen, sobald ein Abschnitt beide Formate hat (seit 01.12.2026).
struct ClientPage: View {
    let key: String
    @Binding var path: [Route]
    @State private var store = Store.shared
    @State private var layouts = ClientLayouts.shared
    @State private var closed: Set<String> = []
    @State private var ordering = false
    @State private var view: ClientView = .raster
    @State private var standard: ClientView?
    @State private var month: DateComponents?
    @State private var choosingStatus: Video?
    @State private var postingFor: VideoRef?
    @State private var versionFor: VideoRef?
    /// Standard im Pipeline Link ist seit 12.12.2026 Status (Ole), deshalb ein neuer Schlüssel: alte Wahl zählt nicht mehr
    @AppStorage("sv.kunde.sortierung.2") private var sortRaw = ""
    /// Richtung der Sortierung (Ole, 12.12.2026: „zwei Pfeile, von oben nach unten oder von unten nach oben“), gemerkt pro Gerät
    @AppStorage("sv.kunde.richtung.auf") private var reversed = false
    @Namespace private var segSpace
    @Namespace private var arrowSpace
    @Environment(\.zoomSpace) private var zoom

    private var project: Project? { store.project(key) }
    private var review: ReviewStore? { project?.code.map(ReviewStore.of) }
    private var layout: ClientLayout { project?.code.flatMap(layouts.layout) ?? ClientLayout() }

    private func sort(_ p: Project) -> ClientSort {
        let options = ClientSort.options(p.kind)
        return ClientSort(rawValue: sortRaw).flatMap { options.contains($0) ? $0 : nil } ?? options[0]
    }

    private enum Kind { case normal, wide, main, short }

    var body: some View {
        Group {
            if let project {
                content(project)
            } else {
                Text("Dieser Link ist nicht mehr da.")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { StageViewWordmark(height: 13) }
            if let project {
                ToolbarItem(placement: .topBarTrailing) { shareMenu(project) }
                ToolbarItem(placement: .topBarTrailing) {
                    // „Verwalten“ als Wort: das Reglersymbol sah wie ein Filter aus (Review 22.11.2026)
                    Button {
                        Haptics.select()
                        path.switchTo(.project(key))
                    } label: { Text("Verwalten").font(.system(size: 15, weight: .semibold)) }
                        .accessibilityIdentifier("kunde-verwalten")
                }
            }
        }
        .sheet(isPresented: $ordering) { if let project { CategorySheet(project: project) } }
        .sheet(item: $postingFor) { PostingSheet(ref: $0) }
        .sheet(item: $versionFor) { VersionSheet(ref: $0).presentationDetents([.medium, .large]) }
        .statusChooser($choosingStatus, current: { status($0) }) { video, s in
            s == .online ? Haptics.check() : Haptics.select()
            Task { await review?.setStatus(s, for: video) }
        }
        .task(id: project?.code) { if let code = project?.code { await layouts.load(code) } }
        .onAppear { review?.watch() }
        .onDisappear { review?.unwatch() }
    }

    // MARK: Teilen

    /// „Teilen“ wie auf der Übersicht im Web: dasselbe Fenster wie im Player, hier „Alle Videos teilen“
    private func shareMenu(_ project: Project) -> some View {
        Button {
            guard let link = project.link else { return }
            Haptics.select()
            store.share = ShareRequest(title: "Alle Videos teilen",
                                       subtitle: [project.title, project.customerName].filter { !$0.isEmpty }.joined(separator: " · "),
                                       url: link)
        } label: {
            Label("Teilen", systemImage: "link")
        }
        .accessibilityIdentifier("kunde-teilen")
    }

    // MARK: Seite

    private func content(_ project: Project) -> some View {
        let shown = project.shownVideos
        // Standard Ansicht (Ole, 10.12.2026): ab dem ersten fertigen Video Raster, nur Platzhalter Liste. Springt von selbst um
        let auto: ClientView = project.isPipeline && !shown.isEmpty && !shown.contains(where: { !$0.placeholder }) ? .liste : .raster
        return ScrollView {
            VStack(spacing: 0) {
                hero(project)
                toolbar(project, standard: auto)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                Group {
                    if shown.isEmpty {
                        Text(project.isPipeline ? "Hier sind noch keine Videos." : "Hier sind noch keine Videos.")
                            .font(.system(size: 15)).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else if current(project) == .kalender {
                        calendar(project)
                    } else {
                        sections(project)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                MadeByStagecraft().padding(.top, 34).padding(.bottom, 40)
            }
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .refreshable {
            await store.refresh(quiet: false)
            if let code = project.code { await layouts.load(code) }
            await review?.load()
        }
        .onChange(of: auto, initial: true) { _, now in
            if standard != now { standard = now; view = now }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.88), value: closed)
        .animation(.easeOut(duration: 0.25), value: sortRaw)
        .animation(.easeOut(duration: 0.25), value: reversed)
    }

    /// Gewählte Ansicht. Den Kalender zeigt die App nicht mehr (Ole, 10.12.2026: „auf der Handy App die Kalender View gar nicht erst anzeigen“),
    /// im Web bleibt er. Der Code dafür bleibt unten, falls er zurückkommen soll
    private func current(_ p: Project) -> ClientView { view == .kalender ? .raster : view }

    /// Kopf: Verlauf im Stagecraft Grün mit Lichtflecken, Kunde · Firma, Titel. Nur ein eigener Hinweis des Links steht darunter
    /// (Ole, 10.12.2026: „im Kopf nur Kunde und Headline“)
    private func hero(_ project: Project) -> some View {
        let hint = !project.note.isEmpty ? project.note : layout.hint
        return VStack(spacing: 0) {
            Text([project.customerName, project.company].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.muted)
            Text(project.title)
                .font(.system(size: 36, weight: .semibold))
                .tracking(-1.2)
                .foregroundStyle(Palette.text)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("kunde-seite-titel")
            if !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Palette.faint)
                    .frame(maxWidth: 440)
                    .padding(.top, 14)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.top, 26)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) { HeroGlow().frame(height: 440).offset(y: -150) }
    }

    /// Glas Umschalter Raster, Liste, Kalender (gleitender Daumen, Standard steht links), darunter Kategorien und Sortierung
    private func toolbar(_ project: Project, standard: ClientView) -> some View {
        let order: [ClientView] = (standard == .liste ? [.liste, .raster, .kalender] : [.raster, .liste, .kalender])
            .filter { $0 != .kalender }
        let chosen = current(project)
        return VStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(order, id: \.self) { option in
                    let on = option == chosen
                    Button {
                        guard !on else { return }
                        Haptics.select()
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { view = option }
                    } label: {
                        Label(option.title, systemImage: option.symbol)
                            .font(.system(size: 14.5, weight: .semibold))
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(on ? Palette.text : Palette.muted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background {
                                if on {
                                    Capsule()
                                        .fill(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.13)], startPoint: .top, endPoint: .bottom))
                                        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                                        .matchedGeometryEffect(id: "daumen", in: segSpace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
                    .accessibilityIdentifier("ansicht-\(option.rawValue)")
                }
            }
            .padding(4)
            .glassEffect(.regular, in: .capsule)
            // Passt nicht alles in eine Reihe, wird zuerst „Kategorien“ zum Symbol, dann fällt „Sortiert nach“ weg
            ViewThatFits(in: .horizontal) {
                sortRow(project, chosen: chosen, compactCategories: false, compactSort: false)
                sortRow(project, chosen: chosen, compactCategories: true, compactSort: false)
                sortRow(project, chosen: chosen, compactCategories: true, compactSort: true)
            }
        }
    }

    private func sortRow(_ project: Project, chosen: ClientView, compactCategories: Bool, compactSort: Bool) -> some View {
        HStack(spacing: 8) {
            if project.code != nil && project.shownVideos.count > 1 && chosen != .kalender {
                Button {
                    Haptics.select()
                    ordering = true
                } label: {
                    Group {
                        if compactCategories {
                            Image(systemName: "folder").frame(width: 36)
                        } else {
                            Label("Kategorien", systemImage: "folder").padding(.horizontal, 14)
                        }
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .frame(height: 36)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .accessibilityLabel("Kategorien")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("kunde-kategorien")
            }
            Spacer(minLength: 0)
            if chosen != .kalender {
                sortMenu(project, compact: compactSort)
                directionSwitch(project)
            }
        }
    }

    /// Zwei Pfeile neben der Sortierung wie im Web (.seg.richtung): runter = so wie beschrieben, hoch = umgekehrt, gleitender Daumen
    private func directionSwitch(_ project: Project) -> some View {
        let texts = sort(project).directions
        return HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { up in
                let on = reversed == up
                Button {
                    guard !on else { return }
                    Haptics.select()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { reversed = up }
                } label: {
                    Image(systemName: up ? "arrow.up" : "arrow.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(on ? Palette.text : Palette.muted)
                        .frame(width: 32, height: 30)
                        .background {
                            if on {
                                Capsule()
                                    .fill(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.13)], startPoint: .top, endPoint: .bottom))
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                                    .matchedGeometryEffect(id: "richtung", in: arrowSpace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(up ? texts.up : texts.down)
                .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier(up ? "richtung-auf" : "richtung-ab")
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
    }

    private func sortMenu(_ project: Project, compact: Bool = false) -> some View {
        let now = sort(project)
        return Menu {
            ForEach(ClientSort.options(project.kind), id: \.self) { option in
                Button {
                    Haptics.select()
                    sortRaw = option.rawValue
                } label: {
                    if option == now {
                        Label { Text(option.title); Text(option.help) } icon: { Image(systemName: "checkmark") }
                    } else {
                        Text(option.title)
                        Text(option.help)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                if !compact { Text("Sortiert nach").foregroundStyle(Palette.muted) }
                Text(now.title).foregroundStyle(Palette.text).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.muted).padding(.leading, 2)
            }
            .font(.system(size: 14, weight: .medium))
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .frame(height: 36)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .menuOrder(.fixed)
        .simultaneousGesture(TapGesture().onEnded { Haptics.select() })
        .accessibilityIdentifier("kunde-sortierung")
    }

    // MARK: Sortieren und Abschnitte

    private func sorted(_ videos: [Video], _ project: Project) -> [Video] {
        let order = Dictionary(project.videos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let byOrder = { (a: Video, b: Video) in (order[a.id] ?? 0) < (order[b.id] ?? 0) }
        let mode = sort(project)
        let list: [Video] = {
            switch mode {
            case .reihe: return videos.sorted(by: byOrder)
            case .neu: return videos.sorted { $0.nr > $1.nr }
            case .name: return videos.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            case .status:
                // Fertiges nach Status aufsteigend (Zur Freigabe, Online), Unbearbeitet und In Bearbeitung dahinter
                let done = videos.filter { !status($0).inProgress }.sorted { a, b in
                    let x = status(a).rank, y = status(b).rank
                    return x != y ? x < y : byOrder(a, b)
                }
                let open = videos.filter { status($0).inProgress }.sorted { a, b in
                    let x = status(a).rank, y = status(b).rank
                    return x != y ? x < y : byOrder(a, b)
                }
                return done + open
            case .posting: return videos.sorted { a, b in
                let x = a.posting ?? "9999", y = b.posting ?? "9999"
                return x != y ? x < y : byOrder(a, b)
            }
            }
        }()
        guard reversed else { return list }
        // Umgekehrt: Videos ohne Posting Datum bleiben beim Posting Datum trotzdem am Ende (wie im Web)
        if mode == .posting { return list.filter { $0.posting != nil }.reversed() + list.filter { $0.posting == nil } }
        // Beim Status bleiben Unbearbeitet und In Bearbeitung immer ganz unten (Ole, 12.12.2026)
        if mode == .status { return list.filter { !status($0).inProgress }.reversed() + list.filter { status($0).inProgress } }
        return list.reversed()
    }

    /// Kategorien als Abschnitte (Raster: Überschrift mit Linie, Liste: jede Kategorie eine Karte), die Sortierung gilt darin
    @ViewBuilder
    private func sections(_ project: Project) -> some View {
        let videos = sorted(project.shownVideos, project)
        let groups = layout.groups.filter { g in videos.contains { group($0) == g } }
        let list = current(project) == .liste
        if groups.isEmpty && (list || !project.mixedFormats) {
            section(nil, videos, project: project)
        } else {
            let loose = videos.filter { !groups.contains(group($0) ?? "") }
            VStack(alignment: .leading, spacing: list ? 16 : 30) {
                if !loose.isEmpty { section(nil, loose, project: project) }
                ForEach(groups, id: \.self) { g in
                    section(g, videos.filter { group($0) == g }, project: project)
                }
            }
        }
    }

    /// Kategorie eines Videos: frisch gespeichert aus der Übersicht, sonst aus der projekt.json
    private func group(_ video: Video) -> String? { layout.groupOf[video.id] ?? video.group }

    /// Ein Abschnitt: Überschrift zum Einklappen mit Zahl, darunter Raster, YouTube Video und Shorts oder die Liste
    @ViewBuilder
    private func section(_ name: String?, _ videos: [Video], project: Project) -> some View {
        let list = current(project) == .liste
        let isClosed = name.map(closed.contains) ?? false
        let long = list ? [] : videos.filter { !$0.placeholder && !$0.portrait }
        let rest = videos.filter { v in !long.contains(where: { $0.id == v.id }) }
        let youtube = !long.isEmpty && !rest.isEmpty
        let shortsText = rest.allSatisfy { !$0.placeholder } ? (rest.count == 1 ? "1 Short" : "\(rest.count) Shorts")
            : (rest.count == 1 ? "1 weiteres Video" : "\(rest.count) weitere Videos")
        let longText = long.count == 1 ? "YouTube Video" : "\(long.count) YouTube Videos"
        let count = youtube ? "\(longText) und \(shortsText)" : Plural.count(videos.count, "Video", "Videos")
        let body = VStack(alignment: .leading, spacing: 14) {
            if let name { sectionHead(name, count: count, closed: isClosed, card: list) }
            if !isClosed {
                Group {
                    if list {
                        listRows(videos, project: project)
                    } else if youtube {
                        VStack(alignment: .leading, spacing: 18) {
                            VStack(alignment: .leading, spacing: 10) {
                                label(longText)
                                VStack(spacing: 22) { ForEach(long) { tile($0, project: project, kind: .main) } }
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                label(shortsText)
                                ScrollView(.horizontal) {
                                    HStack(alignment: .top, spacing: 10) {
                                        ForEach(rest) { tile($0, project: project, kind: .short).frame(width: 128) }
                                    }
                                    .scrollTargetLayout()
                                }
                                .scrollTargetBehavior(.viewAligned)
                                .scrollIndicators(.hidden)
                                .contentMargins(.horizontal, 16, for: .scrollContent)
                                .padding(.horizontal, -16)
                            }
                        }
                    } else {
                        tiles(videos, project: project, wide: project.allLandscape)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        if list {
            // Liste: Kategorien als massive Karten mit Tiefe (wie .ist-liste .gruppe im Web)
            body
                .padding(.horizontal, 12)
                .padding(.top, name == nil ? 6 : 4)
                .padding(.bottom, 6)
                .background(LinearGradient(colors: [Color(UIColor(hex: 0x232321)), Color(UIColor(hex: 0x1D1D1B))], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.45), radius: 22, y: 14)
        } else {
            body
        }
    }

    private func sectionHead(_ name: String, count: String, closed isClosed: Bool, card: Bool) -> some View {
        Button {
            Haptics.select()
            if isClosed { closed.remove(name) } else { closed.insert(name) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Palette.muted)
                    .rotationEffect(.degrees(isClosed ? -90 : 0))
                Text(name)
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 10)
                Text(count)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.top, card ? 12 : 0)
            .padding(.horizontal, card ? 4 : 0)
            .padding(.bottom, card ? 2 : 12)
            .overlay(alignment: .bottom) { if !card { Rectangle().fill(Palette.line).frame(height: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isClosed ? "zugeklappt" : "aufgeklappt")
        .accessibilityIdentifier("kategorie-\(name)")
    }

    private func tiles(_ videos: [Video], project: Project, wide: Bool) -> some View {
        LazyVGrid(columns: wide ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                  alignment: .leading, spacing: wide ? 22 : 20) {
            ForEach(videos) { tile($0, project: project, kind: wide ? .wide : .normal) }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Palette.muted)
    }

    // MARK: Kachel

    private func tile(_ video: Video, project: Project, kind: Kind) -> some View {
        let ratio: CGFloat = switch kind {
        case .normal: 3 / 4
        case .wide, .main: 16 / 9
        case .short: 9 / 16
        }
        let open = openCount(video)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.press()
                store.play(project, video, source: "kunde-\(video.id)")
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .aspectRatio(ratio, contentMode: .fit)
                        .overlay { picture(video, kind: kind) }
                        .overlay {
                            if kind == .main && !video.placeholder {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .offset(x: 1.5)
                                    .frame(width: 54, height: 54)
                                    .glassEffect(.regular, in: .circle)
                            }
                        }
                        .overlay(alignment: .topLeading) { VersionBadge(versions: layout.versions[video.id], video: video).padding(8) }
                        .overlay(alignment: .bottomTrailing) {
                            if !video.placeholder { badge(Text(Clock.text(video.duration)).monospacedDigit()).padding(8) }
                        }
                        .overlay(alignment: .topTrailing) {
                            if open > 0 {
                                badge(HStack(spacing: 4) {
                                    Image(systemName: "text.bubble").font(.system(size: 11, weight: .semibold))
                                    Text("\(open)")
                                })
                                .padding(8)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: kind == .short ? 14 : 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: kind == .short ? 14 : 16, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
                        .zoomSource("kunde-\(video.id)", zoom)
                    Text(video.title)
                        .font(.system(size: kind == .main ? 16.5 : kind == .short ? 13.5 : 14.5, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 10)
                        .padding(.horizontal, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            // Pipeline: Status (das Team ändert ihn direkt hier) und Posting Datum unter der Kachel, wie im Web
            if project.isPipeline {
                VStack(alignment: .leading, spacing: 6) {
                    StatusPill(status: status(video), compact: kind == .short) { choosingStatus = video }
                        .scaleEffect(kind == .short ? 0.92 : 1, anchor: .leading)
                    Button {
                        Haptics.select()
                        postingFor = store.ref(project, video)
                    } label: {
                        Text(PostingDay.long(video.posting).map { "Posting " + $0 } ?? "Posting noch offen")
                            .font(.system(size: 12.5))
                            .foregroundStyle(video.posting == nil ? Palette.faint : Palette.muted)
                            .lineLimit(1)
                            .padding(.leading, 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("kachel-posting-\(video.nr)")
                }
                .padding(.top, 8)
                .padding(.horizontal, 2)
            }
        }
        .contextMenu { menu(video, project: project) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kachel-\(video.nr)")
    }

    /// Bild einer Kachel: Platzhalter als dunkle Vorschau mit Status, Querformat in der Hochkant Kachel ganz mit weichem Grund dahinter
    @ViewBuilder
    private func picture(_ video: Video, kind: Kind) -> some View {
        if video.placeholder {
            PlaceholderSign(status: status(video))
        } else if kind == .normal && !video.portrait {
            GeometryReader { g in
                ZStack {
                    RemoteImage(url: video.thumbnail(width: 160), placeholder: Palette.surface)
                        .blur(radius: 22)
                        .saturation(1.3)
                        .brightness(-0.25)
                        .scaleEffect(1.25)
                    // Das scharfe Bild bekommt genau das Seitenverhältnis des Videos, so ist es ganz zu sehen
                    RemoteImage(url: video.thumbnail(width: 480), placeholder: .clear)
                        .frame(width: g.size.width, height: g.size.width / video.aspect)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        } else {
            RemoteImage(url: video.thumbnail(width: kind == .short ? 320 : 640), placeholder: Palette.surface)
        }
    }

    @ViewBuilder
    private func menu(_ video: Video, project: Project) -> some View {
        Button { store.play(project, video, source: "kunde-\(video.id)") } label: {
            Label(video.placeholder ? "Platzhalter ansehen" : "Abspielen", systemImage: video.placeholder ? "square.dashed" : "play.fill")
        }
        if let link = project.videoLink(video), !video.placeholder {
            Button {
                UIPasteboard.general.url = link
                store.show("Link zum Video kopiert", symbol: "doc.on.doc")
            } label: { Label("Link zum Video kopieren", systemImage: "doc.on.doc") }
        }
        Button { versionFor = store.ref(project, video) } label: {
            Label(video.placeholder ? "Video hochladen" : "Neue Version hochladen", systemImage: "square.stack.3d.up")
        }
        if project.isPipeline {
            Button { postingFor = store.ref(project, video) } label: {
                Label { Text("Posting Datum"); Text(PostingDay.long(video.posting) ?? "noch offen") } icon: { Image(systemName: "calendar") }
            }
        }
        StatusMenuItems(project: project, video: video)
    }

    private func badge<V: View>(_ content: V) -> some View {
        content
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
            .background(Color(UIColor(hex: 0x121211)).opacity(0.45), in: Capsule())
            .environment(\.colorScheme, .dark)
    }

    // MARK: Liste

    /// Zeilen der Liste: Daumen, Titel mit Länge und offenen Kommentaren. Pipeline: darunter Status und Posting, rechts die Version.
    /// Galerie: rechts Version und wann zuletzt aktualisiert, ohne beides die Länge (wie listeHtml im Web)
    private func listRows(_ videos: [Video], project: Project) -> some View {
        let anyVersion = project.shownVideos.contains { versionText($0) != nil }
        let anyUpdated = project.shownVideos.contains { updatedText($0) != nil }
        return VStack(spacing: 0) {
            ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                listRow(video, project: project, showVersion: anyVersion, showUpdated: anyUpdated)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(.white.opacity(0.055)).frame(height: 1).padding(.leading, 60) } }
            }
        }
    }

    private func listRow(_ video: Video, project: Project, showVersion: Bool, showUpdated: Bool) -> some View {
        let open = openCount(video)
        let meta = video.placeholder ? "Platzhalter"
            : [project.isPipeline ? Clock.text(video.duration) : "", open > 0 ? (open == 1 ? "1 Kommentar offen" : "\(open) Kommentare offen") : ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(alignment: project.isPipeline ? .top : .center, spacing: 12) {
            VideoThumb(video: video, width: 140)
                .frame(width: 48, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
                .zoomSource("kunde-\(video.id)", zoom)
            VStack(alignment: .leading, spacing: 4) {
                Text(video.title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !meta.isEmpty {
                    Text(meta).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(Palette.muted).lineLimit(1)
                }
                if project.isPipeline {
                    HStack(spacing: 10) {
                        StatusPill(status: status(video), compact: true) { choosingStatus = video }
                        Button {
                            Haptics.select()
                            postingFor = store.ref(project, video)
                        } label: {
                            Text(PostingDay.long(video.posting).map { "Posting " + $0 } ?? "Posting noch offen")
                                .font(.system(size: 12.5))
                                .foregroundStyle(video.posting == nil ? Palette.faint : Palette.muted)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 3) {
                if showVersion, let v = versionText(video) {
                    Text(v).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.muted)
                }
                if !project.isPipeline {
                    if showUpdated, let d = updatedText(video) {
                        Text(d).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(Palette.muted)
                    } else if !showVersion && !video.placeholder {
                        Text(Clock.text(video.duration)).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            Haptics.press()
            store.play(project, video, source: "kunde-\(video.id)")
        }
        .contextMenu { menu(video, project: project) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("zeile-video-\(video.nr)")
    }

    /// Version nur, wenn es sie wirklich gibt (Feld version, sonst „.v2“ oder „V2“ am Ende des Titels)
    private func versionText(_ v: Video) -> String? {
        if v.placeholder { return nil }
        if let n = layout.versions[v.id]?.current ?? v.version, n >= 1, layout.versions[v.id] != nil || v.version != nil { return "V\(n)" }
        return v.title.firstMatch(of: /(?i)(?:^|[\s._-])v(\d{1,2})$/).map { "V\($0.1)" }
    }

    private func updatedText(_ v: Video) -> String? { PostingDay.text(layout.versions[v.id]?.updated) }

    // MARK: Kalender (nur Pipeline): Tagesliste wie am Handy im Web, darunter „Noch ohne Posting Datum“

    private static let berlin: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        c.locale = Locale(identifier: "de_DE")
        c.firstWeekday = 2
        return c
    }()
    private static let monthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
    private static let dayNames = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]

    @ViewBuilder
    private func calendar(_ project: Project) -> some View {
        let videos = project.shownVideos
        let dated = videos.filter { $0.posting != nil }.sorted { ($0.posting ?? "", $0.nr) < ($1.posting ?? "", $1.nr) }
        let days = Dictionary(grouping: dated) { String($0.posting!.prefix(10)) }
        let shown = month ?? startMonth(days.keys.sorted())
        let prefix = String(format: "%04d-%02d", shown.year ?? 2026, shown.month ?? 1)
        let inMonth = days.keys.filter { $0.hasPrefix(prefix) }.sorted()
        let today = String(Date.now.formatted(.iso8601.year().month().day()).prefix(10))
        let undated = sorted(videos.filter { $0.posting == nil }, project)
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Self.monthNames[max(0, min(11, (shown.month ?? 1) - 1))]) \(String(shown.year ?? 2026))")
                            .font(.system(size: 21, weight: .semibold)).tracking(-0.4).foregroundStyle(Palette.text)
                        let n = inMonth.reduce(0) { $0 + (days[$1]?.count ?? 0) }
                        Text("\(Plural.count(n, "Video", "Videos")) geplant").font(.system(size: 13.5)).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        monthButton("chevron.left", -1, shown, label: "Voriger Monat")
                        monthButton("chevron.right", 1, shown, label: "Nächster Monat")
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 12)
                .padding(.bottom, 10)
                if inMonth.isEmpty {
                    Text("In diesem Monat ist noch nichts geplant.")
                        .font(.system(size: 14)).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 22)
                }
                ForEach(inMonth, id: \.self) { day in
                    HStack(alignment: .top, spacing: 12) {
                        let date = When.date(day)
                        VStack(spacing: 0) {
                            Text(date.map { Self.dayNames[Self.berlin.component(.weekday, from: $0) - 1] } ?? "")
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(day == today ? Palette.accent : Palette.muted)
                            Text(date.map { "\(Self.berlin.component(.day, from: $0))" } ?? "")
                                .font(.system(size: 22, weight: .semibold).monospacedDigit()).foregroundStyle(day == today ? Palette.accent : Palette.text)
                        }
                        .frame(width: 38)
                        VStack(spacing: 6) {
                            ForEach(days[day] ?? []) { entry($0, project: project) }
                        }
                    }
                    .padding(.vertical, 8)
                    .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.055)).frame(height: 1) }
                }
            }
            .modifier(CalendarCard())
            if !undated.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Noch ohne Posting Datum").font(.system(size: 19, weight: .semibold)).tracking(-0.3).foregroundStyle(Palette.text)
                        Spacer()
                        Text(Plural.count(undated.count, "Video", "Videos")).font(.system(size: 13.5)).foregroundStyle(Palette.muted)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 12)
                    ForEach(undated) { entry($0, project: project) }
                }
                .modifier(CalendarCard())
            }
        }
    }

    private func monthButton(_ symbol: String, _ step: Int, _ shown: DateComponents, label: String) -> some View {
        Button {
            Haptics.select()
            var c = shown
            let m = (shown.month ?? 1) - 1 + step
            c.year = (shown.year ?? 2026) + Int((Double(m) / 12).rounded(.down))
            c.month = ((m % 12) + 12) % 12 + 1
            withAnimation(.easeOut(duration: 0.2)) { month = c }
        } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
                .frame(width: 36, height: 36)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Start: dieser Monat, wenn dort etwas geplant ist, sonst der nächste geplante, sonst der erste (wie im Web)
    private func startMonth(_ days: [String]) -> DateComponents {
        let today = String(Date.now.formatted(.iso8601.year().month().day()).prefix(10))
        let target = days.first { $0.hasPrefix(String(today.prefix(7))) } ?? days.first { $0 >= today } ?? days.first ?? today
        return DateComponents(year: Int(target.prefix(4)), month: Int(target.dropFirst(5).prefix(2)))
    }

    /// Eintrag im Kalender: kleines Bild, Titel, Uhrzeit, Punkt im Status
    private func entry(_ video: Video, project: Project) -> some View {
        let s = status(video)
        let time = video.posting.flatMap { $0.count >= 16 ? String($0.dropFirst(11).prefix(5)) : nil }.flatMap { $0 == "00:00" ? nil : $0 }
        return Button {
            Haptics.press()
            store.play(project, video, source: nil)
        } label: {
            HStack(spacing: 10) {
                VideoThumb(video: video, width: 80)
                    .frame(width: 30, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(video.title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    Text([s.title, time.map { "\($0) Uhr" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12.5)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Circle().fill(s.color).frame(width: 9, height: 9)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .contextMenu { menu(video, project: project) }
        .accessibilityIdentifier("termin-\(video.nr)")
    }

    // MARK: Status und Kommentare (live aus dem ReviewStore, sonst aus der Übersicht)

    private func status(_ video: Video) -> ReviewStatus { review?.status(of: video) ?? video.status }

    private func openCount(_ video: Video) -> Int {
        if video.placeholder { return 0 }
        guard let review, review.loaded else { return video.open }
        return review.threads(for: video.id).filter { !$0.root.done }.count
    }
}

/// Karte für Kalender und „Noch ohne Posting Datum“ (wie .kal im Web)
private struct CalendarCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .background(LinearGradient(colors: [Color(UIColor(hex: 0x232321)), Color(UIColor(hex: 0x1D1D1B))], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.45), radius: 22, y: 14)
    }
}

/// Verlauf oben im Stagecraft Grün wie auf der Videoseite (.held .ambient): drei weiche Flecken Salbei und Waldgrün, stark
/// weichgezeichnet und satter, läuft nach unten aus
struct HeroGlow: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                Ellipse()
                    .fill(RadialGradient(colors: [Color(UIColor(hex: 0x48514A)).opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: w * 0.6))
                    .frame(width: w * 1.3, height: h * 1.1)
                    .position(x: w * 0.5, y: h * 0.3)
                Ellipse()
                    .fill(RadialGradient(colors: [Color(red: 72 / 255, green: 96 / 255, blue: 78 / 255), .clear], center: .center, startRadius: 0, endRadius: w * 0.36))
                    .frame(width: w * 0.8, height: h * 0.8)
                    .position(x: w * 0.68, y: h * 0.38)
                Ellipse()
                    .fill(RadialGradient(colors: [Color(UIColor(hex: 0x93AA98)).opacity(0.95), .clear], center: .center, startRadius: 0, endRadius: w * 0.3))
                    .frame(width: w * 0.7, height: h * 0.7)
                    .position(x: w * 0.34, y: h * 0.44)
            }
            .blur(radius: 50)
            .saturation(2.2)
            .opacity(0.85)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.3), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Posting Tag wie auf der Videoseite (tag): „Mo 24.11.“
enum PostingDay {
    private static let days = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]

    static func text(_ iso: String?) -> String? {
        guard let date = When.date(iso) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        let c = calendar.dateComponents([.weekday, .day, .month], from: date)
        guard let weekday = c.weekday, let day = c.day, let month = c.month else { return nil }
        return String(format: "%@ %02d.%02d.", days[weekday - 1], day, month)
    }
}
