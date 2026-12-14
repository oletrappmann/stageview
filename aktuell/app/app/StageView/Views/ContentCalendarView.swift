import AVKit
import SwiftUI

// Content Kalender in der Kundenansicht eines Pipeline Links, nachgebaut nach der Handy Ansicht im Web (projekt.html, Abschnitt
// „Content Kalender am Handy“, Ole 13.12.2026 Entwurf A, Feinschliff 14.12.2026): oben Monat mit ‹ › und Wochenstreifen (Punkt grün
// online, weiß geplant, Ring Entwurf, heute grün), darunter ab dem gewählten Tag jeder Tag mit Video als Karte, freie Tage als dünne
// gestrichelte Linie (ab drei am Stück zusammengefasst), am Ende „x Videos noch ohne Termin“ als großer Block (nicht schwebend) und
// eine leise Zeile, dass der Kalender auch Videos aus anderen Links zeigt. Antippen öffnet ein Blatt mit Video, Termin, Monat zum
// Antippen, Uhrzeit als Viertelstunden Liste und Caption. Höchstens drei Videos pro Tag. Test Reels zeigt der Kalender nie.

private enum CK {
    static let panel = Color(UIColor(hex: 0x1E1E1C))
    static let panel2 = Color(UIColor(hex: 0x2A2A27))
    static let ink = Color(UIColor(hex: 0xF3F2EE))
    static let sage = Color(UIColor(hex: 0x93AA98))
    static let forest = Color(UIColor(hex: 0x48514A))
    static let beige = Color(UIColor(hex: 0xD9C3A5))
    static let copper = Color(UIColor(hex: 0xC4855A))
    static let muted = ink.opacity(0.55)
    static let faint = ink.opacity(0.36)
}

/// Was als Blatt offen ist: ein Video oder die Liste „Noch ohne Termin“
private enum CalSheet: Identifiable, Hashable {
    case entry(String)
    case undated
    var id: String { if case .entry(let s) = self { return "e-" + s }; return "ohne" }
}

struct ContentCalendarView: View {
    let project: Project
    @State private var cal: CalendarStore
    @State private var store = Store.shared
    @State private var weekStart = ""
    @State private var from = ""
    @State private var sheet: CalSheet?
    /// Nach „Video ansehen“: wenn der Player zu ist, geht das Blatt dieses Videos wieder auf (wie im Web, sv-zurueck)
    @State private var reopen: String?

    init(project: Project) {
        self.project = project
        _cal = State(initialValue: CalendarStore.of(project.code ?? ""))
    }

