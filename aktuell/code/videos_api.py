#!/usr/bin/env python3
"""Kommentare und Freigabe Status für videos.stagecraft.media (seit 12.11.2026).

Läuft auf VPS 2 als systemd User Dienst `videos-api` von hermes, nur auf 127.0.0.1.
nginx reicht /api/ hierher durch. Quelle: STAGECRAFT_VIDEOPLAYER/server/videos_api.py

Keine Anmeldung: wer den Link zum Projekt hat, darf kommentieren (wie bei Pixieset).
Jedes Gerät schickt einen eigenen Zufallsschlüssel (X-Autor), damit man eigene Kommentare
löschen kann. Das Team schickt zusätzlich den Team Schlüssel (X-Team) und bekommt die
Rolle "team" (Abzeichen Stagecraft, darf alles löschen).

Gelöscht wird nie wirklich, nur ausgeblendet. Jede Änderung steht im Verlauf.

Endpunkte (projekt = Ordnername unter /var/www/videos, seit 13.11.2026 nur der Code, z.B. abc123):
  GET    /api/<projekt>/                      alle Kommentare und Status des Projekts
  POST   /api/<projekt>/kommentare            {video, zeit, text, name, antwort_auf}
  POST   /api/<projekt>/kommentare/<id>/erledigt   {erledigt, name}  gilt für den ganzen Verlauf, Kommentar samt Antworten (seit 13.11.2026)
  POST   /api/<projekt>/kommentare/alle-erledigt  {name}  nur Team: alle offenen Kommentare des Links samt Antworten auf einmal
                                                   abhaken, ein Eintrag im Verlauf → {erledigt: Anzahl, ids} (seit 23.11.2026)
  POST   /api/<projekt>/kommentare/<id>/text   {text}  eigenen Kommentar ändern (seit 16.11.2026), Team auch Stagecraft Kommentare,
                                              der alte Text bleibt im Verlauf
  DELETE /api/<projekt>/kommentare/<id>
  POST   /api/<projekt>/status                {video, status, name} oder seit 23.11.2026 {eintraege: [{video, status}], name}: mehrere
                                              Videos in einer Anfrage (App und Dashboard, „Alle freigegeben“), alles oder nichts
  POST   /api/<projekt>/fehler                {art, video, weg, geraet}  Abspielfehler vom Handy (seit 13.11.2026),
                                              nur Gerätetyp und Fehlercode, keine Adresse. Ansehen: Tabelle fehler

Admin Dashboard /admin (seit 14.11.2026, Ole: Übersicht aller Links, reingehen, Namen bearbeiten). Anmeldung wie beim
Aufgaben Dashboard (Ole, 14.11.2026: „derselbe Login Screen, dieselben Benutzernamen und Passwörter“): Name wählen, Passwort,
geprüft von der Brücke der TESS App (127.0.0.1:8651, /login und /me). Die Brücke legt dafür ein Gerät „Browser StageView …“
an (nur Aufgaben Rechte, Telegram Hinweis an Ole), dessen Token als HttpOnly Cookie sv_sitzung (Pfad /api/) im Browser liegt.
Passwort ändern oder Gerät sperren in der TESS App gilt damit sofort auch hier. Zugang haben die Admins (Ole, Jonas) und seit
17.11.2026 auch das Team (Caspar, Niklas, Rolle team in der Brücke; Ole: „als Nutzer Caspar und Niklas hinzufügen“), seit
23.11.2026 jedes Konto der Brücke (Liste /profile, neue Konten sind sofort drin).
Seit 16.12.2026 meldet man sich im Browser nur noch in StageHub an (Ole: einmal anmelden, überall drin): /sso/start und /sso/einlass
(nginx, direkt zur Brücke, tess_sso.py) legen das Cookie sv_sitzung an. /api/admin/anmelden nutzt nur noch die iPhone App.
Wer angemeldet ist, ist auch auf allen Kundenseiten als Stagecraft unterwegs (gleiches Cookie). X-Team geht weiter (Befehl
stageview, Team Link). Änderungen laufen über den Befehl `stageview` (derselbe Weg wie bei TESS und Alfred), lange
Aufträge (neuer Link, Videos dazu) als eigener systemd Dienst.
  GET    /api/admin/profile                   alle Konten für die Anmeldung (seit 23.11.2026, aus /profile der Brücke): {profile:
                                               [{zugang, name, rolle, reihe, bild}]}, ohne Anmeldung
  POST   /api/admin/anmelden                  {zugang: jedes Konto aus /profile, passwort, geraet} → Cookie, {name}
  POST   /api/admin/abmelden                  meldet das Gerät bei der Brücke ab, löscht das Cookie
  GET    /api/admin/ich                       wer im Admin Dashboard angemeldet ist ({ich: {zugang, name}} oder ich null bei nur Team
                                              Schlüssel), für „Verwalten“ auf den Kundenseiten (seit 26.11.2026)
  POST   /api/admin/projekt/<code>/kategorien {gruppen: [{name, videos: [nr]}]}  alle Kategorien auf einmal (seit 01.12.2026)
  GET    /api/admin/projekt/<code>/drive-ordner  {ordner: [{id, name, oben, url, videos}]} für „Im Drive öffnen“ (seit 01.12.2026, 10 Min gemerkt)
  GET    /api/admin/uebersicht                alle Projekte mit Videos, Freigabe, offenen Kommentaren, Kunden, Aufträgen
  POST   /api/admin/projekt/<code>            {titel, kunde, firma, hinweis, darstellung}
  POST   /api/admin/projekt/<code>/video/<nr> {titel}
  POST   /api/admin/projekt/<code>/loeschen   Link löschen (seit 17.11.2026, Ole): stageview offline, Daten ins Archiv, Seite weg.
                                              Nicht, solange ein Auftrag für den Link läuft. Zurück mit stageview wiederherstellen
  POST   /api/admin/projekt/<code>/video/<nr>/entfernen
  POST   /api/admin/projekt/<code>/video/<nr>/version {quelle}   Auftrag (seit 10.12.2026): Drive Datei als neue Version des Videos
                                              (oder Inhalt des Platzhalters), gleicher Platz, die bisherige bleibt wählbar
  GET    /api/admin/projekt/<code>/video/<nr>/marker?format=edl|json&start=01:00:00:00   Kommentare als Marker für DaVinci
                                              (seit 23.11.2026): bildgenau mit der Bildrate des Videos, offen rot, erledigt grün
  POST   /api/admin/projekt/<code>/dazu       {quellen, titel}      Auftrag
  POST   /api/admin/projekt/<code>/online     Metricool Abgleich sofort (seit 12.12.2026, Knopf „Online prüfen“): {gesetzt, posting, offen}.
                                              Schalter im Projekt: POST projekt/<code> {online_auto: true|false}, {kalender: true|false}
  POST   /api/admin/projekt/<code>/drive      Auftrag (seit 22.11.2026, Knopf „Drive abgleichen“): neue Videos aus dem Ordner dazu,
                                              nicht mehr vorhandene aus (das läuft sonst alle 5 Minuten von selbst, stageview
                                              drive-abgleich --alle im Cron von hermes). Ausgeblendete stehen in der Übersicht unter drive_weg
  POST   /api/admin/neu                       {titel, kunde, quellen, unterordner, kategorien, dreh}   Auftrag
  POST   /api/admin/vorbereiten               {quelle, unterordner}  Auftrag (seit 16.11.2026): Drive Link einfügen, Videos gehen
                                              sofort zu Mux, während Titel und Kunde eingetragen werden (stageview vorbereiten)
  GET    /api/admin/auftrag/<id>              Stand eines Auftrags (Phase, gefundene Videos, Mux Fortschritt, Link, Fehler)
  POST   /api/admin/auftrag/<id>/abbrechen    vorbereiten anhalten, dabei neu angelegte Videos bei Mux löschen (nur ungenutzte)
  POST   /api/admin/kunden                    {name, firma} neuer Kunde (nur StageView, nie im Content Brain)
  POST   /api/admin/kunden/<id>               {name, firma} ändern, gilt für alle Links des Kunden
  POST   /api/admin/kunden/<id>/loeschen      nur ohne Links, Kunden aus dem Content Brain werden nur ausgeblendet
  POST   /api/admin/kunden/<id>/passwort      Passwort des Kunden für den Kalenderlink (= Stage Reply Passwort), seit 14.12.2026.
                                              Nur Ole und Jonas (KALENDER_PASSWORT, fest), fragt mit deren Anmeldung den Reply Admin
  POST   /api/admin/push                      {token, umgebung: sandbox|production} iPhone der StageView App meldet sich für
                                              Mitteilungen an (seit 22.11.2026), hängt am angemeldeten Zugang
  DELETE /api/admin/push                      {token} beim Abmelden in der App
  POST   /api/admin/projekt/<code>/neue-fassung {video, alt?, still?} nur Team Schlüssel (stageview drive-abgleich, seit 25.11.2026):
                                              ein Video hat im Drive eine neue Fassung. Mit alt (neue Drive Datei mit gleichem Namen)
                                              ziehen Kommentare, Freigabe Status, Verlauf und Fehlermeldungen von alt nach video um.
                                              Ohne still ein Eintrag „neue fassung“ im Verlauf

Mitteilungen bei neuen Kommentaren (seit 22.11.2026, seit 24.11.2026 als Sitzung, Ole: „Bei dem ersten Kommentar kommt direkt
schon mal eine Benachrichtigung, ab da erstmal keine weiteren. Erst wieder nach 10 Minuten, wenn es ruhig ist, kommt noch mal eine
mit: es gibt noch mehr Kommentare“): pro Link und Gerät. Der erste Kommentar einer Sitzung meldet sich sofort (ein neuer Kommentar
weckt die Schleife), alle weiteren werden gesammelt und gehen erst nach PUSH_RUHE ohne neuen Kommentar als eine Nachmeldung raus,
bei Dauerfeuer spätestens PUSH_HOECHSTENS nach dem ersten gesammelten. Die Sitzung endet nach PUSH_RUHE Stille, danach meldet sich
der nächste Kommentar wieder sofort. Eigene Kommentare melden sich beim Schreiber nie (Team Name = Name des Zugangs). Antippen öffnet den Player beim ersten neuen Kommentar (Link mit ?t= und &k=). Apple Schlüssel der TESS App
(~/.hermes/tess-app/apns.p8, gilt fürs ganze Team), Thema media.stagecraft.stageview. Im Log nur Zahlen, nie Texte oder Tokens.

Wer sie bekommt (seit 16.12.2026, Ole: „alle Leute bekommen bei allen Projekten Notifications“, vorher jedes angemeldete iPhone):
wer beim Kunden gewählt ist (push_kunde), für einzelne Links geht eine eigene Auswahl vor (push_link). Dazu zwei Schalter pro Person
(push_person): Kommentare von Kunden, Kommentare aus dem Team. Antworten auf eigene Kommentare kommen immer. Ist von den Gewählten
niemand erreichbar (keiner gewählt, kein iPhone, Schalter aus), geht es zusätzlich an die Admins. Logik: bekommt(), empfaenger().
  POST   /api/admin/kunden/<id>/mitteilungen   {zugang, an}  eine Person beim Kunden an oder aus → {mitteilungen: [zugang]}
  POST   /api/admin/projekt/<code>/mitteilungen {zugang, an} nur für diesen Link, oder {zuruecksetzen: true} wieder wie beim Kunden
                                               → {mitteilungen: [zugang] oder null (= wie beim Kunden)}
  POST   /api/admin/mitteilungen               {kunden?, team?}  die zwei eigenen Schalter, immer nur für den angemeldeten Zugang
"""
import base64
import hashlib
import hmac
import json
import os
import re
import http.cookies
import secrets
import tempfile
import sqlite3
import subprocess
import threading
import urllib.error
import urllib.parse
import urllib.request
import time
from collections import defaultdict, deque
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

WEB = Path(os.environ.get("VIDEOS_WEB", "/var/www/videos"))
DB = Path(os.environ.get("VIDEOS_DB", str(Path.home() / ".hermes/data/videos/kommentare.db")))
PORT = int(os.environ.get("VIDEOS_PORT", "8652"))
TEAM_KEY = os.environ.get("VIDEOS_TEAM_KEY", "")
HERKUNFT = {h.strip() for h in os.environ.get("VIDEOS_ORIGIN", "https://videos.stagecraft.media").split(",") if h.strip()}
BRUECKE = os.environ.get("TESS_BRUECKE", "http://127.0.0.1:8651")  # Brücke der TESS App, prüft Namen und Passwörter
# Zugänge: jedes Konto der Brücke darf rein, mit Namen, Rolle und Bild aus ihrer Liste /profile (Ole, 23.11.2026: „immer, wenn
# ein neues Profil angelegt wird, auch direkt in StageView drin“). Bis dahin fest Ole, Jonas, Caspar, Niklas, die bleiben der
# letzte Rückfall, falls die Brücke weg ist und noch keine Liste gespeichert ist
PROFILE_RUECKFALL = [{"zugang": "tess", "name": "Ole", "rolle": "admin", "reihe": 0, "bild": None},
                     {"zugang": "alfred", "name": "Jonas", "rolle": "admin", "reihe": 1, "bild": None},
                     {"zugang": "caspar", "name": "Caspar", "rolle": "team", "reihe": 2, "bild": None},
                     {"zugang": "niklas", "name": "Niklas", "rolle": "team", "reihe": 3, "bild": None}]
