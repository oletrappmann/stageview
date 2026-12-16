import SwiftUI

// Daten genau wie im Admin Dashboard (GET /api/admin/uebersicht, videos_api.py uebersicht()) und auf der Videoseite
// (GET /api/<code>/). Alles nachsichtig gelesen: fehlt ein Feld oder hat es einen anderen Typ, gilt ein Standard, statt dass
// die ganze Übersicht nicht lädt.

extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ key: Key, _ fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: key)) ?? fallback }
    func lenient<T: Decodable>(_ key: Key) -> T? { (try? decodeIfPresent(T.self, forKey: key)) ?? nil }
    /// Zahl, die auch als Text oder Wahrheitswert kommen kann
    func number(_ key: Key) -> Double? {
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return d }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Double(s) }
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b ? 1 : 0 }
        return nil
    }
}

/// Ein Konto zum Anmelden. Seit 23.11.2026 aus der Liste von StageHub (`GET /api/admin/profile`, dahinter `/profile` der Brücke
/// der TESS App): Zugang, Vorname, Rolle, Reihenfolge und Bild. Neue Konten erscheinen ohne neue App Version (Ole: „immer, wenn
/// ein neues Profil angelegt wird, auch direkt in StageView drin“). Die Liste hält `Profiles`.
struct Access: Codable, Hashable, Identifiable {
    /// Zugang der Brücke (tess, alfred, caspar …), so heißt er auch beim Anmelden
    var rawValue: String
    /// Vorname, wie er unter dem Bild steht
    var person: String
    var role: String = "team"
    var order: Int = 0
    /// Öffentliche Adresse des Profilbilds, ändert sich mit jedem neuen Bild (?v=…)
    var picture: URL?

    var id: String { rawValue }

    enum CodingKeys: String, CodingKey { case rawValue = "zugang", person = "name", role = "rolle", order = "reihe", picture = "bild" }

    init(rawValue: String, person: String, role: String = "team", order: Int = 0, picture: URL? = nil) {
        self.rawValue = rawValue
        self.person = person
        self.role = role
        self.order = order
        self.picture = picture
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rawValue = try c.decode(String.self, forKey: .rawValue)
        person = try c.decode(String.self, forKey: .person)
        role = c.lenient(.role, "team")
        order = Int(c.number(.order) ?? 0)
        let address: String? = c.lenient(.picture)
        picture = address.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
    }

    /// Bild als Text, wie es kam (URL selbst würde als {"relative": …} gespeichert und sich nicht mehr lesen lassen)
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(rawValue, forKey: .rawValue)
        try c.encode(person, forKey: .person)
        try c.encode(role, forKey: .role)
        try c.encode(order, forKey: .order)
        try c.encodeIfPresent(picture?.absoluteString, forKey: .picture)
    }

    /// Konto aus der aktuellen Liste
    @MainActor init?(rawValue: String) {
        guard let found = Profiles.shared.all.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = found
    }
}

/// Status eines Videos (seit 10.12.2026, Ole: das alte Freigabe Konzept mit „Änderung gewünscht“ und „Freigegeben“ „komplett
/// entfernen“): nur noch vier Stufen, gleiche Werte, Texte und Farben wie auf der Videoseite (projekt.html, STATUS). Setzen nur das Team
enum ReviewStatus: String, CaseIterable, Identifiable {
    case unedited = "unbearbeitet"
    case editing = "bearbeitung"
    case pending = "freigabe"
    case online = "online"

    var id: String { rawValue }

    /// Alte Werte rechnet auch der Server um (zur-freigabe/freigegeben → freigabe, aenderung → bearbeitung). Ohne Eintrag ist ein
    /// Platzhalter unbearbeitet, ein Video zur Freigabe
    init(_ value: String?, placeholder: Bool = false) {
        switch value ?? "" {
        case "": self = placeholder ? .unedited : .pending
        case "zur-freigabe", "freigegeben": self = .pending
        case "aenderung": self = .editing
        default: self = ReviewStatus(rawValue: value ?? "") ?? .pending
        }
    }

    var title: String {
        switch self {
        case .unedited: "Unbearbeitet"
        case .editing: "In Bearbeitung"
        case .pending: "Zur Freigabe"
        case .online: "Online"
        }
    }
    var help: String {
        switch self {
        case .unedited: "Noch nicht angefangen"
        case .editing: "Wird gerade geschnitten"
        case .pending: "Fertig, wartet aufs Okay"
        case .online: "Ist veröffentlicht"
        }
    }
    var color: Color {
        switch self {
        case .unedited: Color(UIColor(hex: 0x8A8A83))
        case .editing: Color(UIColor(hex: 0x8FA6BF))
        case .pending: Color(UIColor(hex: 0xD9C3A5))
        case .online: Color(UIColor(hex: 0x93AA98))
        }
    }
    var symbol: String {
        switch self {
        case .unedited: "circle.dashed"
        case .editing: "scissors"
        case .pending: "hourglass"
        case .online: "checkmark.circle.fill"
        }
    }
    /// Sortierung „Status“ (Ole, 12.12.2026, Standard im Pipeline Link): der geringste Status vorn, also Zur Freigabe, dann Online.
    /// Unbearbeitet und In Bearbeitung stehen immer ganz unten, auch umgekehrt sortiert (wie im Web)
    var rank: Int { ReviewStatus.allCases.firstIndex(of: self) ?? 0 }
    var inProgress: Bool { self == .unedited || self == .editing }
}

