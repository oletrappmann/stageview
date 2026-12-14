import Foundation
import SwiftUI

// Content Kalender im Pipeline Link (Web seit 13.12.2026, App seit 14.12.2026, Ole: „die neuen Sachen im Web in die iOS App“).
// Derselbe Plan wie der Content Kalender im Kundendashboard: ganzer Plan des Kunden (Posts aus Metricool, Entwürfe aus allen
// Pipeline Links), Daten und Aktionen vom StageBoard über videos.stagecraft.media/kalender/<code>/ (nginx reicht weiter). Die App
// baut die Handy Ansicht des Webs nach (projekt.html, ckHandyHtml, ckhFensterHtml), kein eigener Kalender, keine eigene Datenbank.
// Nur in Pipeline Links mit eingeschaltetem Schalter (`kalender` in der Übersicht).

/// Ein Eintrag im Kalender (wie ein Eintrag aus api/kalender)
struct CalEntry: Decodable, Identifiable, Hashable {
    struct Network: Decodable, Hashable {
        var net: String
        var url: URL?
        enum CodingKeys: String, CodingKey { case netz, url }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            net = c.lenient(.netz, "")
            url = (c.lenient(.url) as String?).flatMap(URL.init(string:))
        }
    }
    /// Was beim Verschieben mitwandert: Wiederholungen (zählen am Tag mit) und Test Reels (still)
    struct Link: Decodable, Hashable {
        var kind: String
        var when: String
        enum CodingKeys: String, CodingKey { case art, wann }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = c.lenient(.art, "")
            when = c.lenient(.wann, "")
        }
    }

    var id: String
    /// „2026-12-15T17:00“ in Berliner Zeit, ohne Termin nil
    var when: String?
    var day: String?
    var time: String?
    /// online, geplant, entwurf, laeuft
    var status: String
    var movable: Bool
    var reason: String
    var title: String
    var caption: String
    var networks: [Network]
    var image: String?
    var stageview: URL?
    var video: String?
    var repeats: Bool
    var chain: [Link]
    var placeholder: Bool
    var svStatus: String?
    var linkTitle: String?

    enum CodingKeys: String, CodingKey {
        case id, wann, datum, zeit, status, verschiebbar, grund, titel, caption, netze, bild, stageview, video, wiederholung, kette
        case platzhalter, svStatus, linkTitel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .id) { id = s } else { id = String(Int(c.number(.id) ?? 0)) }
        when = c.lenient(.wann)
        day = c.lenient(.datum)
        time = c.lenient(.zeit)
        status = c.lenient(.status, "geplant")
        movable = c.lenient(.verschiebbar, false)
        reason = c.lenient(.grund, "")
        title = c.lenient(.titel, "Video")
        caption = c.lenient(.caption, "")
        networks = c.lenient(.netze, [Lenient<Network>]()).compactMap(\.value)
        image = c.lenient(.bild)
        stageview = (c.lenient(.stageview) as String?).flatMap(URL.init(string:))
        video = c.lenient(.video)
        repeats = c.lenient(.wiederholung, false)
        chain = c.lenient(.kette, [Lenient<Link>]()).compactMap(\.value)
        placeholder = c.lenient(.platzhalter, false)
        svStatus = c.lenient(.svStatus)
        linkTitle = c.lenient(.linkTitel)
    }

    var isOnline: Bool { status == "online" }
    var isDraft: Bool { status == "entwurf" }
    var isGoingOut: Bool { status == "laeuft" }
    var isPlanned: Bool { !isOnline && !isDraft && !isGoingOut }
    /// Termin wählen geht bei geplanten Posts und Entwürfen, solange der Server es erlaubt
    var canMove: Bool { (isPlanned || isDraft) && movable }
    /// Caption bearbeiten nur bei geplanten Posts (Ole 13.12.2026)
    var canEditCaption: Bool { status == "geplant" && movable }
    /// StageView Status eines Entwurfs, sonst ohne Angabe wie im Web: Platzhalter unbearbeitet, Video zur Freigabe
    var reviewStatus: ReviewStatus { ReviewStatus(svStatus, placeholder: placeholder) }
}

struct CalProfile: Decodable, Hashable {
    var name: String
    var handle: String
    var image: String?
    enum CodingKeys: String, CodingKey { case name, handle, bild }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(.name, "")
        handle = c.lenient(.handle, "")
        image = c.lenient(.bild)
    }
}