COOKIE = "sv_sitzung"
DATEN = Path(os.environ.get("STAGEVIEW_DATEN", str(Path.home() / ".hermes/data/stageview")))
PROFILE_DATEI = DATEN / "profile.json"  # letzte Liste der Brücke, damit die Anmeldung auch ohne sie und nach einem Neustart geht
BEFEHL = os.environ.get("STAGEVIEW_BEFEHL", str(Path.home() / ".local/bin/stageview"))
OS_PFAD = Path(os.environ.get("STAGEVIEW_OS", str(Path.home() / "workspace/stagecraft-os")))
BASIS_URL = "https://videos.stagecraft.media"
REPLY_ADMIN = os.environ.get("REPLY_ADMIN", "https://reply.stagecraft.media/admin/api")  # „Passwort zeigen“ wie bei Stage Reply
# Passwort im Content Kalender zeigen: fest nur Ole (tess) und Jonas (alfred), Ole 14.12.2026: „nur für mich und Jonas“.
# Nicht über die Umgebung änderbar. Stage Reply prüft danach noch einmal selbst.
KALENDER_PASSWORT = frozenset({"tess", "alfred"})
PUSH_RUHE = 600  # 10 Minuten Ruhe: Nachmeldung für alles nach dem ersten Kommentar, danach ist die Sitzung vorbei (Ole, 24.11.2026)
PUSH_HOECHSTENS = 1800  # bei Dauerfeuer spätestens 30 Minuten nach dem ersten gesammelten Kommentar
PUSH_ALT = 6 * 3600  # was so lange liegen blieb (Server aus), ist keine Neuigkeit mehr
APNS_SCHLUESSEL = Path(os.environ.get("APNS_SCHLUESSEL", str(Path.home() / ".hermes/tess-app/apns.p8")))
APNS_INFO = APNS_SCHLUESSEL.with_name("apns.json")
APNS_TEAM = "9ZM98AMD7M"
APNS_THEMA = "media.stagecraft.stageview"
APNS_HOSTS = {"production": "https://api.push.apple.com", "sandbox": "https://api.sandbox.push.apple.com"}
CODE_RE = re.compile(r"^[a-z0-9]{6}$")
DRIVE_RE = re.compile(r"^[A-Za-z0-9_-]{10,100}$")

# Status pro Video (seit 10.12.2026, Ole: Freigabe Konzept „komplett entfernen“, nur noch 4 Stufen, setzen nur das Team).
# Alte Werte aus der Datenbank und aus der älteren App werden beim Lesen und Schreiben umgerechnet, nichts wird umgeschrieben.
STATUS = ("unbearbeitet", "bearbeitung", "freigabe", "online")
STATUS_ALT = {"zur-freigabe": "freigabe", "freigegeben": "freigabe", "aenderung": "bearbeitung"}


def status_neu(wert, platzhalter=False):
    """Gespeicherter Wert → einer der 4 Stufen. Ohne Eintrag: Platzhalter unbearbeitet, Video zur Freigabe."""
    if not wert:
        return "unbearbeitet" if platzhalter else "freigabe"
    return STATUS_ALT.get(wert, wert) if STATUS_ALT.get(wert, wert) in STATUS else "freigabe"
PROJEKT_RE = re.compile(r"^(?:[a-z0-9-]+-)?[a-z0-9]{6}$")  # seit 13.11.2026 meist nur der Code
MAX_TEXT, MAX_NAME, MAX_BODY = 2000, 60, 16_000
SCHREIBEN_PRO_10_MIN = 60
# Angemeldetes Team (App, Dashboard, Befehl stageview): eigene, viel höhere Grenze, nur gegen Endlosschleifen (Ole, 23.11.2026:
# „so viel rumdrücken, wie man möchte, und es wird trotzdem gespeichert“). Kunden behalten die 60
SCHREIBEN_TEAM_PRO_10_MIN = 3000

_sperre = threading.Lock()
_wahl_sperre = threading.Lock()  # Auswahl der Mitteilungen: lesen, ändern, schreiben in einem Schritt
_projekte = {}  # projekt -> (mtime, set(video ids))
_schreiben = defaultdict(deque)  # ip -> Zeitpunkte
_fehlversuche = defaultdict(deque)  # ip -> Zeitpunkte falscher Passwörter
_fehlversuche_alle = deque()
_sitzungen = {}  # sha256(token) -> (geprüft um, {"zugang", "name"} oder None)


def jetzt():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def db():
    con = sqlite3.connect(DB, timeout=10)
    con.row_factory = sqlite3.Row
    return con


