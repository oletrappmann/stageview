import Network
import SwiftUI

/// Kurzer Hinweis oben als Glaskapsel (wie TaskNotice in der TESS App)
struct Notice: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var symbol: String = "checkmark.circle.fill"
    var isError = false
}

/// Ansichten wie in der Seitenleiste des Dashboards (ANSICHTEN in admin.html, seit 10.12.2026): Alle Links, darunter Pipeline und
/// Galerie, Offene Kommentare und der Stand der Pipeline Links
enum LinkFilter: String, CaseIterable {
    case all = "alle", pipeline, gallery = "galerie", comments = "kommentare", editing = "arbeit", edited = "bearbeitet", online
    var label: String {
        switch self {
        case .all: "Alle"
        case .pipeline: "Pipeline"
        case .gallery: "Galerie"
        case .comments: "Offen"
        case .editing: "In Bearbeitung"
        case .edited: "Bearbeitet"
        case .online: "Online"
        }
    }
    var symbol: String {
        switch self {
        case .all: "link"
        case .pipeline: LinkKind.pipeline.symbol
        case .gallery: LinkKind.gallery.symbol
        case .comments: "text.bubble"
        case .editing: "hourglass"
        case .edited: "pencil"
        case .online: "checkmark.circle"
        }
    }
    func matches(_ p: Project) -> Bool {
        switch self {
        case .all: true
        case .pipeline: p.isPipeline
        case .gallery: !p.isPipeline
        case .comments: p.openCount > 0
        case .editing: [.untouched, .editing].contains(p.stage)
        case .edited: p.stage == .edited
        case .online: p.stage == .online
        }
    }
}

enum LinkSort: String, CaseIterable {
    case activity = "aktiv", newest = "neu", name = "name"
    var label: String {
        switch self {
        case .activity: "Letzte Aktivität"
        case .newest: "Zuletzt angelegt"
        case .name: "Name"
        }
    }
    var symbol: String {
        switch self {
        case .activity: "clock"
        case .newest: "sparkles"
        case .name: "textformat"
        }
    }
}

/// Alles, was das Admin Dashboard kann, für die App: Übersicht laden, Filter, Aktionen. Ein Speicher für die ganze App
/// (wie TaskStore in der TESS App).
@MainActor
@Observable
final class Store {
    static let shared = Store()

    var me: Me?
    var signedIn: Bool
    var overview: Overview?
    var loadError: String?
    /// Wartungsarbeiten (seit 10.12.2026): Text vom Server, solange man nicht rein darf. Die App fragt weiter alle 30 s nach
    var maintenance: String?
    /// Offener Platzhalter (eigenes Fenster statt Player: großes StageView Zeichen, Titel, Status, Posting)
    var placeholder: PlaceholderRequest?
    var notice: Notice?
    /// Offenes Teilen Fenster (wie auf der Videoseite), im Player oder über der Navigation
    var share: ShareRequest?
    /// Offener Player (über allem, wächst aus dem angetippten Vorschaubild)
    var playing: PlayerRequest?
    /// Wohin die Navigation springen soll (Link von außen), MainView übernimmt es
    var jump: [Route]?
    /// Ansicht, in der die Kundenansicht aufgehen soll (Link /<code>/kalender, /liste, /raster, seit 14.12.2026 wie im Web)
    var wantedView: (key: String, view: String)?
    /// Fenster „Im Drive öffnen“, wenn ein Link mehrere Ordner hat
    var driveFolders: DriveFoldersRequest?
    private var driveFolderCache: [String: [DriveFolder]] = [:]
    /// Link von außen, der wartet, bis die Übersicht geladen ist (oder bis zur Anmeldung)
    private var pendingLink: URL?

    var filter: LinkFilter { didSet { UserDefaults.standard.set(filter.rawValue, forKey: "sv.ansicht") } }
    var sort: LinkSort { didSet { UserDefaults.standard.set(sort.rawValue, forKey: "sv.sortierung") } }
    var customerID: String?
    var search = ""
    var dismissedJobs: [String] { didSet { UserDefaults.standard.set(Array(dismissedJobs.suffix(200)), forKey: "sv.meldungen.weg") } }

    private var poller: Task<Void, Never>?
    private var noticeTimer: Task<Void, Never>?
    /// In der App gestartete Drive Abgleiche: ist einer fertig, sagt ein Hinweis, was passiert ist
    private var watchedJobs: Set<String> = []
    private var busyKeys: Set<String> = []