/// Art eines Links (seit 10.12.2026): Pipeline Link mit Platzhaltern, Status und Posting Datum, oder Galerie Link nur mit fertigen
/// Videos. Fehlt die Art, ist es eine Galerie. Art wechseln löscht nie etwas, die Galerie blendet Platzhalter nur aus (Ole)
enum LinkKind: String, CaseIterable, Identifiable {
    // Galerie zuerst: sie ist Standard und steht links (Ole, 10.12.2026: „immer Galerie Link ausgewählt, Pipeline Link rechts“)
    case gallery = "galerie", pipeline
    var id: String { rawValue }
    var title: String { self == .pipeline ? "Pipeline Link" : "Galerie Link" }
    var short: String { self == .pipeline ? "Pipeline" : "Galerie" }
    var symbol: String { self == .pipeline ? "point.3.connected.trianglepath.dotted" : "film.stack" }
    var help: String { self == .pipeline ? "Platzhalter, Status und Posting Datum" : "Nur fertige Videos, ohne Pipeline" }
}

/// Stand eines Pipeline Links, nur Anzeige (wie stand() im Admin Dashboard)
enum LinkStage: String {
    case untouched, editing, edited, online, gallery
    var title: String {
        switch self {
        case .untouched: "Noch nicht bearbeitet"
        case .editing: "In Bearbeitung"
        case .edited: "Bearbeitet"
        case .online: "Alles online"
        case .gallery: "Ohne Pipeline"
        }
    }
    var color: Color {
        switch self {
        case .untouched: Color(UIColor(hex: 0x8A8A83))
        case .editing: Color(UIColor(hex: 0x8FA6BF))
        case .edited: Color(UIColor(hex: 0xD9C3A5))
        case .online: Color(UIColor(hex: 0x93AA98))
        case .gallery: Palette.faint
        }
    }
}

struct Me: Decodable, Equatable {
    var zugang: String
    var name: String
    /// Darf das Passwort eines Kunden für den Kalender sehen (seit 14.12.2026 fest nur Ole und Jonas, Server KALENDER_PASSWORT)
    var passwort: Bool? = nil
    var mayShowPassword: Bool { passwort == true }
}

struct Overview: Decodable {
    var projects: [Project]
    var customers: [Customer]
    var jobs: [Job]
    var me: Me?
    /// Wartungsarbeiten an (seit 10.12.2026): nur wer trotzdem rein darf (Ole), bekommt die Übersicht und sieht das hier
    var maintenance = false
    /// Alle Konten zum Auswählen, wer Mitteilungen bekommt, und die zwei eigenen Schalter (seit 16.12.2026)
    var people: [NotifyPerson] = []
    var notify: NotifySwitches?

    enum CodingKeys: String, CodingKey { case projekte, kunden, auftraege, ich, wartung, leute, mitteilungen }

    init(projects: [Project], customers: [Customer], jobs: [Job], me: Me?) {
        self.projects = projects; self.customers = customers; self.jobs = jobs; self.me = me
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = c.lenient(.projekte, [Lenient<Project>]()).compactMap(\.value)
        customers = c.lenient(.kunden, [Lenient<Customer>]()).compactMap(\.value)
        jobs = c.lenient(.auftraege, [Lenient<Job>]()).compactMap(\.value)
        me = c.lenient(.ich)
        maintenance = c.lenient(.wartung, false)
        people = c.lenient(.leute, [Lenient<NotifyPerson>]()).compactMap(\.value)
        notify = c.lenient(.mitteilungen)
    }
}

extension Overview {
    /// Nur die Mitteilungen aus einem anderen Stand übernehmen
    mutating func keepNotify(from other: Overview) {
        notify = other.notify
        people = people.map { p in other.people.first { $0.id == p.id } ?? p }
        for i in customers.indices { if let c = other.customers.first(where: { $0.id == customers[i].id }) { customers[i].notified = c.notified } }
        for i in projects.indices { if let p = other.projects.first(where: { $0.key == projects[i].key }) { projects[i].notified = p.notified } }
    }
}

/// Die eigenen Schalter: Kommentare von Kunden, Kommentare aus dem Team. Antworten auf eigene Kommentare kommen immer
struct NotifySwitches: Decodable, Equatable {
    var kunden: Bool
    var team: Bool
}

/// Ein Konto in der Auswahl „Wer bekommt Mitteilungen?“, mit dem, was der Hinweis darunter braucht
struct NotifyPerson: Decodable, Identifiable, Hashable {
    var access: Access
    /// In der StageView App angemeldet und Mitteilungen erlaubt
    var hasPhone: Bool
    var fromClients: Bool
    var fromTeam: Bool

    var id: String { access.rawValue }
    var name: String { access.person }
    var reachable: Bool { hasPhone && fromClients }

    enum CodingKeys: String, CodingKey { case iphone, kunden, team }

