import SwiftUI

/// Seite eines Links: alles aus dem Fenster „Projekt“ im Dashboard. Link teilen und ansehen, Freigabe, Videos (Tipp spielt sofort,
/// langes Drücken: Titel ändern, von der Seite nehmen), Videos dazu, offene Kommentare, Titel und Kunde bearbeiten, Link löschen.
struct ProjectPage: View {
    let key: String
    @Binding var path: [Route]
    @State private var store = Store.shared
    @State private var confirmDelete = false
    @State private var confirmAllDone = false
    @State private var renaming: Video?
    @State private var renameText = ""
    @State private var removing: Video?
    /// Freigabe eines Videos ändern (mittiges Fenster) und „Alle freigeben“ (Ole, 23.11.2026)
    @State private var choosingStatus: Video?
    @AppStorage(Timecode.key) private var timecode = false
    /// Marker für DaVinci als Datei zum Teilen (AirDrop an den Mac), Ole 23.11.2026
    @State private var markerFile: SharedFile?
    @State private var sources = ""
    @State private var addTitle = ""
    @State private var addOpen = false
    /// Kategorien (Web seit 01.12.2026, App am 01.12.2026 abends): Fenster zum Ordnen und Name für eine neue Kategorie aus dem Menü eines Videos
    @State private var ordering = false
    /// Reiter wie im Fenster des Dashboards (Ole, 01.12.2026: „auf dem Handy auch mit diesen drei Menüpunkten arbeiten … oder die drei
    /// Buttons ganz oben“, Wahl bei Claude): Videos (oben Videos dazu, Drive abgleichen, Im Drive), Kommentare, Einstellungen
    @State private var tab: PageTab = .videos
    @State private var newCategoryFor: Video?
    @State private var newCategoryName = ""
    /// Pipeline Link (seit 10.12.2026): Platzhalter dazu, Posting Datum, neue Version
    @State private var placeholdersOpen = false
    @State private var postingFor: VideoRef?
    @State private var versionFor: VideoRef?
    @Environment(\.zoomSpace) private var zoom
    @Environment(\.dismiss) private var dismiss