    private init() {
        let d = UserDefaults.standard
        // Beim Start immer alle Links (Review 22.11.2026: gestern „Fertig“ gewählt, heute die neuen Links nicht oben)
        filter = .all
        sort = LinkSort(rawValue: d.string(forKey: "sv.sortierung") ?? "") ?? .activity
        dismissedJobs = d.stringArray(forKey: "sv.meldungen.weg") ?? []
        #if DEBUG
        if Demo.isOn { dismissedJobs = [] }  // Vorführung startet immer mit allen Meldungen
        #endif
        if let zugang = d.string(forKey: "sv.zugang"), let name = d.string(forKey: "sv.name") { me = Me(zugang: zugang, name: name) }
        signedIn = Keychain.token != nil
        #if DEBUG
        if Demo.isOn { signedIn = !Demo.showsLogin; overview = Demo.overview; me = Demo.overview.me }
        #endif
    }

    // MARK: Anmelden

    func signIn(_ access: Access, password: String) async -> String? {
        #if DEBUG
        if Demo.isOn {
            try? await Task.sleep(for: .milliseconds(500))
            if password != "demo" { return "Passwort falsch." }
            me = Me(zugang: access.rawValue, name: access.person); signedIn = true; overview = Demo.overview
            return nil
        }
        #endif
        do {
            let who = try await API.signIn(access, password: password)
            remember(who)
            signedIn = true
            Push.start()
            await refresh()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func signOut() async {
        stopPolling()
        #if DEBUG
        if Demo.isOn { signedIn = false; return }
        #endif
        await Push.stop()
        await API.signOut()
        signedIn = false
        overview = nil
        customerID = nil
    }

    private func remember(_ who: Me) {
        me = who
        UserDefaults.standard.set(who.zugang, forKey: "sv.zugang")
        UserDefaults.standard.set(who.name, forKey: "sv.name")
    }

    // MARK: Laden

    /// Übersicht holen. Ohne gültige Sitzung zurück zur Anmeldung.
    func refresh(quiet: Bool = true) async {
        #if DEBUG
        if Demo.isOn { return }
        #endif
        guard signedIn else { return }
        do {
            let stamp = notifyStamp
            var fresh: Overview = try await API.get("admin/uebersicht")
            // Währenddessen Mitteilungen umgeschaltet oder noch am Speichern: der lokale Stand gilt, die Antwort ist schon alt
            if notifyPending > 0 || stamp != notifyStamp, let now = overview { fresh.keepNotify(from: now) }
            // Kategorien, die gerade gespeichert werden, nicht mit dem alten Stand vom Server überschreiben
            for (key, local) in categoryHold {
                if let i = fresh.projects.firstIndex(where: { $0.key == key }) { fresh.projects[i].apply(local) }
            }
            withAnimation(.easeOut(duration: 0.25)) { overview = fresh; maintenance = nil }
            if let who = fresh.me, who != me { remember(who) }
            loadError = nil
            for job in fresh.jobs where watchedJobs.contains(job.id) && !job.running {
                watchedJobs.remove(job.id)
                dismissedJobs.append(job.id)  // der Hinweis reicht, oben keine Meldung mehr
                if job.kind == "version" {
                    if job.ok { show("Neue Version ist da", symbol: "square.stack.3d.up") }
                    else { show("Neue Version hat nicht geklappt: " + (job.error ?? "unbekannter Fehler"), error: true) }
                    if let code = job.code { Task { await ClientLayouts.shared.load(code) } }
                } else if job.ok { show(job.readable, symbol: "arrow.triangle.2.circlepath") }
                else { show("Drive Abgleich hat nicht geklappt: " + (job.error ?? "unbekannter Fehler"), error: true) }
            }
            if let id = customerID, !fresh.customers.contains(where: { $0.id == id }) { customerID = nil }
            if let link = pendingLink { pendingLink = nil; open(link) }
        } catch APIError.signedOut {
            Keychain.token = nil
            signedIn = false
            overview = nil
        } catch APIError.maintenance(let text) {
            withAnimation(.easeOut(duration: 0.3)) { maintenance = text }
        } catch {
            loadError = error.localizedDescription
            if !quiet { show(error.localizedDescription, error: true) }
        }
    }

    /// Läuft ein Auftrag, alle 4 s nachsehen, sonst alle 30 s (wie das Dashboard), nur solange die App offen ist
    func startPolling() {
        poller?.cancel()
        poller = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let running = self.overview?.jobs.contains(where: \.running) ?? false
                try? await Task.sleep(for: .seconds(running ? 4 : 30))
            }
        }
    }

    func stopPolling() {
        poller?.cancel()
        poller = nil
    }

    // MARK: Links von außen (videos.stagecraft.media und stageview://)

