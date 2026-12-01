import Foundation

/// Aufbau der Kundenansicht eines Links aus der öffentlichen projekt.json (dieselbe Datei, die videos.stagecraft.media/<code>
/// lädt): Kategorien und ihre Reihenfolge, Kategorie pro Video, Hinweis. Videos, Status und
/// Kommentare kommen weiter aus der Übersicht der App bzw. dem ReviewStore.
struct ClientLayout: Decodable, Equatable {
    var groups: [String] = []
    var hint: String = ""
    /// Video ID → Kategorie
    var groupOf: [String: String] = [:]

    private enum Keys: String, CodingKey { case gruppen, hinweis, videos }
    private struct Entry: Decodable { var id: String; var gruppe: String? }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        groups = (try? c.decodeIfPresent([String].self, forKey: .gruppen)) ?? []
        hint = (try? c.decodeIfPresent(String.self, forKey: .hinweis)) ?? ""
        let entries = (try? c.decodeIfPresent([Entry].self, forKey: .videos)) ?? []
        groupOf = Dictionary(entries.compactMap { e in e.gruppe.map { (e.id, $0) } }, uniquingKeysWith: { a, _ in a })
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