    var body: some View {
        Group {
            if let data = cal.data {
                content(data)
            } else if cal.missing {
                message("Noch kein Content Kalender", "Für \(project.customerName) ist der Content Kalender noch nicht eingerichtet. Sobald Metricool verbunden ist, steht der Plan hier.")
            } else if cal.failed {
                message("Der Kalender lädt gerade nicht", "Bitte gleich noch einmal versuchen.", retry: true)
            } else {
                skeleton
            }
        }
        .task(id: project.code) {
            await cal.load(force: true)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                if sheet == nil && store.playing == nil { await cal.load(force: true) }
            }
        }
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .entry(let id):
                    CalEntrySheet(cal: cal, project: project, startID: id) { entry in watch(entry) }
                case .undated:
                    UndatedSheet(cal: cal) { id in sheet = .entry(id) }
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(CK.panel)
            .presentationCornerRadius(28)
        }
        .onChange(of: store.playing == nil) { _, closed in
            guard closed, let id = reopen else { return }
            reopen = nil
            Task { try? await Task.sleep(for: .milliseconds(350)); sheet = .entry(id) }
        }
    }

    // MARK: Ansicht

    private func content(_ d: CalData) -> some View {
        let today = d.today
        let week = weekStart.isEmpty ? CalDay.monday(today) : weekStart
        let start = from.isEmpty ? today : from
        let byDay = Dictionary(grouping: d.entries.filter { $0.day != nil }) { $0.day! }
        return VStack(alignment: .leading, spacing: 0) {
            header(week: week, start: start, today: today)
            strip(week: week, start: start, today: today, byDay: byDay)
                .padding(.top, 8)
            list(d, start: start, today: today, byDay: byDay)
                .padding(.top, 14)
            if !d.undated.isEmpty { undatedBlock(d.undated).padding(.top, 24) }
            Text("Dieser Kalender zeigt alle Videos, die eingeplant oder bereit zum Posten sind, auch aus anderen Content Days. Nicht nur die Videos aus diesem Link.")
                .font(.system(size: 13))
                .foregroundStyle(CK.faint)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 6)
                .padding(.top, 18)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("content-kalender")
    }

    private func header(week: String, start: String, today: String) -> some View {
        let middle = CalDay.plus(week, 3)
        let atToday = week == CalDay.monday(today) && start == today
        return HStack(spacing: 8) {
            Text("\(CalDay.months[CalDay.monthIndex(middle)]) \(String(CalDay.year(middle)))")
                .font(.system(size: 17, weight: .bold))
                .tracking(-0.25)
                .foregroundStyle(CK.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !atToday {
                Button {
                    Haptics.select()
                    withAnimation(.smooth(duration: 0.3)) { weekStart = CalDay.monday(today); from = today }
                } label: {
                    Text("Heute").font(.system(size: 15, weight: .semibold)).foregroundStyle(CK.ink)
                        .padding(.horizontal, 16).frame(height: 40)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
                .accessibilityIdentifier("kalender-heute")
            }
            stepButton(-1, week: week, today: today)
            stepButton(1, week: week, today: today)
        }
        .padding(.horizontal, 2)
    }

    private func stepButton(_ n: Int, week: String, today: String) -> some View {
        Button {
            Haptics.select()
            let w = CalDay.plus(week, 7 * n)
            withAnimation(.smooth(duration: 0.3)) { weekStart = w; from = w == CalDay.monday(today) ? today : w }
        } label: {
            Image(systemName: n < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(CK.ink)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(n < 0 ? "Woche davor" : "Woche danach")
        .accessibilityIdentifier(n < 0 ? "kalender-zurueck" : "kalender-weiter")
    }

    /// Wochenstreifen: Kürzel, Tag im Kreis, darunter bis zu drei Punkte
    private func strip(week: String, start: String, today: String, byDay: [String: [CalEntry]]) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                let t = CalDay.plus(week, i), posts = byDay[t] ?? []
                Button {
                    Haptics.select()
                    withAnimation(.smooth(duration: 0.3)) { from = t; weekStart = week }
                } label: {
                    VStack(spacing: 3) {
                        Text(CalDay.short[i].uppercased())
                            .font(.system(size: 11, weight: .semibold)).tracking(0.4)
                            .foregroundStyle(CK.faint)
                        Text("\(CalDay.dayNumber(t))")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(t == today ? Color(UIColor(hex: 0x10130F)) : t < today ? CK.muted : CK.ink)
                            .frame(width: 34, height: 34)
                            .background { if t == today { Circle().fill(CK.sage) } }
                            .overlay { if t == start && t != today { Circle().strokeBorder(CK.ink.opacity(0.5), lineWidth: 1.5) } }
                        HStack(spacing: 3) {
                            ForEach(Array(posts.prefix(CalDay.maxPerDay).enumerated()), id: \.offset) { _, p in dot(p) }
                        }
                        .frame(height: 7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(CalDay.long(t) + (posts.isEmpty ? "" : ", " + Plural.count(posts.count, "Video", "Videos")))
            }
        }
    }

    @ViewBuilder
    private func dot(_ p: CalEntry) -> some View {
        if p.isDraft {
            Circle().strokeBorder(CK.ink.opacity(0.55), lineWidth: 1.5).frame(width: 7, height: 7)
        } else {
            Circle().fill(p.isOnline ? CK.sage : CK.ink).frame(width: 7, height: 7)
        }
    }

    /// Tage ab dem gewählten Tag: Tage mit Video als Überschrift plus Karten, freie Tage als Linie (ab drei zusammengefasst)
    private func list(_ d: CalData, start: String, today: String, byDay: [String: [CalEntry]]) -> some View {
        let days = byDay.keys.sorted()
        let last = days.last ?? ""
        let until = last > CalDay.plus(start, 6) ? last : CalDay.plus(start, 6)
        var rows: [DayRow] = []
        var free: [String] = []
        var cards = 0
        func flush() {
            guard !free.isEmpty else { return }
            if free.count >= 3 {
                let a = free[0], z = free[free.count - 1]
                let am = a.dropFirst(5).prefix(2) != z.dropFirst(5).prefix(2) ? " " + CalDay.mon(a) : ""
                rows.append(.free("\(CalDay.dayNumber(a)).\(am) bis \(CalDay.dayNumber(z)). \(CalDay.mon(z))", id: a))
            } else {
                for t in free { rows.append(.free(CalDay.tag(t), id: t)) }
            }
            free = []
        }
        var t = start
        var guardCount = 0
        while t <= until && guardCount < 400 {
            guardCount += 1
            if let posts = byDay[t] {
                flush()
                cards += posts.count
                rows.append(.day(t, posts))
            } else if t >= today && t <= last {
                free.append(t)
            }
            t = CalDay.plus(t, 1)
        }
        flush()
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                switch row {
                case .day(let day, let posts):
                    dayHead(day, count: posts.count, today: today)
                    VStack(spacing: 8) {
                        ForEach(posts) { e in
                            CalCard(entry: e, cal: cal) { sheet = .entry(e.id) }
                        }
                    }
                case .free(let label, _):
                    HStack(spacing: 10) {
                        Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(CK.muted).fixedSize()
                        Line().stroke(CK.ink.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 4])).frame(height: 1)
                        Text("frei").font(.system(size: 12.5)).foregroundStyle(CK.faint)
                    }
                    .frame(height: 30)
                    .padding(.horizontal, 2)
                    .padding(.top, 4)
                }
            }
            Text(cards > 0 ? "Danach ist noch nichts geplant." : "Ab hier ist noch nichts geplant. Sobald wir die nächsten Videos einplanen, stehen sie hier.")
                .font(.system(size: 12.5))
                .foregroundStyle(CK.faint)
                .padding(.horizontal, 2)
                .padding(.top, 14)
        }
    }

    private func dayHead(_ day: String, count: Int, today: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(CalDay.tag(day)) \(CalDay.mon(day))").font(.system(size: 13, weight: .semibold)).foregroundStyle(CK.ink)
            if day == today {
                Text("Heute").font(.system(size: 12, weight: .semibold)).foregroundStyle(CK.sage)
            } else if day == CalDay.plus(today, 1) {
                Text("Morgen").font(.system(size: 12, weight: .semibold)).foregroundStyle(CK.sage)
            }
            Spacer(minLength: 0)
            if count > 1 { Text("\(count) Videos").font(.system(size: 12, weight: .semibold)).foregroundStyle(CK.muted) }
        }
        .padding(.horizontal, 2)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    /// „2 Videos noch ohne Termin“ als großer Block am Ende der Liste (Ole 14.12.2026: nicht mehr schwebend, „kommt erst unten“)
    private func undatedBlock(_ list: [CalEntry]) -> some View {
        Button {
            Haptics.press()
            sheet = .undated
        } label: {
            HStack(spacing: 16) {
                HStack(spacing: -15) {
                    ForEach(Array(list.prefix(3).enumerated()), id: \.offset) { _, e in
                        CalThumb(entry: e, cal: cal, small: true)
                            .frame(width: 44, height: 78)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color(UIColor(hex: 0x2E2E2B)), lineWidth: 1.5))
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(Plural.count(list.count, "Video", "Videos"))
                        .font(.system(size: 22, weight: .bold)).tracking(-0.4).foregroundStyle(CK.ink)
                    Text("noch ohne Termin").font(.system(size: 15.5, weight: .semibold)).foregroundStyle(CK.ink.opacity(0.86))
                    Text("Antippen zum Einplanen").font(.system(size: 14)).foregroundStyle(CK.muted).padding(.top, 1)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").font(.system(size: 16, weight: .semibold)).foregroundStyle(CK.muted)
            }
            .padding(.leading, 14)
            .padding(.trailing, 18)
            .frame(height: 108)
            .background(LinearGradient(colors: [.white.opacity(0.11), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityIdentifier("kalender-ohne-termin")
    }

    private var skeleton: some View {
        VStack(spacing: 12) {
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: i == 0 ? 29 : 20, style: .continuous)
                    .fill(.white.opacity(0.035))
                    .frame(height: i == 0 ? 58 : 76)
            }
        }
        .phaseAnimator([0.55, 1]) { v, phase in v.opacity(phase) } animation: { _ in .easeInOut(duration: 1.1) }
        .padding(.horizontal, 2)
        .accessibilityLabel("Kalender lädt")
    }

    private func message(_ title: String, _ text: String, retry: Bool = false) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar").font(.system(size: 26, weight: .regular)).foregroundStyle(CK.muted)
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(CK.ink)
            Text(text).font(.system(size: 14)).foregroundStyle(CK.muted).multilineTextAlignment(.center)
            if retry {
                Button {
                    Haptics.select()
                    Task { await cal.load(force: true) }
                } label: { CapsuleButtonLabel(title: "Neu laden", symbol: "arrow.clockwise", height: 40).frame(width: 170) }
                    .buttonStyle(PressStyle())
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .padding(.horizontal, 18)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Video ansehen

    /// Im Player der App (wie im Web die echte StageView Videoseite), danach geht das Blatt wieder auf. Ohne StageView Video spielt
    /// Apples Player im Vollbild
    private func watch(_ e: CalEntry) {
        if let url = e.stageview, let found = Self.resolve(url) {
            reopen = e.id
            sheet = nil
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                store.play(found.0, found.1, source: nil)
            }
        } else if let id = e.video, let url = URL(string: "https://stream.mux.com/\(id).m3u8") {
            MuxFullscreen.play(url)
        }
    }

    /// videos.stagecraft.media/<code>/<nr> → Link und Video aus der Übersicht
    static func resolve(_ url: URL) -> (Project, Video)? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2, let nr = Int(parts[1]), let project = Store.shared.project(code: parts[0]),
              let video = project.videos.first(where: { $0.nr == nr }) else { return nil }
        return (project, video)
    }
}