    private var project: Project? { store.project(key) }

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
            if let project {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        LinkMenuItems(project: project, client: { path.switchTo(.client(key)) }, delete: { confirmDelete = true })
                    } label: { Image(systemName: "ellipsis") }
                        .accessibilityLabel("Mehr")
                        .accessibilityIdentifier("projekt-mehr")
                }
            }
        }
        .sheet(isPresented: $ordering) { if let project { CategorySheet(project: project) } }
        .alert("Neue Kategorie", isPresented: Binding(get: { newCategoryFor != nil }, set: { if !$0 { newCategoryFor = nil } })) {
            TextField("Name", text: $newCategoryName)
            Button("Abbrechen", role: .cancel) {}
            Button("Anlegen") {
                guard let project, let video = newCategoryFor else { return }
                let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                guard !name.isEmpty else { return }
                Haptics.done()
                store.setCategories(project, CategoryPlan(project).moving(video.nr, to: String(name.prefix(60))), done: "„\(video.title)“ ist jetzt in „\(name)“")
            }
        } message: { Text("Das Video kommt gleich hinein. Auf der Seite wird daraus ein eigener Abschnitt.") }
        .centerConfirm("Alle Kommentare erledigt?", isPresented: $confirmAllDone, action: "Alle abhaken", symbol: "checkmark.circle",
                       destructive: false, message: {
                           let n = project?.openCount ?? 0
                           return "\(n == 1 ? "Der offene Kommentar" : "Alle \(n) offenen Kommentare") dieses Links \(n == 1 ? "wird" : "werden") abgehakt, samt Antworten. Neue Kommentare kommen danach wieder offen dazu."
                       }) {
            guard let project else { return }
            Haptics.done()
            Task { await store.markAllDone(project) }
        }
        .centerConfirm("Link löschen?", isPresented: $confirmDelete, action: "Link löschen", message: { DeleteText.link(project) }) {
            guard let project else { return }
            Haptics.cancel()
            Task { if await store.deleteLink(project) { dismiss() } }
        }
        .centerConfirm(removing?.placeholder == true ? "Platzhalter löschen?" : "Von der Seite nehmen?", item: $removing,
                       action: removing?.placeholder == true ? "Löschen" : "Von der Seite nehmen", symbol: "rectangle.badge.minus",
                       message: { video in
                           video.placeholder
                               ? "„\(video.title)“ verschwindet von der Seite, mit Status und Posting Datum. Die Nummer \(video.nr) wird nie neu vergeben."
                               : "„\(video.title)“ verschwindet von der Seite. Das Video im Drive, bei Mux und alle Kommentare bleiben, die Nummer \(video.nr) wird nie neu vergeben."
                       }) { video in
            guard let project else { return }
            Haptics.cancel()
            Task { await store.removeVideo(project, video) }
        }
        .statusChooser($choosingStatus, current: { video in project.flatMap { $0.code }.map { ReviewStore.of($0).status(of: video) } ?? video.status }) { video, status in
            guard let code = project?.code else { return }
            status == .online ? Haptics.check() : Haptics.select()
            Task { await ReviewStore.of(code).setStatus(status, for: video) }
        }
        .sheet(item: $postingFor) { PostingSheet(ref: $0) }
        .sheet(item: $versionFor) { VersionSheet(ref: $0).presentationDetents([.medium, .large]) }
        .sheet(item: $markerFile) { file in ActivitySheet(items: [file.url]).ignoresSafeArea() }
        .alert("Titel ändern", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Titel", text: $renameText)
            Button("Abbrechen", role: .cancel) {}
            Button("Speichern") {
                guard let project, let video = renaming else { return }
                Task { await store.renameVideo(project, video, to: renameText) }
            }
        } message: { Text("So heißt das Video auf der Seite. Der Link bleibt gleich.") }
        #if DEBUG
        .onAppear { if Demo.opensEditor { tab = .einstellungen } }
        #endif
    }

    private func content(_ project: Project) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                VStack(alignment: .leading, spacing: 0) {
                    header(project)
                    // Ein einzelnes Video (Ole, 22.11.2026): gleich oben groß, darunter Link öffnen, Safari usw.
                    linkBox(project, hero: hero(project)).padding(.top, 18)
                }
                .padding(.horizontal, 16)
                Section {
                    Group {
                        switch tab {
                        case .videos: videosTab(project)
                        case .kommentare: commentsTab(project)
                        case .einstellungen: settingsTab(project)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    MadeByStagecraft().padding(.top, 34)
                } header: {
                    tabBar(project)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
            .padding(.bottom, 40)
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.refresh(quiet: false) }
    }

    /// Das einzige Video groß oben, nur wenn es abspielbar ist (ein einzelner Platzhalter bleibt eine Zeile)
    private func hero(_ project: Project) -> Video? {
        project.shownVideos.count == 1 ? project.shownVideos.first.flatMap { $0.playable ? $0 : nil } : nil
    }

    // MARK: Reiter

    enum PageTab: String, CaseIterable { case videos, kommentare, einstellungen }

    /// Drei Reiter als Glas Kapsel, bleibt beim Scrollen oben stehen (wie Kopf und Reiter im Dashboard)
    private func tabBar(_ project: Project) -> some View {
        HStack(spacing: 2) {
            tabButton(.videos, "Videos", count: project.shownVideos.count, highlight: false)
            tabButton(.kommentare, "Kommentare", count: project.openCount, highlight: project.openCount > 0)
            tabButton(.einstellungen, "Einstellungen", count: nil, highlight: false)
        }
        .padding(4)
        .glassEffect(.regular, in: Capsule())
    }

    @Namespace private var tabSpace

    private func tabButton(_ value: PageTab, _ title: String, count: Int?, highlight: Bool) -> some View {
        let on = tab == value
        return Button {
            guard !on else { return }
            Haptics.select()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { tab = value }
        } label: {
            HStack(spacing: 5) {
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
                if let count, count > 0 {
                    Text("\(count)")
                        .foregroundStyle(highlight ? Palette.changesInk : Palette.muted)
                        .monospacedDigit()
                }
            }
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(on ? Palette.text : Palette.muted)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background {
                if on { Capsule().fill(Palette.surface).matchedGeometryEffect(id: "reiter", in: tabSpace) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("reiter-\(value.rawValue)")
    }

    /// Videos: oben die drei wichtigsten Knöpfe, dann Feedback, Aufträge, die Videos nach Kategorien und Hinweise vom Drive
    @ViewBuilder
    private func videosTab(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if project.code != nil {
                actionRow(project)
                if addOpen {
                    addBox(project).padding(.top, 10).transition(.opacity.combined(with: .move(edge: .top)))
                }
                if placeholdersOpen && project.isPipeline {
                    PlaceholderAddBox(project: project) {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { placeholdersOpen = false }
                    }
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            if !project.shownVideos.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    // Feedback statt Freigabe (Ole, 22.11.2026), gleich wie im Admin Dashboard
                    let total = project.feedbackTotal, open = project.openCount, done = project.feedbackDone
                    if total > 0 {
                        GeometryReader { g in
                            HStack(spacing: 2) {
                                if done > 0 { Capsule().fill(Palette.approved).frame(width: max(4, (g.size.width - (open > 0 ? 2 : 0)) * CGFloat(done) / CGFloat(total))) }
                                if open > 0 { Capsule().fill(Palette.pending) }
                            }
                        }
                        .frame(height: 8)
                    }
                    Text(total == 0 ? "Noch kein Feedback" : open == 0 ? "Feedback erledigt · \(Plural.count(total, "Kommentar", "Kommentare"))"
                         : "\(done) von \(total) Kommentaren erledigt · \(open) offen")
                        .font(.system(size: 15)).foregroundStyle(Palette.muted)
                }
                .padding(.top, 20)
                .padding(.horizontal, 4)
            }
            ForEach(store.runningJobs(for: project.code)) { job in
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.kindTitle).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
                        Text(job.readable).font(.system(size: 13)).foregroundStyle(Palette.muted)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.top, 14)
            }
            if hero(project) == nil {
                videosTitle(project).padding(.top, 26).padding(.horizontal, 4)
                videos(project).padding(.top, 10)
                if project.code != nil && project.shownVideos.count > 1 { categoryRow(project).padding(.top, 14) }
            }
            if let note = project.driveNote {
                Label(note.hasSuffix(".") ? note : note + ".", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.changesInk)
                    .padding(.top, 10)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !project.driveGone.isEmpty {
                Text("Nicht mehr im Drive, deshalb ausgeblendet: \(project.driveGone.map { "„\($0)“" }.joined(separator: ", ")). Liegt ein Video wieder im Ordner, ist es von selbst zurück.")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 10)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("drive-weg")
            }
            if project.waiting > 0 {
                Text("\(Plural.count(project.waiting, "Video ist", "Videos sind")) noch bei Mux und \(project.waiting == 1 ? "erscheint" : "erscheinen") gleich von selbst.")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 8)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// Die drei wichtigsten Knöpfe gleich groß nebeneinander, groß genug für den Daumen (Ole, 01.12.2026: „Drive abgleichen,
    /// In Drive öffnen, Videos dazu einfach ganz oben“)
    private func actionRow(_ project: Project) -> some View {
        let busy = store.isSyncingDrive(project)
        return HStack(spacing: 8) {
            actionTile(addOpen ? "Zuklappen" : "Videos dazu", symbol: addOpen ? "chevron.up" : "plus", primary: true, id: "videos-dazu") {
                Haptics.select()
                withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { addOpen.toggle(); placeholdersOpen = false }
            }
            // Pipeline Link: Platzhalter dazu, eine Zeile pro Video aus der Timeline (wie im Dashboard)
            if project.isPipeline {
                actionTile(placeholdersOpen ? "Zuklappen" : "Platzhalter", symbol: placeholdersOpen ? "chevron.up" : "plus.square.dashed", id: "platzhalter-oeffnen") {
                    Haptics.select()
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { placeholdersOpen.toggle(); addOpen = false }
                }
            }
            actionTile(busy ? "Gleicht ab …" : project.isPipeline ? "Abgleichen" : "Drive abgleichen", symbol: "arrow.triangle.2.circlepath", busy: busy, id: "drive-abgleichen") {
                guard !busy else { return }
                Task { await store.syncDrive(project) }
            }
            actionTile("Im Drive", symbol: "folder", id: "projekt-drive") {
                Task { await store.openDrive(project) }
            }
        }
    }

    private func actionTile(_ title: String, symbol: String, primary: Bool = false, busy: Bool = false, id: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if busy { ProgressView().controlSize(.small) } else { Image(systemName: symbol).font(.system(size: 18, weight: .semibold)) }
                }
                .frame(height: 22)
                Text(title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(primary ? Color(UIColor(hex: 0x1C1C1E)) : Palette.text)
            .frame(maxWidth: .infinity)
            .frame(height: 70)
            .background(primary ? Palette.text : Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .disabled(busy)
        .accessibilityIdentifier(id)
    }

    /// Kommentare: alle offenen dieses Links, oben „Alle erledigt“
    @ViewBuilder
    private func commentsTab(_ project: Project) -> some View {
        if project.openComments.isEmpty {
            CardBox {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Keine offenen Kommentare").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text)
                    Text(project.feedbackTotal > 0 ? "Alles erledigt. Neue Kommentare erscheinen hier." : "Sobald jemand ein Video kommentiert, steht es hier.")
                        .font(.system(size: 14)).foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 6)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                // Alle auf einmal abhaken (Ole, 23.11.2026), bewusst kein Schalter
                HStack(alignment: .center, spacing: 8) {
                    Text("\(project.openCount) offen")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                    Spacer(minLength: 4)
                    Button {
                        Haptics.select()
                        confirmAllDone = true
                    } label: {
                        Label("Alle erledigt", systemImage: "checkmark.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(Palette.surface, in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("alle-erledigt")
                }
                .padding(.horizontal, 4)
                comments(project)
            }
            .padding(.top, 6)
        }
    }

    /// Einstellungen: Felder direkt zum Ändern (ProjectSettingsForm), darunter Link löschen. Neu aufgebaut, sobald der Server einen
    /// neuen Stand hat (nach dem Speichern)
    private func settingsTab(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Art des Links ganz oben, sofort wirksam (Ole: Art wechseln löscht nie etwas)
            VStack(alignment: .leading, spacing: 8) {
                Text("Art des Links").font(.label).foregroundStyle(Palette.muted).padding(.leading, 4)
                KindSwitch(selection: project.kind) { kind in Task { await store.setKind(project, kind) } }
                Text(project.isPipeline
                     ? "Platzhalter, Status und Posting Datum sind auf der Seite. Zur Galerie wechseln blendet sie nur aus, gelöscht wird nichts."
                     : project.placeholders > 0
                        ? "\(Plural.count(project.placeholders, "Platzhalter ist", "Platzhalter sind")) ausgeblendet und mit Status und Posting sofort wieder da, wenn du zurück auf Pipeline wechselst."
                        : "Nur fertige Videos, ohne Status und Posting Datum. Die Art lässt sich jederzeit ändern.")
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            .padding(.top, 6)
            if project.isPipeline && project.code != nil {
                onlineBox(project).padding(.top, 22)
                calendarBox(project).padding(.top, 22)
            }
            ProjectSettingsForm(project: project)
                .id([project.title, project.company, project.note, project.customer, project.customerFolder].joined(separator: "|"))
                .padding(.top, 22)
            if project.code != nil, !store.people.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Mitteilungen").font(.label).foregroundStyle(Palette.muted).padding(.leading, 4)
                    CardBox {
                        NotifyPicker(note: project.notified == nil ? "Wie beim Kunden eingestellt." : "Nur für diesen Link geändert.",
                                     selected: store.notified(project), reset: project.notified == nil ? nil : { store.resetNotified(project) }) { person, on in
                            store.setNotified(project, person, on)
                        }
                    }
                }
                .padding(.top, 22)
            }
            if project.code != nil {
                deleteBox(project).padding(.top, 26)
            }
        }
    }

    // MARK: Kopf

    private func header(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                KindTag(kind: project.kind)
                if project.isPipeline { StageLabel(stage: project.stage).font(.system(size: 12, weight: .medium)) }
            }
            Text(project.title)
                .font(.pageTitle)
                .tracking(-0.9)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("projekt-titel")
            HStack(spacing: 8) {
                CustomerAvatar(name: project.customerName, size: 24)
                Text([project.customerName, project.company, project.shootDate.flatMap { When.dayText($0).map { "Dreh " + $0 } } ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(2)
            }
            if !project.note.isEmpty {
                Text(project.note)
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private func linkBox(_ project: Project, hero: Video? = nil) -> some View {
        CardBox {
            VStack(alignment: .leading, spacing: 12) {
                if let hero {
                    heroVideo(project, hero)
                }
                // Der Link öffnet die Kundenansicht wie im Web (Ole, 22.11.2026)
                Button {
                    guard project.code != nil else { return }
                    Haptics.select()
                    path.switchTo(.client(project.key))
                } label: {
                    HStack(spacing: 8) {
                        StageViewMark(size: 26)
                        Text(project.shortLink)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(project.code != nil ? Palette.accent : Palette.text)
                            .underline(project.code != nil, color: Palette.accent.opacity(0.4))
                            .lineLimit(1)
                        Spacer()
                        if project.code != nil {
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.faint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Kundenansicht öffnen, \(project.shortLink)")
                .accessibilityIdentifier("link-kundenansicht")
                if let link = project.link {
                    HStack(spacing: 8) {
                        Button {
                            Haptics.press()
                            path.switchTo(.client(project.key))
                        } label: {
                            CapsuleButtonLabel(title: hero == nil ? "Projekt anzeigen" : "Link öffnen",
                                               symbol: hero == nil ? "rectangle.grid.2x2" : "arrow.up.forward.app", primary: true)
                        }
                            .buttonStyle(PressStyle())
                            .disabled(project.videos.isEmpty)
                            .accessibilityIdentifier("projekt-anzeigen")
                        CopyButton(link: link, round: true)
                        ShareLink(item: link) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Palette.text)
                                .frame(width: 44, height: 44)
                                .background(Palette.surface, in: Circle())
                        }
                        .buttonStyle(PressStyle())
                        .simultaneousGesture(TapGesture().onEnded { Haptics.select() })
                        .accessibilityLabel("Teilen")
                        Link(destination: link) {
                            Image(systemName: "safari")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Palette.text)
                                .frame(width: 44, height: 44)
                                .background(Palette.surface, in: Circle())
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("In Safari öffnen")
                    }
                } else {
                    Text("Der Link entsteht, sobald Mux die Videos vorbereitet hat.")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.muted)
                }
            }
        }
    }

    // MARK: Ein Video groß

    /// Das einzige Video eines Links groß oben (Ole, 22.11.2026). Tipp spielt es, langes Drücken oder ⋯ hat alles aus der Videozeile
    private func heroVideo(_ project: Project, _ video: Video) -> some View {
        let play = {
            Haptics.press()
            store.play(project, video, source: "projekt-\(video.id)")
        }
        let status = project.code.map { ReviewStore.of($0).status(of: video) } ?? video.status
        return VStack(alignment: .leading, spacing: 12) {
            Color.clear
                .aspectRatio(video.portrait ? 4 / 5 : max(video.aspect, 1), contentMode: .fit)
                .overlay {
                    GeometryReader { g in
                        ZStack {
                            // Hochkant im Rahmen: dahinter die Bildmitte groß und weich als Licht, vorne das ganze Bild
                            RemoteImage(url: video.thumbnail(width: 200), placeholder: Palette.surface)
                                .blur(radius: 30)
                                .saturation(1.6)
                                .brightness(0.04)
                                .scaleEffect(video.portrait ? 2.2 : 1.3)
                            RemoteImage(url: video.thumbnail(width: 900), placeholder: .clear)
                                .frame(width: min(g.size.width, g.size.height * video.aspect),
                                       height: min(g.size.height, g.size.width / max(video.aspect, 0.1)))
                        }
                        .frame(width: g.size.width, height: g.size.height)
                    }
                }
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: 2)
                        .frame(width: 68, height: 68)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .overlay(alignment: .bottomLeading) {
                    Text(Clock.text(video.duration))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .zoomSource("projekt-\(video.id)", zoom)
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .onTapGesture(perform: play)
                .contextMenu { videoMenu(project, video) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(video.title) abspielen")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, play)
                .accessibilityIdentifier("einzelvideo")
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if video.title != project.title {
                        Text(video.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(2)
                    }
                    HStack(spacing: 8) {
                        if project.isPipeline {
                            StatusPill(status: status) { choosingStatus = video }
                        } else if let v = video.versionLabel {
                            Text(v).fontWeight(.semibold).foregroundStyle(Palette.muted)
                        }
                        if video.open > 0 {
                            Text("· \(Plural.count(video.open, "offen", "offen"))").foregroundStyle(Palette.changesInk).fontWeight(.semibold)
                        }
                    }
                    .font(.system(size: 13))
                }
                Spacer(minLength: 4)
                Menu { videoMenu(project, video) } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .frame(width: 36, height: 36)
                        .background(Palette.surface, in: Circle())
                }
                .accessibilityLabel("Mehr zum Video")
                .accessibilityIdentifier("einzelvideo-mehr")
            }
            Divider().overlay(Palette.line.opacity(0.6)).padding(.vertical, 2)
        }
    }

    // MARK: Marker für DaVinci

    private func exportMarkers(_ project: Project, _ video: Video) async {
        guard let code = project.code else { return }
        Haptics.select()
        do {
            let data = try await API.download("admin/projekt/\(code)/video/\(video.nr)/marker?format=edl")
            guard String(decoding: data, as: UTF8.self).contains("|M:") else {
                store.show("Dieses Video hat noch keine Kommentare mit Zeit", symbol: "flag")
                return
            }
            let name = video.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: " ")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name) Marker.edl")
            try data.write(to: url, options: .atomic)
            markerFile = SharedFile(url: url)
        } catch {
            store.show(error.localizedDescription, error: true)
        }
    }

    /// Überschrift der Videoliste: Videos und Platzhalter (seit 10.12.2026 ohne den Schalter „Alle freigegeben“)
    private func videosTitle(_ project: Project) -> some View {
        let real = project.shownVideos.filter { !$0.placeholder }.count, ph = project.shownVideos.count - real
        let count = ph > 0 ? (real == 0 ? "nur Platzhalter" : "\(real) fertig · \(ph) Platzhalter") : nil
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Videos").font(.system(size: 22, weight: .bold)).tracking(-0.4).foregroundStyle(Palette.text)
                    Text("\(project.shownVideos.count)").font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.muted)
                }
                Spacer()
                // Online aus Metricool (seit 12.12.2026): im Pipeline Link sofort nachsehen, was schon gepostet ist
                if project.isPipeline && project.code != nil {
                    onlineButton(project, title: "Online prüfen", id: "online-pruefen")
                } else if let count {
                    Text(count).font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
            }
            if project.isPipeline && project.code != nil, let count {
                Text(count).font(.system(size: 13)).foregroundStyle(Palette.muted)
            }
        }
    }

    /// Kleine Pille „Online prüfen“ bzw. „Jetzt prüfen“, dreht sich, solange Metricool gefragt wird
    private func onlineButton(_ project: Project, title: String, id: String) -> some View {
        let busy = store.isCheckingOnline(project)
        return Button {
            Haptics.select()
            Task { await store.checkOnline(project) }
        } label: {
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.mini) } else { Image(systemName: "checkmark.circle").font(.system(size: 14, weight: .semibold)) }
                Text(busy ? "Prüft …" : title)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Palette.surface, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(busy)
        .accessibilityIdentifier(id)
    }

    /// Content Kalender im Link (Web seit 13.12.2026, Standard aus seit 14.12.2026, Ole: „standardmäßig Nein“): an zeigt die Kalender
    /// Ansicht den ganzen Plan des Kunden wie im Kundendashboard, aus gibt es am Handy keinen Kalender
    private func calendarBox(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Content Kalender").font(.label).foregroundStyle(Palette.muted).padding(.leading, 4)
            CardBox {
                Toggle(isOn: Binding(get: { project.calendar }, set: { on in
                    Haptics.select()
                    Task { await store.setCalendar(project, on) }
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Content Kalender im Link").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text)
                        Text(project.calendar
                             ? "Die Kalender Ansicht zeigt den ganzen Plan des Kunden wie im Dashboard. Ansehen geht für alle mit dem Link, Verschieben und Einplanen erst nach einmal Passwort des Kunden."
                             : "Aus (Standard). Am Handy gibt es dann keinen Kalender, am Rechner nur die Videos dieses Links mit Posting Datum.")
                            .font(.system(size: 13)).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Palette.approved)
                .disabled(store.isBusy("kalender-\(project.code ?? "")"))
                .accessibilityIdentifier("kalender-schalter")
            }
        }
    }

    /// Online aus Metricool im Reiter Einstellungen (nur Pipeline Link): Schalter, Erklärung mit Stand, „Jetzt prüfen“
    private func onlineBox(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Online aus Metricool").font(.label).foregroundStyle(Palette.muted).padding(.leading, 4)
            CardBox {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: Binding(get: { project.onlineAuto }, set: { on in
                        Haptics.select()
                        Task { await store.setOnlineAuto(project, on) }
                    })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Automatisch auf Online").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text)
                            Text(project.onlineText)
                                .font(.system(size: 13)).foregroundStyle(Palette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(Palette.approved)
                    .disabled(store.isBusy("online-auto-\(project.code ?? "")"))
                    .accessibilityIdentifier("online-schalter")
                    onlineButton(project, title: "Jetzt prüfen", id: "online-jetzt")
                }
            }
        }
    }

    // MARK: Videos

    private func videos(_ project: Project) -> some View {
        Group {
            if project.shownVideos.isEmpty {
                CardBox {
                    Text(project.isPipeline ? "Noch keine Videos. Platzhalter oben legen fest, was kommt." : "Noch keine Videos online.")
                        .font(.system(size: 15)).foregroundStyle(Palette.muted)
                }
            } else if project.usedGroups.isEmpty {
                videoCard(project, project.shownVideos)
            } else {
                // Nach Kategorien wie auf der Seite: erst ohne Kategorie, dann jede Kategorie mit Name und Zahl über ihrer Karte
                let used = project.usedGroups
                let loose = project.shownVideos.filter { !used.contains($0.group ?? "") }
                VStack(alignment: .leading, spacing: 18) {
                    if !loose.isEmpty { groupBlock(project, nil, loose) }
                    ForEach(used, id: \.self) { name in groupBlock(project, name, project.shownVideos.filter { $0.group == name }) }
                }
            }
        }
    }

    private func groupBlock(_ project: Project, _ name: String?, _ videos: [Video]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: name == nil ? "tray" : "folder").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.muted)
                Text(name ?? "Ohne Kategorie").font(.system(size: 16, weight: .semibold)).foregroundStyle(name == nil ? Palette.muted : Palette.text)
                Text("\(videos.count)").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 6)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("gruppe-\(name ?? "ohne")")
            videoCard(project, videos)
        }
    }

    private func videoCard(_ project: Project, _ list: [Video]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, video in
                // Nach links wischen: von der Seite nehmen (Ole, 22.11.2026), mit Rückfrage
                SwipeReveal(title: video.placeholder ? "Löschen" : "Entfernen", symbol: "rectangle.badge.minus") { removing = video } content: {
                    videoRow(project, video)
                }
                .overlay(alignment: .top) { if index > 0 { RowDivider(leading: 78) } }
            }
        }
        .padding(.vertical, 4)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 0.5))
    }

    /// Kategorien direkt unter den Videos (Ole: „im Admin Dashboard finde ich es noch nicht, es muss intuitiver sein“), öffnet das
    /// Fenster zum Ordnen. Einzelne Videos gehen auch über ihr Menü (langes Drücken), „Kategorie“
    private func categoryRow(_ project: Project) -> some View {
        let n = project.usedGroups.count
        return Button {
            Haptics.select()
            ordering = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: n == 0 ? "folder.badge.plus" : "folder")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .frame(width: 34, height: 34)
                    .background(Palette.surface, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(n == 0 ? "Kategorien anlegen" : "Kategorien ordnen").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text)
                    Text(n == 0 ? "Videos auf der Seite in Abschnitte teilen" : "\(Plural.count(n, "Kategorie", "Kategorien")) · umbenennen, Videos verschieben")
                        .font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("kategorien")
    }

    private func videoRow(_ project: Project, _ video: Video) -> some View {
        // Kein Button: der löst auch bei einer Wischbewegung aus, dann spielte das Video statt „Entfernen“ zu zeigen.
        // Platzhalter öffnen ihr eigenes Fenster (store.play)
        let play = {
            Haptics.press()
            store.play(project, video, source: "projekt-\(video.id)")
        }
        let meta = video.placeholder ? ["Platzhalter"]
            : [Clock.text(video.duration), video.versionLabel ?? ""].filter { !$0.isEmpty }
        return Group {
            HStack(spacing: 12) {
                VideoThumb(video: video, width: 360)
                    .frame(width: video.placeholder ? 42 : video.portrait ? 40 : 54, height: video.placeholder ? 54 : video.portrait ? 71 : 30)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(width: 54)
                    .zoomSource("projekt-\(video.id)", zoom)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("\(video.nr)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Palette.muted)
                            .frame(minWidth: 20, minHeight: 18)
                            .background(Palette.surface, in: Capsule())
                        Text(video.title)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Palette.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 6) {
                        Text(meta.joined(separator: " · "))
                            .foregroundStyle(Palette.muted)
                        if video.open > 0 {
                            Text("· \(Plural.count(video.open, "offen", "offen"))").foregroundStyle(Palette.changesInk).fontWeight(.semibold)
                        }
                        if store.isUploadingVersion(project, video) {
                            Text("· neue Version kommt").foregroundStyle(Palette.accent)
                        }
                    }
                    .font(.system(size: 13))
                    .lineLimit(1)
                    // Status und Posting Datum nur im Pipeline Link, unter dem Titel, damit er Platz hat (wie Status Menü und Chip im
                    // Dashboard). Tipp auf die Zeile spielt weiter das Video
                    if project.isPipeline {
                        let st = project.code.map { ReviewStore.of($0).status(of: video) } ?? video.status
                        HStack(spacing: 6) {
                            StatusPill(status: st) {
                                choosingStatus = video
                            }
                            PostingChip(posting: video.posting, compact: true, planned: video.showsPlanned(st)) { postingFor = store.ref(project, video) }
                        }
                        .padding(.top, 3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Palette.field)
            .contentShape(Rectangle())
            .onTapGesture(perform: play)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, play)
        .accessibilityIdentifier("videozeile-\(video.nr)")
        .contextMenu { videoMenu(project, video) }
        .accessibilityIdentifier("video-\(video.nr)")
    }

    @ViewBuilder
    private func videoMenu(_ project: Project, _ video: Video) -> some View {
            Button { store.play(project, video, source: "projekt-\(video.id)") } label: {
                Label(video.placeholder ? "Platzhalter ansehen" : "Abspielen", systemImage: video.placeholder ? "square.dashed" : "play.rectangle")
            }
            Button {
                renameText = video.title
                renaming = video
            } label: { Label("Titel ändern", systemImage: "pencil") }
            // Neue Version auf denselben Platz (seit 10.12.2026), beim Platzhalter wird daraus das Video
            if project.code != nil {
                Button { versionFor = store.ref(project, video) } label: {
                    Label(video.placeholder ? "Video hochladen" : "Neue Version hochladen", systemImage: "square.stack.3d.up")
                }
            }
            if project.isPipeline {
                Button { postingFor = store.ref(project, video) } label: {
                    Label { Text("Posting Datum"); Text((PostingDay.long(video.posting) ?? "noch offen") + (video.showsPlanned(video.status) ? " · in Metricool geplant" : "")) } icon: { Image(systemName: "calendar") }
                }
            }
            if let link = project.videoLink(video), !video.placeholder {
                Button {
                    UIPasteboard.general.url = link
                    store.show("Link zum Video kopiert", symbol: "doc.on.doc")
                } label: { Label("Link zum Video kopieren", systemImage: "doc.on.doc") }
                ShareLink(item: link) { Label("Teilen", systemImage: "square.and.arrow.up") }
                Link(destination: link) { Label("In Safari öffnen", systemImage: "safari") }
            }
            if let drive = video.driveURL { Link(destination: drive) { Label("Im Drive öffnen", systemImage: "folder") } }
            StatusMenuItems(project: project, video: video)
            if project.code != nil && project.shownVideos.count > 1 { categoryMenu(project, video) }
            Divider()
            Button(role: .destructive) { removing = video } label: {
                Label(video.placeholder ? "Platzhalter löschen" : "Von der Seite nehmen", systemImage: video.placeholder ? "trash" : "rectangle.badge.minus")
            }
    }

    /// Kategorie eines Videos ohne Ziehen (wie die Auswahl „Kategorie“ an jedem Video im Dashboard), sofort sichtbar
    private func categoryMenu(_ project: Project, _ video: Video) -> some View {
        let used = project.usedGroups
        let current = used.contains(video.group ?? "") ? video.group : nil
        return Menu {
            Button {
                Haptics.select()
                store.setCategories(project, CategoryPlan(project).moving(video.nr, to: nil), done: "„\(video.title)“ ist jetzt ohne Kategorie")
            } label: { if current == nil { Label("Ohne Kategorie", systemImage: "checkmark") } else { Text("Ohne Kategorie") } }
            ForEach(used, id: \.self) { name in
                Button {
                    Haptics.select()
                    store.setCategories(project, CategoryPlan(project).moving(video.nr, to: name), done: "„\(video.title)“ ist jetzt in „\(name)“")
                } label: { if current == name { Label(name, systemImage: "checkmark") } else { Text(name) } }
            }
            Divider()
            Button {
                newCategoryName = ""
                newCategoryFor = video
            } label: { Label("Neue Kategorie …", systemImage: "folder.badge.plus") }
        } label: {
            Label { Text("Kategorie"); Text(current ?? "Ohne Kategorie") } icon: { Image(systemName: "folder") }
        }
    }

    // MARK: Videos dazu

    private func addBox(_ project: Project) -> some View {
        CardBox {
            VStack(spacing: 10) {
                DriveField(text: $sources, placeholder: "Drive Link zu Ordner oder Video")
                TextField("", text: $addTitle, prompt: Text("Titel (optional)").foregroundStyle(Palette.faint))
                    .font(.system(size: 16))
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(Palette.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Button {
                    Haptics.sent()
                    Task {
                        if await store.addVideos(project, sources: sources, title: addTitle) { sources = ""; addTitle = "" }
                    }
                } label: {
                    CapsuleButtonLabel(title: store.isBusy("dazu-\(project.code ?? "")") ? "Startet …" : "Dazu", symbol: "plus", primary: true)
                }
                .buttonStyle(PressStyle())
                .disabled(sources.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(sources.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                .accessibilityIdentifier("dazu")
            }
        }
    }

    // MARK: Kommentare

    private func comments(_ project: Project) -> some View {
        Group {
            if project.openComments.isEmpty {
                CardBox { Text("Keine offenen Kommentare.").font(.system(size: 15)).foregroundStyle(Palette.muted) }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(project.openComments.enumerated()), id: \.element.id) { index, comment in
                        commentRow(project, comment)
                            .overlay(alignment: .top) { if index > 0 { RowDivider(leading: 16) } }
                    }
                }
                .background(Palette.field, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 0.5))
            }
        }
    }

    private func commentRow(_ project: Project, _ comment: OpenComment) -> some View {
        let video = project.videos.first { $0.id == comment.video }
        return Button {
            guard let video else {
                Haptics.error()
                store.show("Das Video ist nicht mehr auf der Seite", symbol: "rectangle.badge.minus", error: true)
                return
            }
            Haptics.press()
            store.play(project, video, at: comment.time, source: "projekt-\(video.id)", comment: comment.id)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(comment.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                    if comment.team { Text("· Stagecraft").font(.system(size: 13)).foregroundStyle(Palette.muted) }
                    if let time = comment.time {
                        Text(Timecode.display(time, fps: video?.fps, on: timecode))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color(UIColor(hex: 0x1E1E1C)))
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Palette.pending, in: Capsule())
                    }
                    Spacer(minLength: 4)
                    Text(When.ago(comment.created)).font(.system(size: 12)).foregroundStyle(Palette.faint)
                }
                Text(comment.text)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                Text(video?.title ?? "Video \(comment.nr ?? 0)")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityIdentifier("kommentar-\(comment.id)")
    }

    // MARK: Löschen

    private func deleteBox(_ project: Project) -> some View {
        let running = !store.runningJobs(for: project.code).isEmpty
        return CardBox {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Link löschen").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text)
                    Text(running ? "Geht erst, wenn der Auftrag fertig ist." :
                            "Die Seite ist danach für alle weg, auch für den Kunden. Videos im Drive und bei Mux und alle Kommentare bleiben gespeichert.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button {
                    Haptics.select()
                    confirmDelete = true
                } label: {
                    Text("Löschen")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.overdue)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(Palette.overdue.opacity(0.1), in: Capsule())
                }
                .buttonStyle(PressStyle())
                .disabled(running)
                .opacity(running ? 0.4 : 1)
                .accessibilityIdentifier("link-loeschen")
            }
        }
    }
}

