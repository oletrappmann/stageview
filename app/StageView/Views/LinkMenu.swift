import SwiftUI

/// Wie lange der Text beim Löschen eines Links ist (gleich wie im Dashboard)
enum DeleteText {
    static func link(_ project: Project?) -> String {
        guard let project else { return "" }
        return "„\(project.title)“ ist danach für alle weg, auch für den Kunden: \(project.shortLink) zeigt nur noch eine Fehlerseite. "
            + "Videos im Drive und bei Mux und alle Kommentare bleiben gespeichert, zurückholen kann TESS."
    }
}

/// Alles, was man mit einem Link machen kann (langes Drücken auf die Karte, Menü auf der Projektseite)
struct LinkMenuItems: View {
    let project: Project
    var open: (() -> Void)?
    /// Kundenansicht wie im Web, sonst spielt „Ansehen“ das erste Video
    var client: (() -> Void)?
    let delete: () -> Void
    @State private var store = Store.shared

    var body: some View {
        if let client, project.code != nil {
            Button(action: client) { Label("Projekt anzeigen", systemImage: "rectangle.grid.2x2") }
        } else if let first = project.videos.first {
            Button { store.play(project, first, source: nil) } label: { Label("Ansehen", systemImage: "play.rectangle") }
        }
        if let open { Button(action: open) { Label("Öffnen", systemImage: "rectangle.stack") } }
        if let link = project.link {
            Section {
                Button {
                    UIPasteboard.general.url = link
                    store.show("Link kopiert", symbol: "doc.on.doc")
                } label: { Label("Link kopieren", systemImage: "doc.on.doc") }
                ShareLink(item: link) { Label("Teilen", systemImage: "square.and.arrow.up") }
                Link(destination: link) { Label("In Safari öffnen", systemImage: "safari") }
            }
            Section {
                // Drive abgleichen (Ole, 22.11.2026): neue Videos aus dem Ordner holen
                Button { Task { await store.syncDrive(project) } } label: {
                    Label("Drive abgleichen", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(store.isSyncingDrive(project))
                // Im Drive öffnen (Ole, 01.12.2026): ein Ordner direkt, mehrere im Fenster
                Button { Task { await store.openDrive(project) } } label: { Label("Im Drive öffnen", systemImage: "folder") }
            }
            Section {
                Button(role: .destructive, action: delete) { Label("Link löschen", systemImage: "trash") }
            }
        }
    }
}

/// Fenster „Im Drive öffnen“ für Links mit mehreren Ordnern (wie im Web): pro Ordner Name, Ordner darüber und Zahl der Videos
struct DriveFoldersSheet: View {
    let request: DriveFoldersRequest
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetFrame(title: "Im Drive öffnen") {
            Text("\(request.title) · \(request.folders.count) Ordner").font(.system(size: 14)).foregroundStyle(Palette.muted)
            VStack(spacing: 8) {
                ForEach(request.folders) { folder in
                    Button {
                        Haptics.select()
                        if let url = folder.url { UIApplication.shared.open(url) }
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder").font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.text).frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(folder.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                                Text(detail(folder)).font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.muted)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("drive-ordner-\(folder.id)")
                }
            }
        }
    }

    private func detail(_ f: DriveFolder) -> String {
        let videos = f.videos == 0 ? "noch keine Videos auf der Seite" : (f.videos == 1 ? "1 Video" : "\(f.videos) Videos") + " auf der Seite"
        return f.parent.isEmpty ? videos : "in \(f.parent) · \(videos)"
    }
}

/// Status per langem Drücken auf ein Video, ohne erst den Player zu öffnen (Review 22.11.2026, seit 10.12.2026 vier Stufen, nur
/// in Pipeline Links: die Galerie zeigt keinen Status)
struct StatusMenuItems: View {
    let project: Project
    let video: Video

    var body: some View {
        if let code = project.code, project.isPipeline {
            let review = ReviewStore.of(code)
            let current = review.status(of: video)
            Section("Status") {
                ForEach(ReviewStatus.allCases) { option in
                    Button {
                        option == .online ? Haptics.check() : Haptics.select()
                        Task { await review.setStatus(option, for: video) }
                    } label: { Label(option.title, systemImage: option == current ? "checkmark" : option.symbol) }
                }
            }
        }
    }
}

extension Array where Element == Route {
    /// Zur Kundenansicht bzw. Verwaltung eines Links wechseln. Liegt das Gegenstück direkt davor, geht es zurück statt immer
    /// tiefer (Review 22.11.2026: Kundenansicht und Verwaltung stapelten sich endlos)
    mutating func switchTo(_ route: Route) {
        if count >= 2, self[count - 2] == route { removeLast() } else { append(route) }
    }
}
