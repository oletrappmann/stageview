import XCTest

/// Screenshots aller Seiten und Menüs für die Abnahme. Läuft nur mit TEST_RUNNER_BILDER_ORDNER (scripts/bilder.sh) und dem
/// Vorführmodus der App (SV_DEMO, SV_DEMO_DATEI), redet also nie mit dem Server.
final class BilderTests: XCTestCase {
    private var ordner: String!
    private var daten: String!
    private var hell = true

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let ordner = env["BILDER_ORDNER"] else { throw XCTSkip("nur für scripts/bilder.sh") }
        self.ordner = ordner
        daten = env["DEMO_DATEI"] ?? ""
        hell = env["BILDER_DUNKEL"] != "1"
        continueAfterFailure = true
    }

    private func app(_ mode: String, env: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SV_DEMO"] = mode
        for (key, value) in env { app.launchEnvironment[key] = value }
        app.launchEnvironment["SV_DEMO_DATEI"] = daten
        app.launchArguments += ["-sv.darstellung", hell ? "hell" : "dunkel", "-sv.ansicht", "alle", "-sv.sortierung", "aktiv"]
        app.launch()
        return app
    }

    private func bild(_ name: String, warten: Double = 1.2) {
        Thread.sleep(forTimeInterval: warten)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: ordner).appendingPathComponent((hell ? "" : "dunkel-") + name + ".png"))
    }

    /// Seiten, die gleich bleiben: Seite eines Links, Neuer Link, Kunden (Startseite, Player, Anmeldung: eigene Tests)
    func testBilder() {
        var a: XCUIApplication
        // Seite eines Links
        a = app("projekt:zskz92")
        bild("12-projekt", warten: 3)
        a.swipeUp()
        bild("13-projekt-videos", warten: 1.5)
        a.swipeUp()
        bild("14-projekt-dazu-kommentare", warten: 1.5)
        a.swipeUp(); a.swipeUp()
        bild("15-projekt-ende", warten: 1.5)
        a.terminate()

        a = app("bearbeiten:zskz92")
        bild("16-link-bearbeiten", warten: 3)
        a.terminate()

        // Neuer Link, Kunden
        a = app("neu")
        bild("24-neu-drive", warten: 2)
        a.terminate()
        a = app("neu-lauf")
        bild("25-neu-lauf", warten: 2)
        a.terminate()
        a = app("kunden")
        bild("26-kunden", warten: 2)
        a.terminate()
    }

    /// Startseite (22.11.2026): Links, Kommentare, Kunden mit Leiste unten und Wischen, Plus neben der Leiste
    func testStart() {
        var a = app("liste")
        bild("t-daneben-links", warten: 3.5)
        a.swipeLeft()
        bild("t-daneben-kommentare", warten: 1.5)
        a.swipeLeft()
        bild("t-daneben-kunden", warten: 1.5)
        a.terminate()
        a = app("kundenseite:lukas-doberenz")
        bild("t-kundenseite", warten: 3.5)
        a.terminate()
    }

    /// Player wie die Videoseite am Handy (22.11.2026): Blatt in drei Stufen, Ambient Licht, Feld, Mehr aus, Zahnrad, Vollbild
    func testPlayer() {
        // Hochkant Video, Blatt auf der Mitte
        var a = app("player:zskz92:2:8")
        bild("v1-mitte", warten: 6)
        let griff = a.descendants(matching: .any)["griff"].firstMatch
        // Am Griff nach oben ziehen: offen
        griff.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        bild("v2-offen", warten: 1.5)
        // Ganz nach unten ziehen: zu, Video am größten
        griff.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        bild("v3-zu", warten: 1.5)
        // Griff antippen: von zu zurück auf die Mitte. Dann Feld antippen: groß mit Zeitmarke und Senden, Video hält an
        griff.tap()
        bild("v3b-griff-mitte", warten: 1.2)
        a.descendants(matching: .any)["kommentar-feld"].firstMatch.tap()
        bild("v4-feld", warten: 1.5)
        a.terminate()

        // Querformat Video mit Kommentaren
        a = app("player:8fykkr:1:12")
        bild("v5-quer", warten: 6)
        a.terminate()
        a = app("player:8fykkr:1:12", env: ["SV_BLATT": "offen"])
        bild("v6-quer-offen", warten: 6)
        a.swipeUp(); a.swipeUp(); a.swipeUp(); a.swipeUp()
        bild("v7-mehr-aus", warten: 1.5)
        a.terminate()

        // Zahnrad und Vollbild
        a = app("player:8fykkr:1:70")
        Thread.sleep(forTimeInterval: 4)
        a.buttons["einstellungen"].firstMatch.tap()
        bild("v8-zahnrad")
        a.terminate()
        a = app("player:8fykkr:1:12")
        Thread.sleep(forTimeInterval: 4)
        a.buttons["vollbild"].firstMatch.tap()
        bild("v9-vollbild", warten: 4)
        XCUIDevice.shared.orientation = .landscapeLeft
        bild("v10-vollbild-quer", warten: 3)
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 1)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 0.6)
        let zu = a.buttons.matching(NSPredicate(format: "label IN %@", ["Schließen", "Close", "Fertig", "Done"])).firstMatch
        if zu.waitForExistence(timeout: 3) { zu.tap() }
        bild("v11-nach-vollbild", warten: 2)
        a.terminate()
    }

    /// Anmeldung, gewählt: dunkle Bühne (Ole, 22.11.2026)
    func testAnmeldung() {
        let a = XCUIApplication()
        a.launchEnvironment["SV_DEMO"] = "anmeldung"
        a.launch()
        bild("a-buehne", warten: 2)
        a.buttons["zugang-tess"].tap()
        bild("a-buehne-passwort", warten: 1.2)
        // Konten von StageHub (23.11.2026): ab dem fünften eine zweite Seite zum Wischen, Punkte darunter
        a.scrollViews["profile"].swipeLeft()
        bild("a-buehne-seite2", warten: 1)
        a.buttons["zugang-noah"].tap()
        bild("a-buehne-noah", warten: 1)
        a.terminate()
        // Gemerkte Wahl auf Seite 2: beim Öffnen steht diese Seite vorn
        a.launchEnvironment["SV_GEWAEHLT"] = "noah"
        a.launch()
        bild("a-buehne-gemerkt", warten: 2)
        a.terminate()
    }

    /// Kundenansicht wie videos.stagecraft.media/<code> (22.11.2026): Kategorien, YouTube Darstellung, Raster, Querformat, Hinweis
    func testKunde() {
        var a = app("kundenansicht:zskz92")
        bild("c-zskz92-1", warten: 4)
        a.swipeUp()
        bild("c-zskz92-2", warten: 1.5)
        a.swipeUp(); a.swipeUp()
        bild("c-zskz92-3", warten: 1.5)
        a.swipeDown(); a.swipeDown(); a.swipeDown(); a.swipeDown()
        Thread.sleep(forTimeInterval: 0.8)
        a.terminate()

        a = app("kundenansicht:zskz92")
        Thread.sleep(forTimeInterval: 3)
        a.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        let kategorie = a.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kategorie-Hook'")).firstMatch
        if kategorie.waitForExistence(timeout: 3) { kategorie.tap() }
        bild("c-zskz92-zu", warten: 1.2)
        a.terminate()

        for code in ["bh7abm", "pcujkd", "8fykkr", "7zn3a4"] {
            a = app("kundenansicht:\(code)")
            bild("c-\(code)-1", warten: 4)
            a.swipeUp()
            bild("c-\(code)-2", warten: 1.5)
            if code == "bh7abm" { a.swipeUp(); a.swipeUp(); bild("c-\(code)-3", warten: 1.5) }
            a.terminate()
        }

        // Kachel antippen: Player über der Kundenansicht, schließen führt zurück
        a = app("kundenansicht:pcujkd")
        Thread.sleep(forTimeInterval: 3)
        a.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kachel-'")).firstMatch.tap()
        bild("c-player", warten: 4)
        a.buttons["player-schliessen"].firstMatch.tap()
        bild("c-zurueck", warten: 1.5)
        a.terminate()

        // Seite des Links (Verwaltung): der Link öffnet die Kundenansicht
        a = app("projekt:zskz92")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["link-kundenansicht"].firstMatch.tap()
        bild("c-aus-verwaltung", warten: 3)
        a.terminate()
    }

    /// Widgets oben auf der Seite Links (22.11.2026): fünf Entwürfe, dazu Kommentar antippen und „Projekt anzeigen“
    func testWidgets() {
        var a: XCUIApplication
        for style in ["zahlen", "woche", "zutun", "freigabe", "stapel"] {
            a = app("liste", env: ["SV_WIDGET": style])
            bild("w-\(style)", warten: 3.5)
            if style == "stapel" {
                let stapel = a.descendants(matching: .any)["widget-stapel"].firstMatch
                stapel.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4))
                    .press(forDuration: 0.05, thenDragTo: stapel.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.4)))
                bild("w-stapel-2", warten: 1.2)
            }
            a.terminate()
        }

        // Kommentar antippen: Player mit offenem Blatt, der Kommentar hervorgehoben
        a = app("liste")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["leiste-kommentare"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        let kommentare = a.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kommentar-'"))
        kommentare.element(boundBy: min(5, max(kommentare.count - 1, 0))).tap()
        bild("w-kommentar-offen", warten: 4)
        a.terminate()

        a = app("projekt:zskz92")
        bild("w-projekt-anzeigen", warten: 3)
        a.terminate()
    }

    /// Griff größer (22.11.2026): knapp über der Kante des Blatts ziehen, senkrecht auf der Zeitleiste wischen, Feld zum Bearbeiten
    func testGriff() {
        var a = app("player:zskz92:2:8")
        Thread.sleep(forTimeInterval: 5)
        let griff = a.descendants(matching: .any)["griff"].firstMatch
        let kante = griff.frame.minY
        // 10 pt über dem Griffstreifen, also über dem Blatt auf dem Video, nach oben ziehen
        let start = a.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: a.frame.midX, dy: kante - 10))
        start.press(forDuration: 0.05, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        bild("g1-ueber-kante-offen", warten: 1.5)
        // Senkrecht auf der Zeitleiste nach unten: zu
        let leiste = a.descendants(matching: .any)["zeitleiste"].firstMatch
        leiste.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        bild("g2-zeitleiste-zu", warten: 1.5)
        a.terminate()

        // Player mit Kopf (Status, offen), Menüs und Bearbeiten im Feld
        a = app("player:8fykkr:1:12", env: ["SV_BLATT": "offen"])
        bild("g3-kopf-status", warten: 5)
        a.buttons["player-link"].firstMatch.tap()
        bild("g4-link-menue", warten: 1)
        a.terminate()
        a = app("player:8fykkr:1:12")
        Thread.sleep(forTimeInterval: 4)
        a.buttons["player-mehr"].firstMatch.tap()
        bild("g5-mehr-menue", warten: 1)
        a.terminate()
    }

    /// Nur die Startseite (grüner Verlauf prüfen)
    func testKopf() {
        let a = app("liste")
        bild("k-links", warten: 3.5)
        a.terminate()
    }

    /// Feedback statt Freigabe, Überschriften, grüner Verlauf, Wischen zum Entfernen (22.11.2026)
    func testFeedback() {
        var a = app("liste")
        bild("f1-links", warten: 3.5)
        a.swipeUp()
        bild("f1b-links-gescrollt", warten: 1.5)
        a.swipeDown()
        a.swipeLeft()
        bild("f2-kommentare", warten: 1.5)
        a.swipeLeft()
        bild("f3-kunden", warten: 1.5)
        a.terminate()
        a = app("liste", env: ["SV_WIDGET": "zahlen"])
        bild("f4-zahlen", warten: 3.5)
        a.terminate()
        a = app("projekt:u9kd8m")
        bild("f5-projekt", warten: 3)
        a.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        let zeile = a.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Makler ersetzen' AND label CONTAINS 'Zur Freigabe'")).firstMatch
        zeile.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: zeile.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)))
        bild("f6-wischen", warten: 1)
        a.terminate()
    }

    /// Timecode wie bei Frame.io (23.11.2026): im Zahnrad umstellen, Zeitmarken bildgenau, beim Schreiben ein Bild vor und zurück
    func testTimecode() {
        let a = app("player:8fykkr:1:42")
        Thread.sleep(forTimeInterval: 4)
        a.buttons["einstellungen"].firstMatch.tap()
        bild("t1-zahnrad", warten: 0.8)
        a.buttons["e-zeit"].firstMatch.tap()
        bild("t2-zeit", warten: 0.8)
        a.buttons["zeit-timecode"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.5)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        Thread.sleep(forTimeInterval: 0.6)
        a.descendants(matching: .any)["griff"].firstMatch.tap()
        bild("t3-kommentare-timecode", warten: 1.5)
        a.textFields["kommentar-feld"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        bild("t4-schreiben", warten: 0.2)
        a.terminate()
    }

    /// Zeitmarke im offenen Kommentarfeld folgt der Abspielposition beim Spulen (23.11.2026)
    func testZeitFolgt() {
        let a = app("player:8fykkr:1:42")
        Thread.sleep(forTimeInterval: 4)
        a.textFields["kommentar-feld"].firstMatch.tap()
        bild("z1-feld-offen", warten: 1.5)
        let leiste = a.descendants(matching: .any)["zeitleiste"].firstMatch
        leiste.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: leiste.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.2)
        bild("z2-gespult", warten: 1.2)
        a.buttons["abspielen"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.3)
        a.buttons["abspielen"].firstMatch.tap()
        bild("z3-abgespielt-pausiert", warten: 1.2)
        a.terminate()
    }

    /// Alle offenen Kommentare eines Links auf einmal abhaken (23.11.2026)
    func testAlleErledigt() {
        let a = app("projekt:menfeu")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["reiter-kommentare"].firstMatch.tap()
        let knopf = a.buttons["alle-erledigt"].firstMatch
        var n = 0
        while !knopf.isHittable && n < 8 { a.swipeUp(); n += 1; Thread.sleep(forTimeInterval: 0.4) }
        bild("e1-knopf", warten: 0.6)
        knopf.tap()
        bild("e2-rueckfrage", warten: 0.8)
        a.buttons["Alle abhaken"].firstMatch.tap()
        bild("e3-erledigt", warten: 1.2)
        print("ERLEDIGT Knopf noch da:", a.buttons["alle-erledigt"].exists)
        a.terminate()
    }

    /// Langes Drücken auf einen Kommentar öffnet das Menü (Antworten, Erledigt, Bearbeiten, Kopieren, Löschen), überall auf der Karte
    func testKommentarMenue() {
        let a = app("player:8fykkr:1:5", env: ["SV_BLATT": "offen"])
        Thread.sleep(forTimeInterval: 4)
        a.buttons["abspielen"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        let reihe = a.descendants(matching: .any)["kommentar-1"].firstMatch.exists
            ? a.descendants(matching: .any)["kommentar-1"].firstMatch
            : a.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'kommentar-' AND identifier != 'kommentar-feld'")).element(boundBy: 0)
        let f = reihe.frame
        let ursprung = a.coordinate(withNormalizedOffset: .zero)
        for (name, punkt) in [("Zeile rechts leer", CGVector(dx: f.maxX - 70, dy: f.maxY - 6)), ("Text", CGVector(dx: f.minX + 90, dy: f.midY + 8)),
                              ("unter der Zeile", CGVector(dx: f.maxX - 60, dy: f.maxY + 22))] {
            ursprung.withOffset(punkt).press(forDuration: 1.2)
            Thread.sleep(forTimeInterval: 0.7)
            print("MENUE", name, Int(punkt.dx), Int(punkt.dy), "Menü:", a.buttons["Text kopieren"].exists)
            bild("m-\(name)", warten: 0.2)
            if a.buttons["Text kopieren"].exists { ursprung.withOffset(CGVector(dx: 200, dy: 40)).tap(); Thread.sleep(forTimeInterval: 1.5) }
        }
        print("MENUE Zeile", Int(f.minX), Int(f.minY), Int(f.width), Int(f.height))
        a.terminate()
    }

    /// Gedrückt halten spielt doppelt so schnell (23.11.2026): laufend und pausiert
    func testHalten() {
        let a = app("player:8fykkr:1:20")
        Thread.sleep(forTimeInterval: 4)
        let leiste = a.descendants(matching: .any)["zeitleiste"].firstMatch
        let buehne = a.descendants(matching: .any)["buehne-1"].firstMatch
        func sek() -> Double {
            let teile = (leiste.value as? String ?? "0:00").split(separator: " ").first?.split(separator: ":").compactMap { Double($0) } ?? [0]
            return teile.reduce(0) { $0 * 60 + $1 }
        }
        let t0 = sek()
        buehne.press(forDuration: 4)
        let t1 = sek()
        Thread.sleep(forTimeInterval: 3)
        let t2 = sek()
        print("HALTEN laufend: 4 s gedrückt", t1 - t0, "danach 3 s", t2 - t1)
        a.buttons["abspielen"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        let p0 = sek()
        buehne.press(forDuration: 3)
        let p1 = sek()
        Thread.sleep(forTimeInterval: 2)
        let p2 = sek()
        print("HALTEN pausiert: 3 s gedrückt", p1 - p0, "danach 2 s", p2 - p1, "(0 = wieder pausiert)")
        a.terminate()
    }

    /// Endlosschleife im Zahnrad (23.11.2026): Schalter, und am Ende geht es von vorn weiter
    func testSchleife() {
        let a = XCUIApplication()
        a.launchEnvironment["SV_DEMO"] = "player:8fykkr:1:524"
        a.launchEnvironment["SV_DEMO_DATEI"] = daten
        a.launchArguments += ["-sv.schleife", "NO"]
        a.launch()
        Thread.sleep(forTimeInterval: 3)
        a.buttons["einstellungen"].firstMatch.tap()
        bild("s1-menue-aus", warten: 0.8)
        a.buttons["e-schleife"].firstMatch.tap()
        bild("s2-menue-an", warten: 0.8)
        print("SCHLEIFE Schalter", a.buttons["e-schleife"].firstMatch.value as? String ?? "?")
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()  // Menü zu
        let leiste = a.descendants(matching: .any)["zeitleiste"].firstMatch
        print("SCHLEIFE vor dem Ende", leiste.value as? String ?? "?")
        Thread.sleep(forTimeInterval: 9)
        print("SCHLEIFE danach", leiste.value as? String ?? "?")
        bild("s3-wieder-von-vorn", warten: 0.3)
        a.terminate()
    }

    /// Tipp auf einen Kommentar springt an seine Stelle und spielt weiter (23.11.2026), kurzer Leuchtrand, danach grüner Rand
    func testKommentarSprung() {
        let a = app("player:8fykkr:1:5", env: ["SV_BLATT": "offen"])
        Thread.sleep(forTimeInterval: 4)
        let leiste = a.descendants(matching: .any)["zeitleiste"].firstMatch
        let reihen = a.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'kommentar-' AND identifier != 'kommentar-feld'"))
        print("SPRUNG vorher", leiste.value as? String ?? "?", "Kommentare", reihen.count)
        for i in [1, 3] where reihen.count > i {
            reihen.element(boundBy: i).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
            bild("k\(i)-a", warten: 0.02)
            bild("k\(i)-b", warten: 0.02)
            bild("k\(i)-c", warten: 0.02)
            Thread.sleep(forTimeInterval: 0.8)
            let t1 = leiste.value as? String ?? "?"
            Thread.sleep(forTimeInterval: 1.5)
            print("SPRUNG nach Tipp", i, "| Zeitleiste:", t1, "dann", leiste.value as? String ?? "?")
            bild("k\(i)-ruhig", warten: 0.1)
        }
        // Ganze Karte als Tippfläche: rechts neben „Antworten“ (leere Fläche der Karte) springt auch
        // Erst anhalten: die Pause muss nach dem Tipp bleiben
        a.buttons["abspielen"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.6)
        let antworten = a.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'antworten-'"))
        if antworten.count > 2 {
            let ziel = antworten.element(boundBy: 2)
            let f = ziel.frame
            print("SPRUNG Karte vorher", leiste.value as? String ?? "?", ziel.identifier, "Knopf", Int(f.minX), Int(f.width))
            // Rechts neben dem Knopf, noch in der Karte (Fenster 402 pt breit, Karte bis etwa 380)
            a.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 300, dy: f.midY)).tap()
            Thread.sleep(forTimeInterval: 1.2)
            let t1 = leiste.value as? String ?? "?"
            Thread.sleep(forTimeInterval: 1.2)
            print("SPRUNG Karte nachher", t1, "dann", leiste.value as? String ?? "?", "(gleich = Pause blieb)")
            bild("k-karte", warten: 0.1)
        }
        a.terminate()
    }

    /// Status in vier Stufen pro Video auf der Seite eines Pipeline Links (seit 10.12.2026, ohne „Alle freigegeben“)
    func testStatus() {
        let a = app("projekt:8jberw")
        Thread.sleep(forTimeInterval: 3)
        a.swipeUp()
        bild("s1-liste", warten: 1.2)
        a.buttons.matching(identifier: "freigabe-knopf").element(boundBy: 1).tap()
        bild("s2-auswahl", warten: 0.9)
        a.buttons["freigabe-bearbeitung"].firstMatch.tap()
        bild("s3-geaendert", warten: 1.2)
        a.terminate()
    }

    /// Pipeline Link und Galerie Link in der App (10.12.2026): Kundenansicht Liste, Raster, Kalender, Verwalten mit Platzhaltern,
    /// Art Schalter, Platzhalter Fenster, Posting Datum, Neuer Link als Pipeline
    /// Content Kalender im Pipeline Link (14.12.2026): Tagesliste, Blatt eines Videos, Tag und Uhrzeit wählen, Caption, Noch ohne
    /// Termin, Schalter im Link, Kalenderlink beim Kunden. Kalenderdaten echt (api/kalender ist zum Ansehen offen), Ändern gespielt
    func testKalender() {
        var a = app("kundenansicht:nk9w5u")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["ansicht-kalender"].firstMatch.tap()
        bild("k01-kalender", warten: 4)
        a.swipeUp()
        bild("k02-kalender-mitte", warten: 1.2)
        a.swipeUp(); a.swipeUp(); a.swipeUp()
        bild("k03-kalender-ende", warten: 1.2)
        a.descendants(matching: .any)["kalender-ohne-termin"].firstMatch.tap()
        bild("k04-ohne-termin", warten: 1.5)
        a.descendants(matching: .any).matching(identifier: "kalender-karte").element(boundBy: 0).tap()
        bild("k05-entwurf-blatt", warten: 2)
        a.terminate()

        a = app("kundenansicht:nk9w5u")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["ansicht-kalender"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 4)
        a.descendants(matching: .any).matching(identifier: "kalender-karte").element(boundBy: 0).tap()
        bild("k06-blatt", warten: 2)
        let tage = a.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Freitag, 18. Dezember' OR label BEGINSWITH 'Samstag, 19. Dezember'"))
        if tage.firstMatch.waitForExistence(timeout: 2) { tage.firstMatch.tap() }
        bild("k07-tag-gewaehlt", warten: 1)
        a.descendants(matching: .any)["kalender-uhrzeit"].firstMatch.tap()
        bild("k08-uhrzeit", warten: 1.2)
        a.buttons["18:00"].firstMatch.tap()
        bild("k09-uhrzeit-gewaehlt", warten: 1)
        a.swipeUp()
        bild("k10-caption", warten: 1.2)
        a.terminate()

        a = app("projekt:nk9w5u")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["reiter-einstellungen"].firstMatch.tap()
        bild("k11-schalter", warten: 1.5)
        a.swipeUp()
        bild("k12-schalter-unten", warten: 1.2)
        a.terminate()

        a = app("kundenseite:clemens-kauschke")
        bild("k13-kunde", warten: 4)
        a.buttons["kunde-einstellungen"].firstMatch.tap()
        bild("k14-kunde-einstellungen", warten: 1)
        a.terminate()
    }

    /// Mitteilungen (16.12.2026): Auswahl beim Kunden und im Link, eigene Seite, alles dieselben Daten
    func testMitteilungenWahl() {
        var a = app("liste")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["konto"].firstMatch.tap()
        bild("n02-einstellungen", warten: 1.5)
        for k in ["mitteilungen", "stageview", "konto"] { XCTAssertTrue(a.descendants(matching: .any)["kategorie-\(k)"].firstMatch.exists, "Kategorie \(k)") }
        let team = a.switches["schalter-team"].firstMatch
        XCTAssertEqual(team.value as? String, "0")
        team.switches.firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(team.value as? String, "1")
        XCTAssertTrue(a.switches["schalter-link-nk9w5u"].exists, "abweichender Link steht unter dem Kunden")
        a.switches["schalter-kunde-johannes-petter"].firstMatch.switches.firstMatch.tap()
        bild("n03-umgeschaltet", warten: 1)
        for _ in 0..<4 where !a.buttons["abmelden"].firstMatch.isHittable { a.swipeUp() }
        bild("n04-unten", warten: 1)
        // Was vorher im Menü am Profilbild stand, geht hier weiter. Abmelden fragt erst nach
        a.buttons["kunden-verwalten"].firstMatch.tap()
        bild("n04b-kunden", warten: 1.2)
        a.swipeDown(velocity: .fast)
        Thread.sleep(forTimeInterval: 1)
        a.buttons["abmelden"].firstMatch.tap()
        bild("n04c-abmelden", warten: 1)
        XCTAssertTrue(a.staticTexts["Abmelden?"].firstMatch.exists)
        a.terminate()

        a = app("kundenseite:clemens-kauschke")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["kunde-einstellungen"].firstMatch.tap()
        bild("n05-kunde", warten: 1.2)
        XCTAssertTrue(a.buttons["mitteilung-caspar"].firstMatch.isSelected)
        for z in ["tess", "alfred", "caspar", "noah"] { a.buttons["mitteilung-\(z)"].firstMatch.tap() }
        bild("n06-nur-niklas", warten: 1)
        a.buttons["mitteilung-niklas"].firstMatch.tap()
        bild("n07-niemand", warten: 1)
        XCTAssertTrue(a.staticTexts["mitteilung-hinweis"].firstMatch.label.hasPrefix("Niemand gewählt."))
        a.terminate()

        a = app("projekt:nk9w5u")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["reiter-einstellungen"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        for _ in 0..<4 where !a.buttons["mitteilung-zuruecksetzen"].firstMatch.isHittable { a.swipeUp(velocity: .slow) }
        bild("n08-link", warten: 1.2)
        a.buttons["mitteilung-zuruecksetzen"].firstMatch.tap()
        bild("n09-link-zurueck", warten: 1)
        XCTAssertFalse(a.buttons["mitteilung-zuruecksetzen"].exists)
        a.terminate()
    }

    /// Speichern der Mitteilungen gegen einen Testserver auf dem Mac (TEST_RUNNER_SV_SERVER, videos_api.py mit kopierten Daten und
    /// gestellter Anmeldung, Token „t-<zugang>“). Nach dem Neustart der App muss alles noch so stehen
    func testMitteilungenEcht() throws {
        guard let server = ProcessInfo.processInfo.environment["SV_SERVER"] else { throw XCTSkip("nur mit Testserver") }
        func start() -> XCUIApplication {
            let a = XCUIApplication()
            a.launchEnvironment["SV_SERVER"] = server
            a.launchEnvironment["SV_TESTTOKEN"] = "t-tess"
            a.launch()
            let erlauben = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(NSPredicate(format: "label IN {'Erlauben', 'Allow'}")).firstMatch
            if erlauben.waitForExistence(timeout: 4) { erlauben.tap() }
            XCTAssertTrue(a.buttons["konto"].firstMatch.waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 2)
            a.buttons["konto"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1.5)
            return a
        }
        let kennungen = ["schalter-team", "schalter-kunde-anton-steffens", "schalter-kunde-clemens-kauschke"]
        var a = start()
        // schnell hintereinander, dann zweimal dasselbe (endet wie vorher)
        for k in kennungen { a.switches[k].firstMatch.switches.firstMatch.tap() }
        for _ in 0..<2 { a.switches["schalter-kunde-johannes-petter"].firstMatch.switches.firstMatch.tap() }
        Thread.sleep(forTimeInterval: 2)
        let vorher = (kennungen + ["schalter-kunde-johannes-petter"]).map { a.switches[$0].firstMatch.value as? String ?? "?" }
        XCTAssertEqual(vorher, ["1", "0", "0", "1"])
        bild("e01-gespeichert", warten: 0.3)
        a.terminate()
        a = start()
        XCTAssertEqual((kennungen + ["schalter-kunde-johannes-petter"]).map { a.switches[$0].firstMatch.value as? String ?? "?" }, vorher)
        bild("e02-neustart", warten: 0.3)
        a.terminate()
    }

    /// Sortierrichtung mit zwei Pfeilen und Online aus Metricool (12.12.2026)
    func testOnline() {
        var a = app("kundenansicht:8jberw")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["ansicht-liste"].firstMatch.tap()
        bild("o01-kunde-liste", warten: 1.2)
        a.terminate()

        a = app("projekt:8jberw")
        bild("o04-verwalten", warten: 3)
        a.swipeUp()
        bild("o05-verwalten-videos", warten: 1.2)
        a.buttons["online-pruefen"].firstMatch.tap()
        bild("o06-pruefen-laeuft", warten: 0.3)
        bild("o07-pruefen-fertig", warten: 1.5)
        a.terminate()

        a = app("bearbeiten:8jberw")
        bild("o08-einstellungen", warten: 3)
        let schalter = a.switches["online-schalter"].firstMatch
        schalter.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        bild("o09-einstellungen-aus", warten: 1.5)
        a.terminate()
    }

    func testPipeline() {
        var a = app("kundenansicht:8jberw")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["ansicht-liste"].firstMatch.tap()
        bild("p01-kunde-liste", warten: 1.5)
        a.swipeUp()
        bild("p02-kunde-liste-weiter", warten: 1.2)
        a.swipeDown(); a.swipeDown()
        a.buttons["ansicht-raster"].firstMatch.tap()
        bild("p03-kunde-raster", warten: 1.5)
        a.swipeUp()
        bild("p04-kunde-raster-weiter", warten: 1.2)
        a.swipeDown(); a.swipeDown()
        // Kalender gibt es in der App nicht mehr (10.12.2026)
        a.terminate()

        a = app("projekt:8jberw")
        bild("p06-verwalten", warten: 3)
        a.buttons["platzhalter-oeffnen"].firstMatch.tap()
        bild("p07-platzhalter-dazu", warten: 1.2)
        a.swipeUp()
        bild("p08-verwalten-videos", warten: 1.2)
        a.buttons.matching(identifier: "posting-knopf").firstMatch.tap()
        bild("p09-posting", warten: 1.5)
        a.switches.firstMatch.tap()
        bild("p10-posting-uhrzeit", warten: 1.2)
        a.terminate()

        a = app("projekt:8jberw")
        Thread.sleep(forTimeInterval: 3)
        a.swipeUp()
        a.descendants(matching: .any)["video-2"].firstMatch.tap()
        bild("p11-platzhalter-fenster", warten: 1.8)
        a.terminate()

        a = app("bearbeiten:8jberw")
        bild("p12-einstellungen-art", warten: 3)
        a.buttons["art-wahl-galerie"].firstMatch.tap()
        bild("p13-art-galerie", warten: 1.5)
        a.terminate()

        a = app("neu")
        bild("p14-neu-galerie", warten: 2)
        a.buttons["art-wahl-pipeline"].firstMatch.tap()
        bild("p15-neu-pipeline", warten: 1.2)
        a.terminate()

        a = app("liste")
        bild("p16-start", warten: 3.5)
        a.terminate()
    }

    /// Blatt im Player als festes Stück (10.12.2026): mitte, offen, zu
    func testBlattFest() {
        let a = app("player:zskz92:2")
        bild("b1-mitte", warten: 4)
        a.descendants(matching: .any)["griff"].firstMatch.tap()
        bild("b2-offen", warten: 1.2)
        a.swipeDown(velocity: .fast)
        bild("b3-nach-schwung", warten: 1.2)
        a.terminate()
    }

    /// Versionen (10.12.2026): Etikett im Raster, Auswahl im Player, Hinweis bei älterer Version
    func testVersionen() {
        var a = app("kundenansicht:cjz2q2")
        bild("v1-raster", warten: 4)
        a.terminate()
        a = app("player:zybv3n:1")
        bild("v2-player", warten: 5)
        a.buttons["player-version"].firstMatch.tap()
        bild("v3-version-menue", warten: 1)
        a.buttons.matching(NSPredicate(format: "label BEGINSWITH 'V1'")).firstMatch.tap()
        bild("v4-aeltere-version", warten: 3)
        a.terminate()
    }

    /// Blatt im Player (23.11.2026): am Video hoch und runter wischen, an der Liste zuziehen, Kommentar schreiben
    func testBlattFilm() {
        let a = app("player:zskz92:2")
        Thread.sleep(forTimeInterval: 4)
        bild("b0-mitte", warten: 0.1)
        func zieh(_ von: CGFloat, _ nach: CGFloat, _ v: XCUIGestureVelocity = .slow) {
            a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: von))
                .press(forDuration: 0.05, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: nach)), withVelocity: v, thenHoldForDuration: 0)
        }
        zieh(0.45, 0.2)
        bild("b1-video-hoch", warten: 1.5)
        zieh(0.62, 0.95, .default)
        bild("b2-liste-runter", warten: 1.5)
        zieh(0.3, 0.55, .fast)
        bild("b3-video-runter", warten: 1.5)
        zieh(0.5, 0.3, .fast)
        bild("b4-video-hoch-schnell", warten: 1.5)
        a.textFields["kommentar-feld"].firstMatch.tap()
        bild("b5-schreiben", warten: 2)
        zieh(0.3, 0.6, .fast)
        bild("b6-nach-schreiben", warten: 1.5)
        a.terminate()
    }

    /// Zahnrad Menü wie im Web statt Apples Glasmenü (23.11.2026)
    func testZahnrad() {
        var a = app("player:zskz92:2")
        Thread.sleep(forTimeInterval: 4)
        a.buttons["einstellungen"].firstMatch.tap()
        bild("z1-offen", warten: 0.8)
        a.buttons["e-tempo"].firstMatch.tap()
        bild("z2-tempo", warten: 0.8)
        a.buttons["tempo-1.5"].firstMatch.tap()
        bild("z3-gewaehlt", warten: 0.8)
        a.buttons["e-quali"].firstMatch.tap()
        bild("z4-qualitaet", warten: 0.8)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        bild("z5-zu", warten: 0.8)
        a.terminate()
        a = app("player:8fykkr:1")
        Thread.sleep(forTimeInterval: 4)
        a.buttons["einstellungen"].firstMatch.tap()
        bild("z6-quer", warten: 0.8)
        a.terminate()
    }

    /// Offene Kommentare unter den Videos (23.11.2026)
    func testKommentareUnten() {
        let a = app("projekt:u9kd8m")
        bild("o1-oben", warten: 3.5)
        a.swipeUp()
        bild("o2-mitte", warten: 1.2)
        a.swipeUp()
        bild("o3-unten", warten: 1.2)
        a.terminate()
    }

    /// Grüner Verlauf ohne Kante an der Kopfleiste, „Alle gelesen“ immer über den Meldungen (23.11.2026)
    func testVerlauf() {
        var a = app("meldungen")
        bild("g1-meldungen", warten: 3.5)
        a.descendants(matching: .any)["ios-stapel"].firstMatch.tap()
        bild("g2-aufgefaechert", warten: 1.2)
        a.swipeUp()
        bild("g3-gescrollt", warten: 1.2)
        a.buttons["alle-gelesen"].firstMatch.tap()
        bild("g4-alle-gelesen", warten: 1.5)
        a.terminate()
        a = app("liste")
        bild("g5-ohne-meldungen", warten: 3.5)
        a.swipeUp()
        bild("g6-ohne-gescrollt", warten: 1.2)
        a.terminate()
    }

    /// Player geht nur übers Kreuz zu (22.11.2026, Ole): kräftig nach unten oder oben wischen bleibt im Player
    func testPlayerNurKreuz() {
        let a = app("projekt:zskz92")
        Thread.sleep(forTimeInterval: 3)
        a.swipeUp()
        Thread.sleep(forTimeInterval: 0.8)
        a.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'video-'")).firstMatch.tap()
        bild("k1-player", warten: 2.5)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
            .press(forDuration: 0.02, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)), withVelocity: .fast, thenHoldForDuration: 0)
        bild("k2-nach-unten-gewischt", warten: 1.5)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            .press(forDuration: 0.02, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)), withVelocity: .fast, thenHoldForDuration: 0)
        bild("k3-von-oben-gewischt", warten: 1.5)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.02, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)), withVelocity: .fast, thenHoldForDuration: 0)
        bild("k4-nach-oben-gewischt", warten: 1.5)
        a.buttons["player-schliessen"].firstMatch.tap()
        bild("k5-kreuz", warten: 1.5)
        a.terminate()
    }

    /// Meldungen oben wie iOS Mitteilungen (22.11.2026, Ole wählte Entwurf 2): Stapel, auffächern (höchstens 5), Mehr anzeigen
    /// (je 5 mehr), wischen zeigt Löschen, ganz durchwischen löscht
    func testMeldungenIOS() {
        let a = app("meldungen")
        bild("i1-stapel", warten: 3.5)
        a.descendants(matching: .any)["ios-stapel"].firstMatch.tap()
        bild("i2-fuenf", warten: 1.2)
        a.swipeUp()
        bild("i3-mehr-knopf", warten: 1)
        a.buttons["ios-mehr"].firstMatch.tap()
        bild("i4-zehn", warten: 1.2)
        a.swipeUp()
        bild("i5-zehn-unten", warten: 1)
        a.buttons["ios-mehr"].firstMatch.tap()
        a.swipeUp()
        bild("i6-alle", warten: 1.2)
        a.swipeDown(); a.swipeDown(); a.swipeDown()
        Thread.sleep(forTimeInterval: 0.8)
        let karte = a.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Drive abgleichen: Content'")).firstMatch
        karte.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: karte.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.1)
        bild("i7-wischen", warten: 1)
        a.buttons["ios-weniger"].firstMatch.tap()
        bild("i8-wieder-stapel", warten: 1.2)
        a.terminate()
    }

    /// Ein Video groß oben, Drive abgleichen, Rückfragen in der Mitte (22.11.2026)
    func testDrive() {
        var a = app("projekt:r92rdb")
        bild("d1-einzeln", warten: 3.5)
        a.swipeUp()
        bild("d2-einzeln-unten", warten: 1.2)
        a.buttons["drive-abgleichen"].firstMatch.tap()
        bild("d3-drive-hinweis", warten: 0.9)
        a.buttons["reiter-einstellungen"].firstMatch.tap()
        a.buttons["link-loeschen"].firstMatch.tap()
        bild("d4-rueckfrage-link", warten: 0.8)
        a.buttons["rueckfrage-nein"].firstMatch.tap()
        bild("d4b-zu", warten: 0.8)
        a.swipeDown()
        Thread.sleep(forTimeInterval: 0.6)
        a.buttons["einzelvideo-mehr"].firstMatch.tap()
        bild("d4c-video-menue", warten: 1)
        a.terminate()
        a = app("projekt:edzwtd")
        Thread.sleep(forTimeInterval: 3)
        a.swipeUp()
        bild("d5-ausgeblendet", warten: 1.2)
        a.terminate()
        a = app("projekt:8s9f9t")
        bild("d6-hinweis", warten: 3.5)
        a.terminate()
        a = app("projekt:zskz92")
        Thread.sleep(forTimeInterval: 3)
        a.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        let zeile = a.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'video-'")).firstMatch
        zeile.press(forDuration: 1.0)
        Thread.sleep(forTimeInterval: 0.8)
        a.buttons["Von der Seite nehmen"].firstMatch.tap()
        bild("d7-rueckfrage-video", warten: 0.8)
        a.terminate()
        a = app("liste")
        Thread.sleep(forTimeInterval: 3)
        let karte = a.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'zeile-'")).firstMatch
        karte.press(forDuration: 1.0)
        bild("d8-link-menue", warten: 1)
        a.terminate()
    }

    /// Im Drive öffnen (01.12.2026): Zeile auf der Verwalten Seite, mehrere Ordner im Fenster (Vorführung: zwei Ordner)
    func testDriveOeffnen() {
        let a = app("projekt:zskz92")
        Thread.sleep(forTimeInterval: 3)
        bild("do1-oben", warten: 0.5)
        a.buttons["projekt-drive"].firstMatch.tap()
        bild("do2-fenster", warten: 1.2)
        a.terminate()
    }

    /// Seite eines Links mit Reitern (Ole, 01.12.2026: „auf dem Handy mit diesen drei Menüpunkten arbeiten … oder die drei Buttons
    /// ganz oben“): Videos mit den drei Knöpfen oben, Kommentare, Einstellungen, Reiter bleiben beim Scrollen stehen
    func testReiter() {
        let a = app("projekt:bh7abm")
        Thread.sleep(forTimeInterval: 3)
        bild("r1-videos", warten: 0.5)
        a.swipeUp(); bild("r2-videos-gescrollt", warten: 0.8)
        a.buttons["videos-dazu"].firstMatch.tap(); bild("r3-videos-dazu-auf", warten: 0.8)
        a.buttons["reiter-kommentare"].firstMatch.tap(); bild("r4-kommentare", warten: 0.8)
        a.buttons["reiter-einstellungen"].firstMatch.tap(); bild("r5-einstellungen", warten: 0.8)
        a.textFields["feld-firma"].firstMatch.tap(); a.typeText("Langvideos")
        bild("r5b-einstellungen-geaendert", warten: 0.6)
        a.buttons["einstellungen-zuruecksetzen"].firstMatch.tap(); bild("r5c-zurueckgesetzt", warten: 0.6)
        a.textFields["feld-titel"].firstMatch.tap(); a.typeText(" neu")
        a.buttons["einstellungen-speichern"].firstMatch.tap(); bild("r5d-gespeichert", warten: 1.0)
        a.terminate()
        let k = app("projekt:8fykkr")
        Thread.sleep(forTimeInterval: 3)
        k.buttons["reiter-kommentare"].firstMatch.tap(); bild("r6-kommentare-offen", warten: 0.8)
        k.terminate()
        let e = app("projekt:r92rdb")
        Thread.sleep(forTimeInterval: 3)
        bild("r7-einzelvideo", warten: 0.5)
        e.swipeUp(); bild("r8-einzelvideo-unten", warten: 0.8)
        e.terminate()
    }

    /// Kategorien Fenster am Griff (Ole, 01.12.2026: „man kann es nicht richtig verschieben“, „Neue Kategorie nicht mittig“,
    /// „darunter ein kleiner abgeschnittener Strich“): Video in eine andere Kategorie ziehen, Kategorie samt Videos ziehen, Ende der Liste
    func testKategorienZiehen() {
        let a = app("projekt:bh7abm")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["kategorien"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        func griff(_ id: String) -> XCUIElement {
            a.cells.containing(.any, identifier: id).firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'anordnen' OR label CONTAINS[c] 'reorder'")).firstMatch
        }
        bild("kz1-vorher", warten: 0.3)
        // Video 2 aus Baby Boomer nach oben in „Ohne Kategorie“ ziehen (auf den Kopf Ohne Kategorie)
        let ohne = a.staticTexts["Ohne Kategorie"].firstMatch
        griff("kategorie-video-2").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.7, thenDragTo: ohne.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.6)))
        bild("kz2-video-nach-ohne", warten: 0.8)
        // Kategorie Energieausweis am Griff ganz nach oben ziehen, ihre Videos kommen mit
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(forDuration: 0.05, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)))
        Thread.sleep(forTimeInterval: 0.8)
        let koepfe = a.cells.containing(.textField, identifier: "kategorie-name")
        let energie = koepfe.element(boundBy: koepfe.count - 1)
        bild("kz3-vor-kategorie", warten: 0.3)
        energie.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'anordnen'")).firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.7, thenDragTo: a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)), withVelocity: .slow, thenHoldForDuration: 2.5)
        bild("kz4-kategorie-gezogen", warten: 0.8)
        a.swipeUp(); a.swipeUp(); a.swipeUp()
        bild("kz5-ende-der-liste", warten: 0.8)
        // Neue Kategorie: steht gleich mit großer Ablagefläche da, ein Video hineinziehen (Ole, 01.12.2026)
        a.buttons["kategorie-neu"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        a.typeText("Neu\n")
        bild("kz5b-neue-mit-flaeche", warten: 0.8)
        let flaeche = a.descendants(matching: .any)["ablage-kategorie"].firstMatch
        let griffZiel = a.cells.containing(.any, identifier: "kategorie-video-9").firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'anordnen'")).firstMatch
        griffZiel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1.0, thenDragTo: flaeche.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 1.5)
        bild("kz5c-in-flaeche-gezogen", warten: 0.8)
        a.buttons["kategorien-fertig"].firstMatch.tap()
        bild("kz6-gespeichert", warten: 1.2)
        a.terminate()
    }

    /// Kategorien in der App (01.12.2026 abends, Ole: „alle Änderungen vom Web in die App, für den Touchscreen optimiert“):
    /// Verwalten Seite nach Kategorien, Fenster Kategorien (Auswählen, Verschieben nach, Name ändern, Fertig), Kundenansicht
    /// mit YouTube und Shorts automatisch, auch ohne Kategorien
    func testKategorien() {
        let a = app("projekt:bh7abm")
        Thread.sleep(forTimeInterval: 3)
        a.swipeUp(); bild("ka1-verwalten-gruppen", warten: 0.8)
        let zeile = a.buttons["kategorien"].firstMatch
        if !zeile.isHittable { a.swipeUp() }
        bild("ka2-zeile", warten: 0.5)
        zeile.tap()
        bild("ka3-fenster", warten: 1.2)
        a.cells.containing(.any, identifier: "kategorie-video-1").firstMatch.tap()
        a.cells.containing(.any, identifier: "kategorie-video-2").firstMatch.tap()
        bild("ka4-ausgewaehlt", warten: 0.6)
        // Zwei ausgewählt, eines am Griff nach oben auf „Ohne Kategorie“ ziehen: beide kommen mit (Ole, 01.12.2026)
        let griff2 = a.cells.containing(.any, identifier: "kategorie-video-2").firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'anordnen'")).firstMatch
        griff2.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1.0, thenDragTo: a.staticTexts["Ohne Kategorie"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.6)), withVelocity: .slow, thenHoldForDuration: 0.6)
        bild("ka5-zwei-gezogen", warten: 0.4)

        a.swipeUp(); a.swipeUp(); a.swipeUp()
        a.buttons["kategorie-neu"].firstMatch.tap()
        bild("ka6-neue-kategorie", warten: 1.2)
        XCTAssertTrue(a.keyboards.firstMatch.waitForExistence(timeout: 3), "Name der neuen Kategorie hat keinen Fokus")
        a.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 14) + "Test")
        bild("ka7-name", warten: 0.4)
        a.buttons["kategorien-fertig"].firstMatch.tap()
        bild("ka8-gespeichert", warten: 1.2)
        // Einzelnes Video über sein Menü
        a.swipeDown(); a.swipeDown()
        a.descendants(matching: .any)["video-2"].firstMatch.press(forDuration: 1.0)
        bild("ka9-video-menue", warten: 0.8)
        a.buttons["Kategorie"].firstMatch.tap()
        bild("ka10-kategorie-menue", warten: 0.8)
        a.terminate()
        let k = app("kundenansicht:uuwvte")
        Thread.sleep(forTimeInterval: 3)
        bild("ka11-kunde-ohne-kategorien", warten: 0.5)
        k.swipeUp(); bild("ka12-kunde-ohne-kategorien-unten", warten: 0.8)
        k.terminate()
        let y = app("kundenansicht:bh7abm")
        Thread.sleep(forTimeInterval: 3)
        y.swipeUp(); bild("ka13-kunde-kategorien", warten: 0.8)
        y.buttons["kunde-kategorien"].firstMatch.tap()
        bild("ka14-kunde-fenster", warten: 1.2)
        y.terminate()
    }

    /// Link aus einer Mitteilung (22.11.2026): ?k= öffnet den Player mit dem Kommentar hervorgehoben
    func testMitteilungsLink() {
        let a = app("liste")
        Thread.sleep(forTimeInterval: 3)
        // Kommentar 10 im Vorführstand: Jonas bei 3:14
        a.open(URL(string: "stageview://8fykkr/1?k=10&t=194")!)
        bild("p-mitteilung-link", warten: 5)
        a.terminate()
    }

    /// Mitteilung antippen, während schon ein Player offen ist (Ole, 25.11.2026: „draufgedrückt, dann wieder auf die
    /// Benachrichtigung, dann ist die App abgestürzt“). Gleicher Weg wie die Mitteilung: Store.open mit ?k= und ?t=
    func testMitteilungDoppelt() {
        let a = app("liste")
        Thread.sleep(forTimeInterval: 3)
        let eins = URL(string: "stageview://menfeu/1?k=49&t=0")!
        let drei = URL(string: "stageview://menfeu/3?k=52&t=16")!
        func laeuft(_ schritt: String) {
            XCTAssertEqual(a.state, .runningForeground, "abgestürzt nach: \(schritt)")
        }
        a.open(eins); bild("md1-erste", warten: 3); laeuft("erste Mitteilung")
        a.open(eins); bild("md2-gleiche-nochmal", warten: 3); laeuft("gleiche Mitteilung bei offenem Player")
        a.open(drei); bild("md3-andere", warten: 3); laeuft("andere Mitteilung bei offenem Player")
        a.open(eins); a.open(drei); bild("md4-schnell", warten: 3); laeuft("zwei schnell hintereinander")
        a.open(eins); Thread.sleep(forTimeInterval: 0.2); a.open(eins); bild("md5-im-uebergang", warten: 3); laeuft("während der Player aufgeht")
        XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 1.5)
        a.open(drei); bild("md6-aus-hintergrund", warten: 3); laeuft("aus dem Hintergrund")
        a.buttons["player-schliessen"].firstMatch.tap(); Thread.sleep(forTimeInterval: 0.3)
        a.open(eins); bild("md7-beim-schliessen", warten: 3); laeuft("während der Player zugeht")
        a.terminate()
    }

    /// Echte Mitteilung antippen (Absturz 25.11.2026 auf Oles iPhone): scripts/mitteilungstest.sh schickt alle paar Sekunden eine
    /// Mitteilung mit Link an den Simulator, der Test tippt das Banner an, einmal ohne und einmal mit offenem Player, dann aus dem
    /// Hintergrund. Die App muss danach noch laufen und beim Kommentar stehen.
    func testMitteilungEcht() {
        let a = app("liste", env: ["SV_MITTEILUNGEN": "1"])
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Erlaubnis für Mitteilungen (fragt iOS beim ersten Start)
        let erlauben = sb.buttons.matching(NSPredicate(format: "label IN {'Erlauben', 'Allow'}")).firstMatch
        if erlauben.waitForExistence(timeout: 8) { erlauben.tap() }
        func banner() -> XCUIElement {
            sb.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Mitteilungstest'")).firstMatch
        }
        func antippen(_ schritt: String) {
            let b = banner()
            XCTAssertTrue(b.waitForExistence(timeout: 40), "kein Banner: \(schritt)")
            b.tap()
            bild("me-" + schritt, warten: 3)
            XCTAssertEqual(a.state, .runningForeground, "abgestürzt nach: \(schritt)")
        }
        antippen("1-erste")
        antippen("2-bei-offenem-player")
        antippen("3-nochmal")
        XCUIDevice.shared.press(.home)
        antippen("4-aus-hintergrund")
        a.terminate()
    }

    /// Teilen Fenster wie im Web (22.11.2026): im Player mit „Ab 0:12 starten“, Kopiert, und in der Kundenansicht
    func testTeilen() {
        var a = app("player:8fykkr:1:12")
        Thread.sleep(forTimeInterval: 4)
        a.buttons["player-link"].firstMatch.tap()
        bild("s1-teilen-player", warten: 1)
        a.buttons["teilen-ab-stelle"].firstMatch.tap()
        a.buttons["teilen-kopieren"].firstMatch.tap()
        bild("s2-kopiert", warten: 0.5)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        bild("s3-geschlossen", warten: 1)
        a.terminate()
        a = app("kundenansicht:zskz92")
        Thread.sleep(forTimeInterval: 3)
        a.buttons["kunde-teilen"].firstMatch.tap()
        bild("s4-teilen-kunde", warten: 1)
        a.terminate()
    }

    /// Neu seit dem letzten Blick (22.11.2026): Punkte an Links und Kommentaren, Zahl am Tab nur Neues
    func testNeu() {
        var a = app("liste", env: ["SV_GESEHEN": "2026-11-16T12:00"])
        bild("n-links", warten: 3.5)
        a.terminate()
        a = app("liste", env: ["SV_GESEHEN": "2026-11-15"])
        Thread.sleep(forTimeInterval: 3)
        a.buttons.matching(NSPredicate(format: "identifier == 'leiste-kommentare'")).firstMatch.tap()
        bild("n-kommentare", warten: 1.5)
        a.terminate()
    }

    /// Meldungen oben auf der Startseite und Hinweis im Player (22.11.2026, aus dem Review)
    func testMeldungen() {
        var a = app("meldungen")
        bild("m-meldungen", warten: 3)
        a.terminate()
        a = app("player:zskz92:2:8")
        Thread.sleep(forTimeInterval: 4)
        a.buttons["player-link"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.8)
        a.buttons["Link kopieren"].firstMatch.tap()
        bild("m-hinweis-player", warten: 0.6)
        a.terminate()
    }

    /// Nur gemischte Formate (Querformat in der Hochkant Kachel)
    func testKundeGemischt() {
        let a = app("kundenansicht:7zn3a4")
        bild("c-7zn3a4-1", warten: 4)
        a.terminate()
    }

    /// Links von außen: stageview://<code> öffnet die Kundenansicht, stageview://<code>/<nr>?t=… den Player an der Stelle darüber
    /// (gleich wie videos.stagecraft.media/<code>/<nr>?t=… als Universal Link auf dem iPhone)
    func testLinks() {
        let a = app("liste")
        Thread.sleep(forTimeInterval: 2.5)
        a.open(URL(string: "stageview://zskz92")!)
        bild("l1-link-projekt", warten: 3)
        a.open(URL(string: "stageview://8fykkr/1?t=30")!)
        bild("l2-link-video-zeit", warten: 5)
        a.buttons["player-schliessen"].firstMatch.tap()
        bild("l3-nach-player", warten: 2)
        a.terminate()
    }

    func testAlles() {
        testAnmeldung()
        testStart()
        testKunde()
        testPlayer()
        testLinks()
        testBilder()
    }
}
