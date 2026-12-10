import SwiftUI

/// Kategorien ordnen (im Web seit 01.12.2026, Ole: „Kategorien bzw. Unterordner über die UI anlegen und die Videos reinziehen“,
/// in der App am 01.12.2026 abends, Ole: „für einen Touchscreen auf dem iPhone optimiert“).
/// Für den Finger statt mit der Maus: Apples Liste im Bearbeiten Modus. Nur Ziehen und Ablegen (Ole, 01.12.2026: „den Button
/// Verschieben weg, nur Drag and Drop“): rechts an jedem Video der Griff, Antippen wählt mehrere aus, zieht man eines der
/// ausgewählten, kommen alle anderen in einem Stück mit. Namen direkt im Kopf ändern, ⋯ am Kopf für Nach oben, Nach unten, Auflösen. Erst „Fertig“ speichert,
/// sichtbar sofort, gespeichert im Hintergrund (Store.setCategories)
struct CategorySheet: View {
    let project: Project
    @State private var store = Store.shared
    @State private var rows: [Row]
    @State private var names: [UUID: String]
    /// Eigene Auswahl statt der von Apples Liste: dort lassen sich ausgewählte Zeilen nicht ziehen (getestet 01.12.2026)
    @State private var picked: Set<Int> = []
    /// Lage der Ablageflächen (Schlüssel = Kategorie) und der Köpfe darunter im Fenster, Bild für Bild gemessen (FrameProbe):
    /// schwebt ein Video über einer Fläche, öffnet die Liste direkt darunter eine Lücke, dann verschwindet die Fläche schon
    /// (Ole, 01.12.2026: „sobald man per Drag and Drop drüber ist, nicht erst beim Loslassen“). Den Finger selbst meldet iOS beim
    /// Ziehen am Griff nicht, ein eigener Beobachter am Fenster bekam einen Abbruch (getestet)
    @State private var areaFrames: [String: CGRect] = [:]
    @State private var rowFrames: [String: CGRect] = [:]
    @State private var editMode: EditMode = .active
    @FocusState private var focused: UUID?
    /// Neue Kategorie ins Bild holen, bevor ihr Name den Fokus bekommt (außerhalb des Bildes gibt es das Feld noch nicht)
    @State private var scrollTarget: UUID?
    @Environment(\.dismiss) private var dismiss

    struct Row: Identifiable, Hashable {
        enum Kind: Hashable { case loose, head(UUID), video(Int) }
        let kind: Kind
        var id: String {
            switch kind {
            case .loose: "ohne"
            case .head(let id): "k-\(id.uuidString)"
            case .video(let nr): "v-\(nr)"
            }
        }
        var isVideo: Bool { if case .video = kind { true } else { false } }
    }

    init(project: Project) {
        self.project = project
        var rows = [Row(kind: .loose)]
        var names: [UUID: String] = [:]
        let used = project.usedGroups
        // Galerie: ausgeblendete Platzhalter stehen nicht in der Liste, behalten beim Sichern aber ihre Kategorie
        rows += project.shownVideos.filter { !used.contains($0.group ?? "") }.map { Row(kind: .video($0.nr)) }
        for name in used {
            let id = UUID()
            names[id] = name
            rows.append(Row(kind: .head(id)))
            rows += project.shownVideos.filter { $0.group == name }.map { Row(kind: .video($0.nr)) }
        }
        // Noch keine Kategorie: gleich eine leere zum Hineinlegen, wie im Web
        if used.isEmpty {
            let id = UUID()
            names[id] = "Neue Kategorie"
            rows.append(Row(kind: .head(id)))
        }
        _rows = State(initialValue: rows)
        _names = State(initialValue: names)
    }