    init(access: Access, hasPhone: Bool = true, fromClients: Bool = true, fromTeam: Bool = true) {
        self.access = access; self.hasPhone = hasPhone; self.fromClients = fromClients; self.fromTeam = fromTeam
    }

    init(from decoder: Decoder) throws {
        access = try Access(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasPhone = c.lenient(.iphone, true)
        fromClients = c.lenient(.kunden, true)
        fromTeam = c.lenient(.team, true)
    }
}

/// Ein kaputter Eintrag fällt weg, statt die ganze Liste zu verlieren
struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// Ein Drive Ordner eines Links für „Im Drive öffnen“ (Ole, 01.12.2026), vom Server `GET admin/projekt/<code>/drive-ordner`
struct DriveFolder: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var parent: String
    var url: URL?
    var videos: Int
    enum CodingKeys: String, CodingKey { case id, name, oben, url, videos }
    init(id: String, name: String, parent: String, url: URL?, videos: Int) {
        self.id = id; self.name = name; self.parent = parent; self.url = url; self.videos = videos
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Ordner im Drive"
        parent = (try? c.decode(String.self, forKey: .oben)) ?? ""
        url = (try? c.decode(String.self, forKey: .url)).flatMap(URL.init(string:))
        videos = (try? c.decode(Int.self, forKey: .videos)) ?? 0
    }
}

struct DriveFolderList: Decodable { var ordner: [DriveFolder] }

/// Offenes Fenster mit mehreren Drive Ordnern eines Links
struct DriveFoldersRequest: Identifiable {
    let id = UUID()
    let title: String
    let folders: [DriveFolder]
}

struct Video: Decodable, Identifiable, Hashable {
    var nr: Int
    var id: String
    var title: String
    var playbackID: String?
    var duration: Double
    var aspect: Double
    var posting: String?
    var format: String?
    var status: ReviewStatus
    var open: Int
    var comments: Int
    /// Bildrate von Mux (seit 23.11.2026, bildgenaue Kommentare und Timecode). nil = unbekannt, dann gilt die normale Zeit
    var fps: Double?
    /// Kategorie auf der Seite (seit 01.12.2026 in der Übersicht), nil = ohne Kategorie
    var group: String?
    /// Platzhalter eines Pipeline Links (seit 10.12.2026): Titel, Nummer, Status und Posting, aber noch kein Video
    var placeholder = false
    /// Laufende Version (V2, V3 …, seit 10.12.2026), nil = bisher nur eine
    var version: Int?
    /// Wie viele frühere Versionen es gibt (die Liste selbst steht in der öffentlichen projekt.json)
    var olderVersions = 0
    /// Posting Datum kommt aus einem Plan in Metricool (seit 12.12.2026 abends, posting_geplant)
    var planned = false

    enum CodingKeys: String, CodingKey {
        case nr, id, titel, playback_id, dauer, seitenverhaeltnis, posting, format, status, offen, kommentare, fps, gruppe, platzhalter, version, versionen
        case posting_geplant
    }

    /// Zeichen „In Metricool geplant“ am Datum: nur solange das Video nicht online ist (wie im Web)
    func showsPlanned(_ status: ReviewStatus) -> Bool { planned && posting != nil && status != .online }