/// Link kopieren, danach kurz ein Haken (wie in den StageView Karten der TESS App)
struct CopyButton: View {
    let link: URL
    var round = false
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.url = link
            Haptics.select()
            withAnimation(.easeOut(duration: 0.2)) { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.easeOut(duration: 0.25)) { copied = false }
            }
        } label: {
            Group {
                if round {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Palette.surface, in: Circle())
                } else {
                    Label(copied ? "Kopiert" : "Kopieren", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Palette.surface, in: Capsule())
                }
            }
            .foregroundStyle(copied ? Palette.accent : Palette.text)
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(copied ? "Kopiert" : "Link kopieren")
        .accessibilityIdentifier("kopieren")
    }
}

/// Feld für einen Drive Link mit Einfügen Knopf (Drive Links kommen fast immer aus der Zwischenablage)
struct DriveField: View {
    @Binding var text: String
    var placeholder = "Drive Link einfügen"
    var focus: FocusState<Bool>.Binding?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "externaldrive").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.muted)
            field
            if text.isEmpty {
                PasteButton(payloadType: String.self) { values in
                    if let value = values.first { text = value.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
                .tint(Palette.forest)
                .controlSize(.small)
            } else {
                Button {
                    text = ""
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.faint) }
                    .accessibilityLabel("Leeren")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Palette.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var field: some View {
        let base = TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Palette.faint))
            .font(.system(size: 16))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .submitLabel(.done)
            .accessibilityIdentifier("drive-feld")
        if let focus { base.focused(focus) } else { base }
    }
}

/// Datei zum Teilen (z.B. Marker für DaVinci)
struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// Apples Teilen Blatt für Dateien (AirDrop an den Mac)
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