    private var heads: [UUID] { rows.compactMap { if case .head(let id) = $0.kind { id } else { nil } } }
    private var selectedVideos: [Int] {
        rows.compactMap { row in if case .video(let nr) = row.kind, picked.contains(nr) { nr } else { nil } }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section {
                    ForEach(rows) { row in
                        switch row.kind {
                        case .loose:
                            headRow(nil)
                        case .head(let id):
                            headRow(id).id(row.id)
                        case .video(let nr):
                            if let video = project.videos.first(where: { $0.nr == nr }) {
                                videoRow(video, last: isLastInBlock(row))
                            }
                        }
                    }
                    .onMove(perform: move)
                    // Als Zeile statt als Fußbereich der Liste: der hatte einen eigenen Grauton (Ole, 01.12.2026)
                    Button {
                        Haptics.select()
                        addGroup(focus: true)
                    } label: {
                        Label("Neue Kategorie", systemImage: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 18)
                            .frame(height: 46)
                            .overlay(Capsule().strokeBorder(Palette.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle())
                    // Mittig unter der Liste (Ole, 01.12.2026: „der neue Kategorien Button ist nicht mittig“)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 22)
                    .padding(.bottom, 12)
                    .background(FrameProbe { rowFrames["neu"] = $0 })
                    .accessibilityIdentifier("kategorie-neu")
                    .listRowBackground(Palette.canvas)
                    .listRowSeparator(.hidden)
                    .moveDisabled(true)
                    .deleteDisabled(true)
                }
                .listSectionSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Palette.canvas.ignoresSafeArea())
            .environment(\.editMode, $editMode)
            .scrollDismissesKeyboard(.interactively)
            .animation(.easeOut(duration: 0.18), value: hoveredArea)
            // Beim Tippen eines Namens nur die Tastatur, ohne Leiste darüber
            .safeAreaInset(edge: .bottom) { if focused == nil || !picked.isEmpty { bottomBar.transition(.opacity) } }
            .onChange(of: scrollTarget) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("k-\(id.uuidString)", anchor: .center) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { focused = id; scrollTarget = nil }
            }
            }
            .navigationTitle("Kategorien")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) {
                        Haptics.select()
                        dismiss()
                    } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Abbrechen")
                        .accessibilityIdentifier("kategorien-abbrechen")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", action: save)
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("kategorien-fertig")
                }
            }
        }
        .presentationDetents([.large])
        .presentationBackground(Palette.canvas)
        // Beim Ziehen am Griff nie aus Versehen das ganze Fenster nach unten wegwischen
        .interactiveDismissDisabled()
    }

    // MARK: Zeilen

    /// Kopf einer Kategorie (nil = Ohne Kategorie): Name direkt änderbar, Zahl, ⋯ mit Nach oben, Nach unten, Auflösen
    private func headRow(_ id: UUID?) -> some View {
        let count = count(after: id)
        // Leere Kategorie: die Ablagefläche gehört zum Kopf selbst (Ole, 01.12.2026: „die Area zum Reindroppen größer, leere Kategorien
        // mehr Platz“). Eine eigene gesperrte Zeile darunter nahm iOS nicht als Ziel an, auf der unteren Hälfte des Kopfs landet ein
        // Video dagegen sicher in dieser Kategorie. Neue Kategorien stehen so gleich mit Fläche da
        return VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
            if let id {
                TextField("Name", text: Binding(get: { names[id] ?? "" }, set: { names[id] = String($0.prefix(60)) }))
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .focused($focused, equals: id)
                    .submitLabel(.done)
                    .textInputAutocapitalization(.sentences)
                    .accessibilityLabel("Name der Kategorie")
                    .accessibilityIdentifier("kategorie-name")
            } else {
                Text("Ohne Kategorie")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 6)
            Text(count == 0 ? (id == nil ? "" : "leer") : "\(count)")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(Palette.faint)
            if let id {
                let i = heads.firstIndex(of: id) ?? 0
                Menu {
                    Button { shift(id, by: -1) } label: { Label("Nach oben", systemImage: "arrow.up") }.disabled(i == 0)
                    Button { shift(id, by: 1) } label: { Label("Nach unten", systemImage: "arrow.down") }.disabled(i == heads.count - 1)
                    Divider()
                    Button(role: .destructive) { dissolve(id) } label: { Label("Auflösen", systemImage: "minus.circle") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .frame(width: 40, height: 40)
                        .background(Palette.surface, in: Circle())
                        .contentShape(Circle())
                }
                .simultaneousGesture(TapGesture().onEnded { Haptics.select() })
                .accessibilityLabel("Mehr zur Kategorie")
                .accessibilityIdentifier("kategorie-mehr")
            }
        }
        if count == 0 && (id != nil || rows.count > 1) {
            // Landet ein Video darin, verblasst die Fläche unscharf und das Video rückt an ihren Platz (Ole, 01.12.2026)
            dropArea(id).transition(.modifier(active: BlurFade(on: true), identity: BlurFade(on: false)))
        }
        }
        .padding(.top, id == nil ? 6 : 22)
        .padding(.bottom, 6)
        .background(FrameProbe { rowFrames["k-\(id?.uuidString ?? "ohne")"] = $0 })
        .onDisappear { rowFrames["k-\(id?.uuidString ?? "ohne")"] = nil }
        .listRowBackground(Palette.canvas)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 14))
        // Kategorien ziehen am Griff ihre Videos mit, „Ohne Kategorie“ bleibt oben
        .moveDisabled(id == nil)
        .selectionDisabled(true)
        .deleteDisabled(true)
    }

    /// Letztes Video vor dem nächsten Kopf oder am Ende: ohne Linie darunter (sonst hing dort eine halbe Linie)
    private func isLastInBlock(_ row: Row) -> Bool {
        guard let i = rows.firstIndex(of: row) else { return true }
        return i == rows.count - 1 || !rows[i + 1].isVideo
    }

    /// Gestrichelte Ablagefläche einer leeren Kategorie: hier ablegen, und das Video steckt in der Kategorie darüber
    /// Welche Ablagefläche gerade unter einem gezogenen Video liegt: die Liste hat direkt unter ihr eine Lücke für das Video geöffnet
    private var hoveredArea: String? {
        areaFrames.first { _, area in
            // Die nächste Zeile darunter (Kopf oder „Neue Kategorie“): rückt sie mehr als eine halbe Videozeile weg, schwebt dort ein Video
            guard let below = rowFrames.values.filter({ $0.minY >= area.maxY - 2 }).min(by: { $0.minY < $1.minY }) else { return false }
            return below.minY - area.maxY > 44
        }?.key
    }

    private func dropArea(_ id: UUID?) -> some View {
        let key = id?.uuidString ?? "ohne"
        let hovered = hoveredArea == key
        return HStack(spacing: 8) {
            Image(systemName: "arrow.down.to.line").font(.system(size: 15, weight: .semibold))
            Text(id == nil ? "Hierher ziehen für ohne Kategorie" : "Videos hierher ziehen")
                .font(.system(size: 15, weight: .semibold))
        }
        .foregroundStyle(Palette.muted)
        .frame(maxWidth: .infinity)
        .frame(height: id == nil ? 64 : 104)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Palette.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        .background(Palette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.trailing, 4)
        .padding(.bottom, 4)
        .background(FrameProbe { areaFrames[key] = $0 })
        .onDisappear { areaFrames[key] = nil }
        // Darüber schwebend: Fläche verblasst unscharf, ihr Platz bleibt (sonst springt die Liste unter dem Finger)
        .opacity(hovered ? 0 : 1)
        .blur(radius: hovered ? 12 : 0)
        .accessibilityIdentifier(id == nil ? "ablage-ohne" : "ablage-kategorie")
    }

    private func videoRow(_ video: Video, last: Bool) -> some View {
        let on = picked.contains(video.nr)
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(on ? Palette.accent : Palette.faint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28)
            RemoteImage(url: video.thumbnail(width: 240))
                .frame(width: video.portrait ? 34 : 54, height: video.portrait ? 60 : 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .frame(width: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(video.title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .lineLimit(2)
                Text(video.portrait ? "Hochformat · \(Clock.text(video.duration))" : "Querformat · \(Clock.text(video.duration))")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            Haptics.select()
            withAnimation(.easeOut(duration: 0.15)) { if on { picked.remove(video.nr) } else { picked.insert(video.nr) } }
        }
        // Ausgewählte leicht grün, damit man sieht, was beim Ziehen mitkommt
        .listRowBackground(on ? Palette.accent.opacity(0.16) : Palette.field)
        .listRowSeparatorTint(Palette.line)
        .listRowSeparator(last ? .hidden : .visible, edges: .bottom)
        .listRowSeparator(.hidden, edges: .top)
        .deleteDisabled(true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("kategorie-video-\(video.nr)")
    }

    /// Unten nur ein Satz zur Bedienung, mit Auswahl die Zahl und „Aufheben“ (verschoben wird nur per Ziehen)
    private var bottomBar: some View {
        let n = selectedVideos.count
        return HStack(spacing: 10) {
            if n < 2 {
                Text("Am Griff rechts ziehen. Antippen wählt mehrere aus, die dann zusammen mitkommen.")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 6)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(n) Videos ausgewählt")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text)
                    Text("Eines am Griff ziehen, alle kommen mit")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                }
                .padding(.leading, 6)
                Spacer(minLength: 4)
                Button {
                    Haptics.select()
                    withAnimation { picked = [] }
                } label: {
                    Text("Aufheben")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 16)
                        .frame(height: 42)
                        .background(Palette.surface, in: Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("auswahl-aufheben")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 64)
        .glassEffect(.regular, in: Capsule())
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        .animation(.spring(response: 0.3, dampingFraction: 0.9), value: n)
    }

    // MARK: Ändern

    private func displayName(_ id: UUID) -> String {
        let name = (names[id] ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Ohne Namen" : name
    }

    private func headIndex(_ id: UUID?) -> Int? {
        let kind: Row.Kind = id.map { .head($0) } ?? .loose
        return rows.firstIndex { row in row.kind == kind }
    }

    /// Videos unter einem Kopf (nil = Ohne Kategorie)
    private func count(after id: UUID?) -> Int {
        guard let start = headIndex(id) else { return 0 }
        return rows[(start + 1)...].prefix { $0.isVideo }.count
    }

    /// Ende des Blocks eines Kopfs (Stelle hinter seinem letzten Video)
    private func blockEnd(_ id: UUID?) -> Int {
        guard let start = headIndex(id) else { return rows.count }
        return start + 1 + count(after: id)
    }

    private func move(_ from: IndexSet, _ to: Int) {
        Haptics.select()
        // Eine Kategorie am Griff: ihr ganzer Block (Kopf und Videos) wandert, und zwar nur zwischen ganze Blöcke
        if let src = from.first, from.count == 1, case .head(let id) = rows[src].kind {
            let end = blockEnd(id)
            guard to < src || to > end else { return }  // auf sich selbst fallen gelassen
            let block = Array(rows[src..<end])
            var rest = rows
            rest.removeSubrange(src..<end)
            let dest = to > src ? to - block.count : to
            var bounds = rest.indices.filter { if case .head = rest[$0].kind { true } else { false } }
            bounds.append(rest.count)
            let target = to > src ? (bounds.first { $0 >= dest } ?? rest.count) : (bounds.last { $0 <= dest } ?? bounds.first ?? rest.count)
            rest.insert(contentsOf: block, at: target)
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { rows = rest }
            return
        }
        // Ein ausgewähltes Video gezogen und mehrere ausgewählt: alle ausgewählten landen in einem Stück an der Stelle, in ihrer Reihenfolge
        let group = Set(selectedVideos)
        if let src = from.first, from.count == 1, case .video(let nr) = rows[src].kind, group.contains(nr), group.count > 1 {
            // Anker: die erste Zeile ab der Ablagestelle, die nicht mitwandert (nil = ganz ans Ende)
            let anchor = rows[min(to, rows.count)...].first { row in
                if case .video(let n) = row.kind { !group.contains(n) } else { true }
            }
            let moving = rows.filter { if case .video(let n) = $0.kind { group.contains(n) } else { false } }
            var rest = rows.filter { !moving.contains($0) }
            let at = anchor.flatMap { rest.firstIndex(of: $0) } ?? rest.count
            rest.insert(contentsOf: moving, at: max(at, 1))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { rows = rest; picked = [] }
            Haptics.done()
            return
        }
        var next = rows
        next.move(fromOffsets: from, toOffset: to)
        // „Ohne Kategorie“ bleibt immer oben, was darüber landet, gehört dazu
        if let i = next.firstIndex(where: { $0.kind == .loose }), i != 0 {
            let loose = next.remove(at: i)
            next.insert(loose, at: 0)
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { rows = next }
    }

    @discardableResult
    private func addGroup(focus: Bool = false) -> UUID {
        let id = UUID()
        var name = "Neue Kategorie", n = 2
        while names.values.contains(where: { $0.lowercased() == name.lowercased() }) { name = "Neue Kategorie \(n)"; n += 1 }
        names[id] = name
        withAnimation { rows.append(Row(kind: .head(id))) }
        if focus { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { scrollTarget = id } }
        return id
    }

    /// Kategorie samt ihren Videos eine Stelle nach oben oder unten
    private func shift(_ id: UUID, by step: Int) {
        let order = heads
        guard let i = order.firstIndex(of: id), order.indices.contains(i + step) else { return }
        Haptics.select()
        let other = order[i + step]
        let (first, second) = step < 0 ? (other, id) : (id, other)
        guard let a = rows.firstIndex(where: { $0.kind == .head(first) }) else { return }
        let firstBlock = Array(rows[a..<blockEnd(first)])
        guard let b = rows.firstIndex(where: { $0.kind == .head(second) }) else { return }
        let secondBlock = Array(rows[b..<blockEnd(second)])
        withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
            rows.replaceSubrange(a..<(a + firstBlock.count + secondBlock.count), with: secondBlock + firstBlock)
        }
    }

    /// Auflösen: die Videos kommen nach Ohne Kategorie, der Kopf ist weg
    private func dissolve(_ id: UUID) {
        guard let start = rows.firstIndex(where: { $0.kind == .head(id) }) else { return }
        Haptics.select()
        let videos = Array(rows[(start + 1)..<blockEnd(id)])
        withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
            rows.removeSubrange(start..<blockEnd(id))
            rows.insert(contentsOf: videos, at: blockEnd(nil))
            names[id] = nil
        }
    }

    private func save() {
        focused = nil
        var groups: [CategoryPlan.Group] = []
        for row in rows {
            switch row.kind {
            case .loose: continue
            case .head(let id):
                let name = (names[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                groups.append(CategoryPlan.Group(name: name, videos: []))
            case .video(let nr):
                if !groups.isEmpty { groups[groups.count - 1].videos.append(nr) }
            }
        }
        // Ausgeblendete Platzhalter einer Galerie bleiben in ihrer Kategorie (Ole: Art wechseln löscht nie etwas)
        for hidden in project.videos where !project.shownVideos.contains(where: { $0.id == hidden.id }) {
            guard let name = hidden.group else { continue }
            if let i = groups.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) { groups[i].videos.append(hidden.nr) }
            else { groups.append(CategoryPlan.Group(name: name, videos: [hidden.nr])) }
        }
        let plan = CategoryPlan(groups: groups)
        if let problem = plan.problem {
            Haptics.error()
            store.show(problem, error: true)
            return
        }
        Haptics.done()
        if plan != CategoryPlan(project) { store.setCategories(project, plan, done: "Gespeichert") }
        dismiss()
    }
}

/// Ablagefläche verschwindet weich: blasser, unscharf und etwas kleiner
private struct BlurFade: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.opacity(on ? 0 : 1).blur(radius: on ? 10 : 0).scaleEffect(on ? 0.94 : 1)
    }
}

/// Meldet die Lage dieser Stelle im Fenster, sobald sie sich ändert, auch wenn UIKit die Zeile verschiebt (beim Ziehen am Griff
/// bewegt die Liste ihre Zellen selbst, SwiftUI erfährt davon nichts). Prüft bis zu 30 mal pro Sekunde, nur solange sichtbar
struct FrameProbe: UIViewRepresentable {
    var changed: (CGRect) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.changed = changed
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.changed = changed }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.stop() }

    final class ProbeView: UIView {
        var changed: ((CGRect) -> Void)?
        private var link: CADisplayLink?
        private var last = CGRect.null

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stop()
            guard window != nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick() {
            guard window != nil else { return }
            let frame = convert(bounds, to: nil)
            guard last.isNull || abs(frame.minY - last.minY) > 0.5 || abs(frame.maxY - last.maxY) > 0.5 else { return }
            last = frame
            changed?(frame)
        }
    }
}