    init(nr: Int, id: String, title: String, playbackID: String?, duration: Double, aspect: Double, posting: String? = nil,
         format: String? = nil, status: ReviewStatus = .pending, open: Int = 0, comments: Int = 0, placeholder: Bool = false, version: Int? = nil) {
        self.nr = nr; self.id = id; self.title = title; self.playbackID = playbackID; self.duration = duration; self.aspect = aspect
        self.posting = posting; self.format = format; self.status = status; self.open = open; self.comments = comments
        self.placeholder = placeholder; self.version = version
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nr = Int(c.number(.nr) ?? 0)
        id = try c.decode(String.self, forKey: .id)
        title = c.lenient(.titel, "Video")
        playbackID = c.lenient(.playback_id)
        duration = c.number(.dauer) ?? 0
        let ar = c.number(.seitenverhaeltnis) ?? 0.5625
        aspect = ar > 0.1 && ar < 10 ? ar : 0.5625
        posting = (c.lenient(.posting) as String?).flatMap { $0.isEmpty ? nil : $0 }
        planned = c.lenient(.posting_geplant, false)
        format = c.lenient(.format)
        placeholder = c.lenient(.platzhalter, false)
        status = ReviewStatus(c.lenient(.status), placeholder: placeholder)
        version = c.number(.version).map { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
        // Übersicht: Zahl der früheren Versionen, projekt.json: die Liste selbst
        olderVersions = c.number(.versionen).map { Int($0) } ?? ((try? c.decodeIfPresent([Lenient<VersionInfo>].self, forKey: .versionen))?.count ?? 0)
        open = Int(c.number(.offen) ?? 0)
        comments = Int(c.number(.kommentare) ?? 0)
        fps = c.number(.fps).flatMap { (1...240).contains($0) ? $0 : nil }
        group = (c.lenient(.gruppe) as String?).flatMap { $0.isEmpty ? nil : $0 }
    }

    var portrait: Bool { aspect < 1 }
    /// Lässt sich abspielen (kein Platzhalter, Mux fertig)
    var playable: Bool { !placeholder && playbackID != nil }
    /// Mehr als eine Version, dann gibt es im Player die Auswahl
    var hasVersions: Bool { olderVersions > 0 }
    /// „V3“, nur wenn es wirklich eine Versionsangabe gibt
    var versionLabel: String? { placeholder ? nil : version.map { "V\($0)" } }
    var hlsURL: URL? { playbackID.flatMap { URL(string: "https://stream.mux.com/\($0).m3u8") } }
    /// Standbild bei 2 s (bei sehr kurzen Videos in der Mitte), wie die Videoseite
    func thumbnail(width: Int, at time: Double? = nil) -> URL? {
        guard let playbackID else { return nil }
        let t = time ?? min(2, max(duration, 0.2) / 2)
        return URL(string: "https://image.mux.com/\(playbackID)/thumbnail.jpg?width=\(width)&time=\(String(format: "%.1f", t))")
    }
    var driveURL: URL? { placeholder ? nil : URL(string: "https://drive.google.com/file/d/\(id)/view") }
}

/// Eine frühere Version eines Videos (projekt.json, versionen)
struct VersionInfo: Decodable, Hashable {
    var number: Int
    var playbackID: String?
    var duration: Double?
    var aspect: Double?
    var updated: String?
    var download: URL?
    var size: Int?
    enum CodingKeys: String, CodingKey { case version, playback_id, dauer, seitenverhaeltnis, aktualisiert, download, groesse }
    init(number: Int, playbackID: String?, duration: Double?, aspect: Double?, updated: String?, download: URL? = nil, size: Int? = nil) {
        self.number = number; self.playbackID = playbackID; self.duration = duration; self.aspect = aspect; self.updated = updated
        self.download = download; self.size = size
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = Int(c.number(.version) ?? 1)
        playbackID = c.lenient(.playback_id)
        duration = c.number(.dauer)
        aspect = c.number(.seitenverhaeltnis).flatMap { $0 > 0.1 && $0 < 10 ? $0 : nil }
        updated = c.lenient(.aktualisiert)
        download = (c.lenient(.download) as String?).flatMap(URL.init(string:))
        size = c.number(.groesse).map { Int($0) }
    }
}

struct OpenComment: Decodable, Identifiable, Hashable {
    var id: Int
    var video: String
    var time: Double?
    var text: String
    var name: String
    var team: Bool
    var created: String?
    var nr: Int?

    enum CodingKeys: String, CodingKey { case id, video, zeit, text, name, rolle, erstellt, nr }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = Int(c.number(.id) ?? 0)
        video = c.lenient(.video, "")
        time = c.number(.zeit)
        text = c.lenient(.text, "")
        name = c.lenient(.name, "")
        team = c.lenient(.rolle, "") == "team"
        created = c.lenient(.erstellt)
        nr = c.number(.nr).map { Int($0) }
    }
}