    /// Öffnet einen StageView Link in der App (Ole, 22.11.2026: „StageView Web und System mit der iOS App verknüpfen“):
    /// /admin → Startseite, /<code> → Kundenansicht wie im Web (Ole, 22.11.2026: „erst mal in den normalen Client öffnen, nicht
    /// in die Admin Ansicht“), /<code>/<nr>?t=42 → Player an der Stelle über der Kundenansicht. Gleiche Form mit stageview://
    /// (stageview://abc123/2?t=42). Vor der Anmeldung oder solange die Übersicht noch lädt, wartet der Link.
    func open(_ url: URL) {
        let parts = (url.scheme == "stageview" ? [url.host ?? ""] + url.pathComponents : url.pathComponents)
            .filter { !$0.isEmpty && $0 != "/" }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let time = query.first { $0.name == "t" }?.value.flatMap(Double.init)
        // ?k=<id>: von einer Mitteilung, der Player öffnet mit dem Kommentar
        let comment = query.first { $0.name == "k" }?.value.flatMap(Int.init)
        guard signedIn, overview != nil else { pendingLink = url; return }
        playing = nil
        guard let first = parts.first, first != "admin" else { jump = []; return }
        // Kalenderlink eines Kunden (seit 14.12.2026): öffnet sich nie in der App (Ole), immer im Browser. Die App Link Liste lässt
        // /kalender/* aus, kommt er trotzdem an (z.B. als stageview://), geht er in Safari weiter
        if first == "kalender" {
            if let web = URL(string: "https://videos.stagecraft.media" + url.path) { UIApplication.shared.open(web, options: [.universalLinksOnly: false]) }
            return
        }
        // Alte Form /<slug>-<code> leitet der Server um, hier reicht der Code am Ende
        let code = String(first.split(separator: "-").last ?? Substring(first))
        guard let project = project(code: code) else {
            show("Diesen Link gibt es nicht (mehr) oder er ist noch nicht in der Übersicht.", error: true)
            return
        }
        // /<code>/kalender, /liste, /raster: die Ansicht steht in der Adresse (Web seit 13.12.2026)
        if parts.count == 2, ["kalender", "liste", "raster"].contains(parts[1]) { wantedView = (project.key, parts[1]) }
        jump = [.client(project.key)]
        if parts.count > 1, let nr = Int(parts[1]), let video = project.shownVideos.first(where: { $0.nr == nr }) {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                play(project, video, at: time, source: nil, comment: comment)
            }
        }
    }

    /// Ist das ein Link, den die App selbst öffnet? (videos.stagecraft.media außer /api und Dateien, oder stageview://)
    static func isStageViewLink(_ url: URL) -> Bool {
        if url.scheme == "stageview" { return true }
        guard url.host?.lowercased() == "videos.stagecraft.media", let first = url.pathComponents.dropFirst().first else { return false }
        if first == "admin" { return true }
        let code = first.split(separator: "-").last.map(String.init) ?? first
        return code.count == 6 && code.allSatisfy { $0.isLetter || $0.isNumber } && !first.contains(".")
    }

    /// Eingefügter Text mit einem StageView Link (zum Beispiel in der Suche): öffnet ihn und sagt ja. Wie die Adresszeile im Browser.
    @discardableResult
    func openLink(in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().contains("videos.stagecraft.media/") || trimmed.hasPrefix("stageview://") else { return false }
        let start = trimmed.range(of: "stageview://") ?? trimmed.range(of: "https://videos.stagecraft.media/", options: .caseInsensitive)
            ?? trimmed.range(of: "videos.stagecraft.media/", options: .caseInsensitive)
        guard let start else { return false }
        var link = String(trimmed[start.lowerBound...]).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        if !link.contains("://") { link = "https://" + link }
        guard let url = URL(string: link), Self.isStageViewLink(url) else { return false }
        open(url)
        return true
    }

    // MARK: Ansicht

    var projects: [Project] { overview?.projects ?? [] }
    var customers: [Customer] { overview?.customers ?? [] }
    var customer: Customer? { customerID.flatMap { id in customers.first { $0.id == id } } }

    func project(_ key: String) -> Project? { projects.first { $0.key == key } }
    func project(code: String) -> Project? { projects.first { $0.code == code } }

    /// Kunde und Ansicht filtern zusammen, die Suche geht über Titel, Kunde, Firma und Code
    var visibleProjects: [Project] {
        let term = search.trimmingCharacters(in: .whitespaces).lowercased()
        let chosen = customer
        let list = projects.filter { p in
            (chosen.map { $0.owns(p) } ?? true) && filter.matches(p)
                && (term.isEmpty || [p.title, p.customer, p.company, p.code ?? "", p.key].contains { $0.lowercased().contains(term) })
        }
        switch sort {
        case .name:
            return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .newest:
            return list.sorted { ($0.created ?? "") > ($1.created ?? "") }
        case .activity:
            return list.sorted {
                let a = $0.lastActivity ?? $0.created ?? "", b = $1.lastActivity ?? $1.created ?? ""
                return a != b ? a > b : $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }

    /// Für den Kunden gefilterte Links ohne Ansicht und Suche (Zahlen auf dem Schalter)
    private var customerProjects: [Project] { customer.map { c in projects.filter { c.owns($0) } } ?? projects }

    var filterBadges: [String: Int] {
        let list = customerProjects
        return [LinkFilter.comments.rawValue: list.reduce(0) { $0 + $1.openCount }]
    }

    /// „12 Links · 48 Videos“
    var summary: String {
        let list = visibleProjects
        let videos = list.flatMap(\.shownVideos).filter { !$0.placeholder }
        return [customer?.company ?? "", Plural.count(list.count, "Link", "Links"), Plural.count(videos.count, "Video", "Videos")]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func links(of customer: Customer) -> Int { projects.filter { customer.owns($0) }.count }

    /// Meldungen oben: laufende immer, fertige der letzten 24 Stunden, bis man sie wegwischt
    var visibleJobs: [Job] {
        // 24 Stunden wie der Server (seit 22.11.2026, Meldungen wie bei iOS: bleiben, bis man sie wegwischt)
        let limit = Date.now.addingTimeInterval(-24 * 3600)
        return (overview?.jobs ?? []).filter { job in
            job.kind != "vorbereiten"
                && (job.running || ((When.date(job.start) ?? .distantPast) > limit && !dismissedJobs.contains(job.id)))
        }
    }

    func runningJobs(for code: String?) -> [Job] {
        guard let code else { return [] }
        return (overview?.jobs ?? []).filter { $0.running && $0.code == code }
    }

    func dismiss(_ job: Job) { dismissedJobs.append(job.id) }
    func dismissFinishedJobs() { dismissedJobs.append(contentsOf: visibleJobs.filter { !$0.running }.map(\.id)) }

    // MARK: Hinweise

    func show(_ title: String, symbol: String = "checkmark.circle.fill", error: Bool = false) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
            notice = Notice(title: title, symbol: error ? "exclamationmark.triangle.fill" : symbol, isError: error)
        }
        if error { Haptics.error() }
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(error ? 3.6 : 2.4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { self?.notice = nil }
        }
    }

    // MARK: Aktionen (gleiche Wege wie das Dashboard, alles über den Befehl stageview auf dem Server)

    /// Führt eine Aktion aus, zeigt den Fehler als Hinweis und lädt danach neu. Gibt true zurück, wenn es geklappt hat.
    @discardableResult
    func run(_ key: String, done: String? = nil, _ action: () async throws -> Void) async -> Bool {
        guard !busyKeys.contains(key) else { return false }
        busyKeys.insert(key)
        defer { busyKeys.remove(key) }
        do {
            #if DEBUG
            if Demo.isOn {
                try? await Task.sleep(for: .milliseconds(400))
                if let done { show(done) }
                return true
            }
            #endif
            try await action()
            if let done { show(done) }
            await refresh()
            return true
        } catch APIError.signedOut {
            Keychain.token = nil; signedIn = false
            return false
        } catch APIError.maintenance(let text) {
            withAnimation(.easeOut(duration: 0.3)) { maintenance = text }
            return false
        } catch {
            show(error.localizedDescription, error: true)
            return false
        }
    }

    func isBusy(_ key: String) -> Bool { busyKeys.contains(key) }

    // MARK: Kategorien (Web seit 01.12.2026, App seit 01.12.2026 abends)

    /// Lokaler Stand der Kategorien pro Link, solange das Speichern läuft
    private var categoryHold: [String: CategoryPlan] = [:]
    private var categorySaving: [String: Int] = [:]

    /// Kategorien eines Links setzen: sofort sichtbar (Verwalten Seite und Kundenansicht), gespeichert im Hintergrund nacheinander,
    /// der letzte Stand gewinnt (Ole: „die Reaktion ist gefühlt 2 Sekunden, bitte deutlich schneller“). Bei einem Fehler Hinweis und
    /// der Stand vom Server
    func setCategories(_ project: Project, _ plan: CategoryPlan, done: String? = nil) {
        guard let code = project.code else { return }
        if var o = overview, let i = o.projects.firstIndex(where: { $0.key == project.key }) {
            o.projects[i].apply(plan)
            withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { overview = o }
        }
        let ids = Dictionary(project.videos.map { ($0.nr, $0.id) }, uniquingKeysWith: { a, _ in a })
        var groupOf: [String: String] = [:]
        for g in plan.groups { for nr in g.videos { if let id = ids[nr] { groupOf[id] = g.name } } }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) {
            ClientLayouts.shared.apply(code, groups: plan.groups.map(\.name), groupOf: groupOf)
        }
        if let done { show(done, symbol: "folder") }
        categoryHold[project.key] = plan
        categorySaving[project.key, default: 0] += 1
        ClientLayouts.shared.holding.insert(code)
        let previous = categoryChain
        categoryChain = Task {
            await previous?.value
            var failed: String?
            #if DEBUG
            if Demo.isOn { try? await Task.sleep(for: .milliseconds(300)) } else { failed = await self.sendCategories(code, plan) }
            #else
            failed = await self.sendCategories(code, plan)
            #endif
            self.categorySaving[project.key, default: 1] -= 1
            guard self.categorySaving[project.key] == 0 else { return }
            self.categoryHold[project.key] = nil
            ClientLayouts.shared.holding.remove(code)
            if let failed { self.show("Kategorien nicht gespeichert: " + failed, error: true) }
            #if DEBUG
            if Demo.isOn { return }
            #endif
            await self.refresh()
            await ClientLayouts.shared.load(code)
        }
    }

    private var categoryChain: Task<Void, Never>?

    private func sendCategories(_ code: String, _ plan: CategoryPlan) async -> String? {
        do {
            try await API.post("admin/projekt/\(code)/kategorien", ["gruppen": plan.groups.map { ["name": $0.name, "videos": $0.videos] }])
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func saveProject(_ project: Project, fields: [String: Any]) async -> Bool {
        guard let code = project.code, !fields.isEmpty else { return true }
        return await run("projekt-\(code)", done: "Gespeichert, die Seite ist aktualisiert") {
            try await API.post("admin/projekt/\(code)", fields)
        }
    }

    func renameVideo(_ project: Project, _ video: Video, to title: String) async -> Bool {
        guard let code = project.code else { return false }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != video.title else { return true }
        return await run("titel-\(code)-\(video.nr)", done: "Titel gespeichert") {
            try await API.post("admin/projekt/\(code)/video/\(video.nr)", ["titel": clean])
        }
    }

    func removeVideo(_ project: Project, _ video: Video) async -> Bool {
        guard let code = project.code else { return false }
        return await run("entfernen-\(code)-\(video.nr)", done: video.placeholder ? "Platzhalter gelöscht" : "Von der Seite genommen") {
            try await API.post("admin/projekt/\(code)/video/\(video.nr)/entfernen")
        }
    }

    // MARK: Pipeline Link (seit 10.12.2026): Art, Platzhalter, Posting Datum, neue Versionen

    /// Ein Video oder Platzhalter in der Übersicht sofort ändern (bevor der Server fertig ist)
    private func patchVideo(_ project: Project, _ video: Video, _ change: (inout Video) -> Void) {
        guard var o = overview, let i = o.projects.firstIndex(where: { $0.key == project.key }),
              let v = o.projects[i].videos.firstIndex(where: { $0.id == video.id }) else { return }
        change(&o.projects[i].videos[v])
        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { overview = o }
    }

    /// Art wechseln (Ole: „löscht nie etwas“), sofort wirksam wie der große Schalter im Dashboard
    func setKind(_ project: Project, _ kind: LinkKind) async {
        guard let code = project.code, project.kind != kind else { return }
        if var o = overview, let i = o.projects.firstIndex(where: { $0.key == project.key }) {
            o.projects[i].kind = kind
            withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { overview = o }
        }
        let ok = await run("art-\(code)", done: kind == .pipeline ? "Ist jetzt ein Pipeline Link" : "Ist jetzt ein Galerie Link") {
            try await API.post("admin/projekt/\(code)", ["art": kind.rawValue])
        }
        if !ok { await refresh() }
        await ClientLayouts.shared.load(code)
    }

    /// Online aus Metricool an oder aus (seit 12.12.2026, Schalter im Reiter Einstellungen wie im Dashboard). An weckt auch einen
    /// ruhenden Link wieder auf
    func setOnlineAuto(_ project: Project, _ on: Bool) async {
        guard let code = project.code, project.onlineAuto != on else { return }
        if var o = overview, let i = o.projects.firstIndex(where: { $0.key == project.key }) {
            o.projects[i].onlineAuto = on
            if on { o.projects[i].onlineRest = nil }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { overview = o }
        }
        _ = await run("online-auto-\(code)", done: on ? "Online aus Metricool ist an" : "Online aus Metricool ist aus") {
            try await API.post("admin/projekt/\(code)", ["online_auto": on])
        }
        await refresh()
    }

    /// Content Kalender im Link an oder aus (seit 13.12.2026, Standard aus): die Kalender Ansicht zeigt dann den ganzen Plan des Kunden
    func setCalendar(_ project: Project, _ on: Bool) async {
        guard let code = project.code, project.calendar != on else { return }
        if var o = overview, let i = o.projects.firstIndex(where: { $0.key == project.key }) {
            o.projects[i].calendar = on
            withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { overview = o }
        }
        _ = await run("kalender-\(code)", done: on ? "Content Kalender im Link ist an" : "Content Kalender im Link ist aus") {
            try await API.post("admin/projekt/\(code)", ["kalender": on])
        }
        await refresh()
    }

    /// Neue Pipeline Links eines Kunden mit Content Kalender (seit 14.12.2026, Zahnrad beim Kunden im Dashboard)
    func setCalendarDefault(_ customer: Customer, _ on: Bool) async {
        guard customer.calendarDefault != on else { return }
        if var o = overview, let i = o.customers.firstIndex(where: { $0.id == customer.id }) {
            o.customers[i].calendarDefault = on
            withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { overview = o }
        }
        _ = await run("kalender-standard-\(customer.id)",
                      done: on ? "Neue Pipeline Links bekommen den Content Kalender" : "Neue Pipeline Links starten ohne Content Kalender") {
            try await API.post("admin/kunden/\(customer.id)", ["kalender_standard": on])
        }
        await refresh()
    }

    // MARK: Mitteilungen (Ole, 16.12.2026)
    // Beim Kunden, im Link und auf der Seite Mitteilungen sind es dieselben Daten: wer gewählt ist, steht beim Kunden, ein Link kann
    // abweichen, dazu hat jeder zwei eigene Schalter. Sofort sichtbar, gespeichert nacheinander, am Ende gilt der Stand vom Server

    private var notifyPending = 0
    private var notifyStamp = 0
    private var notifyChain: Task<Void, Never>?

    var people: [NotifyPerson] { overview?.people ?? [] }

    func customer(of project: Project) -> Customer? { customers.first { $0.owns(project) } }

    func notified(_ project: Project) -> [String] { project.notified ?? customer(of: project)?.notified ?? [] }

    private func ordered(_ list: [String], _ person: String, _ on: Bool) -> [String] {
        people.map(\.id).filter { $0 == person ? on : list.contains($0) }
    }

    func setNotified(_ customer: Customer, _ person: String, _ on: Bool) {
        guard let i = overview?.customers.firstIndex(where: { $0.id == customer.id }), let list = overview?.customers[i].notified else { return }
        let new = ordered(list, person, on)
        saveNotify("admin/kunden/\(customer.id)/mitteilungen", ["zugang": person, "an": on]) { $0.customers[i].notified = new }
    }

    /// Nur für diesen Link. Entspricht er danach wieder dem Kunden, ist es keine Ausnahme mehr
    func setNotified(_ project: Project, _ person: String, _ on: Bool) {
        guard let code = project.code, let i = overview?.projects.firstIndex(where: { $0.key == project.key }), let now = overview?.projects[i] else { return }
        let new = ordered(notified(now), person, on), same = new == ordered(customer(of: now)?.notified ?? [], "", false)
        saveNotify("admin/projekt/\(code)/mitteilungen", ["zugang": person, "an": on]) { $0.projects[i].notified = same ? nil : new }
    }

    func resetNotified(_ project: Project) {
        guard let code = project.code, let i = overview?.projects.firstIndex(where: { $0.key == project.key }) else { return }
        saveNotify("admin/projekt/\(code)/mitteilungen", ["zuruecksetzen": true]) { $0.projects[i].notified = nil }
    }

    func setNotifySwitch(clients: Bool? = nil, team: Bool? = nil) {
        guard var mine = overview?.notify else { return }
        var body: [String: Any] = [:]
        if let clients { mine.kunden = clients; body["kunden"] = clients }
        if let team { mine.team = team; body["team"] = team }
        let who = me?.zugang
        saveNotify("admin/mitteilungen", body) { o in
            o.notify = mine
            if let j = o.people.firstIndex(where: { $0.id == who }) { o.people[j].fromClients = mine.kunden; o.people[j].fromTeam = mine.team }
        }
    }

    private func saveNotify(_ path: String, _ body: [String: Any], _ change: (inout Overview) -> Void) {
        guard var o = overview else { return }
        change(&o)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { overview = o }
        #if DEBUG
        if Demo.isOn { return }
        #endif
        notifyPending += 1
        notifyStamp += 1
        let before = notifyChain
        notifyChain = Task { [weak self] in
            await before?.value
            guard let self else { return }
            do { try await API.post(path, body) } catch {
                show(error.localizedDescription, error: true)
            }
            notifyPending -= 1
            guard notifyPending == 0 else { return }
            notifyStamp += 1
            // Zum Abgleich den Stand vom Server holen, nach einem Fehler springt die Anzeige damit zurück
            await refresh()
        }
    }

    /// Passwort des Kunden für den Kalender (= Stage Reply Passwort), nur Ole und Jonas, jedes Anzeigen steht im Reply Protokoll
    func customerPassword(_ id: String) async throws -> CustomerPassword {
        try await API.post("admin/kunden/\(id)/passwort")
    }

    /// „Online prüfen“: sieht sofort in Metricool nach, setzt Gepostetes auf Online und übernimmt Posting Daten (dauert wenige Sekunden)
    func checkOnline(_ project: Project) async {
        guard let code = project.code else { return }
        let key = "online-\(code)"
        guard !busyKeys.contains(key) else { return }
        busyKeys.insert(key)
        defer { busyKeys.remove(key) }
        #if DEBUG
        if Demo.isOn {
            try? await Task.sleep(for: .milliseconds(900))
            show("1 Video jetzt online · 1 Posting Datum übernommen")
            return
        }
        #endif
        do {
            let result: OnlineResult = try await API.post("admin/projekt/\(code)/online", [:])
            show(result.summary, error: !result.missing.isEmpty)
            if result.set > 0 || result.posting > 0 { Haptics.sent() }
            await refresh()
            await ClientLayouts.shared.load(code)
        } catch {
            show(error.localizedDescription, error: true)
        }
    }

    func isCheckingOnline(_ project: Project) -> Bool { project.code.map { busyKeys.contains("online-\($0)") } ?? false }

    /// Platzhalter dazu, eine Zeile = ein Platzhalter (POST admin/projekt/<code>/platzhalter)
    func addPlaceholders(_ project: Project, titles: [String], group: String? = nil) async -> Bool {
        guard let code = project.code else { return false }
        let clean = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }.map { String($0.prefix(120)) }
        guard !clean.isEmpty else { return false }
        var body: [String: Any] = ["titel": clean]
        if let group, !group.isEmpty { body["gruppe"] = group }
        return await run("platzhalter-\(code)", done: clean.count == 1 ? "Platzhalter ist auf der Seite" : "\(clean.count) Platzhalter sind auf der Seite") {
            try await API.post("admin/projekt/\(code)/platzhalter", body)
        }
    }

    /// Posting Datum setzen oder entfernen: „2026-12-14“ oder „2026-12-14T17:00“, nil = weg
    func setPosting(_ project: Project, _ video: Video, _ value: String?) async {
        guard let code = project.code else { return }
        patchVideo(project, video) { $0.posting = value }
        let ok = await run("posting-\(code)-\(video.nr)", done: value == nil ? "Posting Datum entfernt" : "Posting \(PostingDay.long(value) ?? "gespeichert")") {
            try await API.post("admin/projekt/\(code)/video/\(video.nr)", ["posting": value ?? NSNull()])
        }
        if !ok { await refresh() }
        await ClientLayouts.shared.load(code)
    }

    /// Neue Version aus dem Drive auf denselben Platz (seit 10.12.2026, Ole: „drei Punkte, neue Version hochladen, Link einfügen,
    /// als V2 auf demselben Platz“). Läuft als Auftrag, ist er fertig, kommt ein Hinweis
    func uploadVersion(_ project: Project, _ video: Video, source: String) async -> Bool {
        guard let code = project.code else { return false }
        let q = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.contains("drive.google.com") || q.wholeMatch(of: /[A-Za-z0-9_-]{20,}/) != nil else {
            show("Das sieht nicht nach einem Drive Link zur Videodatei aus", error: true)
            return false
        }
        Haptics.sent()
        return await run("version-\(code)-\(video.nr)", done: "Neue Version wird eingesetzt, bis Mux fertig ist läuft die bisherige") {
            let ref: JobRef = try await API.post("admin/projekt/\(code)/video/\(video.nr)/version", ["quelle": q])
            watchedJobs.insert(ref.id)
        }
    }

    func isUploadingVersion(_ project: Project, _ video: Video) -> Bool {
        (overview?.jobs ?? []).contains { $0.running && $0.code == project.code && $0.kind == "version" && $0.title.hasSuffix("Video \(video.nr)") }
    }

    /// Alle offenen Kommentare eines Links auf einmal abhaken (Ole, 23.11.2026), ein Schritt auf dem Server
    /// (`POST /api/<code>/kommentare/alle-erledigt`). Neue Kommentare kommen danach wieder offen dazu
    func markAllDone(_ project: Project) async {
        guard let code = project.code else { return }
        #if DEBUG
        if Demo.isOn {
            if var o = overview, let i = o.projects.firstIndex(where: { $0.key == project.key }) {
                o.projects[i].openComments = []
                for v in o.projects[i].videos.indices { o.projects[i].videos[v].open = 0 }
                overview = o
            }
            show("Alle Kommentare erledigt")
            return
        }
        #endif
        struct Answer: Decodable { var erledigt: Int }
        do {
            let answer: Answer = try await API.post("\(code)/kommentare/alle-erledigt", ["name": me?.name ?? ""])
            show(answer.erledigt == 1 ? "1 Kommentar erledigt" : "\(answer.erledigt) Kommentare erledigt")
            await refresh()
        } catch {
            show(error.localizedDescription, error: true)
        }
    }

    func deleteLink(_ project: Project) async -> Bool {
        guard let code = project.code else { return false }
        if !runningJobs(for: code).isEmpty {
            show("Für diesen Link läuft gerade noch ein Auftrag. Lösch ihn, wenn der fertig ist.", error: true)
            return false
        }
        return await run("loeschen-\(code)", done: "Link gelöscht") {
            try await API.post("admin/projekt/\(code)/loeschen")
        }
    }

    func addVideos(_ project: Project, sources: String, title: String) async -> Bool {
        guard let code = project.code else { return false }
        var body: [String: Any] = ["quellen": sources]
        if !title.trimmingCharacters(in: .whitespaces).isEmpty { body["titel"] = title }
        return await run("dazu-\(code)", done: "Läuft, Mux braucht ein paar Minuten") {
            let _: JobRef = try await API.post("admin/projekt/\(code)/dazu", body)
        }
    }

    /// Knopf „Drive abgleichen“ (Ole, 22.11.2026): neue Videos aus dem Ordner dazu, nicht mehr vorhandene raus.
    /// Das Rausnehmen macht der Server sowieso alle 5 Minuten, der Knopf holt zusätzlich Neues.
    func syncDrive(_ project: Project) async -> Bool {
        guard let code = project.code else { return false }
        if runningJobs(for: code).contains(where: { $0.kind == "drive" }) { return true }
        Haptics.sent()
        let ok = await run("drive-\(code)") {
            let ref: JobRef = try await API.post("admin/projekt/\(code)/drive", [String: Any]())
            watchedJobs.insert(ref.id)  // vor dem Neuladen, sonst geht ein ganz schneller Abgleich ohne Hinweis durch
        }
        #if DEBUG
        if Demo.isOn, ok { show("Keine neuen Videos im Ordner, alles aktuell", symbol: "arrow.triangle.2.circlepath") }
        #endif
        return ok
    }

    /// Im Drive öffnen (Ole, 01.12.2026, wie im Web): ein Ordner geht direkt auf (Drive App, sonst Safari), mehrere zeigen ein Fenster
    func openDrive(_ project: Project) async {
        guard let code = project.code else { return }
        Haptics.select()
        var folders = driveFolderCache[code]
        if folders == nil {
            #if DEBUG
            if Demo.isOn {
                folders = [DriveFolder(id: "a", name: "Reels", parent: "EXPORT", url: URL(string: "https://drive.google.com/drive/folders/a"), videos: 4),
                           DriveFolder(id: "b", name: "YouTube", parent: "EXPORT", url: URL(string: "https://drive.google.com/drive/folders/b"), videos: 1)]
            }
            #endif
            if folders == nil {
                do { folders = (try await API.get("admin/projekt/\(code)/drive-ordner", as: DriveFolderList.self)).ordner }
                catch { show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", error: true); return }
            }
            driveFolderCache[code] = folders
        }
        guard let folders, !folders.isEmpty else { return show("Zu diesem Link ist kein Drive Ordner bekannt", symbol: "folder") }
        if folders.count == 1, let url = folders[0].url { await UIApplication.shared.open(url); return }
        driveFolders = DriveFoldersRequest(title: project.title, folders: folders)
    }

    func isSyncingDrive(_ project: Project) -> Bool {
        isBusy("drive-\(project.code ?? "")") || runningJobs(for: project.code).contains { $0.kind == "drive" }
    }

    struct JobRef: Decodable { var id: String }
    struct NewCustomerRef: Decodable { var id: String? }

    func newCustomer(name: String, company: String) async -> String? {
        var created: String?
        let ok = await run("kunde-neu", done: "Kunde angelegt") {
            let r: NewCustomerRef = try await API.post("admin/kunden", ["name": name, "firma": company])
            created = r.id
        }
        #if DEBUG
        if Demo.isOn, ok { return "demo-\(name.lowercased())" }
        #endif
        return ok ? created : nil
    }

    func editCustomer(_ customer: Customer, name: String, company: String) async -> Bool {
        await run("kunde-\(customer.id)", done: "Kunde gespeichert") {
            try await API.post("admin/kunden/\(customer.id)", ["name": name, "firma": company])
        }
    }

    func deleteCustomer(_ customer: Customer) async -> Bool {
        let n = links(of: customer)
        if n > 0 {
            show("\(customer.name) hat noch \(Plural.count(n, "Link", "Links")). Erst einem anderen Kunden zuteilen, dann löschen.", error: true)
            return false
        }
        let ok = await run("kunde-weg-\(customer.id)", done: "Kunde gelöscht") {
            try await API.post("admin/kunden/\(customer.id)/loeschen")
        }
        if ok, customerID == customer.id { customerID = nil }
        return ok
    }
}

/// Internet da oder nicht (wie Connection in der TESS App)
@MainActor
@Observable
final class Connection {
    static let shared = Connection()
    var online = true
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            Task { @MainActor in
                let now = path.status == .satisfied
                if now != Connection.shared.online { withAnimation(.easeOut(duration: 0.3)) { Connection.shared.online = now } }
                if now { await Store.shared.refresh() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "verbindung"))
    }
}