def anlegen():
    DB.parent.mkdir(parents=True, exist_ok=True)
    with db() as con:
        con.executescript("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS kommentare (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          projekt TEXT NOT NULL, video TEXT NOT NULL,
          zeit REAL, text TEXT NOT NULL, name TEXT NOT NULL,
          rolle TEXT NOT NULL DEFAULT 'kunde', autor TEXT NOT NULL,
          antwort_auf INTEGER, erledigt INTEGER NOT NULL DEFAULT 0,
          erledigt_von TEXT, erledigt_am TEXT,
          erstellt TEXT NOT NULL, geloescht INTEGER NOT NULL DEFAULT 0);
        CREATE INDEX IF NOT EXISTS k_projekt ON kommentare(projekt, video);
        CREATE TABLE IF NOT EXISTS status (
          projekt TEXT NOT NULL, video TEXT NOT NULL, wert TEXT NOT NULL,
          von TEXT, am TEXT, PRIMARY KEY (projekt, video));
        CREATE TABLE IF NOT EXISTS verlauf (
          id INTEGER PRIMARY KEY AUTOINCREMENT, am TEXT NOT NULL, projekt TEXT NOT NULL,
          video TEXT, art TEXT NOT NULL, von TEXT, daten TEXT);
        CREATE TABLE IF NOT EXISTS fehler (
          id INTEGER PRIMARY KEY AUTOINCREMENT, am TEXT NOT NULL, projekt TEXT NOT NULL,
          video TEXT, art TEXT NOT NULL, weg TEXT, geraet TEXT);
        CREATE TABLE IF NOT EXISTS push_geraete (
          token TEXT PRIMARY KEY, zugang TEXT NOT NULL, umgebung TEXT NOT NULL, am TEXT NOT NULL, ab INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS push_stand (
          projekt TEXT NOT NULL, token TEXT NOT NULL, bis INTEGER NOT NULL, PRIMARY KEY (projekt, token));
        CREATE TABLE IF NOT EXISTS push_link (projekt TEXT PRIMARY KEY, leute TEXT NOT NULL, am TEXT NOT NULL, von TEXT);
        CREATE TABLE IF NOT EXISTS push_person (
          zugang TEXT PRIMARY KEY, kunden INTEGER NOT NULL, team INTEGER NOT NULL, am TEXT NOT NULL);
        """)
        # Wer bekommt Mitteilungen (seit 16.12.2026). Beim ersten Start sind alle Konten bei allen vorhandenen Kunden an (Ole:
        # damit am ersten Tag nichts verloren geht), neue Kunden fangen leer an und gehen bis zur Auswahl an Ole und Jonas
        if not con.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='push_kunde'").fetchone():
            alle = json.dumps([p["zugang"] for p in profile()])
            kunden = [k["id"] for k in kundenliste(projekt_definitionen())]
            con.execute("CREATE TABLE push_kunde (kunde TEXT PRIMARY KEY, leute TEXT NOT NULL, am TEXT NOT NULL, von TEXT)")
            con.executemany("INSERT INTO push_kunde (kunde, leute, am, von) VALUES (?,?,?,?)", [(k, alle, jetzt(), "Start") for k in kunden])
        # Ein Verlauf ist immer als Ganzes erledigt oder offen (Ole, 13.11.2026): Antworten übernehmen den Zustand des Kommentars
        con.execute("""UPDATE kommentare SET
            erledigt = (SELECT p.erledigt FROM kommentare p WHERE p.id = kommentare.antwort_auf),
            erledigt_von = (SELECT p.erledigt_von FROM kommentare p WHERE p.id = kommentare.antwort_auf),
            erledigt_am = (SELECT p.erledigt_am FROM kommentare p WHERE p.id = kommentare.antwort_auf)
          WHERE antwort_auf IS NOT NULL AND EXISTS (SELECT 1 FROM kommentare p WHERE p.id = kommentare.antwort_auf)
            AND erledigt IS NOT (SELECT p.erledigt FROM kommentare p WHERE p.id = kommentare.antwort_auf)""")
        # Bearbeiten (seit 16.11.2026): Zeitpunkt der letzten Änderung, der alte Text steht im Verlauf
        if "bearbeitet" not in {r[1] for r in con.execute("PRAGMA table_info(kommentare)")}:
            con.execute("ALTER TABLE kommentare ADD COLUMN bearbeitet TEXT")
        # Version (seit 10.12.2026): an welcher Version des Videos der Kommentar entstand (V1, V2 …), ältere ohne Angabe
        if "version" not in {r[1] for r in con.execute("PRAGMA table_info(kommentare)")}:
            con.execute("ALTER TABLE kommentare ADD COLUMN version INTEGER")
        # Sitzung (seit 24.11.2026): Zeit des letzten schon gemeldeten fremden Kommentars pro Gerät und Link
        if "letzte" not in {r[1] for r in con.execute("PRAGMA table_info(push_stand)")}:
            con.execute("ALTER TABLE push_stand ADD COLUMN letzte REAL")
    os.chmod(DB, 0o600)


def video_version(projekt, video):
    """Nummer der laufenden Version eines Videos aus projekt.json (seit 10.12.2026), sonst None."""
    try:
        pj = json.loads((WEB / projekt / "projekt.json").read_text(encoding="utf-8"))
    except Exception:
        return None
    v = next((x for x in pj.get("videos", []) if x.get("id") == video), None)
    return v.get("version") if v and isinstance(v.get("version"), int) else None


def videos_im_projekt(projekt):
    """Video IDs aus projekt.json. None, wenn es das Projekt nicht gibt."""
    if not PROJEKT_RE.match(projekt):
        return None
    datei = WEB / projekt / "projekt.json"
    try:
        mtime = datei.stat().st_mtime
    except OSError:
        return None
    with _sperre:
        alt = _projekte.get(projekt)
        if alt and alt[0] == mtime:
            return alt[1]
    try:
        ids = {v["id"] for v in json.loads(datei.read_text(encoding="utf-8")).get("videos", [])}
    except Exception:
        return None
    with _sperre:
        _projekte[projekt] = (mtime, ids)
    return ids


def autor_hash(schluessel):
    return hashlib.sha256(("videos:" + schluessel).encode()).hexdigest()


def bremse(ip, team=False):
    """True, wenn diese Adresse gerade zu viel schreibt. Das Team zählt getrennt mit eigener Grenze."""
    grenze = time.time() - 600
    with _sperre:
        q = _schreiben[("team:" if team else "") + ip]
        while q and q[0] < grenze:
            q.popleft()
        if len(q) >= (SCHREIBEN_TEAM_PRO_10_MIN if team else SCHREIBEN_PRO_10_MIN):
            return True
        q.append(time.time())
    return False


def anmelden_gesperrt(ip):
    """Höchstens 6 falsche Passwörter in 15 Minuten pro Adresse und 40 pro Stunde insgesamt."""
    t = time.time()
    with _sperre:
        for q, fenster in ((_fehlversuche[ip], 900), (_fehlversuche_alle, 3600)):
            while q and q[0] < t - fenster:
                q.popleft()
        return len(_fehlversuche[ip]) >= 6 or len(_fehlversuche_alle) >= 40


def anmelden_fehlgeschlagen(ip):
    with _sperre:
        _fehlversuche[ip].append(time.time())
        _fehlversuche_alle.append(time.time())


def bruecke(pfad, methode="GET", daten=None, token=None, ip=None, warten=15):
    """Anfrage an die Brücke der TESS App. Gibt (status, json) zurück, status 0 = nicht erreichbar."""
    kopf = {"Content-Type": "application/json", "X-Dienst": "stageview"}  # Rechte pro Seite stehen in der Brücke (tess_sso.py)
    if token:
        kopf["Authorization"] = "Bearer " + token
    if ip:
        kopf["X-Forwarded-For"] = ip  # damit die Sperre der Brücke pro Adresse zählt, nicht für alle StageView Anmeldungen
    req = urllib.request.Request(BRUECKE + pfad, method=methode, headers=kopf,
                                 data=json.dumps(daten).encode() if daten is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=warten) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read() or b"{}")
        except Exception:
            return e.code, {}
    except Exception:
        return 0, {}


_profile = [0.0, None]


def profil_gueltig(p):
    return (isinstance(p, dict) and re.fullmatch(r"[a-z][a-z0-9_-]{0,31}", str(p.get("zugang") or ""))
            and isinstance(p.get("name"), str) and p["name"].strip() and p.get("rolle") in ("admin", "team"))


def profile():
    """Alle Konten der Brücke in ihrer Reihenfolge (/profile), 60 s gemerkt. Ist die Brücke weg, gilt die zuletzt gespeicherte
    Liste, sonst die feste von vorher. Bilder sind öffentliche Adressen auf os.stagecraft.media."""
    t = time.time()
    with _sperre:
        if _profile[1] and t - _profile[0] < 60:
            return _profile[1]
    status, d = bruecke("/profile", warten=4)
    liste = [{"zugang": p["zugang"], "name": p["name"].strip()[:40], "rolle": p["rolle"], "reihe": i,
              "bild": p["bild"] if isinstance(p.get("bild"), str) and p["bild"].startswith("https://") else None}
             for i, p in enumerate(d.get("profile") or []) if profil_gueltig(p)] if status == 200 else []
    if liste:
        neu = json.dumps(liste, ensure_ascii=False)
        try:
            if not PROFILE_DATEI.exists() or PROFILE_DATEI.read_text() != neu:
                PROFILE_DATEI.parent.mkdir(parents=True, exist_ok=True)
                tmp = PROFILE_DATEI.with_suffix(".tmp")
                tmp.write_text(neu)
                os.replace(tmp, PROFILE_DATEI)
        except OSError:
            pass
    else:
        with _sperre:
            liste = _profile[1]
        if not liste:
            try:
                liste = [p for p in json.loads(PROFILE_DATEI.read_text()) if profil_gueltig(p)]
            except (OSError, ValueError, TypeError):
                liste = []
        liste = liste or PROFILE_RUECKFALL
    with _sperre:
        _profile[0], _profile[1] = t, liste
    return liste


def zugaenge():
    return {p["zugang"]: p for p in profile()}


def sitzung_pruefen(token):
    """Wer steckt hinter dem Cookie? Fragt die Brücke (/me) und merkt sich die Antwort 60 s. Nur Konten aus profile() mit
    passender Rolle zählen.
    Ist die Brücke kurz nicht erreichbar, gilt eine bekannte Sitzung noch bis zu 15 Minuten."""
    if not token or len(token) > 200:
        return None
    k, t = hashlib.sha256(token.encode()).hexdigest(), time.time()
    with _sperre:
        alt = _sitzungen.get(k)
    if alt and t - alt[0] < 60:
        return alt[1]
    status, d = bruecke("/me", token=token)
    if status == 0 and alt and alt[1] and t - alt[0] < 900:
        return alt[1]
    konto = zugaenge().get(d.get("agent")) if status == 200 else None
    wer = {"zugang": d["agent"], "name": konto["name"]} if konto and d.get("rolle") == konto["rolle"] else None
    with _sperre:
        _sitzungen[k] = (t, wer)
        if len(_sitzungen) > 500:
            for alt_k in sorted(_sitzungen, key=lambda x: _sitzungen[x][0])[:250]:
                del _sitzungen[alt_k]
    return wer


def sitzung_vergessen(token):
    with _sperre:
        _sitzungen.pop(hashlib.sha256((token or "").encode()).hexdigest(), None)


def lies_json(pfad, standard):
    try:
        return json.loads(Path(pfad).read_text(encoding="utf-8"))
    except Exception:
        return standard


def slug(text):
    t = str(text or "").lower().replace("ä", "ae").replace("ö", "oe").replace("ü", "ue").replace("ß", "ss")
    return re.sub(r"[^a-z0-9]+", "-", t).strip("-")[:60]


def gehoert_zu(p, k):
    return p.get("kunde_ordner") == k["id"] or (not p.get("kunde_ordner") and (p.get("kunde") or "") == k["name"])


def projekt_definitionen():
    return [lies_json(p, {}) for p in sorted((DATEN / "projekte").glob("*.json"))]


def kundenliste(projekte):
    """Kunden in StageView, dieselbe Logik wie kunden_liste() in stageview.py: eigene aus data/stageview/kunden.json,
    dazu das Kundenregister im Content Brain ohne ausgeblendete, dazu Kunden, die nur an einem Link hängen."""
    d = lies_json(DATEN / "kunden.json", {})
    raus = [{"id": k["id"], "name": k["name"], "firma": k.get("firma") or "", "quelle": "stageview"} for k in d.get("kunden", [])]
    ids, weg = {k["id"] for k in raus}, set(d.get("ausgeblendet", []))
    reg = lies_json(OS_PFAD / "plugins/stagecraft-team/skills/stagecraft-content-brain/kunden-register.json", {})
    eintraege = reg.get("kunden", reg) if isinstance(reg, dict) else reg
    for k in eintraege if isinstance(eintraege, list) else []:
        if isinstance(k, dict) and k.get("ordner") and k.get("name") and k["ordner"] not in ids and k["ordner"] not in weg:
            raus.append({"id": k["ordner"], "name": k["name"], "firma": k.get("firma") or "", "quelle": "content-brain"})
            ids.add(k["ordner"])
    for p in projekte:
        if not any(gehoert_zu(p, k) for k in raus):
            kid = p.get("kunde_ordner") or slug(p.get("kunde")) or "ohne-kunde"
            if kid not in ids:
                raus.append({"id": kid, "name": p.get("kunde") or "Ohne Kunde", "firma": "", "quelle": "link"})  # Firma gehört zum Link
                ids.add(kid)
    einst, codes = d.get("einstellungen") or {}, lies_json(DATEN / "codes.json", {})
    for k in raus:
        k["links"] = sum(1 for p in projekte if gehoert_zu(p, k) and p.get("art") != "kalender")
        k["kalender_standard"] = bool((einst.get(k["id"]) or {}).get("kalender"))   # neue Pipeline Links mit Content Kalender
        # Kalenderlink des Kunden (seit 14.12.2026): Link nur mit dem Content Kalender, steht oben beim Kunden, nicht in der Liste
        code = codes.get(f"kalender-{k['id']}")
        k["kalender_link"] = {"code": code, "link": f"{BASIS_URL}/kalender/{code}"} if code and CODE_RE.match(code) and (WEB / code / "projekt.json").exists() else None
    return sorted(raus, key=lambda k: k["name"].lower())


# ---------- Passwort für den Kalenderlink (seit 14.12.2026, Ole: „Kalenderlink aufrufen, kopieren, Passwort anzeigen, wie bei
# Stage Reply“). Verschieben im Kalender fragt das Passwort des Kunden bei Stage Reply. StageView kennt es nicht und speichert es
# nicht: der Dienst fragt mit der Anmeldung der Person den Reply Admin (gleiche Brücke). Dort entscheidet Reply, wer es sehen darf
# (Ole und Jonas), und jedes Anzeigen steht im Reply Protokoll. Der Reply Code des Kunden kommt über den Namen aus der Reply Übersicht.
_reply_codes = {"t": 0, "liste": []}


def reply_anfrage(pfad, token, methode="GET", warten=20):
    req = urllib.request.Request(REPLY_ADMIN + pfad, method=methode, data=b"{}" if methode == "POST" else None,
                                 headers={"Cookie": f"ra={token}", "Content-Type": "application/json", "User-Agent": "stageview-admin"})
    try:
        with urllib.request.urlopen(req, timeout=warten) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read() or b"{}")
        except ValueError:
            return e.code, {}
    except Exception:
        return 0, {}


def kundenpasswort(kid, token):
    k = next((x for x in kundenliste([lies_json(p, {}) for p in (DATEN / "projekte").glob("*.json")]) if x["id"] == kid), None)
    if not k:
        raise Fehler(404, "Kunde unbekannt")
    if time.time() - _reply_codes["t"] > 600 or not _reply_codes["liste"]:
        st, d = reply_anfrage("/uebersicht?tage=1", token, warten=30)
        if st in (401, 403):
            raise Fehler(403, "Das Passwort sehen nur Ole und Jonas, wie bei Stage Reply.")
        if st != 200:
            raise Fehler(502, "Stage Reply antwortet gerade nicht. Bitte gleich noch einmal.")
        _reply_codes.update(t=time.time(), liste=[x["kunde"] for x in d.get("zeilen") or [] if isinstance(x, dict) and isinstance(x.get("kunde"), dict)])
    name = slug(k["name"])
    treffer = [r for r in _reply_codes["liste"] if slug(r.get("name")) == name] \
        or [r for r in _reply_codes["liste"] if name and slug(r.get("vorname")) == name.split("-")[0] and len(name.split("-")) == 1]
    if not treffer:
        raise Fehler(404, f"{k['name']} hat noch keinen Zugang bei Stage Reply. Zum Verschieben im Kalender braucht es dieses Passwort.")
    r = treffer[0]
    if not r.get("zugang"):
        raise Fehler(404, f"{k['name']} hat bei Stage Reply noch keinen Kundenzugang. Den legst du im Reply Admin an, dasselbe Passwort gilt dann hier.")
    st, d = reply_anfrage(f"/kunde/{urllib.parse.quote(r['code'])}/passwort", token, "POST")
    if st in (401, 403):
        raise Fehler(403, "Das Passwort sehen nur Ole und Jonas, wie bei Stage Reply.")
    if st != 200:
        raise Fehler(502, (d or {}).get("fehler") or "Stage Reply antwortet gerade nicht. Bitte gleich noch einmal.")
    if not d.get("gespeichert"):
        return {"gespeichert": False, "vorname": r.get("vorname") or k["name"]}
    return {"gespeichert": True, "passwort": d.get("passwort") or "", "seit": d.get("seit"), "vorname": r.get("vorname") or k["name"]}


def auftraege():
    """Aufträge aus dem Dashboard der letzten 24 Stunden, laufende zuerst. Ende steht als __ENDE__ <code> im Protokoll."""
    ordner, grenze, raus = DATEN / "auftraege", time.time() - 86400, []
    for meta in sorted(ordner.glob("*.json"), reverse=True) if ordner.is_dir() else []:
        if meta.stat().st_mtime < grenze:
            continue
        a = lies_json(meta, {})
        if a.get("art") == "vorbereiten":  # gehört zum Fenster „Neuer Link“, nicht in die Liste
            continue
        a.update(auftrag_lesen(meta.stem)[0])
        raus.append(a)
    raus.sort(key=lambda a: a.get("start", ""), reverse=True)
    raus.sort(key=lambda a: not a["laeuft"])  # laufende zuerst, sonst neueste zuerst
    return raus[:20]


AUFTRAG_RE = re.compile(r"^\d{8}-\d{6}-[0-9a-f]{4}$")


def auftrag_lesen(aid):
    """Protokoll eines Auftrags: laeuft, ok, zuletzt, link, fehler. Dazu die Zeilen „@ {json}“ von stageview vorbereiten
    (Phase, gefundene Videos, Mux Fortschritt) zusammengeführt, und die bei Mux neu angelegten Assets."""
    try:
        zeilen = [z.strip() for z in (DATEN / "auftraege" / f"{aid}.log").read_text(encoding="utf-8", errors="replace").splitlines() if z.strip()]
    except OSError:
        zeilen = []
    stand, angelegt = {}, []
    for z in zeilen:
        if z.startswith("@ "):
            try:
                d = json.loads(z[2:])
            except ValueError:
                continue
            if "angelegt" in d:
                angelegt.append(str(d["angelegt"]))
            elif isinstance(d, dict):
                stand.update(d)
    ende = next((z for z in reversed(zeilen) if z.startswith("__ENDE__")), None)
    inhalt = [z for z in zeilen if not z.startswith(("__ENDE__", "@ ")) and not z.endswith(" start")]
    link = next((m.group(0) for z in reversed(inhalt) for m in [re.search(r"https://videos\.stagecraft\.media/[a-z0-9]{6}", z)] if m), None)
    fehlertext = None
    if ende is not None and ende.split()[-1] != "0":
        fehlertext = (next((z for z in reversed(inhalt) if z.upper().startswith("FEHLER")), None) or (inhalt[-1] if inhalt else "")).split(":", 1)[-1].strip()[:300]
    return ({"laeuft": ende is None, "ok": ende is not None and ende.split()[-1] == "0",
             "zuletzt": inhalt[-1][:220] if inhalt else "startet …", "link": link, "fehler": fehlertext, "stand": stand}, angelegt)


def auftrag_abbrechen(aid):
    """vorbereiten anhalten und die dabei neu angelegten Videos bei Mux löschen (stageview mux-weg lässt benutzte stehen)."""
    meta = lies_json(DATEN / "auftraege" / f"{aid}.json", {})
    if meta.get("art") != "vorbereiten":
        raise Fehler(400, "Nur das Vorbereiten lässt sich abbrechen")
    try:
        subprocess.run(["systemctl", "--user", "stop", f"stageview-{aid}"], capture_output=True, timeout=20)
    except Exception:
        pass
    _, angelegt = auftrag_lesen(aid)
    if angelegt:
        stageview("mux-weg", *angelegt, zeit=120)
    with open(DATEN / "auftraege" / f"{aid}.log", "a", encoding="utf-8") as f:
        f.write("abgebrochen\n__ENDE__ 130\n")
    return {"ok": True, "geloescht": len(angelegt)}


def uebersicht():
    """Alles fürs Dashboard: Projekte aus ~/.hermes/data/stageview, gebaute Seiten aus /var/www/videos, Kommentare und Status aus der Datenbank."""
    codes = lies_json(DATEN / "codes.json", {})
    with db() as con:
        offen, gesamt = defaultdict(int), defaultdict(int)
        for r in con.execute("SELECT projekt, video, erledigt FROM kommentare WHERE geloescht=0 AND antwort_auf IS NULL"):
            gesamt[(r["projekt"], r["video"])] += 1
            if not r["erledigt"]:
                offen[(r["projekt"], r["video"])] += 1
        status = {(r["projekt"], r["video"]): r["wert"] for r in con.execute("SELECT projekt, video, wert FROM status")}
        letzte = {r["projekt"]: r["am"] for r in con.execute("SELECT projekt, MAX(am) am FROM verlauf GROUP BY projekt")}
        neueste = defaultdict(list)
        for r in con.execute("SELECT id, projekt, video, zeit, text, name, rolle, erstellt FROM kommentare "
                             "WHERE geloescht=0 AND erledigt=0 AND antwort_auf IS NULL ORDER BY id DESC"):
            if len(neueste[r["projekt"]]) < 30:
                neueste[r["projekt"]].append({"id": r["id"], "video": r["video"], "zeit": r["zeit"], "text": r["text"][:280],
                                              "name": r["name"], "rolle": r["rolle"], "erstellt": r["erstellt"]})
    projekte, definitionen = [], []
    for datei in sorted((DATEN / "projekte").glob("*.json")):
        d, code = lies_json(datei, {}), codes.get(datei.stem)
        definitionen.append(d)
        if d.get("art") == "kalender":  # Kalenderlink des Kunden: steht beim Kunden (kundenliste), nicht in der Liste und nicht in der App
            continue
        pj = lies_json(WEB / code / "projekt.json", None) if code and CODE_RE.match(code) else None
        videos = [{"nr": v["nr"], "id": v["id"], "drive": v.get("drive"), "gruppe": v.get("gruppe"), "titel": v.get("titel"), "playback_id": v.get("playback_id"), "dauer": v.get("dauer"), "fps": v.get("fps"),
                   "seitenverhaeltnis": v.get("seitenverhaeltnis"), "posting": v.get("posting"), "format": v.get("format"),
                   **({"posting_geplant": True} if v.get("posting_geplant") else {}),  # seit 12.12.2026: Datum kommt aus Metricool
                   "status": status_neu(status.get((code, v["id"])), v.get("platzhalter")), "offen": offen.get((code, v["id"]), 0),
                   "kommentare": gesamt.get((code, v["id"]), 0), **({"platzhalter": True} if v.get("platzhalter") else {}),
                   **({"version": v["version"]} if v.get("version") else {}),
                   **({"versionen": len(v["versionen"])} if v.get("versionen") else {})}
                  for v in (pj or {}).get("videos", [])]
        nr = {v["id"]: v["nr"] for v in videos}
        projekte.append({
            "schluessel": datei.stem, "code": code, "link": f"{BASIS_URL}/{code}" if pj else None,
            "titel": d.get("titel") or datei.stem, "art": "pipeline" if d.get("art") == "pipeline" else "galerie",
            "kunde": d.get("kunde", ""), "kunde_ordner": d.get("kunde_ordner") or "",
            "firma": d.get("firma", ""), "hinweis": d.get("hinweis", ""), "darstellung": d.get("darstellung") or "abschnitte",
            "dreh": d.get("dreh"), "angelegt": d.get("angelegt"), "stand": (pj or {}).get("stand"), "letzte": letzte.get(code),
            "videos": videos, "gruppen": (pj or {}).get("gruppen") or [], "wartend": max(0, len(d.get("videos", [])) - len(videos)),
            "drive_weg": [{"titel": w.get("titel") or "", "am": w.get("weg_am")} for w in d.get("drive_weg") or []],
            "drive_hinweis": d.get("drive_hinweis"),
            # Online aus Metricool (seit 12.12.2026): Schalter (fehlt = an), Ruhe vom Lauf, letzter Abgleich
            "online_auto": d.get("art") == "pipeline" and d.get("online_auto") is not False,
            "online_ruht": d.get("online_ruht"), "online_check": d.get("online_check"),
            # Content Kalender in der Kalender Ansicht (seit 13.12.2026): Schalter (fehlt = an)
            "kalender": d.get("art") == "pipeline" and d.get("kalender") is True,   # seit 14.12.2026 Standard aus
            "kommentare": [{**k, "nr": nr.get(k["video"])} for k in neueste.get(code, []) if k["video"] in nr]})
    kunden, w = kundenliste(definitionen), wahl()
    for k in kunden:
        k["mitteilungen"] = w["kunden"].get(k["id"], [])
    for p in projekte:
        p["mitteilungen"] = w["links"].get(p["code"])  # None = wie beim Kunden
    return {"projekte": projekte, "kunden": kunden, "auftraege": auftraege(), "jetzt": jetzt(),
            # Konten zum Auswählen. iphone: in der StageView App angemeldet, kunden und team: ihre zwei eigenen Schalter
            "leute": [{"zugang": z, "name": p["name"], "rolle": p["rolle"], "bild": p["bild"], "iphone": z in w["iphones"],
                       **w["personen"][z]} for z, p in w["konten"].items()]}


# ---------- Timecode und Marker für DaVinci (seit 23.11.2026, Ole: „wie bei Frame.io ein richtiger Timecode“)
# Jedes Video rechnet mit seiner eigenen Bildrate (projekt.json „fps“ aus Mux). Timecode ohne Drop Frame wie Resolve Standard:
# 29,97 zählt mit 30 Bildern pro Sekunde, 23,976 mit 24. Fehlt die Bildrate, gilt 25 (EDL braucht eine), im Kopf vermerkt.

def tc_basis(fps):
    return max(1, round(fps))


def tc_text(bilder, fps):
    n = tc_basis(fps)
    bilder = max(0, int(bilder))
    return f"{bilder // (3600 * n):02d}:{bilder // (60 * n) % 60:02d}:{bilder // n % 60:02d}:{bilder % n:02d}"


def tc_bilder(text, fps):
    """„01:00:00:00“ → Bilder (ohne Drop Frame). Ungültig → Fehler."""
    m = re.fullmatch(r"(\d{1,2})[:;](\d{2})[:;](\d{2})[:;](\d{2})", str(text or "").strip())
    if not m:
        raise Fehler(400, "Start Timecode bitte als 01:00:00:00")
    h, mi, s, f = map(int, m.groups())
    n = tc_basis(fps)
    if mi > 59 or s > 59 or f >= n:
        raise Fehler(400, "Start Timecode ungültig")
    return ((h * 60 + mi) * 60 + s) * n + f


def marker_daten(code, nr, start_text):
    pj = lies_json(WEB / code / "projekt.json", None) if CODE_RE.match(code) else None
    v = next((x for x in (pj or {}).get("videos", []) if str(x.get("nr")) == str(nr)), None)
    if not v:
        raise Fehler(404, "Video unbekannt")
    fps = v.get("fps")
    try:
        fps = float(fps) if fps else None
    except (TypeError, ValueError):
        fps = None
    rate = fps if fps and 1 <= fps <= 240 else 25.0
    start = tc_bilder(start_text, rate)
    with db() as con:
        ks = con.execute("SELECT id, zeit, text, name, rolle, erledigt FROM kommentare WHERE projekt=? AND video=? AND geloescht=0 "
                         "AND antwort_auf IS NULL AND zeit IS NOT NULL ORDER BY zeit, id", (code, v["id"])).fetchall()
        antworten = defaultdict(int)
        for r in con.execute("SELECT antwort_auf FROM kommentare WHERE projekt=? AND video=? AND geloescht=0 AND antwort_auf IS NOT NULL",
                             (code, v["id"])):
            antworten[r["antwort_auf"]] += 1
    marker = []
    for k in ks:
        bild = int(float(k["zeit"]) * rate + 0.001)  # das sichtbare Bild (gespeichert wird seit 23.11.2026 die Bildmitte)
        text = " ".join(str(k["text"]).split())
        marker.append({"id": k["id"], "bild": bild, "timecode": tc_text(start + bild, rate), "sekunden": round(float(k["zeit"]), 3),
                       "farbe": "Green" if k["erledigt"] else "Red", "erledigt": bool(k["erledigt"]),
                       "name": f"{k['name']}: {text}", "antworten": antworten.get(k["id"], 0)})
    return {"video": v.get("titel") or f"Video {nr}", "nr": v.get("nr"), "fps": fps, "rechnet_mit": rate, "basis": tc_basis(rate),
            "start": tc_text(start, rate), "marker": marker}


def marker_edl(d):
    """EDL, wie Resolve sie selbst für Timeline Marker schreibt (|C: Farbe |M: Name |D: Dauer). Import: Timeline > Import >
    Timeline Markers from EDL, die Timeline muss dieselbe Bildrate haben."""
    rate, n = d["rechnet_mit"], d["basis"]
    start = tc_bilder(d["start"], rate)
    zeilen = [f"TITLE: {d['video']} Marker", "FCM: NON-DROP FRAME", ""]
    if not d["fps"]:
        zeilen.insert(2, "* Bildrate des Videos unbekannt, 25 angenommen")
    for i, m in enumerate(d["marker"], 1):
        a, b = tc_text(start + m["bild"], rate), tc_text(start + m["bild"] + 1, rate)
        name = m["name"].replace("|", "/")[:200] + (f" (+{m['antworten']} Antworten)" if m["antworten"] else "")
        zeilen.append(f"{i:03d}  001      V     C        {a} {b} {a} {b}  ")
        zeilen.append(f" |C:ResolveColor{m['farbe']} |M:{name} |D:1")
        zeilen.append("")
    return "\n".join(zeilen) + "\n"


_drive_ordner = {}  # code → (Zeit, Antwort), 10 Minuten, damit Menü und Fenster nicht jedes Mal das Drive fragen


def drive_ordner(code):
    """„Im Drive öffnen“ (Ole, 01.12.2026): die Drive Ordner des Links mit Namen, nur fürs Team. Fragt stageview (Drive Zugang liegt dort)."""
    alt = _drive_ordner.get(code)
    if alt and time.time() - alt[0] < 600:
        return alt[1]
    d = json.loads(stageview("drive-ordner", code, "--json", zeit=60) or "{}")
    _drive_ordner[code] = (time.time(), d)
    return d


def stageview(*args, zeit=90):
    """Befehl stageview ausführen (derselbe Weg wie bei TESS und Alfred). Wirft Fehler mit der letzten Zeile der Ausgabe."""
    try:
        r = subprocess.run([BEFEHL, *args], capture_output=True, text=True, timeout=zeit)
    except subprocess.TimeoutExpired:
        raise Fehler(504, "Das dauert gerade zu lange, bitte gleich nochmal laden")
    if r.returncode != 0:
        zeilen = [z.strip() for z in (r.stdout + "\n" + r.stderr).splitlines() if z.strip()]
        meldung = next((z for z in reversed(zeilen) if z.startswith("FEHLER:")), zeilen[-1] if zeilen else "stageview ist fehlgeschlagen")
        raise Fehler(400, meldung.removeprefix("FEHLER:").strip()[:300])
    return r.stdout


def auftrag_starten(art, titel, args, code=None):
    """Lange Aufträge (Mux braucht Minuten) als eigener systemd Dienst, damit sie einen Neustart der API überstehen."""
    ordner = DATEN / "auftraege"
    ordner.mkdir(parents=True, exist_ok=True)
    aid = datetime.now().strftime("%Y%m%d-%H%M%S") + "-" + secrets.token_hex(2)
    log = ordner / f"{aid}.log"
    (ordner / f"{aid}.json").write_text(json.dumps({"id": aid, "art": art, "titel": titel, "code": code, "start": jetzt()}), encoding="utf-8")
    log.write_text("", encoding="utf-8")
    try:
        subprocess.run(["systemd-run", "--user", "--collect", "--quiet", f"--unit=stageview-{aid}", "-p", "MemoryMax=600M",
                        "-p", f"StandardOutput=append:{log}", "-p", f"StandardError=append:{log}",
                        "/bin/sh", "-c", 'echo "$(date -Is) start"; "$0" "$@"; echo "__ENDE__ $?"', BEFEHL, *args],
                       check=True, capture_output=True, timeout=20)
    except Exception as e:
        log.write_text(f"Fehler: Auftrag ließ sich nicht starten ({type(e).__name__})\n__ENDE__ 1\n", encoding="utf-8")
    return {"id": aid}


def quellen_args(text):
    """Drive Links oder IDs (Ordner oder Videos), eine pro Zeile. stageview erkennt selbst, was ein Ordner ist."""
    teile = [t.strip() for t in re.split(r"[\s,]+", str(text or "")) if t.strip()][:20]
    if not teile:
        raise Fehler(400, "Drive Link fehlt")
    for t in teile:
        if not re.fullmatch(r"[A-Za-z0-9_\-./:?=&%]{10,400}", t):
            raise Fehler(400, "Das sieht nicht nach einem Drive Link aus")
    return [f"--quelle={t}" for t in teile]


def sauber(text, laenge):
    text = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", str(text or "")).strip()
    return text[:laenge]


def zahl(wert):
    try:
        return int(wert)
    except (TypeError, ValueError):
        raise Fehler(404, "Kommentar fehlt")


def als_dict(r, eigener_autor, team):
    eigen = eigener_autor is not None and hmac.compare_digest(r["autor"], eigener_autor)
    return {
        "id": r["id"], "video": r["video"], "zeit": r["zeit"], "text": r["text"], "name": r["name"],
        "rolle": r["rolle"], "antwort_auf": r["antwort_auf"], "erledigt": bool(r["erledigt"]),
        "erledigt_von": r["erledigt_von"], "erstellt": r["erstellt"],
        "bearbeitet": r["bearbeitet"] if "bearbeitet" in r.keys() else None,
        "version": r["version"] if "version" in r.keys() else None,
        "darf_loeschen": team or eigen,
        # Ändern (Ole, 16.11.2026): eigene Kommentare, das Team dazu alle Stagecraft Kommentare (z.B. von TESS gesetzt), nie die von Kunden
        "darf_bearbeiten": eigen or (team and r["rolle"] == "team"),
    }


# ---------- Mitteilungen bei neuen Kommentaren (seit 22.11.2026)

_apns = {"jwt": "", "am": 0.0}
PUSH_WECKEN = threading.Event()  # ein neuer Kommentar weckt die Schleife, damit der erste sofort gemeldet wird


def b64(daten):
    return base64.urlsafe_b64encode(daten).rstrip(b"=").decode()


def apns_jwt(jetzt_s):
    """Anmeldung bei Apple (ES256), 50 Minuten gültig, wie in der TESS App (tess_mitteilungen.provider_token)."""
    if _apns["jwt"] and jetzt_s - _apns["am"] < 50 * 60:
        return _apns["jwt"]
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
    kid = json.loads(APNS_INFO.read_text())["schluessel_id"]
    kopf = b64(json.dumps({"alg": "ES256", "kid": kid}).encode())
    inhalt = b64(json.dumps({"iss": APNS_TEAM, "iat": int(jetzt_s)}).encode())
    schluessel = serialization.load_pem_private_key(APNS_SCHLUESSEL.read_bytes(), password=None)
    r, s_ = decode_dss_signature(schluessel.sign(f"{kopf}.{inhalt}".encode(), ec.ECDSA(hashes.SHA256())))
    _apns.update(jwt=f"{kopf}.{inhalt}.{b64(r.to_bytes(32, 'big') + s_.to_bytes(32, 'big'))}", am=jetzt_s)
    return _apns["jwt"]


def apns_senden(umgebung, token, nutzlast, jetzt_s):
    """Eine Mitteilung an ein Gerät, Status und Apples Grund (0 = keine Verbindung). HTTP/2 über curl, alles über stdin."""
    wert = lambda t: '"' + t.replace("\\", "\\\\").replace('"', '\\"') + '"'
    kopf = (f"authorization: bearer {apns_jwt(jetzt_s)}", f"apns-topic: {APNS_THEMA}", "apns-push-type: alert", "apns-priority: 10",
            f"apns-expiration: {int(jetzt_s) + 86400}", "content-type: application/json")
    zeilen = [f"url = {wert(APNS_HOSTS.get(umgebung, APNS_HOSTS['production']) + '/3/device/' + token)}", "http2", "silent",
              "request = POST", "max-time = 20", 'write-out = "\\n%{http_code}"', f"data-binary = {wert(json.dumps(nutzlast))}"]
    zeilen += [f"header = {wert(k)}" for k in kopf]
    try:
        fertig = subprocess.run(["curl", "--config", "-"], input="\n".join(zeilen) + "\n", capture_output=True, text=True, timeout=30)
    except (subprocess.TimeoutExpired, OSError):
        return 0, "Keine Verbindung"
    koerper, _, status = fertig.stdout.rpartition("\n")
    try:
        grund = json.loads(koerper).get("reason", "") if koerper.strip() else ""
    except ValueError:
        grund = ""
    return (int(status) if status.isdigit() else 0), grund


def projekt_info(projekt):
    """Titel des Links und pro Video Nummer und Titel aus projekt.json der Seite."""
    try:
        pj = json.loads((WEB / projekt / "projekt.json").read_text(encoding="utf-8"))
    except Exception:
        return {"titel": "StageView", "videos": {}}
    return {"titel": pj.get("titel") or "StageView", "videos": {v["id"]: (v.get("nr"), v.get("titel") or "Video") for v in pj.get("videos", [])}}


def neue_fassung(code, d):
    """Drive Abgleich (seit 25.11.2026, Ole: „das alte Video mit einem neuen Video mit dem selben Namen replaced“): Mit alt zieht alles,
    was an der alten Drive Datei hing, auf die neue um, nichts geht verloren. Ohne still ein Eintrag im Verlauf (letzte Aktivität)."""
    video, alt = str(d.get("video") or ""), str(d.get("alt") or "")
    if not CODE_RE.match(code) or not DRIVE_RE.match(video) or (alt and not DRIVE_RE.match(alt)):
        raise Fehler(400, "Angaben fehlen")
    n = 0
    with db() as con:
        if alt and alt != video:
            n = con.execute("UPDATE kommentare SET video=? WHERE projekt=? AND video=?", (video, code, alt)).rowcount
            con.execute("UPDATE OR REPLACE status SET video=? WHERE projekt=? AND video=?", (video, code, alt))
            con.execute("UPDATE verlauf SET video=? WHERE projekt=? AND video=?", (video, code, alt))
            con.execute("UPDATE fehler SET video=? WHERE projekt=? AND video=?", (video, code, alt))
        if not d.get("still"):
            con.execute("INSERT INTO verlauf (am, projekt, video, art, von, daten) VALUES (?,?,?,?,?,?)",
                        (jetzt(), code, video, "neue fassung", "Drive", json.dumps({"alt": alt} if alt else {})))
    return {"ok": True, "kommentare": n}


def kurz(text, laenge):
    text = " ".join(str(text).split())
    return text if len(text) <= laenge else text[: laenge - 1].rstrip() + "…"


def push_nachricht(projekt, info, ks, nach=False):
    """Eine Mitteilung in ganzen Sätzen, Antippen öffnet den ersten Kommentar darin. nach = Nachmeldung einer laufenden Sitzung."""
    video_titel = lambda v: info["videos"].get(v, (None, "Video"))[1]
    namen = list(dict.fromkeys(k["name"] for k in ks))
    videos = list(dict.fromkeys(k["video"] for k in ks))
    wer = namen[0] if len(namen) == 1 else " und ".join([", ".join(namen[:-1]), namen[-1]]) if len(namen) <= 3 \
        else f"{namen[0]} und {len(namen) - 1} {'weiteren' if nach else 'weitere'}"
    wo = f"zu „{video_titel(videos[0])}“" if len(videos) == 1 else f"zu {len(videos)} Videos"
    if nach and len(ks) == 1:
        text = f"Es gibt noch einen Kommentar von {wer} {wo}: {kurz(ks[0]['text'], 140)}"
    elif nach:
        text = f"Es gibt noch mehr Kommentare: {len(ks)} weitere von {wer} {wo}. Zuletzt: „{kurz(ks[-1]['text'], 100)}“"
    elif len(ks) == 1:
        text = f"{ks[0]['name']} zu „{video_titel(ks[0]['video'])}“: {kurz(ks[0]['text'], 160)}"
    else:
        text = f"{wer}: {len(ks)} neue Kommentare {wo}. Zuletzt: „{kurz(ks[-1]['text'], 110)}“"
    erster = ks[0]
    nr = info["videos"].get(erster["video"], (None,))[0]
    link = f"{BASIS_URL}/{projekt}"
    if nr:
        # genaue Stelle (26.11.2026, vorher ganze Sekunden: ein Kommentar bei 16,6 s öffnete bei 16,0 s), App und Web lesen Kommazahlen
        link += f"/{nr}?k={erster['id']}" + (f"&t={round(float(erster['zeit']), 2):g}" if erster["zeit"] is not None else "")
    return {"aps": {"alert": {"title": info["titel"], "body": text}, "sound": "default", "thread-id": f"stageview-{projekt}"},
            "link": link}


def eigener_name(name, person):
    """Gehört der Name am Kommentar zum Konto? Vorname reicht, Groß und Klein egal, Team oder Kunde egal (Ole, 01.12.2026:
    „wenn der Name, mit dem man Kommentare schreibt, einem Account zugeordnet ist … soll der Account keine Benachrichtigung
    bekommen“). Vorher zählte nur der genaue Name als Team, „Jonas Lentz“ oder „ole“ als Kunde lösten eine Mitteilung aus."""
    teile = (name or "").strip().lower().split()
    return bool(person and teile) and (" ".join(teile) == person or teile[0] == person.split()[0])


# ---------- Wer bekommt Mitteilungen (seit 16.12.2026, siehe Kopf der Datei)

def wahl(con=None):
    """Alles zur Auswahl auf einmal: konten, kunden {id: [zugang]}, links {code: [zugang]}, personen {zugang: {kunden, team}}, iphones."""
    konten = zugaenge()

    def liste(text):
        try:
            drin = set(json.loads(text))
        except (ValueError, TypeError):
            drin = set()
        return [z for z in konten if z in drin]

    eigene = con or db()
    try:
        kunden = {r["kunde"]: liste(r["leute"]) for r in eigene.execute("SELECT kunde, leute FROM push_kunde")}
        links = {r["projekt"]: liste(r["leute"]) for r in eigene.execute("SELECT projekt, leute FROM push_link")}
        gesetzt = {r["zugang"]: {"kunden": bool(r["kunden"]), "team": bool(r["team"])} for r in eigene.execute("SELECT * FROM push_person")}
        iphones = {r[0] for r in eigene.execute("SELECT DISTINCT zugang FROM push_geraete")}
    finally:
        if con is None:
            eigene.close()
    # Ohne eigene Wahl: Kommentare von Kunden an, aus dem Team nur bei Leuten, die schneiden (Ole und Jonas aus, Ole 16.12.2026)
    personen = {z: gesetzt.get(z) or {"kunden": True, "team": p["rolle"] != "admin"} for z, p in konten.items()}
    return {"konten": konten, "kunden": kunden, "links": links, "personen": personen, "iphones": iphones}


def kunde_je_code():
    """Code → Kunden ID, für alle Links."""
    codes = lies_json(DATEN / "codes.json", {})
    paare = [(codes.get(p.stem), lies_json(p, {})) for p in (DATEN / "projekte").glob("*.json")]
    kunden = kundenliste([d for _, d in paare])
    return {code: next((k["id"] for k in kunden if gehoert_zu(d, k)), None) for code, d in paare if code}


def empfaenger(code, kunde, w, art):
    """Gewählte Zugänge für einen Link, art = Schalter „kunden“ oder „team“ (wer schreibt). Erreicht das niemanden, kommen die
    Admins dazu, damit kein Kommentar untergeht."""
    gewaehlt = set(w["links"][code] if code in w["links"] else w["kunden"].get(kunde, []))
    if not any(z in w["iphones"] and w["personen"][z][art] for z in gewaehlt):
        gewaehlt |= {z for z, p in w["konten"].items() if p["rolle"] == "admin"}
    return gewaehlt


def art_von(k):
    return "team" if k["rolle"] == "team" else "kunden"


def bekommt(k, zugang, gewaehlt, w, schreiber):
    """Soll dieser Zugang den Kommentar k gemeldet bekommen? schreiber = Namen im selben Verlauf vor k."""
    if zugang not in w["konten"]:
        return False
    person = w["konten"][zugang]["name"].lower()
    if eigener_name(k["name"], person):
        return False
    if any(eigener_name(n, person) for n in schreiber):  # Antwort auf einen eigenen Kommentar oder im selben Verlauf
        return True
    return zugang in gewaehlt and w["personen"][zugang][art_von(k)]


def wahl_aendern(tabelle, schluessel, zugang, an, von, kunde=None):
    """Eine Person an oder aus, beim Kunden (push_kunde) oder nur für einen Link (push_link). Entspricht der Link danach wieder dem
    Kunden, fällt die eigene Auswahl weg. Gibt die neue Liste zurück, None = wie beim Kunden."""
    spalte = {"push_kunde": "kunde", "push_link": "projekt"}[tabelle]
    with _wahl_sperre, db() as con:
        w = wahl(con)
        if zugang not in w["konten"]:
            raise Fehler(400, "Dieses Konto gibt es nicht")
        beim_kunden = w["kunden"].get(kunde if tabelle == "push_link" else schluessel, [])
        bisher = w["links"].get(schluessel, beim_kunden) if tabelle == "push_link" else beim_kunden
        neu = [z for z in w["konten"] if (an if z == zugang else z in bisher)]
        if tabelle == "push_link" and neu == beim_kunden:
            con.execute("DELETE FROM push_link WHERE projekt=?", (schluessel,))
            return None
        con.execute(f"INSERT INTO {tabelle} ({spalte}, leute, am, von) VALUES (?,?,?,?) ON CONFLICT({spalte}) "
                    "DO UPDATE SET leute=excluded.leute, am=excluded.am, von=excluded.von", (schluessel, json.dumps(neu), jetzt(), von))
        return neu


def push_runde(jetzt_s):
    """Pro Gerät und Link: der erste fremde Kommentar einer Sitzung sofort, die weiteren gesammelt nach PUSH_RUHE Stille."""
    if not (APNS_SCHLUESSEL.exists() and APNS_INFO.exists()):
        return
    with db() as con:
        geraete = con.execute("SELECT token, zugang, umgebung, ab FROM push_geraete").fetchall()
        if not geraete:
            return
        stand = {(r["projekt"], r["token"]): (r["bis"], r["letzte"])
                 for r in con.execute("SELECT projekt, token, bis, letzte FROM push_stand")}
        tiefste = min(g["ab"] for g in geraete)
        neue = con.execute("SELECT id, projekt, video, zeit, text, name, rolle, erstellt, antwort_auf FROM kommentare WHERE id > ? "
                           "AND geloescht = 0 ORDER BY id", (tiefste,)).fetchall()
        neue = [k for k in neue if any(k["id"] > max(g["ab"], stand.get((k["projekt"], g["token"]), (0, None))[0]) for g in geraete)]
        if not neue:
            return
        w = wahl(con)
        verlauf = {k["id"]: [r["name"] for r in con.execute("SELECT name FROM kommentare WHERE (id=? OR antwort_auf=?) AND id<? AND geloescht=0",
                                                            (k["antwort_auf"], k["antwort_auf"], k["id"]))] if k["antwort_auf"] else [] for k in neue}
    kunde_von = kunde_je_code()
    gewaehlt = {(p, art): empfaenger(p, kunde_von.get(p), w, art) for p, art in {(k["projekt"], art_von(k)) for k in neue}}
    infos, gemacht, gesendet = {}, [], 0
    for g in geraete:
        nach_projekt = {}
        for k in neue:
            if k["id"] > max(g["ab"], stand.get((k["projekt"], g["token"]), (0, None))[0]):
                nach_projekt.setdefault(k["projekt"], []).append(k)
        for projekt, ks in nach_projekt.items():
            fremde = [k for k in ks if bekommt(k, g["zugang"], gewaehlt[projekt, art_von(k)], w, verlauf[k["id"]])]
            bis = ks[-1]["id"]
            letzte = stand.get((projekt, g["token"]), (0, None))[1]
            if not fremde:  # nur eigene oder nicht gewählt: nichts melden, aber abhaken
                gemacht.append((projekt, g["token"], bis, letzte))
                continue
            zeiten = [datetime.fromisoformat(k["erstellt"]).timestamp() for k in fremde]
            if jetzt_s - zeiten[-1] > PUSH_ALT:
                gemacht.append((projekt, g["token"], bis, letzte))
                continue
            # Sitzung läuft, solange zwischen dem letzten gemeldeten und dem ersten neuen Kommentar keine PUSH_RUHE lag
            nach = letzte is not None and zeiten[0] - letzte < PUSH_RUHE
            if nach and jetzt_s - zeiten[-1] < PUSH_RUHE and jetzt_s - zeiten[0] < PUSH_HOECHSTENS:
                continue  # weitere Kommentare sammeln, bis es ruhig ist
            info = infos.setdefault(projekt, projekt_info(projekt))
            nachricht = push_nachricht(projekt, info, fremde, nach)
            status, grund = apns_senden(g["umgebung"], g["token"], nachricht, jetzt_s)
            if grund == "BadDeviceToken":  # Kennung gehört zum anderen Apple Server (wie in der TESS App)
                andere = "production" if g["umgebung"] == "sandbox" else "sandbox"
                status, grund = apns_senden(andere, g["token"], nachricht, jetzt_s)
                if status == 200:
                    with db() as con:
                        con.execute("UPDATE push_geraete SET umgebung=? WHERE token=?", (andere, g["token"]))
            if status == 200:
                gesendet += 1
                gemacht.append((projekt, g["token"], bis, zeiten[-1]))
            elif grund in ("BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"):
                with db() as con:
                    con.execute("DELETE FROM push_geraete WHERE token=?", (g["token"],))
                print("Mitteilung: Gerät abgemeldet", status, grund, flush=True)
            else:
                if grund in ("InvalidProviderToken", "ExpiredProviderToken", "BadEnvironmentKeyInToken"):
                    _apns.update(jwt="", am=0.0)
                print("Mitteilung nicht zugestellt", status, grund, flush=True)  # nächste Runde nochmal
    if gemacht:
        with db() as con:
            con.executemany("INSERT INTO push_stand (projekt, token, bis, letzte) VALUES (?,?,?,?) ON CONFLICT(projekt, token) "
                            "DO UPDATE SET bis=excluded.bis, letzte=excluded.letzte", gemacht)
    if gesendet:
        print(f"Mitteilungen gesendet: {gesendet}", flush=True)


def push_schleife():
    while True:
        PUSH_WECKEN.clear()
        try:
            push_runde(time.time())
        except Exception as e:  # nie den Dienst mitreißen
            print("Mitteilungen Fehler:", type(e).__name__, flush=True)
        PUSH_WECKEN.wait(30)  # alle 30 s, ein neuer Kommentar sofort


class Fehler(Exception):
    def __init__(self, code, text):
        super().__init__(text)
        self.code, self.text = code, text


# ---------- Wartungsarbeiten (seit 10.12.2026, Ole: „StageView für alle Nutzer außer Ole sperren, nur das Dashboard und die App“)
# Liegt ~/.hermes/data/stageview/wartung.json da, kommen ins Admin Dashboard und in die App nur die Zugänge aus "erlaubt"
# (Standard nur Ole, Zugang tess). Alle anderen sehen „Wartungsarbeiten“ (503 mit wartung: true), angemeldete Sitzungen
# bleiben bestehen und gehen nach der Wartung von selbst weiter. Kundenseiten, Kommentare der Kunden und der Befehl stageview
# (Team Schlüssel X-Team, TESS, Alfred) laufen weiter. Schalten nur mit `stageview wartung an|aus|status` auf VPS 2.
WARTUNG_DATEI = DATEN / "wartung.json"
WARTUNG_TEXT = "Wartungsarbeiten: StageView wird gerade überarbeitet. Gleich geht es weiter."
_wartung = [0.0, None]


def wartung():
    """Stand der Wartung ({erlaubt, text, seit}) oder None. Liest die Datei höchstens alle 3 Sekunden."""
    t = time.time()
    if t - _wartung[0] > 3:
        try:
            d = json.loads(WARTUNG_DATEI.read_text(encoding="utf-8")) if WARTUNG_DATEI.exists() else None
        except Exception:
            d = {}  # kaputte Datei: lieber gesperrt lassen als offen
        if isinstance(d, dict):
            erlaubt = [str(z) for z in d.get("erlaubt") or []] or ["tess"]
            d = {**d, "erlaubt": erlaubt, "text": str(d.get("text") or WARTUNG_TEXT)[:300]}
        else:
            d = None
        _wartung[:] = [t, d]
    return _wartung[1]


class Wartung(Fehler):
    def __init__(self, w):
        super().__init__(503, w["text"])


class Api(BaseHTTPRequestHandler):
    server_version = "videos-api"
    sys_version = ""

    def log_message(self, *args):  # keine Texte, keine Adressen im Log
        pass

    # ---------- Hilfen
    def antwort(self, code, daten, kopf=None):
        body = json.dumps(daten, ensure_ascii=False).encode()
        self.send_response(code)
        for k, v in (kopf or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def koerper(self):
        laenge = int(self.headers.get("Content-Length") or 0)
        if laenge > MAX_BODY:
            raise Fehler(413, "zu gross")
        if not laenge:
            return {}
        try:
            return json.loads(self.rfile.read(laenge))
        except Exception:
            raise Fehler(400, "kein JSON")

    def ip(self):
        return self.headers.get("X-Real-IP") or self.client_address[0]

    def ist_team(self):
        """Team Schlüssel (Befehl stageview, Team Link) oder angemeldet über das Admin Dashboard."""
        k = self.headers.get("X-Team") or ""
        if TEAM_KEY and k and hmac.compare_digest(k, TEAM_KEY):
            return True
        return self.admin_sitzung() is not None

    def sitzung_token(self):
        c = http.cookies.SimpleCookie()
        try:
            c.load(self.headers.get("Cookie") or "")
        except http.cookies.CookieError:
            return ""
        m = c.get(COOKIE)
        return m.value if m else ""

    def admin_sitzung(self):
        if not hasattr(self, "_sitzung"):
            wer = sitzung_pruefen(self.sitzung_token()) if (self.headers.get("Cookie") or "").find(COOKIE + "=") >= 0 else None
            w = wartung() if wer else None
            self._gesperrt = w if w and wer["zugang"] not in w["erlaubt"] else None  # Wartungsarbeiten (10.12.2026)
            self._sitzung = None if self._gesperrt else wer
        return self._sitzung

    def autor(self):
        k = self.headers.get("X-Autor") or ""
        return autor_hash(k) if 20 <= len(k) <= 128 else None

    def pfad(self):
        teile = [t for t in self.path.split("?")[0].split("/") if t]
        if len(teile) < 2 or teile[0] != "api":
            raise Fehler(404, "unbekannt")
        projekt = teile[1]
        ids = videos_im_projekt(projekt)
        if ids is None:
            raise Fehler(404, "Projekt unbekannt")
        return projekt, ids, teile[2:]

    def schreib_pruefung(self, team=False):
        herkunft = self.headers.get("Origin")
        if herkunft and herkunft not in HERKUNFT:
            raise Fehler(403, "fremde Seite")
        if bremse(self.ip(), team):
            raise Fehler(429, "zu viele Änderungen, bitte kurz warten")

    def verarbeiten(self, methode):
        try:
            self.__dict__.pop("_sitzung", None)  # Sitzung pro Anfrage neu ansehen
            self.__dict__.pop("_gesperrt", None)
            teile = [t for t in self.path.split("?")[0].split("/") if t]
            if teile[:2] == ["api", "admin"]:
                return self.admin(methode, teile[2:])
            projekt, ids, rest = self.pfad()
            team, autor = self.ist_team(), self.autor()
            if methode == "GET" and rest == []:
                return self.antwort(200, self.alles(projekt, autor, team))
            self.schreib_pruefung(team)
            if methode == "POST" and rest == ["kommentare"]:
                return self.antwort(201, self.neuer_kommentar(projekt, ids, self.koerper(), autor, team))
            if methode == "POST" and rest == ["kommentare", "alle-erledigt"]:
                return self.antwort(200, self.alle_erledigt(projekt, self.koerper(), team))
            if methode == "POST" and len(rest) == 3 and rest[0] == "kommentare" and rest[2] == "erledigt":
                return self.antwort(200, self.erledigt(projekt, rest[1], self.koerper(), autor, team))
            if methode == "POST" and len(rest) == 3 and rest[0] == "kommentare" and rest[2] == "text":
                return self.antwort(200, self.bearbeiten(projekt, rest[1], self.koerper(), autor, team))
            if methode == "DELETE" and len(rest) == 2 and rest[0] == "kommentare":
                return self.antwort(200, self.loeschen(projekt, rest[1], autor, team))
            if methode == "POST" and rest == ["status"]:
                return self.antwort(200, self.status(projekt, ids, self.koerper(), team))
            if methode == "POST" and rest == ["fehler"]:
                return self.antwort(200, self.fehler(projekt, ids, self.koerper()))
            raise Fehler(404, "unbekannt")
        except Fehler as f:
            self.antwort(f.code, {"fehler": f.text, **({"wartung": True} if isinstance(f, Wartung) else {})})
        except Exception as e:  # nie Details nach außen
            print("Fehler:", type(e).__name__, e, flush=True)
            self.antwort(500, {"fehler": "intern"})

    def do_GET(self):
        self.verarbeiten("GET")

    def do_POST(self):
        self.verarbeiten("POST")

    def do_DELETE(self):
        self.verarbeiten("DELETE")

    # ---------- Admin Dashboard
    def admin(self, methode, rest):
        if methode == "POST" and rest == ["anmelden"]:
            self.schreib_pruefung()
            ip = self.ip()
            if anmelden_gesperrt(ip):
                raise Fehler(429, "Zu viele Versuche. Probier es in 15 Minuten nochmal.")
            d = self.koerper()
            zugang, pw = str(d.get("zugang") or ""), str(d.get("passwort") or "")[:200]
            if zugang not in zugaenge():
                raise Fehler(400, "Diesen Zugang gibt es hier nicht.")
            w = wartung()
            if w and zugang not in w["erlaubt"]:  # Wartungsarbeiten: erst gar nicht bei der Brücke anmelden
                raise Wartung(w)
            if not pw:
                raise Fehler(400, "Passwort fehlt.")
            geraet = re.sub(r"[^\w .'-]", "", str(d.get("geraet") or "")).removeprefix("Browser").strip()[:20]
            status, a = bruecke("/login", "POST", {"agent": zugang, "passwort": pw, "geraet": f"Browser StageView {geraet}".strip()}, ip=ip)
            if status == 401:
                anmelden_fehlgeschlagen(ip)
                raise Fehler(401, "Passwort falsch.")
            if status == 0:
                raise Fehler(503, "Die Anmeldung ist gerade nicht erreichbar, bitte gleich nochmal.")
            if status != 200 or not a.get("token"):
                raise Fehler(status if status in (403, 429) else 502, a.get("error") or "Das hat nicht geklappt.")
            if not sitzung_pruefen(a["token"]):  # nur die erlaubten Zugänge, sonst das Gerät gleich wieder abmelden
                bruecke("/logout", "POST", {}, token=a["token"])
                raise Fehler(403, "Dieser Zugang darf hier nicht rein.")
            cookie = f"{COOKIE}={a['token']}; Path=/api/; Max-Age=31536000; HttpOnly; Secure; SameSite=Strict"
            return self.antwort(200, {"name": zugaenge()[zugang]["name"], "zugang": zugang}, {"Set-Cookie": cookie})
        if methode == "GET" and rest == ["profile"]:  # für die Anmeldung in Web und App, ohne Anmeldung (23.11.2026)
            return self.antwort(200, {"profile": profile()})
        if methode == "POST" and rest == ["abmelden"]:
            herkunft = self.headers.get("Origin")
            if herkunft and herkunft not in HERKUNFT:
                raise Fehler(403, "nicht erlaubt")
            token = self.sitzung_token()
            if token:
                bruecke("/logout", "POST", {}, token=token)
                sitzung_vergessen(token)
            return self.antwort(200, {"ok": True}, {"Set-Cookie": f"{COOKIE}=; Path=/api/; Max-Age=0; HttpOnly; Secure; SameSite=Strict"})
        if not self.ist_team():
            if getattr(self, "_gesperrt", None):
                raise Wartung(self._gesperrt)
            raise Fehler(401, "Bitte anmelden")
        if methode == "GET" and rest == ["ich"]:  # „Verwalten“ auf den Kundenseiten zeigt sich nur mit Anmeldung (26.11.2026)
            return self.antwort(200, {"ich": self.admin_sitzung()})
        if rest == ["push"] and methode in ("POST", "DELETE"):  # iPhone der StageView App für Mitteilungen (22.11.2026)
            self.schreib_pruefung()
            ich, d = self.admin_sitzung(), self.koerper()
            token = str(d.get("token") or "")
            if not re.fullmatch(r"[0-9a-f]{32,200}", token):
                raise Fehler(400, "Kennung fehlt")
            with db() as con:
                if methode == "DELETE":
                    con.execute("DELETE FROM push_geraete WHERE token=?", (token,))
                    con.execute("DELETE FROM push_stand WHERE token=?", (token,))
                    return self.antwort(200, {"ok": True})
                if not ich:
                    raise Fehler(401, "Bitte in der App anmelden")
                umgebung = "sandbox" if d.get("umgebung") == "sandbox" else "production"
                ab = con.execute("SELECT COALESCE(MAX(id), 0) FROM kommentare").fetchone()[0]
                alt = con.execute("SELECT ab FROM push_geraete WHERE token=?", (token,)).fetchone()
                con.execute("INSERT INTO push_geraete (token, zugang, umgebung, am, ab) VALUES (?,?,?,?,?) ON CONFLICT(token) "
                            "DO UPDATE SET zugang=excluded.zugang, umgebung=excluded.umgebung, am=excluded.am",
                            (token, ich["zugang"], umgebung, jetzt(), alt["ab"] if alt else ab))
            return self.antwort(200, {"ok": True})
        if methode == "GET" and len(rest) == 5 and rest[0] == "projekt" and rest[2] == "video" and rest[3].isdigit() and rest[4] == "marker":
            frage = urllib.parse.parse_qs(self.path.split("?", 1)[1] if "?" in self.path else "")
            d = marker_daten(rest[1], rest[3], (frage.get("start") or ["01:00:00:00"])[0])
            if (frage.get("format") or ["edl"])[0] == "json":
                return self.antwort(200, d)
            body = marker_edl(d).encode()
            name = re.sub(r"[^A-Za-z0-9_-]+", "-", d["video"]).strip("-")[:60] or "video"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Disposition", f"attachment; filename=\"{name}-marker.edl\"; filename*=UTF-8''{urllib.parse.quote(d['video'] + ' Marker.edl')}")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if methode == "GET" and len(rest) == 3 and rest[0] == "projekt" and CODE_RE.match(rest[1]) and rest[2] == "drive-ordner":
            return self.antwort(200, drive_ordner(rest[1]))
        if methode == "GET" and rest == ["uebersicht"]:
            ich = self.admin_sitzung()
            eigene = wahl()["personen"].get(ich["zugang"]) if ich else None
            return self.antwort(200, {**uebersicht(), "ich": {**ich, "passwort": ich["zugang"] in KALENDER_PASSWORT} if ich else {"zugang": "team", "name": "Team"},
                                      "mitteilungen": eigene, "wartung": bool(wartung())})
        if len(rest) >= 2 and rest[0] == "auftrag" and not (AUFTRAG_RE.match(rest[1]) and (DATEN / "auftraege" / f"{rest[1]}.json").exists()):
            raise Fehler(404, "Auftrag unbekannt")
        if methode == "GET" and len(rest) == 2 and rest[0] == "auftrag":
            stand, _ = auftrag_lesen(rest[1])
            return self.antwort(200, {"id": rest[1], "art": lies_json(DATEN / "auftraege" / f"{rest[1]}.json", {}).get("art"), **stand})
        herkunft = self.headers.get("Origin")
        if methode != "POST" or (herkunft and herkunft not in HERKUNFT):
            raise Fehler(403, "nicht erlaubt")
        d = self.koerper()
        if len(rest) == 3 and rest[0] == "projekt" and rest[2] == "neue-fassung":  # nur stageview mit Team Schlüssel (25.11.2026)
            k = self.headers.get("X-Team") or ""
            if not (TEAM_KEY and k and hmac.compare_digest(k, TEAM_KEY)):
                raise Fehler(403, "nicht erlaubt")
            return self.antwort(200, neue_fassung(rest[1], d))
        if rest == ["vorbereiten"]:
            q = str(d.get("quelle") or "").strip()
            if not q:
                raise Fehler(400, "Drive Link fehlt")
            args = ["vorbereiten", *quellen_args(q), "--warten=30"]
            if d.get("unterordner"):
                args.append("--unterordner")
            return self.antwort(202, auftrag_starten("vorbereiten", "Vorbereiten", args))
        if len(rest) == 3 and rest[0] == "auftrag" and rest[2] == "abbrechen":
            return self.antwort(200, auftrag_abbrechen(rest[1]))
        if rest == ["neu"]:
            titel = sauber(d.get("titel"), 120)
            if not titel:
                raise Fehler(400, "Titel fehlt")
            platzhalter = [sauber(x, 120) for x in (d.get("platzhalter") or [])[:200] if isinstance(x, str) and sauber(x, 120)]
            art = "pipeline" if d.get("art") == "pipeline" else "galerie"
            quellen = quellen_args(d.get("quellen")) if d.get("quellen") else []
            if not quellen and not (art == "pipeline" and platzhalter):
                raise Fehler(400, "Drive Link fehlt" if art == "galerie" else "Mindestens ein Video aus der Timeline oder ein Drive Ordner")
            args = ["neu", f"--titel={titel}", *quellen, "--warten=45", f"--art={art}", *(f"--platzhalter={x}" for x in platzhalter)]
            kunde = sauber(d.get("kunde"), 80)
            if kunde:
                args.append(f"--kunde={kunde}")
            if d.get("unterordner"):
                args.append("--unterordner")
            if d.get("kategorien"):  # seit 17.11.2026: jeder Unterordner wird eine Kategorie auf der Seite
                args.append("--gruppen-aus-ordnern")
            dreh = sauber(d.get("dreh"), 10)
            if re.fullmatch(r"\d{4}-\d{2}-\d{2}", dreh):
                args.append(f"--dreh={dreh}")
            return self.antwort(202, auftrag_starten("neu", titel, args))
        if rest == ["mitteilungen"]:  # die zwei eigenen Schalter (16.12.2026), nie für andere
            ich = self.admin_sitzung()
            if not ich:
                raise Fehler(403, "Nur mit Anmeldung im Admin Dashboard oder in der App")
            with _wahl_sperre, db() as con:
                neu = {**wahl(con)["personen"].get(ich["zugang"], {"kunden": True, "team": True}),
                       **{f: d[f] for f in ("kunden", "team") if isinstance(d.get(f), bool)}}
                con.execute("INSERT INTO push_person (zugang, kunden, team, am) VALUES (?,?,?,?) ON CONFLICT(zugang) DO UPDATE SET "
                            "kunden=excluded.kunden, team=excluded.team, am=excluded.am", (ich["zugang"], neu["kunden"], neu["team"], jetzt()))
            return self.antwort(200, neu)
        if len(rest) == 3 and rest[0] in ("kunden", "projekt") and rest[2] == "mitteilungen":  # wer Mitteilungen bekommt (16.12.2026)
            von = (self.admin_sitzung() or {}).get("name") or "Team"
            zugang, an = str(d.get("zugang") or ""), d.get("an")
            if d.get("zuruecksetzen") is not True and not isinstance(an, bool):
                raise Fehler(400, "Angaben fehlen")
            if rest[0] == "kunden":
                if not isinstance(an, bool) or not any(k["id"] == rest[1] for k in kundenliste(projekt_definitionen())):
                    raise Fehler(404, "Kunde unbekannt")
                return self.antwort(200, {"mitteilungen": wahl_aendern("push_kunde", rest[1], zugang, an, von)})
            kunde_von = kunde_je_code()
            if rest[1] not in kunde_von:
                raise Fehler(404, "Projekt unbekannt")
            if d.get("zuruecksetzen") is True:
                with _wahl_sperre, db() as con:
                    con.execute("DELETE FROM push_link WHERE projekt=?", (rest[1],))
                return self.antwort(200, {"mitteilungen": None})
            return self.antwort(200, {"mitteilungen": wahl_aendern("push_link", rest[1], zugang, an, von, kunde_von[rest[1]])})
        if rest == ["kunden"]:
            name = sauber(d.get("name"), 80)
            if not name:
                raise Fehler(400, "Name fehlt")
            ausgabe = stageview("kunde-neu", f"--firma={sauber(d.get('firma'), 80)}", "--", name)
            m = re.search(r"Kunde angelegt: ([a-z0-9-]+)", ausgabe)
            return self.antwort(200, {"ok": True, "id": m.group(1) if m else None})
        if len(rest) >= 2 and rest[0] == "kunden":
            if not re.fullmatch(r"[a-z0-9-]{1,64}", rest[1]):
                raise Fehler(404, "Kunde unbekannt")
            if len(rest) == 2:
                args = ["kunde-aendern", rest[1]]
                if isinstance(d.get("kalender_standard"), bool):  # seit 14.12.2026: Zahnrad beim Kunden
                    args.append(f"--kalender-standard={'an' if d['kalender_standard'] else 'aus'}")
                for feld in ("name", "firma"):
                    if feld in d:
                        wert = sauber(d.get(feld), 80)
                        if feld == "name" and not wert:
                            raise Fehler(400, "Name darf nicht leer sein")
                        args.append(f"--{feld}={wert}")
                stageview(*args, zeit=180)
                return self.antwort(200, {"ok": True})
            if rest[2:] == ["loeschen"]:
                stageview("kunde-weg", rest[1])
                return self.antwort(200, {"ok": True})
            if rest[2:] == ["passwort"]:
                ich, token = self.admin_sitzung(), self.sitzung_token()
                if not ich or not token:
                    raise Fehler(403, "Nur mit Anmeldung im Admin Dashboard")
                if ich.get("zugang") not in KALENDER_PASSWORT:  # Team Schlüssel, Caspar, Niklas, alle anderen: nie
                    raise Fehler(403, "Das Passwort sehen nur Ole und Jonas.")
                return self.antwort(200, kundenpasswort(rest[1], token))
        if len(rest) < 2 or rest[0] != "projekt" or not CODE_RE.match(rest[1]) or rest[1] not in lies_json(DATEN / "codes.json", {}).values():
            raise Fehler(404, "Projekt unbekannt")
        code = rest[1]
        if len(rest) == 2:
            args = ["projekt", code]
            if d.get("kunde_id"):
                if not re.fullmatch(r"[a-z0-9-]{1,64}", str(d["kunde_id"])):
                    raise Fehler(400, "Kunde unbekannt")
                args.append(f"--kunde-id={d['kunde_id']}")
            if d.get("darstellung") in ("abschnitte", "youtube"):  # seit 17.11.2026
                args.append(f"--darstellung={d['darstellung']}")
            if d.get("art") in ("pipeline", "galerie"):  # seit 10.12.2026, löscht nie etwas
                args.append(f"--art={d['art']}")
            if isinstance(d.get("online_auto"), bool):  # seit 12.12.2026: Online aus Metricool an oder aus
                args.append(f"--online-auto={'an' if d['online_auto'] else 'aus'}")
            if isinstance(d.get("kalender"), bool):  # seit 13.12.2026: Content Kalender im Link an oder aus
                args.append(f"--kalender={'an' if d['kalender'] else 'aus'}")
            for feld, laenge in (("titel", 120), ("kunde", 80), ("firma", 80), ("hinweis", 400)):
                if feld in d:
                    wert = sauber(d.get(feld), laenge)
                    if feld == "titel" and not wert:
                        raise Fehler(400, "Titel darf nicht leer sein")
                    args.append(f"--{feld}={wert}")
            stageview(*args)
            return self.antwort(200, {"ok": True})
        if rest[2:] == ["kategorien"]:  # Ordnen auf der Seite und im Dashboard (01.12.2026): alle Kategorien auf einmal
            gruppen = d.get("gruppen")
            if not isinstance(gruppen, list) or len(gruppen) > 50:
                raise Fehler(400, "Kategorien fehlen")
            sauber_liste = []
            for g in gruppen:
                g = g if isinstance(g, dict) else {}
                name = sauber(g.get("name"), 60)
                if not name:
                    raise Fehler(400, "Jede Kategorie braucht einen Namen")
                vids = g.get("videos") if isinstance(g.get("videos"), list) else []
                sauber_liste.append({"name": name, "videos": [int(x) for x in vids[:500] if str(x).isdigit()]})
            fd, pfad = tempfile.mkstemp(prefix="kategorien-", suffix=".json")
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    json.dump({"gruppen": sauber_liste}, f, ensure_ascii=False)
                stageview("kategorien-setzen", code, f"--datei={pfad}", zeit=180)
            finally:
                os.unlink(pfad)
            return self.antwort(200, {"ok": True})
        if rest[2:] == ["loeschen"]:
            if any(a.get("laeuft") and a.get("code") == code for a in auftraege()):
                raise Fehler(409, "Für diesen Link läuft gerade noch ein Auftrag. Lösch ihn, wenn der fertig ist.")
            wer = (self.admin_sitzung() or {}).get("name") or "Team"
            stageview("offline", code, "--ja", f"--von={wer} (Dashboard)")
            return self.antwort(200, {"ok": True})
        if rest[2:3] == ["dazu"] and len(rest) == 3:
            args = ["dazu", code, *quellen_args(d.get("quellen")), "--warten=45"]
            titel = sauber(d.get("titel"), 120)
            if titel:
                args.append(f"--titel={titel}")
            schluessel = next((s for s, c in lies_json(DATEN / "codes.json", {}).items() if c == code), "")
            projekt_titel = lies_json(DATEN / "projekte" / f"{schluessel}.json", {}).get("titel") or code
            return self.antwort(202, auftrag_starten("dazu", projekt_titel + (f" · {titel}" if titel else ""), args, code))
        if rest[2:] == ["online"]:  # seit 12.12.2026, Knopf „Online prüfen“: Metricool Abgleich sofort (dauert wenige Sekunden)
            raus = stageview("online-check", code, "--json", zeit=240)
            try:
                lauf = json.loads(raus.strip().splitlines()[-1])
            except (ValueError, IndexError):
                raise Fehler(500, "Der Abgleich hat nicht geantwortet")
            e = (lauf.get("links") or [{}])[0]
            if e.get("fehler") or e.get("hinweis"):
                raise Fehler(400, e.get("fehler") or e.get("hinweis"))
            return self.antwort(200, {"ok": True, "gesetzt": e.get("gesetzt", []), "posting": e.get("posting", []), "offen": e.get("offen", [])})
        if rest[2:] == ["drive"]:
            if any(a.get("laeuft") and a.get("code") == code and a.get("art") == "drive" for a in auftraege()):
                raise Fehler(409, "Der Drive Abgleich läuft für diesen Link schon")
            schluessel = next((s for s, c in lies_json(DATEN / "codes.json", {}).items() if c == code), "")
            projekt_titel = lies_json(DATEN / "projekte" / f"{schluessel}.json", {}).get("titel") or code
            return self.antwort(202, auftrag_starten("drive", projekt_titel, ["drive-abgleich", code, "--neue", "--warten=45"], code))
        if rest[2:] == ["platzhalter"]:  # seit 10.12.2026: Platzhalter dazu (eine Zeile = ein Platzhalter)
            titel = [sauber(x, 120) for x in (d.get("titel") or [])[:200] if isinstance(x, str) and sauber(x, 120)]
            if not titel:
                raise Fehler(400, "Titel fehlt")
            args = ["platzhalter", code, "--json"]
            gruppe = sauber(d.get("gruppe"), 60)
            if gruppe:
                args.append(f"--gruppe={gruppe}")
            ausgabe = stageview(*args, "--", *titel, zeit=180)
            try:
                neu = json.loads(ausgabe.strip().splitlines()[-1])
            except Exception:
                neu = []
            return self.antwort(200, {"ok": True, "videos": neu})
        if rest[2:3] == ["video"] and len(rest) >= 4 and rest[3].isdigit():
            if len(rest) == 4:
                if "titel" in d:
                    titel = sauber(d.get("titel"), 120)
                    if not titel:
                        raise Fehler(400, "Titel darf nicht leer sein")
                    stageview("titel", code, rest[3], f"--titel={titel}")
                if "posting" in d:  # seit 10.12.2026: Posting Datum von Hand (null = weg)
                    wert = str(d.get("posting") or "").strip()
                    if wert and not re.fullmatch(r"\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?", wert):
                        raise Fehler(400, "Datum bitte als 2026-12-14")
                    stageview("posting", code, rest[3], wert or "weg")
                if "titel" not in d and "posting" not in d:
                    raise Fehler(400, "Nichts zu ändern")
                return self.antwort(200, {"ok": True})
            if rest[4:] == ["entfernen"]:
                stageview("entfernen", code, rest[3])
                return self.antwort(200, {"ok": True})
            if rest[4:] == ["version"]:  # seit 10.12.2026: neue Version aus dem Drive auf denselben Platz
                quelle = quellen_args(d.get("quelle"))
                if len(quelle) != 1:
                    raise Fehler(400, "Bitte genau einen Drive Link zur Videodatei")
                if any(a.get("laeuft") and a.get("code") == code and a.get("art") == "version" and a.get("nr") == rest[3] for a in auftraege()):
                    raise Fehler(409, "Für dieses Video läuft schon eine neue Version")
                schluessel = next((s for s, c in lies_json(DATEN / "codes.json", {}).items() if c == code), "")
                projekt_titel = lies_json(DATEN / "projekte" / f"{schluessel}.json", {}).get("titel") or code
                a = auftrag_starten("version", f"{projekt_titel} · Video {rest[3]}", ["version", code, rest[3], *quelle, "--warten=10"], code)
                try:  # Nummer am Auftrag merken (gegen doppelte Klicks)
                    datei = DATEN / "auftraege" / f"{a['id']}.json"
                    datei.write_text(json.dumps({**json.loads(datei.read_text(encoding="utf-8")), "nr": rest[3]}), encoding="utf-8")
                except Exception:
                    pass
                return self.antwort(202, a)
        raise Fehler(404, "unbekannt")

    # ---------- Logik
    def alles(self, projekt, autor, team):
        with db() as con:
            ks = con.execute("SELECT * FROM kommentare WHERE projekt=? AND geloescht=0 ORDER BY id", (projekt,)).fetchall()
            st = con.execute("SELECT video, wert, von, am FROM status WHERE projekt=?", (projekt,)).fetchall()
        return {
            "kommentare": [als_dict(r, autor, team) for r in ks],
            "status": {r["video"]: {"wert": status_neu(r["wert"]), "von": r["von"], "am": r["am"]} for r in st},
            "team": team,
            "jetzt": jetzt(),
        }

    def neuer_kommentar(self, projekt, ids, d, autor, team):
        if autor is None:
            raise Fehler(400, "Geräteschlüssel fehlt")
        video, text, name = str(d.get("video") or ""), sauber(d.get("text"), MAX_TEXT), sauber(d.get("name"), MAX_NAME)
        if video not in ids:
            raise Fehler(400, "Video unbekannt")
        if not text or not name:
            raise Fehler(400, "Text und Name fehlen")
        antwort_auf, zeit = d.get("antwort_auf"), d.get("zeit")
        with db() as con:
            if antwort_auf is not None:
                eltern = con.execute("SELECT id, antwort_auf FROM kommentare WHERE id=? AND projekt=? AND video=? AND geloescht=0",
                                     (zahl(antwort_auf), projekt, video)).fetchone()
                if not eltern:
                    raise Fehler(400, "Kommentar zum Antworten fehlt")
                antwort_auf = eltern["antwort_auf"] or eltern["id"]  # Antworten nur eine Ebene tief
                zeit = None
                wurzel = con.execute("SELECT erledigt, erledigt_von, erledigt_am FROM kommentare WHERE id=?", (antwort_auf,)).fetchone()
            if zeit is not None:
                try:
                    zeit = max(0.0, min(float(zeit), 36000.0))
                except (TypeError, ValueError):
                    zeit = None
            # Version: die gerade angesehene (Seite schickt sie mit, nur bis zur laufenden), sonst die laufende. Antworten wie ihr Verlauf
            jetzt_v, version = video_version(projekt, video), None
            if antwort_auf is not None:
                version = con.execute("SELECT version FROM kommentare WHERE id=?", (antwort_auf,)).fetchone()["version"]
            elif jetzt_v:
                gewaehlt = d.get("version")
                gewaehlt = int(gewaehlt) if isinstance(gewaehlt, int) or (isinstance(gewaehlt, str) and gewaehlt.isdigit()) else None
                version = gewaehlt if gewaehlt and 1 <= gewaehlt <= jetzt_v else jetzt_v
            cur = con.execute(
                "INSERT INTO kommentare (projekt, video, zeit, text, name, rolle, autor, antwort_auf, erstellt, version) VALUES (?,?,?,?,?,?,?,?,?,?)",
                (projekt, video, zeit, text, name, "team" if team else "kunde", autor, antwort_auf, jetzt(), version))
            if antwort_auf is not None and wurzel and wurzel["erledigt"]:  # Antwort in einem erledigten Verlauf gilt mit als erledigt
                con.execute("UPDATE kommentare SET erledigt=1, erledigt_von=?, erledigt_am=? WHERE id=?",
                            (wurzel["erledigt_von"], wurzel["erledigt_am"], cur.lastrowid))
            con.execute("INSERT INTO verlauf (am, projekt, video, art, von, daten) VALUES (?,?,?,?,?,?)",
                        (jetzt(), projekt, video, "kommentar", name, json.dumps({"id": cur.lastrowid})))
            r = con.execute("SELECT * FROM kommentare WHERE id=?", (cur.lastrowid,)).fetchone()
        PUSH_WECKEN.set()
        return als_dict(r, autor, team)

    def erledigt(self, projekt, kid, d, autor, team):
        name = sauber(d.get("name"), MAX_NAME) or None
        wert = 1 if d.get("erledigt") else 0
        with db() as con:
            r = con.execute("SELECT * FROM kommentare WHERE id=? AND projekt=? AND geloescht=0", (zahl(kid), projekt)).fetchone()
            if not r:
                raise Fehler(404, "Kommentar fehlt")
            if r["antwort_auf"]:  # Haken gilt immer für den ganzen Verlauf, also am Kommentar oben ansetzen
                r = con.execute("SELECT * FROM kommentare WHERE id=? AND geloescht=0", (r["antwort_auf"],)).fetchone() or r
            con.execute("UPDATE kommentare SET erledigt=?, erledigt_von=?, erledigt_am=? WHERE id=? OR antwort_auf=?",
                        (wert, name if wert else None, jetzt() if wert else None, r["id"], r["id"]))
            con.execute("INSERT INTO verlauf (am, projekt, video, art, von, daten) VALUES (?,?,?,?,?,?)",
                        (jetzt(), projekt, r["video"], "erledigt" if wert else "wieder offen", name, json.dumps({"id": r["id"]})))
            r = con.execute("SELECT * FROM kommentare WHERE id=?", (r["id"],)).fetchone()
        return als_dict(r, autor, team)

    def alle_erledigt(self, projekt, d, team):
        """Alle offenen Kommentare eines Links auf einmal abhaken (Ole, 23.11.2026: „ein Button, der alle Kommentare auf abgehakt
        setzt, und wenn neue kommen, sind die wieder offen“). Nur das Team. Antworten gehen mit wie beim einzelnen Haken."""
        if not team:
            raise Fehler(403, "nicht erlaubt")
        name = sauber(d.get("name"), MAX_NAME) or None
        with db() as con:
            ids = [r["id"] for r in con.execute("SELECT id FROM kommentare WHERE projekt=? AND geloescht=0 AND erledigt=0 "
                                                "AND antwort_auf IS NULL ORDER BY id", (projekt,))]
            if ids:
                am, platz = jetzt(), ",".join("?" * len(ids))
                con.execute(f"UPDATE kommentare SET erledigt=1, erledigt_von=?, erledigt_am=? WHERE projekt=? AND geloescht=0 "
                            f"AND (id IN ({platz}) OR antwort_auf IN ({platz}))", (name, am, projekt, *ids, *ids))
                con.execute("INSERT INTO verlauf (am, projekt, video, art, von, daten) VALUES (?,?,?,?,?,?)",
                            (am, projekt, None, "alle erledigt", name, json.dumps({"ids": ids})))
        return {"erledigt": len(ids), "ids": ids}

    def bearbeiten(self, projekt, kid, d, autor, team):
        text = sauber(d.get("text"), MAX_TEXT)
        if not text:
            raise Fehler(400, "Text fehlt")
        with db() as con:
            r = con.execute("SELECT * FROM kommentare WHERE id=? AND projekt=? AND geloescht=0", (zahl(kid), projekt)).fetchone()
            if not r:
                raise Fehler(404, "Kommentar fehlt")
            if not als_dict(r, autor, team)["darf_bearbeiten"]:
                raise Fehler(403, "Nur eigene Kommentare")
            if r["text"] != text:
                con.execute("UPDATE kommentare SET text=?, bearbeitet=? WHERE id=?", (text, jetzt(), r["id"]))
                con.execute("INSERT INTO verlauf (am, projekt, video, art, von, daten) VALUES (?,?,?,?,?,?)",
                            (jetzt(), projekt, r["video"], "bearbeitet", "team" if team else r["name"],
                             json.dumps({"id": r["id"], "vorher": r["text"]}, ensure_ascii=False)))
                r = con.execute("SELECT * FROM kommentare WHERE id=?", (r["id"],)).fetchone()
        return als_dict(r, autor, team)

    def loeschen(self, projekt, kid, autor, team):
        with db() as con:
            r = con.execute("SELECT * FROM kommentare WHERE id=? AND projekt=? AND geloescht=0", (zahl(kid), projekt)).fetchone()
            if not r:
                raise Fehler(404, "Kommentar fehlt")
            if not als_dict(r, autor, team)["darf_loeschen"]:
                raise Fehler(403, "Nur eigene Kommentare")
            con.execute("UPDATE kommentare SET geloescht=1 WHERE id=? OR antwort_auf=?", (r["id"], r["id"]))
            con.execute("INSERT INTO verlauf (am, projekt, video, art, von, daten) VALUES (?,?,?,?,?,?)",
                        (jetzt(), projekt, r["video"], "geloescht", "team" if team else r["name"], json.dumps({"id": r["id"]})))
        return {"ok": True}

    def status(self, projekt, ids, d, team):
        name = sauber(d.get("name"), MAX_NAME) or None
        mehrere = d.get("eintraege")
        if mehrere is None:
            paare = [(str(d.get("video") or ""), d.get("status"))]
        elif isinstance(mehrere, list) and 0 < len(mehrere) <= 300 and all(isinstance(e, dict) for e in mehrere):
            paare = [(str(e.get("video") or ""), e.get("status")) for e in mehrere]
        else:
            raise Fehler(400, "Liste der Freigaben ungültig")
        if not team:  # seit 10.12.2026 setzen nur noch angemeldete Team Leute den Status, Kunden sehen ihn nur
            raise Fehler(403, "Den Status ändert Stagecraft")
        paare = [(video, STATUS_ALT.get(wert, wert)) for video, wert in paare]  # ältere App schickt noch die alten Werte
        if any(video not in ids or wert not in STATUS for video, wert in paare):
            raise Fehler(400, "Video oder Status unbekannt")
        am = jetzt()
        with db() as con:  # alles in einer Transaktion: ganz oder gar nicht
            alt = {r["video"]: r["wert"] for r in con.execute("SELECT video, wert FROM status WHERE projekt=?", (projekt,))}
            for video, wert in dict(paare).items():
                if mehrere is not None and alt.get(video) and status_neu(alt.get(video)) == wert:
                    continue  # schon so, kein Eintrag im Verlauf
                con.execute("INSERT INTO status (projekt, video, wert, von, am) VALUES (?,?,?,?,?) "
                            "ON CONFLICT(projekt, video) DO UPDATE SET wert=excluded.wert, von=excluded.von, am=excluded.am",
                            (projekt, video, wert, name, am))
                con.execute("INSERT INTO verlauf (am, projekt, video, art, von, daten) VALUES (?,?,?,?,?,?)",
                            (am, projekt, video, "status", name, json.dumps({"status": wert, "team": team})))
        if mehrere is None:
            video, wert = paare[0]
            return {"video": video, "wert": wert, "von": name, "am": am}
        return {"ok": True, "anzahl": len(paare), "von": name, "am": am}

    def fehler(self, projekt, ids, d):
        video = str(d.get("video") or "")
        with db() as con:
            con.execute("INSERT INTO fehler (am, projekt, video, art, weg, geraet) VALUES (?,?,?,?,?,?)",
                        (jetzt(), projekt, video if video in ids else "", sauber(d.get("art"), 200) or "unbekannt",
                         sauber(d.get("weg"), 20), sauber(d.get("geraet"), 300)))
            con.execute("DELETE FROM fehler WHERE id <= (SELECT MAX(id) - 5000 FROM fehler)")
        return {"ok": True}


def main():
    anlegen()
    threading.Thread(target=push_schleife, daemon=True, name="mitteilungen").start()
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Api)
    server.daemon_threads = True
    print(f"videos-api auf 127.0.0.1:{PORT}, Daten {DB}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