struct Project: Decodable, Identifiable, Hashable {
    var key: String
    var code: String?
    var link: URL?
    var title: String
    var customer: String
    var customerFolder: String
    var company: String
    var note: String
    /// Kategorien in ihrer Reihenfolge (seit 01.12.2026 in der Übersicht). Die Darstellung YouTube + Shorts ergibt sich seitdem
    /// automatisch aus den Formaten, das Feld darstellung liest die App nicht mehr
    var groups: [String] = []
    var shootDate: String?
    var created: String?
    var updated: String?
    var lastActivity: String?
    var videos: [Video]
    var waiting: Int
    var openComments: [OpenComment]
    /// Nicht mehr im Drive und deshalb ausgeblendet (seit 22.11.2026, der Server gleicht alle 5 Minuten ab)
    var driveGone: [String] = []
    /// Hinweis vom Drive Abgleich, z.B. wenn alle Videos fehlen und die Seite deshalb bleibt, wie sie ist
    var driveNote: String?
    /// Pipeline oder Galerie (seit 10.12.2026), fehlt die Art, ist es eine Galerie
    var kind: LinkKind = .gallery
    /// Online aus Metricool (seit 12.12.2026): Schalter pro Pipeline Link, stündlich von 8 bis 22 Uhr setzt der Server gepostete
    /// Videos auf Online und übernimmt das Posting Datum. Ruht ein Link von selbst (fertig, alt, lange nichts), steht hier seit wann und warum
    var onlineAuto = false
    var onlineRest: OnlineRest?
    /// Wann zuletzt geprüft wurde (2026-12-12T15:45)
    var onlineCheckedAt: String?
    /// Content Kalender im Link (seit 13.12.2026, Standard aus seit 14.12.2026): die Kalender Ansicht zeigt den ganzen Plan des Kunden
    var calendar = false
    /// Wer Mitteilungen zu diesem Link bekommt, nil = wie beim Kunden (seit 16.12.2026)
    var notified: [String]?

    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case schluessel, code, link, titel, kunde, kunde_ordner, firma, hinweis, gruppen, dreh, angelegt, stand, letzte, videos, wartend, kommentare
        case drive_weg, drive_hinweis, art, online_auto, online_ruht, online_check, kalender, mitteilungen
    }

    private struct Gone: Decodable { var titel: String? }
    private struct Check: Decodable { var am: String? }

    init(key: String, code: String?, title: String, customer: String, company: String = "", videos: [Video], openComments: [OpenComment] = [],
         lastActivity: String? = nil, created: String? = nil, waiting: Int = 0, kind: LinkKind = .gallery) {
        self.key = key; self.code = code; self.link = code.flatMap { URL(string: "https://videos.stagecraft.media/\($0)") }
        self.title = title; self.customer = customer; self.customerFolder = ""; self.company = company; self.note = ""
        self.shootDate = nil; self.created = created; self.updated = nil; self.lastActivity = lastActivity
        self.videos = videos; self.waiting = waiting; self.openComments = openComments; self.kind = kind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .schluessel)
        code = c.lenient(.code)
        link = (c.lenient(.link) as String?).flatMap(URL.init(string:))
        title = c.lenient(.titel, key)
        customer = c.lenient(.kunde, "")
        customerFolder = c.lenient(.kunde_ordner, "")
        company = c.lenient(.firma, "")
        note = c.lenient(.hinweis, "")
        groups = c.lenient(.gruppen, [String]())
        shootDate = c.lenient(.dreh)
        created = c.lenient(.angelegt)
        updated = c.lenient(.stand)
        lastActivity = c.lenient(.letzte)
        videos = c.lenient(.videos, [Lenient<Video>]()).compactMap(\.value)
        waiting = Int(c.number(.wartend) ?? 0)
        openComments = c.lenient(.kommentare, [Lenient<OpenComment>]()).compactMap(\.value)
        driveGone = c.lenient(.drive_weg, [Lenient<Gone>]()).compactMap { $0.value?.titel }.filter { !$0.isEmpty }
        driveNote = c.lenient(.drive_hinweis)
        kind = (c.lenient(.art) as String?) == "pipeline" ? .pipeline : .gallery
        onlineAuto = c.lenient(.online_auto, false)
        onlineRest = c.lenient(.online_ruht)
        onlineCheckedAt = (c.lenient(.online_check) as Check?)?.am
        calendar = kind == .pipeline && c.lenient(.kalender, false)
        notified = c.lenient(.mitteilungen)
    }

    /// Erklärung unter dem Schalter, wie im Dashboard (onlineText in admin.html)
    var onlineText: String {
        if !onlineAuto, let rest = onlineRest {
            return "Ruht seit \(rest.shortDay) (\(rest.reason)). Einschalten prüft wieder stündlich."
        }
        if !onlineAuto { return "Aus. „Jetzt prüfen“ geht trotzdem." }
        var text = "Setzt gepostete Videos auf Online und übernimmt das Posting Datum aus Metricool, stündlich von 8 bis 22 Uhr. Fertige Links ruhen von selbst."
        if let am = onlineCheckedAt, am.count >= 16 {
            let a = Array(am)
            text += " Zuletzt \(String(a[8...9])).\(String(a[5...6])). \(String(a[11...15])) Uhr."
        }
        return text
    }

    var customerName: String { customer.isEmpty ? "Ohne Kunde" : customer }
    var isPipeline: Bool { kind == .pipeline }
    /// Was auf der Seite steht: im Pipeline Link alles, in der Galerie nur fertige Videos (Platzhalter bleiben gespeichert)
    var shownVideos: [Video] { isPipeline ? videos : videos.filter { !$0.placeholder } }
    /// Was sich abspielen lässt (Player, Wischen, „Mehr aus“)
    var playableVideos: [Video] { videos.filter(\.playable) }
    var placeholders: Int { videos.filter(\.placeholder).count }
    var openCount: Int { videos.reduce(0) { $0 + $1.open } }
    var allLandscape: Bool { !shownVideos.isEmpty && shownVideos.allSatisfy { !$0.placeholder && !$0.portrait } }
    /// Querformat und Hochformat gemischt: dann YouTube Video groß, Shorts daneben (automatisch seit 01.12.2026)
    var mixedFormats: Bool {
        let real = shownVideos.filter { !$0.placeholder }
        return real.contains { $0.portrait } && real.contains { !$0.portrait }
    }
    /// Kategorien, die gerade Videos haben, in ihrer Reihenfolge
    var usedGroups: [String] { groups.filter { g in shownVideos.contains { $0.group == g } } }
    func videoLink(_ video: Video) -> URL? { link.map { $0.appendingPathComponent("\(video.nr)") } }
    var shortLink: String { code.map { "videos.stagecraft.media/\($0)" } ?? "Noch kein Link" }

    /// Stand eines Pipeline Links (Ole, 10.12.2026): alle unbearbeitet, alles online, sonst In Bearbeitung oder Bearbeitet
    func stage(_ status: (Video) -> ReviewStatus = { $0.status }) -> LinkStage {
        guard isPipeline else { return .gallery }
        let all = videos.map(status)
        if all.isEmpty || all.allSatisfy({ $0 == .unedited }) { return .untouched }
        if all.allSatisfy({ $0 == .online }) { return .online }
        if all.contains(where: { $0 == .unedited || $0 == .editing }) { return .editing }
        return .edited
    }
    var stage: LinkStage { stage() }

    /// Zeile unter dem Titel: Kunde · Firma · 5 Videos
    var detail: String {
        let real = videos.filter { !$0.placeholder }.count, ph = isPipeline ? placeholders : 0
        let count = real == 0 && ph == 0 ? (waiting > 0 ? "\(waiting) bei Mux" : "")
            : [real > 0 ? Plural.count(real, "Video", "Videos") : "", ph > 0 ? Plural.count(ph, "Platzhalter", "Platzhalter") : ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        return [customerName, company, count].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Warum ein Link nicht mehr stündlich in Metricool nachsieht (online_ruht: {seit, grund})
struct OnlineRest: Decodable, Hashable {
    var since: String
    var reason: String
    enum CodingKeys: String, CodingKey { case seit, grund }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        since = c.lenient(.seit, "")
        reason = c.lenient(.grund, "")
    }
    /// 12.12.
    var shortDay: String {
        let a = Array(since)
        return a.count >= 10 ? "\(String(a[8...9])).\(String(a[5...6]))." : since
    }
}

/// Antwort von „Online prüfen“ (POST admin/projekt/<code>/online)
struct OnlineResult: Decodable {
    struct Item: Decodable { var titel: String? }
    var set: Int
    var posting: Int
    var missing: [String]
    enum CodingKeys: String, CodingKey { case gesetzt, posting, offen }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        set = c.lenient(.gesetzt, [Lenient<Item>]()).count
        posting = c.lenient(.posting, [Lenient<Item>]()).count
        missing = c.lenient(.offen, [Lenient<Item>]()).compactMap { $0.value?.titel }
    }
    /// Satz wie der Hinweis im Dashboard
    var summary: String {
        var parts: [String] = []
        if set > 0 { parts.append(Plural.count(set, "Video jetzt online", "Videos jetzt online")) }
        if posting > 0 { parts.append(Plural.count(posting, "Posting Datum übernommen", "Posting Daten übernommen")) }
        if !missing.isEmpty { parts.append("nicht rausgegangen: " + missing.map { "„\($0)“" }.joined(separator: ", ")) }
        return parts.isEmpty ? "Alles aktuell, nichts Neues in Metricool" : parts.joined(separator: " · ")
    }
}