private enum DayRow: Identifiable {
    case day(String, [CalEntry])
    case free(String, id: String)
    var id: String {
        switch self {
        case .day(let d, _): "d-" + d
        case .free(_, let id): "f-" + id
        }
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: 0, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) } }
}

// MARK: Karte und Bild

/// Bild eines Eintrags: Vorschaubild, sonst bei Entwürfen die dunkle Platzhalter Vorschau mit Status
private struct CalThumb: View {
    let entry: CalEntry
    let cal: CalendarStore
    var small = false

    var body: some View {
        if let url = cal.imageURL(entry.image) {
            RemoteImage(url: url, placeholder: CK.panel2)
        } else if let id = entry.video {
            RemoteImage(url: URL(string: "https://image.mux.com/\(id)/thumbnail.webp?width=240&time=1"), placeholder: CK.panel2)
        } else if entry.isDraft {
            PlaceholderSign(status: small ? nil : entry.reviewStatus)
        } else {
            CK.panel2
        }
    }
}

/// Karte wie .ckh-karte: Bild 46 × 82, Uhrzeit mit Stand, Titel, darunter Status (Entwurf) oder Netzwerke, Pfeil
private struct CalCard: View {
    let entry: CalEntry
    let cal: CalendarStore
    let open: () -> Void

