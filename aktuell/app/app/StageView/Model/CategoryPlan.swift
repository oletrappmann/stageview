import Foundation

/// Kategorien eines Links, wie sie gespeichert werden: Reihenfolge, Name und die Nummern der Videos (POST admin/projekt/<code>/kategorien).
/// Videos, die in keiner Kategorie stehen, sind ohne Kategorie. Leere Kategorien gibt es auf der Seite nicht.
struct CategoryPlan: Equatable {
    struct Group: Equatable {
        var name: String
        var videos: [Int]
    }
    var groups: [Group]

    init(groups: [Group]) { self.groups = groups.filter { !$0.videos.isEmpty } }

    /// Stand eines Links aus der Übersicht
    init(_ project: Project) {
        self.init(groups: project.groups.map { g in Group(name: g, videos: project.videos.filter { $0.group == g }.map(\.nr)) })
    }

    /// Ein Video in eine Kategorie legen (nil = ohne Kategorie). Eine neue Kategorie kommt ans Ende
    func moving(_ nr: Int, to name: String?) -> CategoryPlan {
        var groups = self.groups.map { Group(name: $0.name, videos: $0.videos.filter { $0 != nr }) }
        if let name {
            if let i = groups.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) { groups[i].videos.append(nr) }
            else { groups.append(Group(name: name, videos: [nr])) }
        }
        return CategoryPlan(groups: groups)
    }

    /// Fehler vor dem Speichern wie im Web: leerer Name, doppelter Name, zu lang
    var problem: String? {
        if groups.contains(where: { $0.name.isEmpty }) { return "Jede Kategorie mit Videos braucht einen Namen" }
        if let g = groups.first(where: { $0.name.count > 60 }) { return "„\(g.name.prefix(20))…“ ist zu lang, höchstens 60 Zeichen" }
        for (i, g) in groups.enumerated() where groups.prefix(i).contains(where: { $0.name.lowercased() == g.name.lowercased() }) {
            return "„\(g.name)“ gibt es zweimal"
        }
        return nil
    }
}

extension Project {
    /// Kategorien lokal übernehmen (sofort sichtbar, bevor der Server fertig ist)
    mutating func apply(_ plan: CategoryPlan) {
        groups = plan.groups.map(\.name)
        for i in videos.indices {
            videos[i].group = plan.groups.first { $0.videos.contains(videos[i].nr) }?.name
        }
    }
}