/// Antwort von api/kalender (auch nach Verschieben und Caption, dann mit ok, text, mit, hinweis, eintrag)
struct CalData: Decodable {
    var today: String
    var now: String
    var live: Bool
    var buffer: Int
    var entries: [CalEntry]
    var undated: [CalEntry]
    var profile: CalProfile?
    /// Gehört zu einem Pipeline Link: dann braucht jede Änderung einmal das Passwort des Kunden
    var hasLink: Bool
    /// Dieses Gerät hat das Passwort schon gegeben (Cookie sbl)
    var allowed: Bool

    enum CodingKeys: String, CodingKey { case heute, jetzt, live, puffer, eintraege, ohneTermin, profil, link, darf }
    private struct LinkInfo: Decodable { var code: String? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let now = CalDay.berlinNow()
        today = c.lenient(.heute, String(now.prefix(10)))
        self.now = c.lenient(.jetzt, now)
        live = c.lenient(.live, true)
        buffer = Int(c.number(.puffer) ?? 15)
        entries = c.lenient(.eintraege, [Lenient<CalEntry>]()).compactMap(\.value).sorted { ($0.when ?? "") < ($1.when ?? "") }
        undated = c.lenient(.ohneTermin, [Lenient<CalEntry>]()).compactMap(\.value)
        profile = c.lenient(.profil)
        hasLink = (c.lenient(.link) as LinkInfo?) != nil
        allowed = c.lenient(.darf, false)
    }

    func entry(_ id: String) -> CalEntry? { entries.first { $0.id == id } ?? undated.first { $0.id == id } }
    func count(on day: String, without: Set<String> = []) -> Int { entries.filter { $0.day == day && !without.contains($0.id) }.count }
}

/// Ergebnis von Verschieben und Caption speichern
struct CalResult {
    var ok: Bool
    var text: String
    var detail: String
    var newID: String?
    var error: String?
    var needsPassword = false
}

/// Tage und Zeiten als Text in Berliner Zeit („2026-12-15“, „2026-12-15T17:00“), gerechnet in UTC wie im Web (ckT, ckPlus), damit
/// nichts über Sommerzeit verrutscht
enum CalDay {
    static let maxPerDay = 3
    static let months = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
    static let weekdays = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
    static let short = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
    static let netNames = ["instagram": "Instagram", "tiktok": "TikTok", "youtube": "YouTube", "facebook": "Facebook", "linkedin": "LinkedIn", "threads": "Threads"]

    private static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    static func date(_ s: String) -> Date {
        let p = s.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
        return utc.date(from: DateComponents(year: p.count > 0 ? p[0] : 2026, month: p.count > 1 ? p[1] : 1, day: p.count > 2 ? p[2] : 1,
                                             hour: p.count > 3 ? p[3] : 0, minute: p.count > 4 ? p[4] : 0)) ?? .now
    }
    static func text(_ d: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return String(format: "%04d-%02d-%02dT%02d:%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1, c.hour ?? 0, c.minute ?? 0)
    }
    static func plus(_ day: String, _ n: Int) -> String { String(text(date(day).addingTimeInterval(Double(n) * 86400)).prefix(10)) }
    static func plusMinutes(_ when: String, _ n: Int) -> String { text(date(when).addingTimeInterval(Double(n) * 60)) }
    /// 0 = Montag
    static func weekday(_ day: String) -> Int { (utc.component(.weekday, from: date(day)) + 5) % 7 }
    static func monday(_ day: String) -> String { plus(day, -weekday(day)) }
    static func dayNumber(_ day: String) -> Int { Int(day.dropFirst(8).prefix(2)) ?? 1 }
    static func monthIndex(_ day: String) -> Int { (Int(day.dropFirst(5).prefix(2)) ?? 1) - 1 }
    static func year(_ day: String) -> Int { Int(day.prefix(4)) ?? 2026 }
    /// „Montag, 15. Dezember“
    static func long(_ day: String) -> String {
        "\(weekdays[utc.component(.weekday, from: date(day)) - 1]), \(dayNumber(day)). \(months[monthIndex(day)])"
    }
    /// „Mo 15.“
    static func tag(_ day: String) -> String { "\(short[weekday(day)]) \(dayNumber(day))." }
    /// „Dez“
    static func mon(_ day: String) -> String { String(months[monthIndex(day)].prefix(3)) }
    /// „15.12.“
    static func kurz(_ day: String) -> String { "\(dayNumber(day)).\(monthIndex(day) + 1)." }
    static func monthTitle(_ month: String) -> String { "\(months[monthIndex(month + "-01")]) \(year(month))" }
    static func lastDay(of month: String) -> String { plus(String(text(utc.date(byAdding: .month, value: 1, to: date(month + "-01"))!).prefix(7)) + "-01", -1) }
    static func addMonths(_ month: String, _ n: Int) -> String { String(text(utc.date(byAdding: .month, value: n, to: date(month + "-01"))!).prefix(7)) }

    /// Jetzt in Berliner Zeit („2026-12-14T15:33“)
    static func berlinNow() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Berlin")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f.string(from: .now)
    }