struct Customer: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var company: String
    var source: String
    var links: Int
    /// Neue Pipeline Links bekommen den Content Kalender gleich mit (seit 14.12.2026, Zahnrad beim Kunden im Dashboard)
    var calendarDefault = false
    /// Kalenderlink des Kunden (seit 14.12.2026): Link nur mit dem Content Kalender, videos.stagecraft.media/kalender/<code>.
    /// Öffnet sich nie in der App (Ole), sondern immer im Browser
    var calendarLink: URL?
    var calendarCode: String?
    /// Wer Mitteilungen zu allen Links des Kunden bekommt (Zugänge, seit 16.12.2026)
    var notified: [String] = []

    enum CodingKeys: String, CodingKey { case id, name, firma, quelle, links, kalender_standard, kalender_link, mitteilungen }
    private struct CalLink: Decodable { var code: String?; var link: String? }

    init(id: String, name: String, company: String = "", source: String = "stageview", links: Int = 0) {
        self.id = id; self.name = name; self.company = company; self.source = source; self.links = links
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, id)
        company = c.lenient(.firma, "")
        source = c.lenient(.quelle, "")
        links = Int(c.number(.links) ?? 0)
        calendarDefault = c.lenient(.kalender_standard, false)
        let cal: CalLink? = c.lenient(.kalender_link)
        calendarLink = cal?.link.flatMap(URL.init(string:))
        calendarCode = cal?.code
        notified = c.lenient(.mitteilungen, [])
    }

    var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }

    /// Wie gehoertZu() im Dashboard: über den Kunden Ordner, sonst über den Namen
    func owns(_ project: Project) -> Bool {
        project.customerFolder == id || (project.customerFolder.isEmpty && project.customer == name)
    }
}

/// Lange Aufträge (neuer Link, Videos dazu, Vorbereiten): Stand aus dem Protokoll von stageview
struct Job: Decodable, Identifiable, Hashable {
    var id: String
    var kind: String
    var title: String
    var code: String?
    var start: String?
    var running: Bool
    var ok: Bool
    var last: String
    var link: URL?
    var error: String?
    var prep: PrepState?