    var body: some View {
        let e = entry
        Button {
            Haptics.press()
            open()
        } label: {
            HStack(spacing: 12) {
                CalThumb(entry: e, cal: cal)
                    .opacity(e.isOnline ? 0.85 : 1)
                    .frame(width: 46, height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    if let time = e.time, e.day != nil {
                        Text(time + (e.isOnline ? " · Online" : e.isDraft ? "" : " · Geplant"))
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(e.isOnline ? CK.sage : CK.muted)
                    }
                    Text(e.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(e.isDraft ? CK.ink.opacity(0.86) : CK.ink)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    if e.isDraft {
                        CalChip(title: e.reviewStatus.title, color: e.reviewStatus.color, small: true)
                        if e.day == nil, let link = e.linkTitle, !link.isEmpty {
                            Text(link).font(.system(size: 12)).foregroundStyle(CK.faint).lineLimit(1)
                        }
                    } else if !e.networks.isEmpty {
                        Text(e.networks.map { CalDay.netNames[$0.net] ?? $0.net }.joined(separator: ", "))
                            .font(.system(size: 12)).foregroundStyle(CK.faint).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(CK.faint)
            }
            .padding(.leading, 7)
            .padding(.trailing, 12)
            .padding(.vertical, 7)
            .background { background }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .accessibilityIdentifier("kalender-karte")
    }

    @ViewBuilder
    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if entry.isDraft {
            shape.fill(.white.opacity(0.015))
                .overlay(shape.strokeBorder(CK.ink.opacity(0.24), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        } else if entry.isOnline {
            shape.fill(.white.opacity(0.035)).overlay(shape.strokeBorder(.white.opacity(0.05), lineWidth: 0.5))
        } else {
            shape.fill(LinearGradient(colors: [.white.opacity(0.13), .white.opacity(0.055)], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        }
    }
}

/// Stand als Pille wie .st im Web: Punkt in der Farbe, Grund daraus gemischt
private struct CalChip: View {
    let title: String
    let color: Color
    var small = false

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: small ? 6 : 7, height: small ? 6 : 7)
            Text(title).lineLimit(1)
        }
        .font(.system(size: small ? 11.5 : 13, weight: .semibold))
        .foregroundStyle(CK.ink)
        .padding(.leading, small ? 8 : 10)
        .padding(.trailing, small ? 9 : 12)
        .frame(height: small ? 22 : 30)
        .background(color.opacity(0.2), in: Capsule())
        .background(.white.opacity(0.06), in: Capsule())
        .fixedSize()
    }
}

// MARK: Plattformen (Ole 14.12.2026: „nur die drei Icons, die leuchten oder nicht leuchten“)

/// Instagram, TikTok, YouTube als runde Plakette: grün leuchtend = dort online, weiß = eingeplant, grau = nicht dabei
private struct PlatformBadges: View {
    let entry: CalEntry

    var body: some View {
        HStack(spacing: 6) {
            ForEach(["instagram", "tiktok", "youtube"], id: \.self) { net in
                let n = entry.networks.first { $0.net == net }
                let state = n?.url != nil ? 2 : n != nil ? 1 : 0
                NetGlyph(net: net)
                    .foregroundStyle(state == 2 ? Color(UIColor(hex: 0x10130F)) : state == 1 ? CK.ink.opacity(0.92) : CK.ink.opacity(0.28))
                    .frame(width: 15, height: 15)
                    .frame(width: 30, height: 30)
                    .background {
                        if state == 2 {
                            Circle().fill(CK.sage).shadow(color: CK.sage.opacity(0.75), radius: 8)
                        } else if state == 1 {
                            Circle().fill(.white.opacity(0.08)).overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        } else {
                            Circle().fill(.white.opacity(0.035)).overlay(Circle().strokeBorder(.white.opacity(0.07), lineWidth: 1))
                        }
                    }
                    .accessibilityLabel((CalDay.netNames[net] ?? net) + (state == 2 ? ": online" : state == 1 ? ": eingeplant, geht noch raus" : ": nicht dabei"))
            }
        }
    }
}

/// Die drei Zeichen wie im Web (24er Raster, Strich 2)
private struct NetGlyph: View {
    let net: String

    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 24
            ctx.scaleBy(x: s, y: s)
            let style = StrokeStyle(lineWidth: net == "tiktok" ? 2.2 : 2, lineCap: .round, lineJoin: .round)
            switch net {
            case "instagram":
                ctx.stroke(Path(roundedRect: CGRect(x: 3.5, y: 3.5, width: 17, height: 17), cornerRadius: 5), with: .foreground, style: style)
                ctx.stroke(Path(ellipseIn: CGRect(x: 8, y: 8, width: 8, height: 8)), with: .foreground, style: style)
            case "tiktok":
                var p = Path()
                p.move(to: CGPoint(x: 14.5, y: 3.5))
                p.addLine(to: CGPoint(x: 14.5, y: 14.5))
                p.addArc(center: CGPoint(x: 10.75, y: 14.5), radius: 3.75, startAngle: .degrees(0), endAngle: .degrees(270), clockwise: false)
                p.move(to: CGPoint(x: 14.5, y: 3.5))
                p.addCurve(to: CGPoint(x: 19.5, y: 8.4), control1: CGPoint(x: 14.9, y: 6.2), control2: CGPoint(x: 16.8, y: 8.1))
                ctx.stroke(p, with: .foreground, style: style)
            default:
                ctx.stroke(Path(roundedRect: CGRect(x: 2.5, y: 5.5, width: 19, height: 13), cornerRadius: 4), with: .foreground, style: style)
                var t = Path()
                t.move(to: CGPoint(x: 10.2, y: 9.3)); t.addLine(to: CGPoint(x: 10.2, y: 14.7)); t.addLine(to: CGPoint(x: 14.8, y: 12)); t.closeSubpath()
                ctx.fill(t, with: .foreground)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Blatt eines Videos

/// Wie ckhFensterHtml: oben Stand, Plattformen und Schließen, darunter großes Vorschaubild mit Titel, Termin und „Video ansehen“,
/// dann (wenn verschiebbar) „Neuer Tag“ als Monat zum Antippen und die Uhrzeit, Hinweise und Knöpfe, unten die Caption
private struct CalEntrySheet: View {
    let cal: CalendarStore
    let project: Project
    let startID: String
    let watch: (CalEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var store = Store.shared
    @State private var id = ""
    @State private var day = ""
    @State private var time = "17:00"
    @State private var month = ""
    @State private var running = false
    @State private var result: (text: String, detail: String)?
    @State private var error: String?
    @State private var timeOpen = false
    // Caption
    @State private var editing = false
    @State private var draft = ""
    @State private var savingCaption = false
    @State private var captionError: String?
    @State private var captionSaved: String?
    @State private var copied = false
    // Passwort
    @State private var askPassword = false
    @State private var afterPassword: Pending?

    private enum Pending { case move, caption }

    /// Passwort Fenster ohne Apples Hochfahren, es blendet sich selbst ein (wie die Rückfragen)
    private func openPassword(_ next: Pending) {
        afterPassword = next
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { askPassword = true }
    }

    private var entry: CalEntry? { cal.data?.entry(id.isEmpty ? startID : id) }
    private var today: String { cal.data?.today ?? String(CalDay.berlinNow().prefix(10)) }
    private var needsPassword: Bool { (cal.data?.hasLink ?? false) && !(cal.data?.allowed ?? false) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let e = entry {
                    topBar(e)
                    head(e)
                    if e.canMove { chooser(e) }
                    rest(e)
                    if !e.isDraft { caption(e) }
                } else {
                    topBarEmpty
                    Text("Dieses Video steht nicht mehr im Kalender.")
                        .font(.system(size: 15)).foregroundStyle(CK.muted)
                        .padding(.top, 20)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 34)
        }
        .scrollDismissesKeyboard(.interactively)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: start)
        .fullScreenCover(isPresented: $askPassword) {
            CalPasswordDialog(cal: cal, customerID: project.customerFolder, customerName: customerFirstName) { ok in
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { askPassword = false }
                guard ok, let next = afterPassword else { afterPassword = nil; return }
                afterPassword = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(200))
                    switch next {
                    case .move: move()
                    case .caption: saveCaption()
                    }
                }
            }
            .presentationBackground(.clear)
        }
    }

    private var customerFirstName: String {
        store.customers.first { $0.id == project.customerFolder }?.firstName ?? project.customerName.split(separator: " ").first.map(String.init) ?? "dem Kunden"
    }

    private func start() {
        guard id.isEmpty, let e = cal.data?.entry(startID) else { return }
        id = e.id
        day = e.day ?? ""
        time = e.time ?? "17:00"
        month = String((day.isEmpty || day < today ? today : day).prefix(7))
    }

    // MARK: Kopf

    private var topBarEmpty: some View {
        HStack { Spacer(); closeButton }
    }

    private var closeButton: some View {
        Button {
            Haptics.select()
            dismiss()
        } label: {
            Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(CK.ink)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Schließen")
        .accessibilityIdentifier("kalender-blatt-zu")
    }

    private func topBar(_ e: CalEntry) -> some View {
        HStack(spacing: 10) {
            chip(e)
            if !e.isDraft && !e.networks.isEmpty { PlatformBadges(entry: e) }
            Spacer(minLength: 0)
            closeButton
        }
        .padding(.bottom, 14)
    }

    private func chip(_ e: CalEntry) -> CalChip {
        if e.isDraft { return CalChip(title: e.reviewStatus.title, color: e.reviewStatus.color) }
        if e.isOnline { return CalChip(title: "Online", color: CK.sage) }
        if e.isGoingOut { return CalChip(title: "Geht gerade raus", color: CK.sage) }
        return CalChip(title: "Eingeplant", color: CK.ink)
    }

    private func head(_ e: CalEntry) -> some View {
        let canWatch = (e.stageview.flatMap(ContentCalendarView.resolve) != nil) || e.video != nil
        return HStack(alignment: .top, spacing: 16) {
            Button {
                guard canWatch else { return }
                Haptics.press()
                watch(e)
            } label: {
                CalThumb(entry: e, cal: cal)
                    .frame(width: 108, height: 192)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                    .overlay { if canWatch { PlayDisc(size: 44) } }
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .disabled(!canWatch)
            VStack(alignment: .leading, spacing: 6) {
                Text(e.title)
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(CK.ink)
                    .lineLimit(3)
                Text(termText(e))
                    .font(.system(size: 14.5).monospacedDigit())
                    .foregroundStyle(CK.muted)
                if (e.isPlanned || e.isDraft) && !e.movable && !e.reason.isEmpty {
                    Text(e.reason)
                        .font(.system(size: 13.5)).foregroundStyle(CK.muted)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Spacer(minLength: 10)
                if canWatch {
                    Button {
                        Haptics.press()
                        watch(e)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill").font(.system(size: 13, weight: .semibold))
                            Text("Video ansehen").font(.system(size: 15.5, weight: .semibold))
                        }
                        .foregroundStyle(CK.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(.white.opacity(0.1), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
                    }
                    .buttonStyle(PressStyle(scale: 0.97))
                    .accessibilityIdentifier("kalender-video-ansehen")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 192, alignment: .topLeading)
        }
    }

    /// „Reserviert · Di 16. Dez · 17:00 Uhr“ bzw. „Noch ohne Termin · Content Day 12.12.“
    private func termText(_ e: CalEntry) -> String {
        if let w = e.when, w.count >= 16 {
            return (e.isDraft ? "Reserviert · " : "") + "\(CalDay.tag(String(w.prefix(10)))) \(CalDay.mon(w)) · \(w.suffix(5)) Uhr"
        }
        return "Noch ohne Termin" + (e.linkTitle.map { " · " + $0 } ?? "")
    }

    // MARK: Neuer Tag und Uhrzeit

    private func chooser(_ e: CalEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(e.when != nil ? "Neuer Tag" : "Tag wählen")
                Spacer()
                if !day.isEmpty && day != e.day { Text("\(CalDay.tag(day)) \(CalDay.mon(day)), \(time)").monospacedDigit() }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(CK.muted)
            .padding(.top, 18)
            .padding(.bottom, 8)
            monthGrid(e)
            HStack(spacing: 12) {
                Text("Uhrzeit").font(.system(size: 13, weight: .semibold)).foregroundStyle(CK.muted)
                Spacer()
                Button {
                    Haptics.select()
                    timeOpen = true
                } label: {
                    Text(time)
                        .font(.system(size: 16, weight: .medium).monospacedDigit())
                        .foregroundStyle(CK.ink)
                        .frame(width: 96, height: 38)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Uhrzeit \(time)")
                .accessibilityIdentifier("kalender-uhrzeit")
                .popover(isPresented: $timeOpen, arrowEdge: .bottom) {
                    QuarterList(selected: time) { t in
                        timeOpen = false
                        if t != time { time = t; result = nil; error = nil }
                    }
                    .presentationCompactAdaptation(.popover)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(minHeight: 54)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.top, 10)
        }
    }

    /// Monat wie die Frist in StageHub: runde Tage, heute grün, bisheriger Tag mit Ring, gewählter gefüllt, kleine Punkte = schon
    /// belegt, voller Tag (drei Videos) durchgestrichen. Vergangenes und mehr als ein Jahr voraus geht nicht
    private func monthGrid(_ e: CalEntry) -> some View {
        let first = month + "-01", last = CalDay.lastDay(of: month), until = CalDay.plus(today, 365)
        let without = cal.wandering(e)
        let lead = CalDay.weekday(first)
        var days: [String?] = Array(repeating: nil, count: lead)
        var t = first
        while t <= last { days.append(t); t = CalDay.plus(t, 1) }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        return VStack(spacing: 0) {
            HStack {
                Text(CalDay.monthTitle(month)).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(CK.ink)
                Spacer()
                monthStep(-1, disabled: month <= String(today.prefix(7)))
                monthStep(1, disabled: month >= String(until.prefix(7)))
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
            HStack(spacing: 0) {
                ForEach(CalDay.short, id: \.self) { w in
                    Text(w.uppercased()).font(.system(size: 11.5, weight: .semibold)).tracking(0.35).foregroundStyle(CK.muted).frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 4)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                    if let d { dayButton(d, e: e, without: without, until: until) } else { Color.clear.frame(height: 40) }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.07), lineWidth: 0.5))
    }

    private func monthStep(_ n: Int, disabled: Bool) -> some View {
        Button {
            Haptics.select()
            month = CalDay.addMonths(month, n)
        } label: {
            Image(systemName: n < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CK.ink)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
        .accessibilityLabel(n < 0 ? "Voriger Monat" : "Nächster Monat")
    }

    private func dayButton(_ t: String, e: CalEntry, without: Set<String>, until: String) -> some View {
        let n = cal.data?.count(on: t, without: without) ?? 0
        let old = t == e.day, full = !old && n >= CalDay.maxPerDay
        let off = t < today || t > until || full
        let chosen = t == day && !old
        return Button {
            Haptics.select()
            day = t
            month = String(t.prefix(7))
            result = nil
            error = nil
        } label: {
            ZStack {
                Text("\(CalDay.dayNumber(t))")
                    .font(.system(size: 15, weight: chosen || t == today ? .semibold : .regular).monospacedDigit())
                    .strikethrough(full && t >= today, color: CK.copper)
                    .foregroundStyle(chosen ? .white : off ? CK.ink.opacity(0.22) : t == today ? CK.sage : CK.ink)
                if t >= today && n > 0 {
                    HStack(spacing: 2) {
                        ForEach(0..<min(n, CalDay.maxPerDay), id: \.self) { _ in
                            Circle().fill(chosen ? .white : full ? CK.copper : CK.beige).frame(width: 4, height: 4)
                        }
                    }
                    .offset(y: 13)
                }
            }
            .frame(width: 40, height: 40)
            .background { if chosen { Circle().fill(CK.forest) } }
            .overlay { if old { Circle().strokeBorder(CK.sage.opacity(0.7), lineWidth: 1.5) } }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(off)
        .accessibilityLabel(CalDay.long(t) + (old ? ", bisheriger Tag" : "") + (full ? ", schon \(CalDay.maxPerDay) Videos, voll" : n == 1 ? ", schon ein Video geplant" : n > 1 ? ", schon \(n) Videos geplant" : ""))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    // MARK: Hinweise, Fehler, Knöpfe

    private func rest(_ e: CalEntry) -> some View {
        let old = e.when ?? ""
        let new = day.isEmpty ? old : day + "T" + time
        let changed = !new.isEmpty && new != old
        let buffer = cal.data?.buffer ?? 15
        let early = CalDay.plusMinutes(CalDay.berlinNow(), buffer)
        let chain = cal.chain(e, to: changed ? new : old)
        let repeats = chain.filter { $0.kind == "wiederholung" }
        let chainEarly = chain.contains { $0.when < early }
        let tooEarly = changed && (new < early || chainEarly)
        let room = changed ? cal.room(e, new) : nil
        let problem = error ?? room ?? (tooEarly ? (chainEarly ? "So früh geht es bei diesem Video nicht. Bitte wähle eine spätere Uhrzeit."
                                                    : "So früh geht es nicht. Bitte wähle eine Zeit, die mindestens \(buffer) Minuten in der Zukunft liegt.") : nil)
        let hasOld = e.when != nil
        let label = running ? (hasOld ? "Wird verschoben …" : "Wird eingeplant …")
            : changed ? (day == e.day ? "Auf \(time) Uhr ändern" : (hasOld ? "Auf " : "Für ") + CalDay.kurz(day) + (hasOld ? " verschieben" : " einplanen"))
            : "Tag wählen"
        let links = e.isOnline ? e.networks.filter { $0.url != nil } : []
        return VStack(alignment: .leading, spacing: 12) {
            if e.isPlanned && !repeats.isEmpty {
                note(icon: "arrow.2.squarepath", bold: repeats.count == 1 ? "Die Wiederholung wandert mit." : "Alle \(repeats.count) Wiederholungen wandern mit.",
                     text: changed ? "Neu: " + repeats.map { "\(CalDay.long(String($0.when.prefix(10)))) um \($0.when.suffix(5))" }.joined(separator: ", ") + "." : "")
            }
            if let result { okBox(result.text, result.detail) }
            if let problem { errorBox(problem) }
            if e.canMove {
                HStack(spacing: 8) {
                    Button {
                        Haptics.select()
                        dismiss()
                    } label: {
                        Text(result != nil ? "Fertig" : "Abbrechen")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(CK.muted)
                            .frame(width: 118, height: 50)
                            .background(.white.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(PressStyle(scale: 0.97))
                    Button {
                        Haptics.press()
                        move()
                    } label: {
                        HStack(spacing: 8) {
                            if running { ProgressView().controlSize(.small).tint(Color(UIColor(hex: 0x1C1C1A))) }
                            Text(label).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(UIColor(hex: 0x1C1C1A)))
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(CK.ink, in: Capsule())
                        .opacity(!changed || tooEarly || room != nil || running ? 0.38 : 1)
                    }
                    .buttonStyle(PressStyle(scale: 0.97))
                    .disabled(!changed || tooEarly || room != nil || running)
                    .accessibilityIdentifier("kalender-verschieben")
                }
            }
            if !links.isEmpty {
                FlowRow(spacing: 8) {
                    ForEach(links, id: \.net) { n in
                        Link(destination: n.url!) {
                            HStack(spacing: 6) {
                                Text("Auf \(CalDay.netNames[n.net] ?? n.net) ansehen")
                                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold))
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CK.ink)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(.white.opacity(0.08), in: Capsule())
                        }
                    }
                }
            }
            if e.isGoingOut { okBox("Dieses Video geht gerade raus.", "In ein paar Minuten ist es online.") }
        }
        .padding(.top, 16)
    }

    private func note(icon: String, bold: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).padding(.top, 2)
            (Text(bold).fontWeight(.semibold) + Text(text.isEmpty ? "" : " " + text))
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color(UIColor(hex: 0xE4C79A)))
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(UIColor(hex: 0xE4C79A)).opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func okBox(_ bold: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(CK.sage).padding(.top, 2)
            (Text(bold).fontWeight(.semibold) + Text(text.isEmpty ? "" : " " + text))
                .font(.system(size: 13.5))
                .foregroundStyle(Color(UIColor(hex: 0xC3D5C7)))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CK.sage.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("kalender-ok")
    }

    private func errorBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Color(UIColor(hex: 0xE3A27C))).frame(width: 6, height: 6).padding(.top, 6)
            Text(text).font(.system(size: 13.5)).foregroundStyle(Color(UIColor(hex: 0xEDB595))).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(UIColor(hex: 0xE3A27C)).opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("kalender-fehler")
    }

    private func move() {
        guard let e = entry, !running, !day.isEmpty else { return }
        if needsPassword { openPassword(.move); return }
        running = true
        error = nil
        result = nil
        #if DEBUG
        if Demo.isOn {
            Task { try? await Task.sleep(for: .milliseconds(500)); running = false; result = ("Verschoben auf \(CalDay.long(day)) um \(time).", ""); Haptics.done() }
            return
        }
        #endif
        Task {
            let r = await cal.move(e.id, day: day, time: time)
            running = false
            if r.needsPassword { openPassword(.move); return }
            if r.ok {
                if let n = r.newID { id = n }
                if let now = entry { day = now.day ?? day; time = now.time ?? time }
                result = (r.text, r.detail)
                Haptics.done()
            } else {
                error = r.error
                Haptics.error()
            }
        }
    }

    // MARK: Caption (Ole 13.12.2026: Hashtags als normaler Text, bei geplanten Posts „Bearbeiten“ mit Speichern)

    private func caption(_ e: CalEntry) -> some View {
        let profile = cal.data?.profile
        let name = (profile?.handle.isEmpty == false ? profile?.handle : profile?.name) ?? ""
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                avatar(profile, name: name)
                VStack(alignment: .leading, spacing: 1) {
                    Text(editing ? "Caption bearbeiten" : (name.isEmpty ? "Caption" : name))
                        .font(.system(size: 14.5, weight: .semibold)).foregroundStyle(CK.ink)
                    Text(editing ? (e.networks.isEmpty ? "Caption" : "Gilt für " + listText(e.networks.map { CalDay.netNames[$0.net] ?? $0.net })) : "Caption")
                        .font(.system(size: 12)).foregroundStyle(CK.muted)
                }
                Spacer(minLength: 0)
                if editing { counter }
            }
            if !editing && (!e.caption.isEmpty || e.canEditCaption) {
                HStack(spacing: 8) {
                    if !e.caption.isEmpty {
                        Button {
                            UIPasteboard.general.string = e.caption
                            Haptics.done()
                            copied = true
                            Task { try? await Task.sleep(for: .seconds(1.8)); copied = false }
                        } label: { captionButton(copied ? "Kopiert" : "Kopieren", symbol: copied ? "checkmark" : "doc.on.doc", tint: copied) }
                            .buttonStyle(PressStyle(scale: 0.97))
                            .accessibilityIdentifier("caption-kopieren")
                    }
                    if e.canEditCaption {
                        Button {
                            Haptics.select()
                            draft = e.caption
                            captionError = nil
                            captionSaved = nil
                            withAnimation(.smooth(duration: 0.25)) { editing = true }
                        } label: { captionButton("Bearbeiten", symbol: "pencil", tint: false) }
                            .buttonStyle(PressStyle(scale: 0.97))
                            .accessibilityIdentifier("caption-bearbeiten")
                    }
                }
                .padding(.top, 12)
            }
            Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.top, 14).padding(.bottom, 16)
            if let captionSaved, !editing { okBox(captionSaved, "").padding(.bottom, 14) }
            if editing {
                // Wächst mit dem Text, nur das Blatt scrollt (Ole 13.12.2026: „im Textfeld selbst nicht rumscrollen“)
                TextField("Caption", text: $draft, axis: .vertical)
                    .font(.system(size: 16))
                    .foregroundStyle(CK.ink)
                    .lineLimit(6...)
                    .padding(12)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(CK.sage.opacity(0.6), lineWidth: 1))
                    .accessibilityIdentifier("caption-feld")
                if let captionError { Text(captionError).font(.system(size: 13.5)).foregroundStyle(Color(UIColor(hex: 0xEDB595))).padding(.top, 8) }
                HStack(spacing: 8) {
                    Button {
                        Haptics.select()
                        withAnimation(.smooth(duration: 0.25)) { editing = false }
                    } label: {
                        Text("Abbrechen").font(.system(size: 15, weight: .semibold)).foregroundStyle(CK.muted)
                            .frame(maxWidth: .infinity).frame(height: 50).background(.white.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(PressStyle(scale: 0.97))
                    Button {
                        Haptics.press()
                        saveCaption()
                    } label: {
                        HStack(spacing: 8) {
                            if savingCaption { ProgressView().controlSize(.small).tint(Color(UIColor(hex: 0x1C1C1A))) }
                            Text(savingCaption ? "Wird gespeichert …" : "Speichern")
                        }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(UIColor(hex: 0x1C1C1A)))
                        .frame(maxWidth: .infinity).frame(height: 50).background(CK.ink, in: Capsule())
                        .opacity(savingCaption || overLimit ? 0.38 : 1)
                    }
                    .buttonStyle(PressStyle(scale: 0.97))
                    .disabled(savingCaption || overLimit)
                    .accessibilityIdentifier("caption-speichern")
                }
                .padding(.top, 12)
            } else if e.caption.isEmpty {
                Text("Die Caption steht hier, sobald das Video eingeplant ist.").font(.system(size: 14)).foregroundStyle(CK.muted)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(paragraphs(e.caption).enumerated()), id: \.offset) { _, p in
                        Text(p).font(.system(size: 14.5)).lineSpacing(4).foregroundStyle(Color(UIColor(hex: 0xE6E5E0)))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .background(LinearGradient(colors: [.white.opacity(0.06), .white.opacity(0.035)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
        .padding(.top, 18)
    }

    private var hashtags: Int { draft.matches(of: /#[^\s#]+/).count }
    private var overLimit: Bool { draft.count > 2200 || hashtags > 30 }

    private var counter: some View {
        Text("\(draft.count.formatted(.number.locale(Locale(identifier: "de_DE")))) / 2.200" + (hashtags > 0 ? " · \(hashtags) #" : ""))
            .font(.system(size: 12.5).monospacedDigit())
            .foregroundStyle(overLimit ? Color(UIColor(hex: 0xEDB595)) : CK.faint)
    }

    private func captionButton(_ title: String, symbol: String, tint: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            Text(title)
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(tint ? CK.sage : CK.ink)
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .background(.white.opacity(0.08), in: Capsule())
    }

    @ViewBuilder
    private func avatar(_ profile: CalProfile?, name: String) -> some View {
        if let url = cal.imageURL(profile?.image) {
            RemoteImage(url: url, placeholder: CK.panel2).frame(width: 34, height: 34).clipShape(Circle())
        } else {
            Text(String(name.replacingOccurrences(of: "@", with: "").prefix(1)).uppercased())
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(CK.ink)
                .frame(width: 34, height: 34).background(CK.panel2, in: Circle())
        }
    }

    private func paragraphs(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r", with: "")
            .split(separator: /\n[ \t]*\n/)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func listText(_ l: [String]) -> String {
        l.count < 2 ? (l.first ?? "") : l.dropLast().joined(separator: ", ") + " und " + l.last!
    }

    private func saveCaption() {
        guard let e = entry, !savingCaption, !overLimit else { return }
        if needsPassword { openPassword(.caption); return }
        savingCaption = true
        captionError = nil
        #if DEBUG
        if Demo.isOn {
            Task { try? await Task.sleep(for: .milliseconds(500)); savingCaption = false; editing = false; captionSaved = "Caption gespeichert." }
            return
        }
        #endif
        Task {
            let r = await cal.saveCaption(e.id, draft)
            savingCaption = false
            if r.needsPassword { openPassword(.caption); return }
            if r.ok {
                if let n = r.newID { id = n }
                withAnimation(.smooth(duration: 0.25)) { editing = false }
                captionSaved = [r.text, r.detail].filter { !$0.isEmpty }.joined(separator: " ")
                Haptics.done()
            } else {
                captionError = r.error
                Haptics.error()
            }
        }
    }
}

/// Zeilen, die umbrechen dürfen (Links „Auf Instagram ansehen“)
private struct FlowRow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += line + spacing; line = 0 }
            x += s.width + spacing
            maxX = max(maxX, x - spacing)
            line = max(line, s.height)
        }
        return CGSize(width: min(maxX, width), height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            line = max(line, s.height)
        }
    }
}

// MARK: Uhrzeit als Viertelstunden Liste (wie StageHub und das Web: 180 × 340, Zeilen 48, gewählte Zeit in der Mitte)

private struct QuarterList: View {
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        let times = CalDay.quarters.contains(selected) ? CalDay.quarters : (CalDay.quarters + [selected]).sorted()
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(times, id: \.self) { t in
                        Button {
                            Haptics.select()
                            pick(t)
                        } label: {
                            HStack {
                                Text(t).font(.system(size: 18, weight: t == selected ? .semibold : .regular).monospacedDigit())
                                Spacer()
                                if t == selected { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)) }
                            }
                            .foregroundStyle(t == selected ? CK.sage : CK.ink)
                            .padding(.horizontal, 16)
                            .frame(height: 48)
                            .background { if t == selected { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.08)) } }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(t)
                    }
                }
                .padding(6)
            }
            .frame(width: 180, height: 340)
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("uhrzeit-liste")
    }
}

// MARK: Noch ohne Termin

private struct UndatedSheet: View {
    let cal: CalendarStore
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let list = cal.data?.undated ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Noch ohne Termin").font(.system(size: 20, weight: .bold)).tracking(-0.4).foregroundStyle(CK.ink)
                        Text(list.count == 1 ? "1 Video wartet auf einen Tag" : "\(list.count) Videos warten auf einen Tag")
                            .font(.system(size: 14)).foregroundStyle(CK.muted)
                    }
                    Spacer()
                    Button {
                        Haptics.select()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(CK.ink)
                            .frame(width: 44, height: 44).background(.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Schließen")
                }
                VStack(spacing: 8) {
                    ForEach(list) { e in CalCard(entry: e, cal: cal) { open(e.id) } }
                }
                .padding(.top, 16)
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 34)
        }
        .environment(\.colorScheme, .dark)
    }
}

// MARK: Passwort des Kunden

/// Einmal das Passwort des Kunden (dasselbe wie bei Stage Reply), danach merkt sich die App die Freigabe 30 Tage. Mittig wie die
/// Rückfragen. Ole und Jonas können es mit einem Tipp aus Stage Reply holen (steht dort im Protokoll)
struct CalPasswordDialog: View {
    let cal: CalendarStore
    let customerID: String
    let customerName: String
    let finish: (Bool) -> Void