    /// Viertelstunden für die Uhrzeit Liste
    static let quarters: [String] = (0..<96).map { String(format: "%02d:%02d", $0 / 4, $0 % 4 * 15) }
}

/// Lädt und ändert den Content Kalender eines Pipeline Links. Ein Speicher pro Link, solange die App läuft
@MainActor
@Observable
final class CalendarStore {
    private static var stores: [String: CalendarStore] = [:]
    static func of(_ code: String) -> CalendarStore {
        if let s = stores[code] { return s }
        let s = CalendarStore(code: code)
        stores[code] = s
        return s
    }

    let code: String
    var data: CalData?
    /// Für diesen Kunden gibt es (noch) keinen Content Kalender (404)
    var missing = false
    var failed = false
    var loading = false
    private(set) var fetchedAt = Date.distantPast

    private init(code: String) { self.code = code }

    private var base: URL { URL(string: "https://videos.stagecraft.media/kalender/\(code)/")! }

    /// Bild aus dem Kalender (relativ „b/kal-….jpg“ am Link, sonst ganze Adresse)
    func imageURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("http") { return URL(string: path) }
        return URL(string: path.hasPrefix("/") ? "https://videos.stagecraft.media\(path)" : base.absoluteString + path)
    }

    /// Eigene Sitzung: die Freigabe (Cookie sbl) verwaltet die App selbst im Schlüsselbund, sie gilt 30 Tage für alle Links eines Kunden
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private static var pass: String? {
        get { Keychain.string("kalender-freigabe") }
        set { Keychain.set(newValue, for: "kalender-freigabe") }
    }

    private func request(_ path: String, body: [String: Any]? = nil) -> URLRequest {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = body == nil ? "GET" : "POST"
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let pass = Self.pass { r.setValue("sbl=\(pass)", forHTTPHeaderField: "Cookie") }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    func load(force: Bool = false) async {
        // Auch in der Vorführung echt: api/kalender ist zum Ansehen offen, nur Ändern braucht das Passwort (das bleibt dort gespielt)
        guard !loading, force || Date.now.timeIntervalSince(fetchedAt) > 60 else { return }
        loading = true
        defer { loading = false }
        do {
            let (body, response) = try await Self.session.data(for: request("api/kalender"))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            missing = status == 404
            if status == 200, let d = try? JSONDecoder().decode(CalData.self, from: body) {
                withAnimation(.easeOut(duration: 0.2)) { data = d }
                failed = false
                fetchedAt = .now
            } else if !missing {
                failed = data == nil
            }
        } catch {
            failed = data == nil
        }
    }

    /// Passwort des Kunden (dasselbe wie bei Stage Reply): der Server setzt die Freigabe für 30 Tage, die App merkt sie sich
    func signIn(_ password: String) async -> String? {
        do {
            let (body, response) = try await Self.session.data(for: request("api/anmelden", body: ["passwort": password]))
            let http = response as? HTTPURLResponse
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            guard http?.statusCode == 200 else { return json?["fehler"] as? String ?? "Das hat nicht geklappt." }
            let cookie = http?.value(forHTTPHeaderField: "Set-Cookie") ?? ""
            if let m = cookie.firstMatch(of: /sbl=([^;,\s]+)/) { Self.pass = String(m.1) }
            data?.allowed = true
            return nil
        } catch {
            return "Keine Verbindung. Bitte gleich noch einmal."
        }
    }

    func move(_ id: String, day: String, time: String) async -> CalResult {
        await send("api/kalender/verschieben", ["id": id, "datum": day, "zeit": time], fallback: "Das Verschieben hat gerade nicht geklappt. Alles bleibt beim alten Termin. Versuch es gleich noch einmal.")
    }

    func saveCaption(_ id: String, _ caption: String) async -> CalResult {
        await send("api/kalender/caption", ["id": id, "caption": caption], fallback: "Das Speichern hat gerade nicht geklappt. Die Caption bleibt, wie sie war.")
    }

    private func send(_ path: String, _ body: [String: Any], fallback: String) async -> CalResult {
        do {
            let (raw, response) = try await Self.session.data(for: request(path, body: body))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
            if status == 401 {
                if json?["passwort"] as? Bool == true { data?.allowed = false; return CalResult(ok: false, text: "", detail: "", needsPassword: true) }
                return CalResult(ok: false, text: "", detail: "", error: json?["fehler"] as? String ?? "Das ging gerade nicht. Bitte einmal neu laden.")
            }
            guard status == 200, json?["ok"] as? Bool == true else {
                return CalResult(ok: false, text: "", detail: "", error: json?["fehler"] as? String ?? fallback)
            }
            if let d = try? JSONDecoder().decode(CalData.self, from: raw) {
                withAnimation(.easeOut(duration: 0.2)) { data = d }
                fetchedAt = .now
            }
            let entry = json?["eintrag"] as? [String: Any]
            let newID = (entry?["id"] as? String) ?? (entry?["id"] as? Int).map(String.init)
            let detail = [json?["mit"] as? String, json?["hinweis"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            // StageView Posting Daten haben sich vielleicht geändert (Entwürfe), die Übersicht der App zieht nach
            Task { await Store.shared.refresh() }
            return CalResult(ok: true, text: json?["text"] as? String ?? "Gespeichert.", detail: detail, newID: newID)
        } catch {
            return CalResult(ok: false, text: "", detail: "", error: "Keine Verbindung. " + fallback)
        }
    }

    // MARK: Regeln wie im Web (ckWandern, ckKette, ckPlatz)

    /// Was beim Verschieben mitgeht und deshalb am Tag nicht mitzählt: das Video und seine Wiederholungen
    func wandering(_ e: CalEntry) -> Set<String> {
        var s: Set<String> = [e.id]
        for k in e.chain where k.kind == "wiederholung" {
            if let w = data?.entries.first(where: { $0.repeats && $0.when == k.when }) { s.insert(w.id) }
        }
        return s
    }

    /// Mitwandernde Termine mit ihrer neuen Zeit
    func chain(_ e: CalEntry, to newWhen: String) -> [(kind: String, when: String)] {
        guard let old = e.when, newWhen != old else { return e.chain.map { ($0.kind, $0.when) } }
        let delta = Int(CalDay.date(newWhen).timeIntervalSince(CalDay.date(old)) / 60)
        return e.chain.map { ($0.kind, CalDay.plusMinutes($0.when, delta)) }
    }

    /// Leer, wenn es passt, sonst der Grund (höchstens drei Videos pro Tag, Ole 13.12.2026)
    func room(_ e: CalEntry, _ newWhen: String) -> String? {
        guard let data else { return nil }
        let without = wandering(e), first = String(newWhen.prefix(10))
        var targets: [String: Int] = [first: 1]
        for x in chain(e, to: newWhen) where x.kind == "wiederholung" { targets[String(x.when.prefix(10)), default: 0] += 1 }
        for (day, n) in targets.sorted(by: { $0.key < $1.key }) where data.count(on: day, without: without) + n > CalDay.maxPerDay {
            return day == first
                ? "An diesem Tag sind schon \(CalDay.maxPerDay) Videos geplant. Mehr als \(CalDay.maxPerDay) pro Tag gehen nicht, bitte wähle einen anderen Tag."
                : "Die Wiederholung würde auf \(CalDay.long(day)) fallen, dort sind schon \(CalDay.maxPerDay) Videos geplant. Bitte wähle einen anderen Tag."
        }
        return nil
    }
}

/// Antwort von „Passwort zeigen“ (POST admin/kunden/<id>/passwort): das Stage Reply Passwort des Kunden, StageView speichert es nie
struct CustomerPassword: Decodable {
    var saved: Bool
    var password: String
    var firstName: String
    enum CodingKeys: String, CodingKey { case gespeichert, passwort, vorname }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        saved = c.lenient(.gespeichert, false)
        password = c.lenient(.passwort, "")
        firstName = c.lenient(.vorname, "")
    }
}
