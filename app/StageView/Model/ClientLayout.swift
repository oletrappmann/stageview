import Foundation

/// Aufbau der Kundenansicht eines Links aus der öffentlichen projekt.json (dieselbe Datei, die videos.stagecraft.media/<code>
/// lädt): Kategorien und ihre Reihenfolge, Kategorie pro Video, Hinweis. Videos, Status und
/// Kommentare kommen weiter aus der Übersicht der App bzw. dem ReviewStore.
struct ClientLayout: Decodable, Equatable {
    var groups: [String] = []
    var hint: String = ""
    /// Video ID → Kategorie
    var groupOf: [String: String] = [:]
    /// Video ID → Versionen (seit 10.12.2026): laufende Nummer, wann aktualisiert, Download und alle früheren
    var versions: [String: VideoVersions] = [:]

    private enum Keys: String, CodingKey { case gruppen, hinweis, videos }
    private struct Entry: Decodable {
        var id: String
        var gruppe: String?
        var version: Int?
        var aktualisiert: String?
        var download: String?
        var groesse: Double?
        var versionen: [Lenient<VersionInfo>]?
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        groups = (try? c.decodeIfPresent([String].self, forKey: .gruppen)) ?? []
        hint = (try? c.decodeIfPresent(String.self, forKey: .hinweis)) ?? ""
        let entries = (try? c.decodeIfPresent([Lenient<Entry>].self, forKey: .videos))?.compactMap(\.value) ?? []
        groupOf = Dictionary(entries.compactMap { e in e.gruppe.map { (e.id, $0) } }, uniquingKeysWith: { a, _ in a })
        versions = Dictionary(entries.map { e in
            (e.id, VideoVersions(current: e.version ?? 1, updated: e.aktualisiert, download: e.download.flatMap(URL.init(string:)),
                                 size: e.groesse.map { Int($0) },
                                 older: (e.versionen ?? []).compactMap(\.value).sorted { $0.number < $1.number }))
        }, uniquingKeysWith: { a, _ in a })
    }
}

/// Versionen eines Videos wie auf der Videoseite (versionen(), quelle()): die laufende und alle früheren, die bei Mux bleiben
struct VideoVersions: Equatable {
    var current: Int
    var updated: String?
    var download: URL?
    var size: Int?
    var older: [VersionInfo]

    /// Alle Nummern, neueste zuerst
    var numbers: [Int] { ([current] + older.map(\.number).filter { $0 != current }).sorted(by: >) }
    func info(_ n: Int) -> VersionInfo? { older.first { $0.number == n } }
    func updated(_ n: Int) -> String? { n == current ? updated : info(n)?.updated }
    func download(_ n: Int) -> URL? { n == current ? download : info(n)?.download }
    func size(_ n: Int) -> Int? { n == current ? size : info(n)?.size }
    /// Neue Version in den letzten 7 Tagen (Raster: „Neue Version V3“, sonst leise „V3“)
    var isFresh: Bool { current >= 2 && (When.date(updated).map { Date.now.timeIntervalSince($0) < 7 * 86400 } ?? false) }
}

extension Video {
    /// Dasselbe Video in einer früheren Version: gleiche ID, Nummer und Kommentare, aber Bild und Ton der gewählten Version
    func showing(_ n: Int?, of versions: VideoVersions?) -> Video {
        guard let n, let info = versions?.info(n), n != (version ?? 1), let pid = info.playbackID else { return self }
        var v = self
        v.playbackID = pid
        if let d = info.duration { v.duration = d }
        if let a = info.aspect { v.aspect = a }
        return v
    }
}

/// Lädt und merkt die projekt.json pro Link (öffentlich, ohne Anmeldung)
@MainActor
@Observable
final class ClientLayouts {
    static let shared = ClientLayouts()
    private(set) var layouts: [String: ClientLayout] = [:]

    /// Links, deren Kategorien gerade gespeichert werden: solange zeigt die Seite den eigenen Stand, Laden überschreibt ihn nicht
    var holding: Set<String> = []

    func layout(_ code: String) -> ClientLayout? { layouts[code] }

    /// Neue Kategorien sofort zeigen (Kategorien ordnen, 01.12.2026), gespeichert wird im Hintergrund
    func apply(_ code: String, groups: [String], groupOf: [String: String]) {
        var layout = layouts[code] ?? ClientLayout()
        layout.groups = groups
        layout.groupOf = groupOf
        layouts[code] = layout
    }

    func load(_ code: String) async {
        guard !holding.contains(code) else { return }
        #if DEBUG
        if Demo.isOn { layouts[code] = Demo.page(code); return }
        #endif
        guard let url = URL(string: "https://videos.stagecraft.media/\(code)/projekt.json") else { return }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let layout = try? JSONDecoder().decode(ClientLayout.self, from: data) else { return }
        if !holding.contains(code), layouts[code] != layout { layouts[code] = layout }
    }
}