    @State private var password = ""
    @State private var error: String?
    @State private var busy = false
    @State private var shown = false
    @State private var shake = 0
    @FocusState private var focused: Bool
    @State private var store = Store.shared

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).opacity(shown ? 0.85 : 0)
                .overlay(Color.black.opacity(shown ? 0.4 : 0))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close(false) }
            card.opacity(shown ? 1 : 0).scaleEffect(shown ? 1 : 0.94)
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.26)) { shown = true }
            focused = true
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            Image(systemName: "lock").font(.system(size: 21, weight: .semibold)).foregroundStyle(CK.sage)
                .frame(width: 54, height: 54).background(CK.sage.opacity(0.14), in: Circle())
            Text("Kurz bestätigen").font(.system(size: 19, weight: .semibold)).foregroundStyle(CK.ink).padding(.top, 16)
            Text("Zum Verschieben braucht es einmal das Passwort von \(customerName), dasselbe wie bei Stage Reply. Danach merkt sich die App das 30 Tage.")
                .font(.system(size: 14)).foregroundStyle(CK.ink.opacity(0.58)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            SecureField("Passwort", text: $password)
                .font(.system(size: 16))
                .textContentType(.password)
                .submitLabel(.go)
                .focused($focused)
                .onSubmit { submit() }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .modifier(Shake(trigger: shake))
                .padding(.top, 18)
                .accessibilityIdentifier("kalender-passwort")
            if let error {
                Text(error).font(.system(size: 13.5)).foregroundStyle(Color(UIColor(hex: 0xEDB595))).multilineTextAlignment(.center).padding(.top, 8)
            }
            VStack(spacing: 10) {
                Button { submit() } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().controlSize(.small).tint(Color(UIColor(hex: 0x1C1C1E))) }
                        Text("Bestätigen")
                    }
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(Color(UIColor(hex: 0x1C1C1E)))
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .disabled(busy || password.isEmpty)
                if store.me?.mayShowPassword == true && !customerID.isEmpty {
                    Button { fetchFromReply() } label: {
                        Text("Passwort aus Stage Reply holen")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(CK.sage)
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(CK.sage.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressStyle(scale: 0.98))
                    .disabled(busy)
                    .accessibilityIdentifier("kalender-passwort-holen")
                }
                Button { close(false) } label: {
                    Text("Abbrechen").font(.system(size: 16, weight: .semibold)).foregroundStyle(CK.ink)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(CK.panel2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressStyle(scale: 0.98))
            }
            .padding(.top, 20)
        }
        .padding(.horizontal, 22)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .frame(maxWidth: 380)
        .background(CK.panel, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 40, y: 26)
        .padding(.horizontal, 28)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func submit() {
        guard !busy, !password.isEmpty else { return }
        busy = true
        error = nil
        Task {
            let problem = await cal.signIn(password)
            busy = false
            if let problem {
                error = problem
                shake += 1
                Haptics.error()
            } else {
                Haptics.done()
                close(true)
            }
        }
    }

    private func fetchFromReply() {
        busy = true
        error = nil
        Task {
            do {
                let r = try await store.customerPassword(customerID)
                busy = false
                guard r.saved, !r.password.isEmpty else {
                    error = "Das Passwort von \(customerName) lässt sich nicht anzeigen. Ein neues gibt es im Reply Admin unter „Neues Passwort“."
                    return
                }
                password = r.password
                submit()
            } catch {
                busy = false
                self.error = error.localizedDescription
            }
        }
    }

    private func close(_ ok: Bool) {
        focused = false
        withAnimation(.easeOut(duration: 0.16)) { shown = false }
        Task {
            try? await Task.sleep(for: .milliseconds(170))
            finish(ok)
        }
    }
}

// MARK: Video ohne StageView Seite

/// Apples Player im Vollbild über dem, was gerade oben liegt (z.B. dem Blatt)
@MainActor
enum MuxFullscreen {
    static func play(_ url: URL) {
        let vc = AVPlayerViewController()
        vc.player = AVPlayer(url: url)
        vc.modalPresentationStyle = .fullScreen
        guard var top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        top.present(vc, animated: true) { vc.player?.play() }
    }
}