    enum CodingKeys: String, CodingKey { case id, art, titel, code, start, laeuft, ok, zuletzt, link, fehler, stand }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = c.lenient(.art, "")
        title = c.lenient(.titel, "")
        code = c.lenient(.code)
        start = c.lenient(.start)
        running = c.lenient(.laeuft, false)
        ok = c.lenient(.ok, false)
        last = c.lenient(.zuletzt, "")
        link = (c.lenient(.link) as String?).flatMap(URL.init(string:))
        error = c.lenient(.fehler)
        prep = c.lenient(.stand)
    }

    /// Protokollzeilen von stageview lesbar machen (admin.html schoen())
    var readable: String {
        let z = last
        if let range = z.range(of: "warte auf Mux: ") {
            let rest = z[range.upperBound...]
            let values = rest.matches(of: /(\d+) %/).compactMap { Int($0.1) }
            return values.isEmpty ? "Mux bereitet vor" : "Mux bereitet vor: \(values.reduce(0, +) / values.count) %"
        }
        if z.contains("zu Mux") { return "Videos gehen zu Mux" }
        if z.hasPrefix("Link:") { return "Link steht, Mux startet" }
        if z.contains("Mux fertig") { return "Mux fertig, Seite wird gebaut" }
        if z.hasPrefix("Drive geprüft: ") { return String(z.dropFirst("Drive geprüft: ".count)).capitalizedFirst }
        return z.isEmpty ? "startet …" : z
    }

    var kindTitle: String {
        switch kind {
        case "neu": "Neuer Link"
        case "dazu": "Videos dazu"
        case "vorbereiten": "Vorbereiten"
        case "drive": "Drive abgleichen"
        case "version": "Neue Version"
        default: "Auftrag"
        }
    }

    /// Fortschritt in Prozent, wenn das Protokoll einen hergibt
    var percent: Int? {
        guard let range = last.range(of: "warte auf Mux: ") else { return nil }
        let values = last[range.upperBound...].matches(of: /(\d+) %/).compactMap { Int($0.1) }
        return values.isEmpty ? nil : values.reduce(0, +) / values.count
    }
}

/// Stand von „stageview vorbereiten“: Phase, gefundene Videos und Mux Fortschritt pro Drive Datei
struct PrepState: Decodable, Hashable {
    struct PrepVideo: Decodable, Hashable { var drive: String; var title: String
        enum CodingKeys: String, CodingKey { case drive, titel }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            drive = c.lenient(.drive, ""); title = c.lenient(.titel, "Video")
        }
    }
    struct MuxState: Decodable, Hashable { var status: String; var percent: Int
        enum CodingKeys: String, CodingKey { case status, prozent }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            status = c.lenient(.status, ""); percent = Int(c.number(.prozent) ?? 0)
        }
    }

    var phase: String?
    var videos: [PrepVideo]
    var mux: [String: MuxState]
    var name: String?
    var subfolders: Int
    var deep: Bool

    enum CodingKeys: String, CodingKey { case phase, videos, stand, name, unterordner, tief }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        phase = c.lenient(.phase)
        videos = c.lenient(.videos, [Lenient<PrepVideo>]()).compactMap(\.value)
        mux = c.lenient(.stand, [String: MuxState]())
        name = c.lenient(.name)
        subfolders = Int(c.number(.unterordner) ?? 0)
        deep = (c.number(.tief) ?? 0) > 0
    }

    var ready: Int { videos.filter { mux[$0.drive]?.status == "ready" }.count }
    var muxPercent: Int {
        guard !videos.isEmpty else { return 0 }
        return videos.reduce(0) { $0 + (mux[$1.drive]?.percent ?? 0) } / videos.count
    }
}

// MARK: Kommentare einer Videoseite

struct Comment: Decodable, Identifiable, Hashable {
    var id: Int
    var video: String
    var time: Double?
    var text: String
    var name: String
    var team: Bool
    var replyTo: Int?
    var done: Bool
    var doneBy: String?
    var created: String?
    var edited: String?
    var canDelete: Bool
    var canEdit: Bool
    /// Version des Videos, an der kommentiert wurde (seit 10.12.2026), nil = ältere Kommentare, gelten für jede Version
    var version: Int?

    enum CodingKeys: String, CodingKey {
        case id, video, zeit, text, name, rolle, antwort_auf, erledigt, erledigt_von, erstellt, bearbeitet, darf_loeschen, darf_bearbeiten, version
    }

    init(id: Int, video: String, time: Double?, text: String, name: String, team: Bool, replyTo: Int? = nil, done: Bool = false,
         created: String? = nil) {
        self.id = id; self.video = video; self.time = time; self.text = text; self.name = name; self.team = team; self.replyTo = replyTo
        self.done = done; self.doneBy = nil; self.created = created; self.edited = nil; self.canDelete = true; self.canEdit = team
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = Int(c.number(.id) ?? 0)
        video = c.lenient(.video, "")
        time = c.number(.zeit)
        text = c.lenient(.text, "")
        name = c.lenient(.name, "")
        team = c.lenient(.rolle, "") == "team"
        replyTo = c.number(.antwort_auf).map { Int($0) }
        done = (c.number(.erledigt) ?? 0) > 0
        doneBy = c.lenient(.erledigt_von)
        created = c.lenient(.erstellt)
        edited = c.lenient(.bearbeitet)
        canDelete = (c.number(.darf_loeschen) ?? 0) > 0
        canEdit = (c.number(.darf_bearbeiten) ?? 0) > 0
        version = c.number(.version).map { Int($0) }
    }
}

struct StatusEntry: Decodable, Hashable {
    var value: ReviewStatus
    var by: String?
    var at: String?
    enum CodingKeys: String, CodingKey { case wert, von, am }
    init(value: ReviewStatus, by: String?, at: String?) { self.value = value; self.by = by; self.at = at }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        value = ReviewStatus(c.lenient(.wert)); by = c.lenient(.von); at = c.lenient(.am)
    }
}

struct ReviewState: Decodable {
    var comments: [Comment]
    var status: [String: StatusEntry]
    var team: Bool
    enum CodingKeys: String, CodingKey { case kommentare, status, team }
    init(comments: [Comment] = [], status: [String: StatusEntry] = [:], team: Bool = true) {
        self.comments = comments; self.status = status; self.team = team
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        comments = c.lenient(.kommentare, [Lenient<Comment>]()).compactMap(\.value)
        status = c.lenient(.status, [String: StatusEntry]())
        team = c.lenient(.team, false)
    }
}

// MARK: Text Hilfen

enum Plural {
    /// „1 Video“, „3 Videos“
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
}

enum Clock {
    /// 1:30, 10:14, 1:02:03
    static func text(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }
}

/// Timecode wie bei Frame.io (Ole, 23.11.2026): bildgenau, ohne Drop Frame wie Resolve Standard (29,97 zählt mit 30, 23,976 mit 24).
/// Jedes Video rechnet mit seiner eigenen Bildrate, ohne Bildrate bleibt es bei der normalen Zeit, nie ein Fehler
enum Timecode {
    /// Zeitanzeige im Zahnrad: Normal (0:42) oder Timecode (00:00:42:12), gemerkt pro Gerät
    static let key = "sv.zeit.timecode"

    /// Das Bild, das zu dieser Zeit zu sehen ist (ein Bild läuft von seinem Anfang bis kurz vor dem nächsten)
    static func frames(_ seconds: Double, fps: Double) -> Int { Int((max(0, seconds) * fps + 0.001).rounded(.down)) }

    /// hours: Stunden davor. DaVinci beginnt eine Timeline bei 01:00:00:00, darum kopiert `copy` mit 1 (in Bildern, auch bei 29,97 genau)
    static func text(_ seconds: Double, fps: Double?, hours: Int = 0) -> String {
        guard let fps, fps >= 1 else { return Clock.text(seconds) }
        let n = max(1, Int(fps.rounded())), f = frames(seconds, fps: fps) + hours * 3600 * n
        return String(format: "%02d:%02d:%02d:%02d", f / (3600 * n), f / (60 * n) % 60, f / n % 60, f % n)
    }

    /// Seit 01.12.2026 überall Timecode, auch für Kunden (Ole: „Timecode aktivieren, dass dieses Format eigentlich überall ist, auch bei
    /// Kunden“). Ohne Bildrate bleibt 0:42. Die Wahl im Zahnrad ist weg, `on` bleibt nur für alte Aufrufe
    static func display(_ seconds: Double, fps: Double?, on: Bool = true) -> String { text(seconds, fps: fps) }

    /// Timecode kopieren (Ole, 01.12.2026: „auf den Timecode drücken, dann wird die Stelle kopiert und man kann sie in DaVinci einfügen“):
    /// mit 01 Stunde wie die Timeline in DaVinci, dort in die Zeitanzeige des Viewers tippen und einfügen
    @MainActor static func copy(_ seconds: Double, fps: Double?) {
        guard let fps, fps >= 1 else { return }
        let tc = text(seconds, fps: fps, hours: 1)
        UIPasteboard.general.string = tc
        Haptics.select()
        Store.shared.show("\(tc) kopiert, in DaVinci einfügen", symbol: "doc.on.doc")
    }

    /// Auf das sichtbare Bild gelegt (so wird gespeichert und angehalten): die Mitte des Bildes, damit auch gerundet und nach
    /// späterem Springen sicher dasselbe Bild kommt. Ohne Bildrate auf Tausendstel
    static func snap(_ seconds: Double, fps: Double?) -> Double {
        guard let fps, fps >= 1 else { return (max(0, seconds) * 1000).rounded() / 1000 }
        return ((Double(frames(seconds, fps: fps)) + 0.5) / fps * 10000).rounded() / 10000
    }
}

enum When {
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()
    private static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let local: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "Europe/Berlin")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "Europe/Berlin")
        f.dateFormat = "yyyy-MM-dd"; return f
    }()
    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "de_DE"); f.unitsStyle = .full; return f
    }()
    private static let short: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.setLocalizedDateFormatFromTemplate("d. MMM"); return f
    }()

    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        return iso.date(from: text) ?? isoFraction.date(from: text) ?? local.date(from: String(text.prefix(16)))
            ?? day.date(from: String(text.prefix(10)))
    }

    /// „gerade eben“, „vor 5 Minuten“, „vor 3 Stunden“, „gestern“, „vor 4 Tagen“, sonst „12. Nov.“
    static func ago(_ text: String?, now: Date = .now) -> String {
        guard let date = date(text) else { return "" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "gerade eben" }
        if seconds > 6 * 86400 { return short.string(from: date) }
        return relative.localizedString(for: date, relativeTo: now)
    }

    static func dayText(_ text: String?) -> String? {
        guard let date = date(text) else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.setLocalizedDateFormatFromTemplate("EEE d. MMM")
        return f.string(from: date)
    }
}

extension String {
    /// „keine neuen Videos“ → „Keine neuen Videos“
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
