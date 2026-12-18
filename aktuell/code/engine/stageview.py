"""StageView: Videoseiten für Kunden auf videos.stagecraft.media (Befehl `stageview` auf VPS 2).

Ein Projekt ist ein Link wie ein Pixieset Link: Übersicht mit allen Videos, pro Video eine Seite mit Player,
Kommentaren an der Stelle im Video, Status Freigabe und Download. Videos liegen im Google Drive, abgespielt wird
über Mux (Mux holt das Original selbst aus dem Drive, passthrough "drive:<id>").

Läuft nur auf VPS 2 als Linux User hermes, schreibt direkt nach /var/www/videos (nginx). TESS, Alfred und
Claude Code (per ssh) nutzen denselben Befehl. Alles Wichtige steht in der SKILL.md daneben.

Daten (nur auf VPS 2, ~/.hermes/data/stageview/):
  projekte/<schluessel>.json  ein Projekt (titel, kunde, firma, kunde_ordner, dreh, hinweis, videos), seit 22.11.2026 dazu
                              quellen (gewählte Drive Ordner), drive_weg (nicht mehr im Drive, ausgeblendet) und entfernt
                              (von Hand von der Seite genommen, kommt nie von selbst zurück). Jedes Video merkt seinen Ordner, seit 25.11.2026 auch
                              datei (Name im Drive), md5 (Prüfsumme der Fassung bei Mux), vorher (frühere Drive Dateien nach
                              einer neuen Fassung) und fassung_offen (Mux Asset der neuen Fassung, solange es noch läuft)
  codes.json                  schluessel → Code des Links (6 Zeichen, ersetzt das Passwort, ändert sich nie)
  nummern.json                pro Code: Video → feste Nummer für /<code>/<nr> (wird nie neu vergeben)
Schlüssel: Mux in ~/.hermes/stageview.env (MUX_TOKEN_ID, MUX_TOKEN_SECRET), Team Schlüssel für Kommentare in
~/.hermes/videos-api.env. Google Drive über das Konto des Agents ($HERMES_HOME/google_token.json).

Pipeline Link und Galerie Link (seit 10.12.2026): `art` am Projekt ("pipeline" oder "galerie", fehlt = galerie). Pipeline Links
haben Platzhalter (Einträge in videos mit platzhalter: true und eigener id „p-…“, ohne Drive Datei), 4 Status pro Video und ein
Posting Datum. Befehle `platzhalter`, `posting`, `projekt --art`, `neu --art pipeline --platzhalter …`. Kommt im Drive eine Datei mit
demselben Namen wie ein Platzhalter (Version wie .v2 egal), nimmt sie beim Drive Abgleich dessen Platz ein (Nummer, Status, Posting,
Kommentare). Die Art zu wechseln löscht nie etwas.

Versionen (seit 10.12.2026, Ole: „neue Version hochladen, als V2 auf demselben Platz, V1 nicht mehr angezeigt“): eine Datei mit
demselben Namen und einer höheren Versionsnummer („Reel 3_V2“, „Reel 3.v2“, „Reel 3 V2“, „Reel 3 (V2)“) ersetzt beim Drive Abgleich das
Video an seinem Platz, auch wenn die alte Datei noch daneben liegt. Von Hand: `stageview version CODE NR --quelle DRIVE_LINK` (auch für
Platzhalter). Frühere Versionen bleiben bei Mux und auf der Seite wählbar (Feld versionen am Video), die neueste läuft immer zuerst.
Benennung für Editoren: references/benennung.md.

Wartungsarbeiten (seit 10.12.2026): `stageview wartung an|aus|status` sperrt Admin Dashboard und StageView App für alle
außer Ole (StageView sperren, Wartung, Wartungsmodus, Wartungsseite, gesperrt, nur Ole, wieder freigeben, entsperren).
Kundenseiten laufen weiter. Datei ~/.hermes/data/stageview/wartung.json, gelesen vom Dienst videos-api.

Kalenderlink, Einplanungslink (seit 14.12.2026, Ole: „dass praktisch jeder Kunde einen Einplanungslink bekommt“): jeder Kunde hat
einen eigenen Link nur mit dem Content Kalender (Projekt kalender-<kunde>.json, art "kalender", keine Videos). Kommt beim Anlegen
eines Kunden von selbst dazu, für alle anderen bei `stageview bauen` und `stageview kalenderlink`. `stageview kalenderlink [KUNDE]`
zeigt den Link (Content Kalender, Kalender Link, Planungslink, Link zum Einplanen, Kalender für den Kunden). Er steht nicht in
`liste` und `neueste`, im Admin Dashboard oben beim Kunden. Verschieben im Kalender fragt das Passwort des Kunden (Stage Reply).
"""
import argparse
import base64
import fcntl
import hashlib
import html
import json
import math
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

HIER = Path(__file__).resolve().parent
SEITE = HIER / "seite"
HAUS = Path("/home/hermes/.hermes") if Path("/home/hermes/.hermes").exists() else Path.home() / ".hermes"
DATEN = Path(os.environ.get("STAGEVIEW_DATEN", HAUS / "data" / "stageview"))
WEB = Path(os.environ.get("STAGEVIEW_WEB", "/var/www/videos"))
OS_PFAD = Path(os.environ.get("STAGEVIEW_OS", Path.home() / "workspace" / "stagecraft-os"))
SKILLS = OS_PFAD / "plugins" / "stagecraft-team" / "skills"
API = os.environ.get("STAGEVIEW_API", "http://127.0.0.1:8652/api")
BASIS_URL = "https://videos.stagecraft.media"
BERLIN = ZoneInfo("Europe/Berlin")
DRIVE_DL = "https://drive.usercontent.google.com/download?id={}&export=download&confirm=t"
LOGO_VORSCHAU = "vorschau-stagecraft.png"
# Tab Icon und App Icon (seit 16.11.2026, Ole wählte Entwurf 02.04: das Stagecraft A als Play Pfeil auf Waldgrün im Verlauf)
ICON_DATEIEN = ("icon.svg", "icon-32.png", "apple-touch-icon.png", "favicon.ico")


def icon_kopf():
    """Link Zeilen für Tab Icon und App Icon, mit Stand im Link, damit ein neues Icon sofort ankommt."""
    v = hashlib.sha1((SEITE / "icon.svg").read_bytes()).hexdigest()[:8]
    return "\n".join([f'<link rel="icon" href="/favicon.ico?v={v}" sizes="32x32">',
                      f'<link rel="icon" href="/icon.svg?v={v}" type="image/svg+xml">',
                      f'<link rel="apple-touch-icon" href="/apple-touch-icon.png?v={v}">'])
VIDEO_ENDUNGEN = (".mp4", ".mov", ".m4v", ".webm")


# ---------------------------------------------------------------- kleine Helfer
def fehler(text, code=1):
    print(f"FEHLER: {text}", file=sys.stderr)
    sys.exit(code)


def lesen_json(pfad, standard):
    try:
        return json.loads(Path(pfad).read_text(encoding="utf-8"))
    except FileNotFoundError:
        return standard


def schreiben(pfad, inhalt):
    """Atomar schreiben (erst Hilfsdatei, dann umbenennen), damit nginx nie eine halbe Datei ausliefert."""
    pfad = Path(pfad)
    pfad.parent.mkdir(parents=True, exist_ok=True)
    tmp = pfad.with_name(f".{pfad.name}.{os.getpid()}.tmp")
    if isinstance(inhalt, bytes):
        tmp.write_bytes(inhalt)
    else:
        tmp.write_text(inhalt, encoding="utf-8")
    os.replace(tmp, pfad)
    # Webdateien immer für nginx lesbar, egal welche umask die Shell hat (14.11.2026: mit umask 077 lieferten alle Seiten 403)
    if str(pfad).startswith(str(WEB)):
        os.chmod(pfad, 0o644)
        ordner = pfad.parent
        while str(ordner).startswith(str(WEB)) and ordner != WEB.parent:
            os.chmod(ordner, 0o755)
            if ordner == WEB:
                break
            ordner = ordner.parent


def schreiben_json(pfad, daten):
    schreiben(pfad, json.dumps(daten, ensure_ascii=False, indent=2) + "\n")


class Sperre:
    """Nur ein stageview gleichzeitig ändert Daten und Seiten (TESS, Alfred und Claude können parallel laufen)."""
    def __enter__(self):
        DATEN.mkdir(parents=True, exist_ok=True)
        self.f = open(DATEN / ".sperre", "w")
        fcntl.flock(self.f, fcntl.LOCK_EX)
        return self

    def __exit__(self, *a):
        fcntl.flock(self.f, fcntl.LOCK_UN)
        self.f.close()


def slug(text):
    t = (text or "").lower().replace("ä", "ae").replace("ö", "oe").replace("ü", "ue").replace("ß", "ss")
    t = unicodedata.normalize("NFKD", t).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", t).strip("-")


def drive_id(text):
    """Drive ID aus Link oder ID."""
    text = (text or "").strip()
    m = re.search(r"/(?:d|folders)/([A-Za-z0-9_-]{15,})", text) or re.search(r"[?&]id=([A-Za-z0-9_-]{15,})", text)
    if m:
        return m.group(1)
    if re.fullmatch(r"[A-Za-z0-9_-]{15,}", text):
        return text
    fehler(f"keine Drive ID erkannt: {text}")


def env_datei(pfad):
    werte = {}
    try:
        for zeile in Path(pfad).read_text().splitlines():
            if "=" in zeile and not zeile.strip().startswith("#"):
                k, v = zeile.split("=", 1)
                werte[k.strip()] = v.strip().strip('"').strip("'")
    except FileNotFoundError:
        pass
    return werte


def dauer_text(s):
    s = int(round(s or 0))
    return f"{s // 60}:{s % 60:02d}"


def mb(b):
    if not b:
        return ""
    return f"{b / 1e9:.1f} GB".replace(".", ",") if b >= 1e9 else f"{round(b / 1e6)} MB"


# ---------------------------------------------------------------- Mux
def mux_schluessel():
    env = {**env_datei(HAUS / "stageview.env"), **{k: os.environ[k] for k in ("MUX_TOKEN_ID", "MUX_TOKEN_SECRET") if os.environ.get(k)}}
    if not env.get("MUX_TOKEN_ID") or not env.get("MUX_TOKEN_SECRET"):
        fehler("Mux Schlüssel fehlt (~/.hermes/stageview.env mit MUX_TOKEN_ID und MUX_TOKEN_SECRET)")
    return base64.b64encode(f"{env['MUX_TOKEN_ID']}:{env['MUX_TOKEN_SECRET']}".encode()).decode()


def mux(pfad, methode="GET", daten=None):
    req = urllib.request.Request("https://api.mux.com" + pfad, method=methode,
                                 data=json.dumps(daten).encode() if daten is not None else None,
                                 headers={"Authorization": "Basic " + mux_schluessel(), "Content-Type": "application/json"})
    try:
        body = urllib.request.urlopen(req, timeout=40).read()
        return json.loads(body) if body.strip() else {}
    except urllib.error.HTTPError as e:
        fehler(f"Mux {methode} {pfad}: {e.code} {e.read().decode()[:300]}")


def asset_rang(a):
    """Fertig vor in Arbeit, dann das neueste. Seit 25.11.2026 ohne Stufe: eine neue Fassung aus dem Drive gewinnt auch in 1080p
    gegen eine ältere 4K Fassung. Hochstufen auf 4K bleibt gleich, die 4K Fassung ist dort immer die neuere."""
    return (a.get("status") == "ready", int(a.get("created_at") or 0))


def mux_assets(alle=False):
    """Alle Mux Assets, nach Drive ID (passthrough drive:<id>). Gibt es mehrere zu einem Video (4K nach dem Umstieg, neue Fassung),
    gilt das beste nach asset_rang. alle=True: pro Drive ID die ganze Liste, das beste zuerst."""
    seite, karte = 1, {}
    while True:
        daten = mux(f"/video/v1/assets?limit=100&page={seite}")["data"]
        for a in daten:
            p = str(a.get("passthrough") or "")
            if p.startswith("drive:"):
                karte.setdefault(p[6:], []).append(a)
        if len(daten) < 100:
            break
        seite += 1
    for liste in karte.values():
        liste.sort(key=asset_rang, reverse=True)
    return karte if alle else {k: v[0] for k, v in karte.items()}


def mux_anlegen(did):
    """Mux holt das Original selbst aus dem Drive (Datei muss per Link freigegeben sein).
    Seit 14.11.2026 bis 4K (Ole: höhere Qualitätsstufen anbieten). Mux kodiert nie über das Original hinaus, Basic bleibt ohne Kodierkosten,
    Speicher und Auslieferung werden nach der echten Auflösung abgerechnet. Der Player wählt automatisch nur so viel, wie in die Fläche passt"""
    body = {"inputs": [{"url": DRIVE_DL.format(did)}], "playback_policies": ["public"], "video_quality": "basic",
            "max_resolution_tier": "2160p", "passthrough": "drive:" + did}
    return mux("/video/v1/assets", "POST", body)["data"]


# ---------------------------------------------------------------- Lippensynchron (seit 16.11.2026)
# Ole: „die Tonspur ist komplett versetzt“ (Clemens, Diener statt CEO). Gemessen: Mux ignoriert Edit Lists in MP4/MOV. Exporte aus
# DaVinci Resolve (H.264) verschieben das Bild per Edit List um 0,2 s (Media Time 2560 bei 1/12800) und den Ton um 2112 Samples.
# Bei Mux lag das Bild dadurch 0,22 s zu spät, der Ton 0,04 s, also rund 0,18 s auseinander, an jedem Schnitt gleich. Bereinigt
# (ffmpeg ohne Neukodieren, Edit List in die Zeitstempel übernommen, -use_editlist 0) lagen Bild und Ton bei Mux 0,006 s auseinander.
# Darum: vor jedem Upload nur den Kopf der Datei lesen, und wenn die Edit Lists Bild und Ton um mehr als 40 ms verschieben,
# die Datei auf VPS 2 laden, bereinigen und direkt zu Mux hochladen (passthrough bleibt drive:<id>, die Seite merkt keinen Unterschied).
VERSATZ_GRENZE = 0.04


def edit_versatz(did):
    """Sekunden, um die Edit Lists das Bild gegenüber dem Ton verschieben (0, wenn keine). Liest per ffprobe nur den Dateikopf."""
    url = f"https://www.googleapis.com/drive/v3/files/{did}?alt=media&supportsAllDrives=true"
    r = subprocess.run(["ffprobe", "-v", "trace", "-headers", f"Authorization: Bearer {drive_token()}\r\n",
                        "-show_entries", "stream=index,codec_type,time_base", "-of", "json", url],
                       capture_output=True, text=True, timeout=180)
    if r.returncode != 0:
        raise RuntimeError("ffprobe: " + (r.stderr.strip().splitlines() or ["?"])[-1][:200])
    arten = {s["index"]: (s["codec_type"], s.get("time_base", "1/1")) for s in json.loads(r.stdout or "{}").get("streams", [])}
    versatz = {}
    for m in re.finditer(r"Processing st: (\d+), edit list \d+ - media time: (-?\d+)", r.stderr):
        art, tb = arten.get(int(m.group(1)), (None, "1/1"))
        if art in ("video", "audio") and art not in versatz:
            z, n = tb.split("/")
            versatz[art] = max(0, int(m.group(2))) * int(z) / int(n)
    return round(versatz.get("video", 0) - versatz.get("audio", 0), 3) if "video" in versatz else 0.0


def mux_bereinigt(did):
    """Drive Datei laden, mit ffmpeg ohne Neukodieren neu verpacken (Edit Lists in den Zeitstempeln, keine Edit List mehr) und per
    Direct Upload zu Mux, mit denselben Einstellungen wie mux_anlegen. Die Kopie auf VPS 2 wird danach immer gelöscht."""
    from googleapiclient.http import MediaIoBaseDownload
    ordner = Path(tempfile.mkdtemp(prefix="sv-sync-"))
    try:
        quelle, sauber = ordner / "quelle", ordner / "sauber.mp4"
        with open(quelle, "wb") as f:
            d, fertig = MediaIoBaseDownload(f, drive().files().get_media(fileId=did, supportsAllDrives=True), chunksize=32 * 1024 * 1024), False
            while not fertig:
                _, fertig = d.next_chunk()
        r = subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(quelle), "-map", "0:v:0", "-map", "0:a?", "-c", "copy", "-use_editlist", "0",
                            "-movflags", "+faststart+negative_cts_offsets", str(sauber)], capture_output=True, text=True, timeout=1800)
        if r.returncode != 0:
            raise RuntimeError("ffmpeg: " + r.stderr.strip()[-200:])
        quelle.unlink()
        u = mux("/video/v1/uploads", "POST", {"cors_origin": "*", "new_asset_settings": {
            "playback_policies": ["public"], "video_quality": "basic", "max_resolution_tier": "2160p", "passthrough": "drive:" + did}})["data"]
        r = subprocess.run(["curl", "-s", "-f", "-o", "/dev/null", "-X", "PUT", "-T", str(sauber), u["url"]], capture_output=True, text=True, timeout=3600)
        if r.returncode != 0:
            raise RuntimeError("Upload zu Mux fehlgeschlagen")
        for _ in range(60):
            x = mux(f"/video/v1/uploads/{u['id']}")["data"]
            if x.get("asset_id"):
                return mux(f"/video/v1/assets/{x['asset_id']}")["data"]
            time.sleep(2)
        raise RuntimeError("Mux hat aus dem Upload kein Video gemacht")
    finally:
        shutil.rmtree(ordner, ignore_errors=True)


def mux_neu(did, titel=""):
    """Neues Mux Asset für ein Drive Video: normal per Link, bei verschobenen Edit Lists bereinigt (siehe oben)."""
    try:
        v = edit_versatz(did)
    except Exception as e:
        print(f"  Hinweis: Versatz von {titel or did} nicht geprüft ({str(e)[:120]}), geht normal zu Mux", flush=True)
        v = 0.0
    if abs(v) > VERSATZ_GRENZE:
        print(f"  {titel or did}: Bild und Ton per Edit List {v:+.2f} s verschoben, Mux ignoriert das, geht bereinigt zu Mux", flush=True)
        return mux_bereinigt(did)
    return mux_anlegen(did)


def mux_warten(ids, minuten):
    """Wartet, bis die Assets fertig sind. Gibt die noch nicht fertigen zurück."""
    ende = time.time() + minuten * 60
    offen = set(ids)
    while offen and time.time() < ende:
        for i in list(offen):
            a = mux(f"/video/v1/assets/{i}")["data"]
            if a["status"] == "ready":
                offen.discard(i)
                print(f"  Mux fertig: {a.get('passthrough')} ({dauer_text(a.get('duration'))})", flush=True)
            elif a["status"] == "errored":
                offen.discard(i)
                print(f"  Mux FEHLER: {a.get('passthrough')} {(a.get('errors') or {}).get('messages')}", flush=True)
        if offen:
            fort = []
            for i in offen:
                pr = (mux(f"/video/v1/assets/{i}")["data"].get("progress") or {})
                fort.append(f"{pr.get('state', '?')} {pr.get('progress', 0):.0f} %")
            print(f"  warte auf Mux: {', '.join(fort)}", flush=True)
            time.sleep(20)
    return offen


# ---------------------------------------------------------------- Google Drive (Konto des Agents)
_drive = None


def drive():
    global _drive
    if _drive:
        return _drive
    try:
        from google.auth.transport.requests import Request
        from google.oauth2.credentials import Credentials
        from googleapiclient.discovery import build
    except ImportError:
        fehler("Google Bibliotheken fehlen, stageview über den Befehl auf VPS 2 starten (nicht direkt mit python)")
    haus = Path(os.environ.get("HERMES_HOME") or HAUS)
    token = haus / "google_token.json"
    if not token.exists():
        token = HAUS / "google_token.json"
    cr = Credentials.from_authorized_user_file(str(token))
    if not cr.valid:
        cr.refresh(Request())
    _drive = build("drive", "v3", credentials=cr, cache_discovery=False)
    _drive.anmeldung = cr
    return _drive


def drive_token():
    """Zugriffstoken des Agents, z.B. damit ffprobe nur den Kopf einer Drive Datei liest."""
    cr = drive().anmeldung
    if not cr.valid:
        from google.auth.transport.requests import Request
        cr.refresh(Request())
    return cr.token


ALLE = {"supportsAllDrives": True}
FELDER = "id,name,mimeType,size,md5Checksum,createdTime,modifiedTime,parents,driveId,webViewLink,videoMediaMetadata(width,height,durationMillis)"


def drive_datei(did):
    try:
        return drive().files().get(fileId=did, fields=FELDER, **ALLE).execute()
    except Exception as e:  # z.B. falscher Link oder das Konto des Agents sieht die Datei nicht
        if "404" in str(e) or "403" in str(e) or "notFound" in str(e):
            fehler(f"Drive Datei nicht gefunden oder kein Zugriff ({did}). Link prüfen, der Ordner muss für das Google Konto des Agents sichtbar sein")
        raise


def drive_kinder(ordner):
    dateien, token = [], None
    while True:
        r = drive().files().list(q=f"'{ordner}' in parents and trashed = false", fields=f"nextPageToken,files({FELDER})",
                                 includeItemsFromAllDrives=True, supportsAllDrives=True, corpora="allDrives",
                                 orderBy="folder,name", pageSize=200, pageToken=token).execute()
        dateien += r.get("files", [])
        token = r.get("nextPageToken")
        if not token:
            return dateien


def ist_ordner(f):
    return f["mimeType"] == "application/vnd.google-apps.folder"


def ist_video(f):
    return f["mimeType"].startswith("video/") or f["name"].lower().endswith(VIDEO_ENDUNGEN)


# Darstellung der Kategorien auf der Seite (seit 17.11.2026, Ole: „als normale Einstellung Design 1, Design 2 für Sonder Cases,
# wenn wir wirklich ein YouTube Video mit Shorts als Output haben“)
DARSTELLUNGEN = ("abschnitte", "youtube")

# Ordner, die beim Durchsuchen von Unterordnern nie mitkommen (Animations Elemente, Rohmaterial, Projektdateien), seit 17.11.2026
ORDNER_AUSLASSEN = re.compile(r"^(elemente|assets?|rohmaterial|raw|footage|projektdateien|archiv)$", re.I)


def drive_videos(ordner, tief=False):
    """Videos in einem Ordner, mit tief=True auch in Unterordnern (ohne Ordner wie ELEMENTE, siehe ORDNER_AUSLASSEN)."""
    return [f for f, _ in drive_videos_pfad(ordner, tief)]


def drive_videos_pfad(ordner, tief=True, pfad=()):
    """Videos mit dem Pfad der Unterordner, in denen sie liegen (Tupel der Ordnernamen, leer = direkt im Ordner)."""
    raus = []
    for f in drive_kinder(ordner):
        if ist_ordner(f):
            if tief and not ORDNER_AUSLASSEN.match(f["name"].strip()):
                raus += drive_videos_pfad(f["id"], True, pfad + (f["name"],))
        elif ist_video(f):
            raus.append((f, pfad))
    return raus


def gruppe_aus_ordner(name):
    """Kategorie aus einem Unterordner: „Video 1 - Baby Boomer“ wird „Baby Boomer“, „02 ENERGIEAUSWEIS“ wird „ENERGIEAUSWEIS“."""
    n = re.sub(r"^(video\s*\d+\s*[-–:.]\s*|\d+[\s._-]+)", "", (name or "").strip(), flags=re.I).strip()
    return n or (name or "").strip()


def ist_quer(f):
    m = f.get("videoMediaMetadata") or {}
    return int(m.get("width") or 0) > int(m.get("height") or 0)


def link_freigeben(did):
    """Mux und der Download Knopf brauchen „Jeder mit dem Link: Betrachter“. Setzt das nur, wenn es fehlt."""
    perms = drive().permissions().list(fileId=did, fields="permissions(type,role)", **ALLE).execute().get("permissions", [])
    if any(p["type"] == "anyone" for p in perms):
        return False
    drive().permissions().create(fileId=did, body={"type": "anyone", "role": "reader"}, **ALLE).execute()
    return True


def titel_aus_dateiname(name, alle_namen=()):
    """„CoMakler in onOffice.v1.mp4“ → „CoMakler in onOffice“. Seit 10.12.2026 immer ohne Version: mehrere Versionen desselben Videos
    hängen am selben Platz (versionen_buendeln), die Nummer zeigt die Seite als V1, V2."""
    basis = re.sub(r"\.(mp4|mov|m4v|webm)$", "", name, flags=re.I)
    return (VERSION_RE.sub("", basis).strip(" ._-") or basis).replace("_", " ")


# ---------------------------------------------------------------- Kunden und Content Brain
def kunden():
    """Einträge aus kunden.json (Drive Export Ordner pro Kunde), egal ob als Liste oder unter "kunden" (Liste oder nach Namen)."""
    d = lesen_json(SKILLS / "kunden-videos-hochladen-und-planen" / "kunden.json", [])
    d = d.get("kunden", d) if isinstance(d, dict) else d
    return [x for x in (d.values() if isinstance(d, dict) else d) if isinstance(x, dict)]


def kunde_finden(text):
    """Kunde über Ordnername (justus-vogelsang), Kunden ID (SC-003) oder Namen (Justus). Zuerst die eigenen StageView Kunden
    (im Dashboard angelegt oder umbenannt), dann das Kundenregister im Content Brain."""
    t = slug(text)
    for k in kunden_datei().get("kunden", []):
        if t and t in (k["id"], slug(k["name"])):
            reg_k = next((r for r in register_kunden() if r["ordner"] == k["id"]), {})
            kv = next((x for x in kunden() if reg_k and x.get("kunde_id") == reg_k.get("id")), {})
            return {"ordner": k["id"], "id": reg_k.get("id") or k["id"], "name": k["name"], "firma": k.get("firma") or "",
                    "drive_export": kv.get("drive_export")}
    reg = lesen_json(SKILLS / "stagecraft-content-brain" / "kunden-register.json", {})
    eintraege = reg.get("kunden", reg) if isinstance(reg, dict) else reg
    t = slug(text)
    for k in eintraege if isinstance(eintraege, list) else []:
        namen = [k.get("ordner", ""), k.get("id", ""), k.get("name", "")] + list(k.get("frueher") or [])
        if any(t and (t == slug(n) or t in slug(n).split("-")) for n in namen):
            kv = next((x for x in kunden() if x.get("kunde_id") == k.get("id")), {})
            return {"ordner": k.get("ordner"), "id": k.get("id"), "name": k.get("name"), "firma": k.get("firma") or "",
                    "drive_export": kv.get("drive_export")}
    k = next((x for x in kunden_liste() if t in (x["id"], slug(x["name"]))), None)  # z.B. Stagecraft, nur an Links
    if k:
        return {"ordner": k["id"], "id": k["id"], "name": k["name"], "firma": k["firma"], "drive_export": None}
    fehler(f"Kunde nicht gefunden: {text} (stageview kunden)")


# ---------------------------------------------------------------- StageView Kunden (seit 14.11.2026, Admin Dashboard)
# Eigene Liste in data/stageview/kunden.json: {"kunden": [{"id", "name", "firma"}], "ausgeblendet": [ordner aus dem Register]}.
# Dazu kommen die Kunden aus dem Kundenregister im Content Brain (nie dort schreiben). Ein eigener Eintrag mit derselben id
# überschreibt den aus dem Register (umbenannt), ausgeblendete zeigt StageView nicht. Gleiche Logik in server/videos_api.py
def kunden_datei():
    d = lesen_json(DATEN / "kunden.json", {})
    return {"kunden": d.get("kunden", []), "ausgeblendet": d.get("ausgeblendet", []), "einstellungen": d.get("einstellungen", {})}


def kunde_einstellung(kid):
    """Einstellungen pro Kunde (seit 14.12.2026, Admin Dashboard, Zahnrad beim Kunden): {"kalender": true} = neue Pipeline Links
    bekommen den Content Kalender gleich mit. Standard: nichts an. Liegt in data/stageview/kunden.json unter "einstellungen"."""
    return (kunden_datei()["einstellungen"].get(kid or "") or {}) if kid else {}


def register_kunden():
    reg = lesen_json(SKILLS / "stagecraft-content-brain" / "kunden-register.json", {})
    e = reg.get("kunden", reg) if isinstance(reg, dict) else reg
    return [k for k in (e if isinstance(e, list) else []) if isinstance(k, dict) and k.get("ordner") and k.get("name")]


def gehoert_zu(p, k):
    return p.get("kunde_ordner") == k["id"] or (not p.get("kunde_ordner") and (p.get("kunde") or "") == k["name"])


def kunden_liste():
    d = kunden_datei()
    raus = [{"id": k["id"], "name": k["name"], "firma": k.get("firma") or "", "quelle": "stageview"} for k in d["kunden"]]
    ids = {k["id"] for k in raus}
    for k in register_kunden():
        if k["ordner"] not in ids and k["ordner"] not in d["ausgeblendet"]:
            raus.append({"id": k["ordner"], "name": k["name"], "firma": k.get("firma") or "", "quelle": "content-brain"})
            ids.add(k["ordner"])
    projekte = alle_projekte()
    for p in projekte.values():  # Kunden, die nur an einem Link hängen (z.B. Stagecraft selbst)
        if not any(gehoert_zu(p, k) for k in raus):
            kid = p.get("kunde_ordner") or slug(p.get("kunde") or "") or "ohne-kunde"
            if kid not in ids:
                raus.append({"id": kid, "name": p.get("kunde") or "Ohne Kunde", "firma": "", "quelle": "link"})  # Firma gehört zum Link
                ids.add(kid)
    codes = lesen_json(DATEN / "codes.json", {})
    for k in raus:
        k["links"] = sum(1 for p in projekte.values() if gehoert_zu(p, k) and not ist_kalenderlink(p))
        k["kalender_standard"] = bool((d["einstellungen"].get(k["id"]) or {}).get("kalender"))
        k["kalender_link"] = codes.get(kalenderlink_schluessel(k["id"])) if projekt_datei(kalenderlink_schluessel(k["id"])).exists() else None
    return sorted(raus, key=lambda k: k["name"].lower())


def kunde_aus_liste(kid):
    return next((k for k in kunden_liste() if k["id"] == kid), None) or fehler(f"Kunde nicht gefunden: {kid} (stageview kunden)")


def b_wartung(a):
    """Wartungsarbeiten (10.12.2026, Ole: „StageView für alle Nutzer außer Ole sperren, Dashboard und App“). Schreibt oder
    löscht DATEN/wartung.json, der Dienst videos-api liest sie alle 3 Sekunden, kein Neustart nötig."""
    datei, namen = DATEN / "wartung.json", {"tess": "Ole", "alfred": "Jonas"}
    if a.was == "an":
        erlaubt = [z.strip().lower() for z in (a.erlaubt or "tess").split(",") if z.strip()]
        erlaubt = ["tess" if z == "ole" else "alfred" if z == "jonas" else z for z in erlaubt]
        d = {"erlaubt": erlaubt, "seit": datetime.now().astimezone().isoformat(timespec="seconds")}
        if a.text:
            d["text"] = a.text.strip()[:300]
        tmp = datei.with_suffix(".tmp")
        tmp.write_text(json.dumps(d, ensure_ascii=False, indent=2), encoding="utf-8")
        tmp.replace(datei)
        print(f"Wartung an: Admin Dashboard und App nur für {', '.join(namen.get(z, z) for z in erlaubt)}. Kundenseiten laufen weiter.")
        print("Ausschalten: stageview wartung aus")
    elif a.was == "aus":
        if datei.exists():
            datei.unlink()
            print("Wartung aus: alle kommen wieder rein (Dashboard und App laden in höchstens 30 Sekunden von selbst neu).")
        else:
            print("Wartung war nicht an.")
    else:
        try:
            d = json.loads(datei.read_text(encoding="utf-8")) if datei.exists() else None
        except Exception:
            d = {}
        if d is None:
            print("Wartung aus: alle kommen rein.")
        else:
            erlaubt = d.get("erlaubt") or ["tess"]
            print(f"Wartung an seit {d.get('seit', '?')}: nur {', '.join(namen.get(z, z) for z in erlaubt)}." + (f" Text: {d['text']}" if d.get("text") else ""))


def b_kunden(a):
    for k in kunden_liste():
        quelle = {"stageview": "StageView", "content-brain": "Content Brain", "link": "nur am Link"}[k["quelle"]]
        print(f"{k['id']:<24} {k['name']}{' · ' + k['firma'] if k['firma'] else ''}  ({k['links']} Link{'' if k['links'] == 1 else 's'}, {quelle})")


def b_kunde_neu(a):
    name = a.name.strip()
    if not name:
        fehler("Name fehlt")
    with Sperre():
        d = kunden_datei()
        reg = {k["ordner"]: k for k in register_kunden()}
        treffer = next((k for k in kunden_liste() if slug(k["name"]) == slug(name)), None)
        if treffer:
            fehler(f"„{treffer['name']}“ gibt es schon")
        weg = next((o for o in d["ausgeblendet"] if slug(reg.get(o, {}).get("name", "")) == slug(name)), None)
        if weg:  # ein ausgeblendeter Kunde aus dem Content Brain kommt einfach zurück
            d["ausgeblendet"].remove(weg)
            kid = weg
        else:
            kid, n = slug(name) or "kunde", 2
            while kid in {k["id"] for k in kunden_liste()} or kid in reg:
                kid, n = f"{slug(name)}-{n}", n + 1
            d["kunden"].append({"id": kid, "name": name, "firma": (a.firma or "").strip(), "angelegt": datetime.now(timezone.utc).isoformat(timespec="seconds")})
        schreiben_json(DATEN / "kunden.json", d)
        s_, code, _ = kalenderlink_sichern(kunde_aus_liste(kid))
        bauen(s_, assets={})
    print(f"Kunde angelegt: {kid}")
    print(f"Kalenderlink: {kalender_url(code)}")


def b_kunde_aendern(a):
    if getattr(a, "kalender_standard", None):  # nur die Einstellung, ohne Umbenennen und ohne Links neu zu bauen
        with Sperre():
            k = kunde_aus_liste(a.id)
            d = kunden_datei()
            e = d["einstellungen"].setdefault(k["id"], {})
            if a.kalender_standard == "an":
                e["kalender"] = True
            else:
                e.pop("kalender", None)
            if not e:
                d["einstellungen"].pop(k["id"], None)
            schreiben_json(DATEN / "kunden.json", d)
        print(f"{k['name']}: neue Pipeline Links {'mit' if a.kalender_standard == 'an' else 'ohne'} Content Kalender")
        if a.name is None and a.firma is None:
            return
    with Sperre():
        k = kunde_aus_liste(a.id)
        alt = dict(k)
        name = (a.name if a.name is not None else k["name"]).strip() or k["name"]
        firma = (a.firma if a.firma is not None else k["firma"]).strip()
        d = kunden_datei()
        eigen = next((x for x in d["kunden"] if x["id"] == k["id"]), None)
        if eigen:
            eigen.update(name=name, firma=firma)
        else:  # Kunde aus dem Content Brain oder nur am Link: eigener Eintrag mit derselben id gewinnt
            d["kunden"].append({"id": k["id"], "name": name, "firma": firma, "angelegt": datetime.now(timezone.utc).isoformat(timespec="seconds")})
        schreiben_json(DATEN / "kunden.json", d)
        geaendert = []
        for s_, p in alle_projekte().items():
            if gehoert_zu(p, alt):
                p.update(kunde=name, kunde_ordner=k["id"])
                if a.firma is not None:
                    p["firma"] = firma
                schreiben_json(projekt_datei(s_), p)
                geaendert.append(s_)
        for s_ in geaendert:
            melden(bauen(s_))
    print(f"Kunde geändert: {name}{' · ' + firma if firma else ''} ({len(geaendert)} Links neu gebaut)")


def b_kunde_weg(a):
    with Sperre():
        k = kunde_aus_liste(a.id)
        if k["links"]:
            fehler(f"{k['name']} hat noch {k['links']} Link{'s' if k['links'] != 1 else ''}. Erst einem anderen Kunden zuteilen, dann löschen")
        kalenderlink_weg(k["id"])
        d = kunden_datei()
        d["kunden"] = [x for x in d["kunden"] if x["id"] != k["id"]]
        if k["id"] in {r["ordner"] for r in register_kunden()} and k["id"] not in d["ausgeblendet"]:
            d["ausgeblendet"].append(k["id"])  # im Content Brain bleibt der Kunde
        schreiben_json(DATEN / "kunden.json", d)
    print(f"{k['name']} ist aus StageView raus" + (" (im Content Brain bleibt der Kunde)" if k["quelle"] == "content-brain" else ""))


def os_aktualisieren():
    """Content Brain auf VPS 2 auf den neuesten Stand holen, nur wenn dort nichts offen ist."""
    try:
        if subprocess.run(["git", "-C", str(OS_PFAD), "status", "--porcelain"], capture_output=True, text=True, timeout=20).stdout.strip():
            return
        subprocess.run(["git", "-C", str(OS_PFAD), "pull", "--ff-only", "-q"], capture_output=True, timeout=60)
    except Exception:
        pass


def kopf(datei):
    m = re.match(r"---\n(.*?)\n---", datei.read_text(encoding="utf-8"), re.S)
    werte = {}
    for zeile in (m.group(1).splitlines() if m else []):
        if ":" in zeile:
            k, v = zeile.split(":", 1)
            werte[k.strip()] = v.strip().strip('"')
    return werte


def posting_zeit(text):
    m = re.search(r"(\d{2})\.(\d{2})\.(\d{4})(?:\s+(\d{1,2}):(\d{2}))?", text or "")
    if not m:
        return None
    t, mo, j, h, mi = m.groups()
    return f"{j}-{mo}-{t}T{int(h or 0):02d}:{mi or '00'}"


def content_days(kunde_ordner):
    """Content Days eines Kunden aus den Transkripten (Feld content_day, z.B. "COMAKLER CONTENT DAY OKTOBER 26 (Dreh 23.10.2026)")."""
    tage = {}
    for datei in sorted((SKILLS / "stagecraft-content-brain" / "kunden" / kunde_ordner / "transkripte").glob("*.md")):
        k = kopf(datei)
        cd, link = k.get("content_day", ""), k.get("drive", "")
        m = re.search(r"CONTENT DAY\s+([A-Za-zÄÖÜäöü]+)", cd, re.I)
        did = re.search(r"/d/([A-Za-z0-9_-]+)", link)
        if not m or not did:
            continue
        name = m.group(1).capitalize()
        d = re.search(r"(\d{2})\.(\d{2})\.(\d{4})", cd)
        g = tage.setdefault(name, {"name": name, "dreh": f"{d.group(3)}-{d.group(2)}-{d.group(1)}" if d else None, "videos": [],
                                   "kunde": k.get("kunde", "")})
        g["videos"].append({"drive": did.group(1), "titel": k.get("video") or datei.stem, "format": k.get("format", ""),
                            "posting": posting_zeit(k.get("posting"))})
    return tage


# ---------------------------------------------------------------- Projekte
def projekt_datei(schluessel):
    return DATEN / "projekte" / f"{schluessel}.json"


def alle_projekte():
    return {p.stem: lesen_json(p, {}) for p in sorted((DATEN / "projekte").glob("*.json"))}


# ---------------------------------------------------------------- Kalenderlink pro Kunde (seit 14.12.2026)
# Ole: „dass praktisch jeder Kunde einen Einplanungslink bekommt: so eine View wie unsere Projektansicht, aber nur mit dem Kalender
# drin“. Ein Projekt ohne Videos mit art "kalender", die Seite zeigt nur den Content Kalender (StageBoard, alle Videos des Kunden).
# Der Code bleibt für immer derselbe. Nicht in liste/neueste, nicht im Dashboard als Link, nicht in Drive Abgleich oder Metricool.
KALENDER_TITEL = "Content Kalender"


def ist_kalenderlink(p):
    return (p or {}).get("art") == "kalender"


def kalender_url(code):
    """Öffentliche Adresse eines Kalenderlinks. Seit 14.12.2026 nur noch /kalender/<code>, weil die StageView App diese Form nie öffnet
    (Ole: „dass sich der Link nicht in der StageView App öffnet“). Die alte Form /<code> ist abgeschaltet (Ole: „deaktiviere den alten Link“)."""
    return f"{BASIS_URL}/kalender/{code}"


def link_url(code, p=None):
    """Öffentliche Adresse eines Links: Kalenderlinks /kalender/<code>, alle anderen /<code>."""
    if p is None:
        p = projekt_json(code) if (WEB / code / "projekt.json").exists() else {}
    return kalender_url(code) if ist_kalenderlink(p) else f"{BASIS_URL}/{code}"


def kalenderlink_schluessel(kid):
    return f"kalender-{kid}"


def kalenderlink_sichern(k):
    """Kalenderlink des Kunden k (Eintrag aus kunden_liste) anlegen, falls er fehlt. Gibt (schluessel, code, neu) zurück."""
    s = kalenderlink_schluessel(k["id"])
    neu = not projekt_datei(s).exists()
    if neu:
        schreiben_json(projekt_datei(s), {"titel": KALENDER_TITEL, "art": "kalender", "kunde": k["name"], "kunde_ordner": k["id"],
                                          "firma": k.get("firma") or "", "videos": [],
                                          "angelegt": datetime.now(timezone.utc).isoformat(timespec="seconds")})
    return s, code_fuer(s), neu


def kalenderlinks_sichern():
    """Für jeden Kunden in StageView einen Kalenderlink (neue Kunden aus dem Content Brain bekommen ihn so beim nächsten Bauen)."""
    return [(k, *kalenderlink_sichern(k)) for k in kunden_liste() if k["id"] != "ohne-kunde"]


def kalenderlink_weg(kid):
    """Mit dem Kunden geht auch sein Kalenderlink (ins Archiv wie offline, der Code wird nie neu vergeben)."""
    s = kalenderlink_schluessel(kid)
    if not projekt_datei(s).exists():
        return
    code = code_fuer(s, False)
    ziel = DATEN / "archiv" / f"{s}-{datetime.now().strftime('%Y%m%d-%H%M%S')}.json"
    ziel.parent.mkdir(parents=True, exist_ok=True)
    os.replace(projekt_datei(s), ziel)
    if code and (WEB / code).is_dir():
        shutil.rmtree(WEB / code)


# ---------------------------------------------------------------- StageView App: welche Adressen die App übernimmt (Universal Links)
# Ole 14.12.2026: der reine Kalenderlink soll sich nicht in der StageView App öffnen, auch wenn sie installiert ist. Apple holt diese
# Datei von videos.stagecraft.media/.well-known/apple-app-site-association (nginx liefert sie aus WEB, ohne Datei die feste Fassung
# im nginx). Apple prüft die Regeln von oben nach unten, die erste passende zählt: erst die Ausnahmen, dann jeder Kalenderlink, dann
# /admin und alle übrigen Links. Wirkt, sobald Apple die Datei neu geholt hat (bis 24 Std.; iPhones mit schon installierter App
# holen sie spätestens beim nächsten App Update). Pipeline und Galerie Links öffnen weiter die App.
APP_IDS = ["9ZM98AMD7M.media.stagecraft.stageview"]
APP_AUS = ["/revoke", "/.well-known/*", "/api/*", "/kalender/*", "*.png", "*.svg", "*.ico", "*.json"]
APP_AN = ["/admin", "/??????", "/??????/*", "/*-??????", "/*-??????/*"]


def app_links_schreiben():
    """Datei für die App Links neu schreiben, falls sich etwas geändert hat (jedes Bauen ruft das auf)."""
    kal = sorted(c for c in (code_fuer(s, False) for s, p in alle_projekte().items() if ist_kalenderlink(p)) if c)
    teile = [{"/": x, "exclude": True} for x in APP_AUS]
    for c in kal:
        teile += [{"/": m.format(c=c), "exclude": True} for m in ("/{c}", "/{c}/*", "/*-{c}", "/*-{c}/*")]
    teile += [{"/": x} for x in APP_AN]
    inhalt = json.dumps({"applinks": {"details": [{"appIDs": APP_IDS, "components": teile}]}}, separators=(",", ":")).encode()
    ziel = WEB / ".well-known" / "apple-app-site-association"
    if not ziel.exists() or ziel.read_bytes() != inhalt:
        schreiben(ziel, inhalt)
    os.chmod(ziel.parent, 0o755)          # nginx muss in den Ordner sehen, auch bei umask 077
    return kal


def code_fuer(schluessel, anlegen=True):
    codes = lesen_json(DATEN / "codes.json", {})
    if schluessel not in codes and anlegen:
        vorhanden = set(codes.values())
        while True:
            c = "".join(secrets.choice("abcdefghjkmnpqrstuvwxyz23456789") for _ in range(6))
            if c not in vorhanden:
                break
        codes[schluessel] = c
        schreiben_json(DATEN / "codes.json", codes)
    return codes.get(schluessel)


def nur_videolink(s):
    """Videos, Platzhalter, Titel und Art gibt es am Kalenderlink nicht (er zeigt nur den Content Kalender des Kunden)."""
    if ist_kalenderlink(lesen_json(projekt_datei(s), {})):
        fehler("Das ist der Kalenderlink des Kunden, dort gibt es keine Videos. Videos kommen in einen Pipeline oder Galerie Link")
    return s


def schluessel_fuer(text):
    """Projekt über Code (xyz789), Schlüssel oder Link finden (auch der Link auf ein Video, …/xyz789/3)."""
    t = text.strip()
    if "stagecraft.media" in t:
        teile = [x for x in t.split("stagecraft.media", 1)[1].split("?")[0].split("#")[0].split("/") if x]
        t = teile[0] if teile else ""
    codes = lesen_json(DATEN / "codes.json", {})
    if projekt_datei(t).exists():
        return t
    for s, c in codes.items():
        if c == t and projekt_datei(s).exists():
            return s
    fehler(f"Projekt nicht gefunden: {text} (stageview liste)")


def videos_aufnehmen(projekt, eintraege):
    """Neue Videos ans Projekt hängen (doppelte Drive IDs werden übersprungen)."""
    da = {v.get("drive") for v in projekt["videos"]}
    neu = 0
    for e in eintraege:
        if e.get("platzhalter") and e.get("id"):  # Platzhalter (seit 10.12.2026), ohne Drive Datei
            projekt["videos"].append({k: v for k, v in e.items() if v not in (None, "")})
            neu += 1
            continue
        if e.get("drive") and e["drive"] not in da:
            projekt["videos"].append({k: v for k, v in e.items() if v not in (None, "")})
            da.add(e["drive"])
            neu += 1
    # Ausdrücklich dazu genommen: gilt nicht mehr als ausgeblendet oder von Hand entfernt
    if projekt.get("drive_weg"):
        projekt["drive_weg"] = [w for w in projekt["drive_weg"] if w.get("drive") not in da] or None
    if projekt.get("entfernt"):
        projekt["entfernt"] = [d for d in projekt["entfernt"] if d not in da] or None
    for feld in ("drive_weg", "entfernt"):
        if feld in projekt and not projekt[feld]:
            del projekt[feld]
    return neu


def nach_mux(projekt, warten):
    """Fehlende Videos des Projekts zu Mux bringen (vorher Link Freigabe im Drive sicherstellen)."""
    assets = mux_assets()
    angelegt = []
    # Frühere Versionen, die nur als Drive Datei bekannt sind (beim Anlegen gebündelt, seit 10.12.2026), gehen mit zu Mux
    liste = [(v.get("drive"), v.get("titel")) for v in projekt["videos"]]
    liste += [(x["drive"], f"{v.get('titel')} V{x.get('version') or ''}".strip()) for v in projekt["videos"]
              for x in v.get("versionen") or [] if x.get("drive") and not x.get("playback_id")]
    for did, titel in liste:
        v = {"titel": titel}
        if not did:
            continue
        a = assets.get(did)
        if a and a.get("status") in ("ready", "preparing"):
            if a["status"] == "preparing":
                angelegt.append(a["id"])
            continue
        try:
            if link_freigeben(did):
                print(f"  Drive Link freigegeben: {v.get('titel')}")
        except Exception as e:
            print(f"  Hinweis: Freigabe für {v.get('titel')} nicht geprüft ({str(e)[:120]})")
        neu = mux_neu(did, v.get('titel'))
        angelegt.append(neu["id"])
        print(f"  zu Mux: {v.get('titel')}", flush=True)
    if angelegt and warten:
        offen = mux_warten(angelegt, warten)
        if offen:
            print(f"  {len(offen)} Video(s) noch in Arbeit bei Mux, später `stageview bauen` (kommen dann von selbst dazu)")


# ---------------------------------------------------------------- Seiten bauen
def logo_symbol():
    def symbol(datei, sid, ausschnitt=None):
        svg = (SEITE / datei).read_text(encoding="utf-8")
        m = re.search(r'<svg[^>]*viewBox="([^"]+)"[^>]*>(.*)</svg>', svg, re.S)
        innen = m.group(2).replace('xlink:href="#', 'href="#').replace('fill="white"', 'fill="currentColor"')
        return f'<symbol id="{sid}" viewBox="{ausschnitt or m.group(1)}">{innen.strip()}</symbol>'
    # „Made by Stagecraft“: Ausschnitt auf die Schrift zugeschnitten (gemessen x 150 bis 543, y 15 bis 105)
    return ('<svg width="0" height="0" style="position:absolute" aria-hidden="true">'
            + symbol("stageview.svg", "stageview-logo") + symbol("made-by-stagecraft.svg", "madeby-logo", "150 15 393 90") + "</svg>")


def seite_bauen():
    s = (SEITE / "projekt.html").read_text(encoding="utf-8")
    s = s.replace("/*ICONS*/{}", (SEITE / "icons.json").read_text(encoding="utf-8").strip())
    s = s.replace("<!--LOGO-->", logo_symbol())
    version = hashlib.sha1(s.encode()).hexdigest()[:10]
    return s.replace("/*VERSION*/''", repr(version)), version


def benennung_bauen():
    """Blueprint für Editoren (seit 10.12.2026, Ole: „aus dem Blueprint eine Website bauen, damit ich es rausschicken kann“):
    videos.stagecraft.media/benennung, wie Versionen heißen müssen (Inhalt wie references/benennung.md)."""
    logo_v = hashlib.sha1((SEITE / LOGO_VORSCHAU).read_bytes()).hexdigest()[:8]
    kopf = kopf_html("Videos richtig benennen · StageView", "So erkennt StageView neue Versionen von selbst: gleicher Name, am Ende _V2.",
                     f"{BASIS_URL}/{LOGO_VORSCHAU}?v={logo_v}", f"{BASIS_URL}/benennung")
    s = (SEITE / "benennung.html").read_text(encoding="utf-8").replace("<!--KOPF-->", kopf).replace("<!--LOGO-->", logo_symbol())
    ziel = WEB / "benennung" / "index.html"
    if not ziel.exists() or ziel.read_text(encoding="utf-8") != s:
        schreiben(ziel, s)


def admin_bauen():
    """Admin Dashboard /admin (seit 14.11.2026): feste Seite ohne Daten, alles kommt nach dem Anmelden über /api/admin/."""
    s = (SEITE / "admin.html").read_text(encoding="utf-8")
    s = s.replace("/*ICONS*/{}", (SEITE / "icons.json").read_text(encoding="utf-8").strip()).replace("<!--LOGO-->", logo_symbol())
    s = s.replace("<!--ICON-->", icon_kopf())
    # Profilbilder für die Anmeldung wie beim Aufgaben Dashboard: von dessen Seite auf demselben Server (keine Kopie im Repo)
    bilder = {}
    for zugang, datei in (("tess", "ole.jpg"), ("alfred", "jonas.jpg"), ("caspar", "caspar.jpg"), ("niklas", "niklas.jpg")):
        try:
            bilder[zugang] = "data:image/jpeg;base64," + base64.b64encode((Path("/var/www/aufgaben/bilder") / datei).read_bytes()).decode()
        except OSError:
            pass  # ohne Bild zeigt der Kreis den Anfangsbuchstaben
    s = s.replace("/*BILDER*/{}", json.dumps(bilder))
    ziel = WEB / "admin" / "index.html"
    if not ziel.exists() or ziel.read_text(encoding="utf-8") != s:
        schreiben(ziel, s)


def vorschaubild(v):
    """Linkvorschau im Format des Videos: Querformat 1200 breit, Hochformat 1280 hoch. (url, breite, höhe)"""
    t = min(2, (v.get("dauer") or 4) / 2)
    ar = v.get("seitenverhaeltnis") or 0.5625
    b = 1200 if ar >= 1 else round(1280 * ar)
    return f"https://image.mux.com/{v['playback_id']}/thumbnail.jpg?width={b}&time={t:g}", b, round(b / ar)


def kopf_html(titel, beschreibung, bild, url, breite=1200, hoehe=630):
    e = lambda s: html.escape(str(s), quote=True)
    return "\n".join([
        f"<title>{e(titel)}</title>", f'<meta name="description" content="{e(beschreibung)}">',
        '<meta property="og:site_name" content="StageView">', '<meta property="og:type" content="website">',
        f'<meta property="og:title" content="{e(titel)}">', f'<meta property="og:description" content="{e(beschreibung)}">',
        f'<meta property="og:url" content="{e(url)}">', f'<meta property="og:image" content="{e(bild)}">',
        f'<meta property="og:image:width" content="{breite}">', f'<meta property="og:image:height" content="{hoehe}">',
        f'<meta property="og:image:alt" content="{e(titel)}">', '<meta name="twitter:card" content="summary_large_image">',
        f'<meta name="twitter:title" content="{e(titel)}">', f'<meta name="twitter:description" content="{e(beschreibung)}">',
        f'<meta name="twitter:image" content="{e(bild)}">', '<meta name="theme-color" content="#121211">', icon_kopf(),
    ])


def seitenverhaeltnis(text):
    try:
        b, h = (float(x) for x in text.split(":"))
        return round(b / h, 4)
    except Exception:
        return 0.5625


# Übliche Bildraten: Mux meldet manchmal krumme Werte (29,98 statt 29,97), die auf die Norm gerundet werden
FPS_NORM = (23.976, 24, 25, 29.97, 30, 47.952, 48, 50, 59.94, 60, 100, 119.88, 120)


def bildrate(asset):
    """Bildrate eines Mux Assets (seit 23.11.2026 für bildgenaue Kommentare und Marker), auf die Norm gerundet. None, wenn unbekannt.
    Jedes Video hat seine eigene, ein Link darf 25, 30 und 60 Bilder gemischt enthalten."""
    werte = [asset.get("max_stored_frame_rate")] + [t.get("max_frame_rate") for t in asset.get("tracks") or [] if t.get("type") == "video"]
    for w in werte:
        try:
            f = float(w)
        except (TypeError, ValueError):
            continue
        if 1 <= f <= 240:
            norm = min(FPS_NORM, key=lambda s: abs(s - f))
            return norm if abs(norm - f) < 0.3 else round(f, 3)
    return None


def video_reihe(projekt):
    """(gruppen, [(index, video)]) in der Reihenfolge der Seite. Kategorien (seit 17.11.2026): Reihenfolge aus „gruppen“ im Projekt, sonst
    wie sie zuerst vorkommen. Videos ohne Kategorie kommen zuerst, dann jede Kategorie für sich, darin nach Posting Datum und Reihenfolge
    im Projekt."""
    gruppen = [g for g in projekt.get("gruppen") or [] if g]
    for v in projekt["videos"]:
        if v.get("gruppe") and v["gruppe"] not in gruppen:
            gruppen.append(v["gruppe"])
    rang = lambda v: gruppen.index(v["gruppe"]) + 1 if v.get("gruppe") in gruppen else 0
    return gruppen, sorted(enumerate(projekt["videos"]), key=lambda iv: (rang(iv[1]), iv[1].get("posting") or "9999", iv[0]))


def termine_eintragen(schluessel, projekt):
    """Nur die Posting Daten in der fertigen projekt.json nachziehen, samt Reihenfolge (seit 15.12.2026, Ole: Verschieben im Kalender
    „noch schneller“). Ein ganzer Bau fragt vorher alle Videos bei Mux ab, das sind rund 7 Sekunden für ein Datum. True, wenn es gereicht
    hat. False heißt: ganz bauen (Seite noch nie oder mit einer älteren Fassung gebaut, unbekanntes Video, zwei gleiche Titel, deren
    Adressen von der Reihenfolge abhängen)."""
    pfad = WEB / code_fuer(schluessel, False) / "projekt.json"
    pj = lesen_json(pfad, None)
    if not pj or pj.get("seite") != seite_bauen()[1]:
        return False
    reihe = {(v.get("drive") or v.get("id") or v.get("playback_id")): (platz, v) for platz, (_, v) in enumerate(video_reihe(projekt)[1])}
    if any(e.get("id") not in reihe for e in pj["videos"]):
        return False
    slugs = [v.get("slug") or slug(v.get("titel")) or "video" for _, v in reihe.values()]
    if len(set(slugs)) < len(slugs):
        return False
    for e in pj["videos"]:
        v = reihe[e["id"]][1]
        e["posting"] = v.get("posting")
        e.pop("posting_geplant", None)
        if v.get("posting_metricool") and v.get("posting"):
            e["posting_geplant"] = True
    pj["videos"].sort(key=lambda e: reihe[e["id"]][0])
    pj["stand"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
    schreiben_json(pfad, pj)
    return True


def projekt_bauen(schluessel, projekt, assets, seite, version, stand):
    """Schreibt /var/www/videos/<code>/: projekt.json, index.html (Projekt) und <nr>/index.html pro Video."""
    code = code_fuer(schluessel)
    nummern = lesen_json(DATEN / "nummern.json", {})
    feste = nummern.setdefault(code, {})
    eintraege, vergeben, fehlt = [], set(), []
    gruppen, reihe = video_reihe(projekt)
    groessen_neu = False
    for _, v in reihe:
        if v.get("drive"):
            a = assets.get(v["drive"])
            if not a or a.get("status") != "ready":  # neue Datei (neue Fassung) noch bei Mux: bis dahin die bisherige
                a = next((assets[x] for x in reversed(v.get("vorher") or []) if (assets.get(x) or {}).get("status") == "ready"), a)
            if not a or a.get("status") != "ready":
                fehlt.append(v.get("titel") or v["drive"])
                continue
            pid = next((p["id"] for p in a.get("playback_ids", []) if p.get("policy") == "public"), None)
            if not pid:
                fehlt.append(v.get("titel"))
                continue
            if not v.get("groesse"):
                try:
                    v["groesse"] = int(drive_datei(v["drive"]).get("size") or 0) or None
                    groessen_neu = True
                except Exception:
                    pass
            schl = v["drive"]
            # Version und zuletzt aktualisiert (seit 10.12.2026, Galerie Liste): Nummer aus dem Dateinamen („Reel.v2“), sonst eins mehr
            # als die davor; aktualisiert = wann die laufende Version zu Mux kam. Frühere Versionen (versionen) sind auf der Seite wählbar
            try:
                akt = datetime.fromtimestamp(int(a.get("created_at")), timezone.utc).isoformat(timespec="seconds")
            except (TypeError, ValueError):
                akt = None
            for x in v.get("versionen") or []:  # Größe für den Download Knopf, einmal nachgeschlagen und gemerkt (seit 10.12.2026)
                if x.get("drive") and x.get("groesse") is None:
                    try:
                        x["groesse"] = int(drive_datei(x["drive"]).get("size") or 0) or None
                        groessen_neu = True
                    except (Exception, SystemExit):  # Datei im Drive gelöscht: dann eben ohne MB, nie das Bauen anhalten
                        x["groesse"] = 0
                        groessen_neu = True
            kette, nr_jetzt = versionen_kette(v)
            frueher = []
            for x in kette:
                xa, xpid = None, x.get("playback_id")
                if not xpid and x.get("drive"):
                    xa = assets.get(x["drive"])
                    if not xa or xa.get("status") != "ready":
                        continue  # noch bei Mux oder (vor dem 10.12.2026 aufgeräumt) nicht mehr da
                    xpid = next((q["id"] for q in xa.get("playback_ids", []) if q.get("policy") == "public"), None)
                if not xpid:
                    continue
                try:
                    x_am = x.get("am") or datetime.fromtimestamp(int(xa.get("created_at")), timezone.utc).isoformat(timespec="seconds")
                except (TypeError, ValueError, AttributeError):
                    x_am = None
                frueher.append({"version": x["nr"], "playback_id": xpid, "dauer": round(x.get("dauer") or (xa or {}).get("duration") or 0, 1),
                                "seitenverhaeltnis": seitenverhaeltnis(x.get("aspect_ratio") or (xa or {}).get("aspect_ratio") or "9:16"),
                                **({"aktualisiert": x_am} if x_am else {}),
                                **({"download": DRIVE_DL.format(x["drive"])} if x.get("drive") else {}),
                                **({"groesse": x["groesse"]} if x.get("drive") and x.get("groesse") else {})})
            gezeigt = next((f for f in frueher if f["playback_id"] == pid), None)
            if gezeigt:  # die neue Version ist noch bei Mux in Arbeit: bis dahin läuft die bisherige, mit ihrer Nummer
                nr_jetzt = gezeigt["version"]
                frueher = [f for f in frueher if f["version"] < nr_jetzt]
            daten = {"version": nr_jetzt, **({"versionen": frueher} if frueher else {}), **({"aktualisiert": akt} if akt else {}),
                     "playback_id": pid, "dauer": round(a.get("duration") or 0, 1), "fps": bildrate(a),
                     "seitenverhaeltnis": seitenverhaeltnis(a.get("aspect_ratio", "9:16")), "groesse": v.get("groesse"),
                     "download": DRIVE_DL.format(v["drive"]), "drive": f"https://drive.google.com/file/d/{v['drive']}/view"}
        elif v.get("platzhalter"):  # Platzhalter eines Pipeline Links (seit 10.12.2026): eigene id, kein Video, kein Download
            schl = v["id"]
            daten = {"platzhalter": True}
        else:  # feste Videos ohne Drive (z.B. öffentliche Mux Beispielvideos auf Vorschau Seiten), eigene id hält Kommentare fest
            schl = v.get("id") or v["playback_id"]
            daten = {k: v.get(k) for k in ("playback_id", "dauer", "seitenverhaeltnis", "groesse", "download", "drive")}
        if schl not in feste:
            feste[schl] = max(feste.values(), default=0) + 1
        s, n = v.get("slug") or slug(v.get("titel")) or "video", 2
        while s in vergeben:
            s, n = f"{slug(v.get('titel'))}-{n}", n + 1
        vergeben.add(s)
        eintraege.append({"id": schl, "nr": feste[schl], "slug": s, "titel": v.get("titel") or "Video",
                          "format": v.get("format", ""), "posting": v.get("posting"), **daten,
                          **({"posting_geplant": True} if v.get("posting_metricool") and v.get("posting") else {}),
                          **({"gruppe": v["gruppe"]} if v.get("gruppe") else {})})
    schreiben_json(DATEN / "nummern.json", nummern)
    if groessen_neu:
        schreiben_json(projekt_datei(schluessel), projekt)
    pj = {"stand": stand, "titel": projekt["titel"], "kunde": projekt.get("kunde", ""), "firma": projekt.get("firma", ""),
          "dreh": projekt.get("dreh"), "art": projekt.get("art") if projekt.get("art") in ("pipeline", "kalender") else "galerie",
          "videos": eintraege, "seite": version}
    if projekt.get("hinweis"):
        pj["hinweis"] = projekt["hinweis"]
    if projekt.get("kalender") is True or ist_kalenderlink(projekt):  # Content Kalender (StageBoard), seit 14.12.2026 nur, wenn an
        pj["kalender"] = True
    benutzt = [g for g in gruppen if any(e.get("gruppe") == g for e in eintraege)]
    if benutzt:
        pj["gruppen"] = benutzt
    if projekt.get("darstellung") == "youtube":
        pj["darstellung"] = "youtube"
    ordner = WEB / code
    schreiben_json(ordner / "projekt.json", pj)
    wer = " · ".join(x for x in (pj["kunde"], pj["firma"]) if x)
    logo_v = hashlib.sha1((SEITE / LOGO_VORSCHAU).read_bytes()).hexdigest()[:8]
    logo_bild = (f"{BASIS_URL}/{LOGO_VORSCHAU}?v={logo_v}", 1200, 630)
    bild = vorschaubild(eintraege[0]) if len(eintraege) == 1 and eintraege[0].get("playback_id") else logo_bild
    anzahl = "" if ist_kalenderlink(projekt) else "1 Video" if len(eintraege) == 1 else f"{len(eintraege)} Videos"
    kal = ist_kalenderlink(projekt)
    kopf_teil = kopf_html(pj["titel"], " · ".join(x for x in (wer, anzahl) if x), bild[0], kalender_url(code) if kal else f"{BASIS_URL}/{code}", *bild[1:])
    if kal:  # die Seite lädt den Kalender so schon vor projekt.json
        kopf_teil += '\n<meta name="sv-art" content="kalender">'
    if kal:  # nginx liefert /kalender/<code> aus dieser Datei (nur Kalenderlinks haben sie), alles darunter geht ans StageBoard.
        # Keine index.html: die alte Form /<code> ist seit 14.12.2026 aus (Ole: „deaktiviere den alten Link“), nginx antwortet dort 404
        # wie bei einem offline Link. projekt.json bleibt, die Seite lädt sie von dort
        schreiben(ordner / "kalenderlink.html", seite.replace("<!--KOPF-->", kopf_teil))
        (ordner / "index.html").unlink(missing_ok=True)
    else:
        schreiben(ordner / "index.html", seite.replace("<!--KOPF-->", kopf_teil))
    for alt in ordner.iterdir():
        if alt.is_dir() and alt.name.isdigit():
            shutil.rmtree(alt)
    for v in eintraege:
        url, b, h = vorschaubild(v) if v.get("playback_id") else logo_bild
        k = kopf_html(f"{v['titel']} · {pj['titel']}", " · ".join(x for x in (wer, dauer_text(v.get("dauer"))) if x),
                      url, f"{BASIS_URL}/{code}/{v['nr']}", b, h)
        schreiben(ordner / str(v["nr"]) / "index.html", seite.replace("<!--KOPF-->", k))
    return code, len(eintraege), fehlt


def bauen(nur=None, assets=None):
    """Alle Projekte (oder nur eins) neu bauen. Gibt {schluessel: (code, anzahl, fehlt)} zurück."""
    seite, version = seite_bauen()
    assets = assets if assets is not None else mux_assets()
    stand = datetime.now(timezone.utc).isoformat(timespec="seconds")
    for datei in ("logo.svg", LOGO_VORSCHAU) + ICON_DATEIEN:
        quelle = (SEITE / datei).read_bytes()
        ziel = WEB / datei
        if not ziel.exists() or ziel.read_bytes() != quelle:
            schreiben(ziel, quelle)
    for f in sorted((SEITE / "schrift").glob("*.woff2")):  # Inter für den Glas Look (seit 10.12.2026), nginx liefert /schrift/*.woff2
        ziel = WEB / "schrift" / f.name
        if not ziel.exists() or ziel.read_bytes() != f.read_bytes():
            schreiben(ziel, f.read_bytes())
    admin_bauen()
    benennung_bauen()
    app_links_schreiben()
    raus = {}
    for s, p in alle_projekte().items():
        if nur and s != nur:
            continue
        raus[s] = projekt_bauen(s, p, assets, seite, version, stand)
    return raus


def melden(ergebnis):
    for s, (code, n, fehlt) in ergebnis.items():
        print(f"  {s}: {n} {'Video' if n == 1 else 'Videos'} → {kalender_url(code) if (WEB / code / 'kalenderlink.html').exists() else f'{BASIS_URL}/{code}'}")
        if fehlt:
            print(f"    noch nicht bei Mux fertig: {', '.join(fehlt)}")


# ---------------------------------------------------------------- Kommentare (als Team, Abzeichen Stagecraft)
def api(code, pfad="", methode="GET", daten=None):
    team = env_datei(HAUS / "videos-api.env").get("VIDEOS_TEAM_KEY", "")
    if not team:
        fehler("Team Schlüssel fehlt (~/.hermes/videos-api.env)")
    autor = "stageview-" + hashlib.sha1(("stageview" + team).encode()).hexdigest()[:24]
    req = urllib.request.Request(f"{API}/{code}/{pfad}", method=methode, data=json.dumps(daten).encode() if daten is not None else None,
                                 headers={"Content-Type": "application/json", "X-Team": team, "X-Autor": autor})
    try:
        return json.load(urllib.request.urlopen(req, timeout=20))
    except urllib.error.HTTPError as e:
        fehler(f"Kommentar Dienst: {e.code} {e.read().decode()[:200]}")


def projekt_json(code):
    return lesen_json(WEB / code / "projekt.json", None) or fehler(f"keine Seite für {code}")


STATUS = {"unbearbeitet": "Unbearbeitet", "bearbeitung": "In Bearbeitung", "freigabe": "Zur Freigabe", "online": "Online"}
STATUS_ALT = {"zur-freigabe": "freigabe", "freigegeben": "freigabe", "aenderung": "bearbeitung"}


def status_von(d, v):
    """Status eines Videos aus der Antwort des Kommentar Dienstes (rechnet alte Werte um, Platzhalter ohne Eintrag: unbearbeitet)."""
    w = ((d.get("status") or {}).get(v["id"]) or {}).get("wert")
    w = STATUS_ALT.get(w, w)
    return w if w in STATUS else ("unbearbeitet" if v.get("platzhalter") else "freigabe")


# ---------------------------------------------------------------- Karten für die TESS App (seit 16.11.2026)
# Ole: eigene Karten für StageView Anfragen bei TESS und Alfred. Mit --karte gibt stageview den fertigen ```karte Block aus,
# der Agent übernimmt ihn unverändert. So stimmen Vorschaubilder, Zahlen und Links immer (Aussehen: TESS_APP StageViewCards.swift)
def karte_ausgeben(daten) -> str:
    """Kartenblock für die TESS App (12.12.2026, Ole: „Custom UI Elemente … brauchen extrem lange, um gebaut zu werden“).
    Große Karten (ab 400 Zeichen) liegen unter ~/.hermes/data/karten, ausgegeben wird nur die Kennung: der Agent schreibt den
    Block sonst Zeichen für Zeichen ab (39 Videos: 56 s), die Brücke der TESS App setzt die ganze Karte wieder ein. Darüber steht
    der Inhalt zum Lesen, damit der Agent weiß, was drin ist."""
    text = json.dumps(daten, ensure_ascii=False, separators=(",", ":"))
    if len(text) >= 400:
        try:
            ordner = Path.home() / ".hermes" / "data" / "karten"
            ordner.mkdir(parents=True, exist_ok=True)
            kennung = "k" + hashlib.sha256(text.encode()).hexdigest()[:12]
            (ordner / f"{kennung}.json").write_text(text)
            return ("Inhalt der Karte, nur zum Lesen: " + text + "\nIn die Antwort gehört nur dieser kurze Kartenblock, genau so:\n"
                    "```karte\n" + json.dumps({"ref": kennung}) + "\n```")
        except OSError:
            pass
    return "```karte\n" + text + "\n```"


def karte_drucken(daten):
    print(karte_ausgeben(daten))


def mux_bild(v, breite, hoehe):
    if not v.get("playback_id"):  # Platzhalter: StageView Vorschaubild
        return f"{BASIS_URL}/{LOGO_VORSCHAU}"
    t = min(2, float(v.get("dauer") or 4) / 2)
    return f"https://image.mux.com/{v['playback_id']}/thumbnail.jpg?width={breite}&height={hoehe}&fit_mode=smartcrop&time={t:g}"


def kurzdatum(iso):
    return f"{iso[8:10]}.{iso[5:7]}." if iso and len(iso) >= 10 else ""


def ist_hoch(v):
    return float(v.get("seitenverhaeltnis") or 1.7778) < 1


def stand_von(code):
    """Freigabe und Kommentare eines Links, leer, wenn der Kommentar Dienst gerade nicht antwortet."""
    try:
        return api(code)
    except SystemExit:
        return {"kommentare": [], "status": {}}


# Höchstens so viele Videos in der Karte (12.12.2026): der Agent schreibt den Kartenblock Zeichen für Zeichen ab, bei 39 Videos
# (13.000 Zeichen) brauchte TESS Schnell 56 s und die App zeigte so lange nur das erste Wort. Alles Weitere öffnet der Link.
KARTE_VIDEOS = 8


def link_karte(p, code, mit_videos):
    """Eintrag für die stageview Karte und, falls gewünscht, die Videos darunter."""
    vids = lesen_json(WEB / code / "projekt.json", {}).get("videos", []) if code else []
    d = stand_von(code) if code else {"kommentare": [], "status": {}}
    offen = {}
    for k in d.get("kommentare") or []:
        if not k.get("antwort_auf") and not k.get("erledigt"):
            offen[k["video"]] = offen.get(k["video"], 0) + 1
    werte = [status_von(d, v) for v in vids]
    hoch = sum(ist_hoch(v) for v in vids) * 2 > len(vids)
    bilder = [mux_bild(v, 180, 320) for v in vids[:4]] if hoch and len(vids) > 1 else [mux_bild(vids[0], 640, 360)] if vids else []
    eintrag = {"titel": p.get("titel") or "", "kunde": p.get("kunde") or "", "link": link_url(code, p), "bilder": bilder,
               "format": "hoch" if hoch else "quer", "videos": len(vids), "freigegeben": werte.count("online"),
               "aenderung": werte.count("bearbeitung"), "offen": sum(offen.values()), "datum": kurzdatum(p.get("angelegt")),
               # seit 12.12.2026 (TESS App ab Version 36): Art und die vier Stufen, freigegeben/aenderung bleiben für ältere Apps
               "linkart": "pipeline" if p.get("art") == "pipeline" else "galerie",
               "stufen": {k: werte.count(k) for k in STATUS}}
    videos = [{"nr": v["nr"], "titel": v["titel"], "link": f"{BASIS_URL}/{code}/{v['nr']}",
               "bild": mux_bild(v, 90, 160) if ist_hoch(v) else mux_bild(v, 160, 90), "format": "hoch" if ist_hoch(v) else "quer",
               "status": w, "offen": offen.get(v["id"], 0),
               **({"platzhalter": True} if v.get("platzhalter") else {}), **({"posting": v["posting"]} if v.get("posting") else {})}
              for v, w in zip(vids, werte)][:KARTE_VIDEOS] if mit_videos and len(vids) > 1 else []
    if len(videos) < len(vids) and videos:
        eintrag["weitere"] = len(vids) - len(videos)
    return eintrag, videos


def kommentar_karte(eintraege, video, link, als="", neu=False, vorschau=False):
    karte = {"art": "kommentare", "video": video, "link": link, "eintraege": eintraege}
    if als:
        karte["zusatz"] = f"als {als}"
    if neu:
        karte["neu"] = True
    if vorschau:
        karte["vorschau"] = True
    return karte


def notiz(zeit, text, name, link, video=""):
    e = {"zeit": dauer_text(zeit) if zeit is not None else "", "text": text, "name": name,
         "link": link + (f"?t={int(zeit)}" if zeit is not None else "")}
    if video:
        e["video"] = video
    return e


def zeit_lesen(text, dauer=None):
    """Stelle im Video: 1:08, 68, 68,5 oder 1:02:03 → Sekunden. Leer, null oder "-" → None (Kommentar ohne Stelle)."""
    if text is None or str(text).strip().lower() in ("", "-", "null", "none", "ohne"):
        return None
    t = str(text).strip().replace(",", ".")
    if not re.fullmatch(r"\d+(:\d{1,2}){0,2}(\.\d+)?", t):
        fehler(f"Zeit {text!r}: bitte als 1:08 oder 68 angeben")
    z = 0.0
    for teil in t.split(":"):
        z = z * 60 + float(teil)
    if dauer and z > float(dauer) + 0.5:
        fehler(f"{text} liegt hinter dem Ende des Videos ({dauer_text(float(dauer))})")
    return z


def video_aus(projekt, nr=None):
    """Projekt und Video aus Code, Schlüssel oder Link. Ohne nr gilt die Nummer aus dem Link (…/xyz789/3)."""
    if nr is None and "stagecraft.media" in projekt:
        teile = [x for x in projekt.split("stagecraft.media", 1)[1].split("?")[0].split("/") if x]
        nr = teile[1] if len(teile) > 1 else None
    code = code_fuer(schluessel_fuer(projekt), False) or fehler(f"{projekt} hat noch keinen Link")
    pj = projekt_json(code)
    if nr is None and len(pj["videos"]) == 1:
        nr = pj["videos"][0]["nr"]
    v = next((x for x in pj["videos"] if str(x["nr"]) == str(nr)), None)
    if not v:
        fehler(f"Welches Video? Nummer angeben, im Projekt sind: {', '.join(str(x['nr']) + ' ' + x['titel'] for x in pj['videos'])}")
    return code, pj, v


# ---------------------------------------------------------------- Kontext für Feedback (seit 16.11.2026)
# Ole: TESS und Alfred sollen Feedback aus dem Team (z.B. Jonas schreibt seine Punkte als Nachricht) selbst an die richtigen
# Stellen im Video setzen, so wie Claude es am 16.11. beim Vlog KW47 gemacht hat. `stageview kontext` liefert dafür alles, was man
# ohne das Video anzusehen braucht: Transkript mit Zeiten (Mux Spracherkennung, ohne Aufpreis), Schnitte, Lautheit pro Abschnitt
# und Bildbögen mit der Zeit in jedem Bild. Das Video wird nie gespeichert, ffmpeg liest die kleinste Stufe direkt von Mux.
KONTEXT = DATEN / "kontext"
SCHRIFT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"


def asset_fuer(v):
    """Das Mux Asset, das die Seite gerade abspielt (über die Playback ID im projekt.json)."""
    seite = 1
    while True:
        daten = mux(f"/video/v1/assets?limit=100&page={seite}")["data"]
        for a in daten:
            if any(p.get("id") == v.get("playback_id") for p in a.get("playback_ids") or []):
                return mux(f"/video/v1/assets/{a['id']}")["data"]
        if len(daten) < 100:
            break
        seite += 1
    fehler("Video nicht bei Mux gefunden (läuft es auf der Seite? sonst erst `stageview bauen`)")


def vtt_zeit(s):
    z = 0.0
    for teil in s.strip().split(":"):
        z = z * 60 + float(teil)
    return z


def vtt_lesen(text):
    stuecke = []
    for block in re.split(r"\n\s*\n", text.replace("\r", "")):
        zeilen = block.strip().split("\n")
        for i, z in enumerate(zeilen):
            m = re.match(r"([\d:.]+)\s*-->\s*([\d:.]+)", z)
            if m:
                inhalt = html.unescape(re.sub(r"<[^>]+>", "", " ".join(zeilen[i + 1:]))).strip()
                if inhalt:
                    stuecke.append({"von": round(vtt_zeit(m.group(1)), 2), "bis": round(vtt_zeit(m.group(2)), 2), "text": inhalt})
                break
    return stuecke


def woerter_kleben(stuecke):
    """Mux bricht seine Zeilen hart nach etwa 80 Zeichen um, auch mitten im Wort ("reing" | "egangen"). Ein Wort wird wieder
    zusammengesetzt, wenn die Zeile davor voll war und beide Teile sonst nirgends im Transkript als eigenes Wort vorkommen."""
    def wort(w):
        return re.sub(r"\W", "", w).casefold()
    zahl = {}
    for s in stuecke:
        for w in s["text"].split():
            zahl[wort(w)] = zahl.get(wort(w), 0) + 1
    stuecke = [dict(s) for s in stuecke]
    for a, b in zip(stuecke, stuecke[1:]):
        wa, wb = a["text"].split(), b["text"].split()
        if len(a["text"]) < 70 or not wa or not wb or not wa[-1][-1].isalpha() or not wb[0][0].islower():
            continue
        if zahl.get(wort(wa[-1])) == 1 and zahl.get(wort(wb[0])) == 1:
            a["text"], b["text"] = " ".join(wa[:-1] + [wa[-1] + wb[0]]), " ".join(wb[1:])
    return [s for s in stuecke if s["text"]]


def saetze(stuecke):
    """Mux liefert kurze Untertitel Stücke. Für den Kontext zu Sätzen zusammengefasst: Satzende, Pause über 1,5 s oder spätestens nach 15 s."""
    aus, cur = [], None
    for s in woerter_kleben(stuecke):
        if cur and (s["von"] - cur["bis"] > 1.5 or cur["bis"] - cur["von"] > 15):
            aus.append(cur)
            cur = None
        if cur is None:
            cur = dict(s)
        else:
            cur["bis"], cur["text"] = s["bis"], cur["text"] + " " + s["text"]
        if re.search(r"[.!?…][\"'»«“”)]*$", cur["text"]):
            aus.append(cur)
            cur = None
    if cur:
        aus.append(cur)
    return aus


def transkript_datei(v):
    return DATEN / "transkripte" / f"{v['id']}.json"


def transkript_anfragen(v, sprache):
    """Startet bei Mux die Spracherkennung für die Tonspur (falls noch keine läuft). Gibt (Asset, Textspur) zurück."""
    asset = asset_fuer(v)
    spuren = asset.get("tracks") or []
    t = next((x for x in spuren if x.get("type") == "text" and x.get("text_source") == "generated_vod"
              and x.get("language_code") == sprache and x.get("status") != "errored"), None)
    if not t:
        audio = next((x for x in spuren if x.get("type") == "audio"), None) or fehler("Das Video hat keine Tonspur")
        t = mux(f"/video/v1/assets/{asset['id']}/tracks/{audio['id']}/generate-subtitles", "POST",
                {"generated_subtitles": [{"language_code": sprache, "name": "StageView Transkript", "passthrough": "stageview-transkript"}]})["data"][0]
        print("  Mux schreibt das Transkript (Spracherkennung, ohne Aufpreis) …", flush=True)
    return asset, t


def transkript_abholen(v, asset, t, sprache, bis_wann):
    """Wartet bis bis_wann auf die Spracherkennung, speichert das Transkript bei uns und nimmt die Spur bei Mux wieder weg.
    None, wenn Mux noch nicht fertig ist (dann einfach gleich noch einmal aufrufen, die Spur läuft weiter)."""
    while t.get("status") != "ready":
        if t.get("status") == "errored":
            fehler(f"Mux konnte kein Transkript erstellen ({t.get('errors') or t.get('status')})")
        if time.time() > bis_wann:
            return None
        time.sleep(6)
        t = next((x for x in mux(f"/video/v1/assets/{asset['id']}")["data"].get("tracks") or [] if x.get("id") == t["id"]), None) \
            or fehler("Die Transkript Spur ist bei Mux verschwunden, bitte noch einmal")
    pid = asset["playback_ids"][0]["id"]
    vtt = urllib.request.urlopen(f"https://stream.mux.com/{pid}/text/{t['id']}.vtt", timeout=30).read().decode("utf-8")
    daten = {"video": v["id"], "titel": v.get("titel"), "sprache": sprache, "quelle": "Mux Spracherkennung",
             "erstellt": datetime.now(timezone.utc).isoformat(timespec="seconds"), "stuecke": vtt_lesen(vtt)}
    schreiben_json(transkript_datei(v), daten)
    # Spur bei Mux wieder entfernen: sonst bietet der iPhone Player im Vollbild den Kunden plötzlich Untertitel an.
    # Das Transkript liegt jetzt bei uns, die Seite bleibt, wie sie ist
    try:
        mux(f"/video/v1/assets/{asset['id']}/tracks/{t['id']}", "DELETE")
    except SystemExit:
        print("  Hinweis: Transkript Spur bei Mux nicht entfernt, beim nächsten `stageview transkript` noch einmal", flush=True)
    return daten


def transkript_holen(v, sprache="de", warten=150, neu=False):
    alt = lesen_json(transkript_datei(v), None)
    if alt and not neu and alt.get("sprache") == sprache:
        return alt
    asset, t = transkript_anfragen(v, sprache)
    return transkript_abholen(v, asset, t, sprache, time.time() + warten)


def metadaten_lesen(pfad, schluessel):
    """Ausgabe von ffmpeg metadata=print / ametadata=print: (Zeit, Wert) pro Bild bzw. Messung."""
    werte, t = [], None
    try:
        zeilen = Path(pfad).read_text().splitlines()
    except FileNotFoundError:
        return werte
    for z in zeilen:
        if z.startswith("frame:"):
            m = re.search(r"pts_time:(-?[\d.]+)", z)
            t = float(m.group(1)) if m else None
        elif z.startswith(schluessel + "=") and t is not None:
            werte.append((round(t, 2), round(float(z.split("=", 1)[1]), 1)))
    return werte


def video_analyse(v, ordner, abstand):
    """Ein ffmpeg Durchlauf über die kleinste Stufe direkt von Mux (das Video wird nicht gespeichert, 9 Minuten Video etwa 35 s):
    Schnitte (Szenenwechsel), Lautheit nach EBU R128 (Momentanwert alle 0,1 s) und Bildbögen mit der Zeit in jedem Bild."""
    ordner.mkdir(parents=True, exist_ok=True)
    for alt in list(ordner.glob("bogen-*.jpg")) + [ordner / "schnitte.txt", ordner / "lautheit.txt"]:
        alt.unlink(missing_ok=True)
    ar = float(v.get("seitenverhaeltnis") or 16 / 9)
    if ar >= 1:
        w, h, spalten, reihen = 384, int(round(384 / ar / 2) * 2), 5, 6
    else:
        w, h, spalten, reihen = int(round(320 * ar / 2) * 2), 320, 8, 3
    (ordner / "zeit.txt").write_text("%{eif:trunc(t/60):d}:%{eif:mod(t,60):d:2}")
    fc = (f"[0:v:0]split=2[a][b];[a]select=gt(scene\\,0.3),metadata=print:file=schnitte.txt,nullsink;"
          f"[b]fps=1/{abstand},scale={w}:{h}:force_original_aspect_ratio=decrease,pad={w}:{h}:(ow-iw)/2:(oh-ih)/2:color=0x191918,"
          f"drawtext=fontfile={SCHRIFT}:textfile=zeit.txt:x=8:y=8:fontsize=20:fontcolor=white:box=1:boxcolor=black@0.6:boxborderw=5,"
          f"tile={spalten}x{reihen}:padding=4:color=0x191918[bild];"
          f"[0:a:0]ebur128=metadata=1,ametadata=print:key=lavfi.r128.M:file=lautheit.txt,anullsink")
    quelle = f"https://stream.mux.com/{v['playback_id']}.m3u8?max_resolution=270p"
    befehl = ["nice", "-n", "10", "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y", "-threads", "2",
              "-i", quelle, "-filter_complex", fc, "-map", "[bild]", "-fps_mode", "passthrough", "bogen-%d.jpg"]
    try:
        r = subprocess.run(befehl, cwd=ordner, capture_output=True, text=True, timeout=900)
    except subprocess.TimeoutExpired:
        fehler("ffmpeg hat zu lange gebraucht (über 15 Minuten)")
    if r.returncode != 0 and "ebur128" in fc and "a:0" in r.stderr:
        # Video ohne Ton: noch einmal ohne Lautheit
        befehl[befehl.index("-filter_complex") + 1] = fc.split(";[0:a:0]")[0]
        r = subprocess.run(befehl, cwd=ordner, capture_output=True, text=True, timeout=900)
    if r.returncode != 0:
        fehler(f"ffmpeg: {r.stderr.strip()[-400:]}")
    schnitte = [t for t, _ in metadaten_lesen(ordner / "schnitte.txt", "lavfi.scene_score")]
    lautheit = metadaten_lesen(ordner / "lautheit.txt", "lavfi.r128.M")
    pro_bogen = spalten * reihen
    dauer = float(v.get("dauer") or (lautheit[-1][0] if lautheit else 0))
    bilder = int(dauer // abstand) + 1
    boegen = []
    for i in range(1, len(list(ordner.glob("bogen-*.jpg"))) + 1):
        erstes, letztes = (i - 1) * pro_bogen, min(i * pro_bogen, bilder) - 1
        boegen.append({"datei": f"bogen-{i}.jpg", "von": erstes * abstand, "bis": letztes * abstand})
    for weg in ("schnitte.txt", "lautheit.txt", "zeit.txt"):
        (ordner / weg).unlink(missing_ok=True)
    ana = {"playback_id": v["playback_id"], "dauer": dauer, "abstand": abstand, "boegen": boegen, "schnitte": schnitte,
           "lautheit": lautheit, "erstellt": datetime.now(timezone.utc).isoformat(timespec="seconds")}
    schreiben_json(ordner / "analyse.json", ana)
    return ana


def analyse_holen(code, v, abstand=None, neu=False):
    ordner = KONTEXT / f"{code}-{v['nr']}"
    alt = lesen_json(ordner / "analyse.json", None)
    if alt and not neu and alt.get("playback_id") == v["playback_id"] and (not abstand or alt.get("abstand") == abstand):
        return ordner, alt
    if not abstand:
        abstand = max(1, min(30, math.ceil(float(v.get("dauer") or 60) / 150)))
    print(f"  schaue das Video durch (Schnitte, Lautheit, ein Bild alle {abstand} s) …", flush=True)
    return ordner, video_analyse(v, ordner, abstand)


def lufs(werte, von=0.0, bis=None):
    """Integrierte Lautheit nach EBU R128 über einen Bereich: Momentanwerte (400 ms, alle 100 ms) mit absolutem (−70) und
    relativem Gate (−10 LU). Für das ganze Video derselbe Wert, den ffmpeg als Integrated misst."""
    e = [10 ** (m / 10) for t, m in werte if t >= von + 0.4 and (bis is None or t <= bis) and m > -70]
    if not e:
        return None
    grenze = 10 * math.log10(sum(e) / len(e)) - 10
    e = [x for x in e if 10 * math.log10(x) > grenze]
    return 10 * math.log10(sum(e) / len(e))


def lufs_text(wert):
    return "still" if wert is None else f"{wert:.1f} LUFS".replace(".", ",")


def abschnitte_aus(dauer, schnitte, min_laenge=6.0):
    """Abschnitte aus den Schnitten, sehr kurze Einstellungen (unter 6 s) gehören zum nächsten Abschnitt."""
    teile, von = [], 0.0
    for g in [t for t in schnitte if 0.5 < t < dauer - 0.5] + [dauer]:
        if g - von >= min_laenge or g == dauer:
            teile.append([von, g])
            von = g
    if len(teile) > 1 and teile[-1][1] - teile[-1][0] < min_laenge:
        rest = teile.pop()
        teile[-1][1] = rest[1]
    return teile or [[0.0, dauer]]


def kontext_text(code, v, ordner, ana, tr, kommentare):
    dauer = float(v.get("dauer") or ana["dauer"])
    werte, gesamt = ana["lautheit"], lufs(ana["lautheit"])
    stuecke = tr["stuecke"] if tr else []
    alle_saetze = saetze(stuecke)
    z = [f"# Kontext: {v['titel']} (Video {v['nr']}, {dauer_text(dauer)})",
         f"Link: {BASIS_URL}/{code}/{v['nr']}",
         f"Lautheit gesamt: {lufs_text(gesamt)} integriert (EBU R128). Für Social Media peilen wir meist -14 LUFS an",
         ("Transkript: Mux Spracherkennung, Namen, Fachwörter und Englisch können falsch geschrieben sein, Zeiten stimmen"
          if tr else "Transkript: Mux ist noch nicht fertig. In 1 bis 2 Minuten denselben Befehl noch einmal, der Rest ist dann sofort da"),
         f"Bildbögen: ein Bild alle {ana['abstand']} s, die Zeit steht oben links in jedem Bild. Mit dem Bild Werkzeug ansehen:"]
    z += [f"  {ordner}/{b['datei']}  ({dauer_text(b['von'])} bis {dauer_text(b['bis'])})" for b in ana["boegen"]]
    z += ["", "## Ablauf",
          "Abschnitte aus den Schnitten mit Lautheit, darunter das Gesprochene mit Startzeit. Schnitte = weitere harte Schnitte im Abschnitt"]
    for von, bis in abschnitte_aus(dauer, ana["schnitte"]):
        laenge = max(bis - von, 0.1)
        sprache = sum(max(0, min(s["bis"], bis) - max(s["von"], von)) for s in stuecke) / laenge
        wert = lufs(werte, von, bis)
        hinweis = ""
        if wert is not None and gesamt is not None:
            hinweis = " · deutlich leiser als der Rest" if wert < gesamt - 6 else " · deutlich lauter als der Rest" if wert > gesamt + 3 else ""
        innen = [t for t in ana["schnitte"] if von + 0.5 < t < bis - 0.5]
        art = "Sprache" if sprache >= 0.25 else "ohne Sprache (Musik, B Roll)" if tr else "Ton"
        z.append(f"\n{dauer_text(von)} bis {dauer_text(bis)} · {art} · {lufs_text(wert)}{hinweis}"
                 + (f" · Schnitte {' '.join(dauer_text(t) for t in innen)}" if innen else ""))
        z += [f"  {dauer_text(s['von'])}  {s['text']}" for s in alle_saetze if von <= s["von"] < bis]
    z += ["", "## Kommentare an diesem Video"]
    eigene = [k for k in kommentare if k["video"] == v["id"] and not k.get("antwort_auf")]
    z += [f"  [{k['id']}] {dauer_text(k['zeit']) if k.get('zeit') is not None else 'ohne Stelle'}  {k['name']}"
          f"{' (Stagecraft)' if k.get('rolle') == 'team' else ''}: {k['text']}{'  ✓ erledigt' if k.get('erledigt') else ''}" for k in eigene] or ["  noch keine"]
    return "\n".join(z) + "\n"


# ---------------------------------------------------------------- Befehle
def art_text(p):
    """Art des Links für TESS, Alfred und Claude (12.12.2026, Ole: „dass TESS und Alfred … alles einsehen“)."""
    if ist_kalenderlink(p):
        return "Kalenderlink (nur der Content Kalender des Kunden)"
    if p.get("art") != "pipeline":
        return "Galerie Link"
    if p.get("online_auto") is False:
        return "Pipeline Link · Online aus Metricool " + ("ruht" if p.get("online_ruht") else "aus")
    return "Pipeline Link · Online aus Metricool an"


def b_liste(a):
    """Alle Links, das neueste zuerst. --kunde Justus nur seine, --neueste 1 nur der letzte, --videos mit jedem Video Link und Drive Datei
    (16.11.2026, Ole: TESS und Alfred sollen auf „den neuesten Link“ oder „alle Links von Justus“ sofort antworten können)."""
    codes = lesen_json(DATEN / "codes.json", {})
    projekte = {s: p for s, p in alle_projekte().items() if not ist_kalenderlink(p)}  # Kalenderlinks: stageview kalenderlink
    if a.kunde:
        k = kunde_finden(a.kunde)
        projekte = {s: p for s, p in projekte.items() if gehoert_zu(p, {"id": k["ordner"], "name": k["name"]})}
        if not projekte:
            print(f"Für {k['name']} gibt es noch keinen StageView Link.")
            return
    reihe = sorted(projekte.items(), key=lambda sp: sp[1].get("angelegt") or "", reverse=True)[:a.neueste or None]
    if getattr(a, "karte", False):
        teile = [link_karte(p, codes.get(s, ""), a.videos and len(reihe) == 1) for s, p in reihe[:8]]
        karte = {"art": "stageview", "eintraege": [e for e, _ in teile]}
        if len(teile) == 1 and teile[0][1]:
            karte["videos"] = teile[0][1]
        if a.kunde and len(teile) > 1:
            karte["zusatz"] = reihe[0][1].get("kunde") or ""
        return karte_drucken(karte)
    for s, p in reihe:
        code = codes.get(s, "")
        datum = (p.get("angelegt") or "")[:10]
        datum = f", angelegt {datum[8:10]}.{datum[5:7]}.{datum[:4]}" if datum else ""
        print(f"{code or '------'}  {BASIS_URL}/{code}  {p.get('titel')} · {p.get('kunde')}  ({len(p.get('videos', []))} {'Video' if len(p.get('videos', [])) == 1 else 'Videos'}{datum}, {'Pipeline' if p.get('art') == 'pipeline' else 'Galerie'})  [{s}]")
        if a.videos and code:
            for v in lesen_json(WEB / code / "projekt.json", {}).get("videos", []):
                print(f"     {v['nr']:>3}  {BASIS_URL}/{code}/{v['nr']}  {v['titel']}" + (f"  [{v['gruppe']}]" if v.get("gruppe") else "")
                      + (f"  (Drive: {v['drive']})" if v.get("drive") else ""))


def b_zeigen(a):
    s = schluessel_fuer(a.projekt)
    p = lesen_json(projekt_datei(s), {})
    code = code_fuer(s, False)
    pj = lesen_json(WEB / code / "projekt.json", {}) if code else {}
    nr = {v["id"]: v["nr"] for v in pj.get("videos", [])}
    print(f"{p.get('titel')} · {p.get('kunde')} {('· ' + p['firma']) if p.get('firma') else ''}\nLink: {link_url(code, p)}\nSchlüssel: {s}\nArt: {art_text(p)}")
    for v in p.get("videos", []):
        k = v.get("drive") or v.get("id") or v.get("playback_id")
        art = "Platzhalter  " if v.get("platzhalter") else f"V{versionen_kette(v)[1]}  " if v.get("drive") else ""
        print(f"  {str(nr.get(k, '-')):>3}  {art}{v.get('titel')}  {('[' + v['gruppe'] + ']  ') if v.get('gruppe') else ''}{v.get('posting') or ''}  {'(noch nicht online)' if k not in nr else BASIS_URL + '/' + code + '/' + str(nr[k])}")


def projekt_anlegen(schluessel, kopfdaten, eintraege, warten):
    with Sperre():
        if projekt_datei(schluessel).exists():
            p = lesen_json(projekt_datei(schluessel), {})
            neu = videos_aufnehmen(p, eintraege)
            print(f"Projekt gibt es schon ({schluessel}), {neu} neue Videos dazu")
        else:
            p = {**{k: v for k, v in kopfdaten.items() if v not in (None, "")}, "videos": [],
                 "angelegt": datetime.now(timezone.utc).isoformat(timespec="seconds")}
            if p.get("art") == "pipeline" and kunde_einstellung(p.get("kunde_ordner")).get("kalender"):
                p["kalender"] = True  # Standard des Kunden (Admin, Zahnrad beim Kunden, seit 14.12.2026)
            videos_aufnehmen(p, eintraege)
            print(f"Neues Projekt {schluessel} mit {len(p['videos'])} Videos")
        schreiben_json(projekt_datei(schluessel), p)
        print(f"Link: {BASIS_URL}/{code_fuer(schluessel)} (Videos erscheinen, sobald Mux fertig ist)", flush=True)
    nach_mux(p, warten)
    with Sperre():
        melden(bauen(schluessel))


def eintraege_aus(args):
    eintraege = []
    for q in getattr(args, "quelle", None) or []:  # Ordner oder Video, stageview schaut selbst nach (für das Dashboard)
        f = drive_datei(drive_id(q))
        if ist_ordner(f):
            args.ordner = (args.ordner or []) + [f["id"]]
        elif ist_video(f):
            args.video = (args.video or []) + [f["id"]]
        else:
            fehler(f"„{f.get('name')}“ ist weder Ordner noch Video")
    # Kategorien aus Unterordnern (seit 17.11.2026, Ole: „den Unterordner übernehmen, wenn da Videos drin sind“): jeder Ordner
    # direkt unter dem gewählten wird eine Kategorie, alles darunter (EXPORT/Reels …) gehört mit hinein. Videos direkt im Ordner
    # bleiben ohne Kategorie. In jeder Kategorie Querformat (YouTube Video) zuerst, dann nach Ordner und Name
    nach_ordnern = getattr(args, "gruppen_aus_ordnern", False)
    for o in args.ordner or []:
        paare = drive_videos_pfad(drive_id(o), bool(args.unterordner or nach_ordnern))
        namen = [f["name"] for f, _ in paare]
        for f, pfad in sorted(paare, key=lambda x: (x[1][:1], not ist_quer(x[0]), [t.lower() for t in x[1]], x[0]["name"].lower())):
            e = {"drive": f["id"], "titel": titel_aus_dateiname(f["name"], namen), "groesse": int(f.get("size") or 0) or None,
                 "ordner": (f.get("parents") or [None])[0], "datei": f["name"], "md5": f.get("md5Checksum")}
            if nach_ordnern and pfad:
                e["gruppe"] = gruppe_aus_ordner(pfad[0])
            eintraege.append(e)
    for v in args.video or []:
        f = drive_datei(drive_id(v))
        eintraege.append({"drive": f["id"], "titel": titel_aus_dateiname(f["name"]), "groesse": int(f.get("size") or 0) or None,
                          "ordner": (f.get("parents") or [None])[0], "datei": f["name"], "md5": f.get("md5Checksum")})
    if getattr(args, "gruppe", None):  # feste Kategorie für alles, was dieser Aufruf dazu nimmt
        for e in eintraege:
            e["gruppe"] = args.gruppe.strip()
    return versionen_buendeln(eintraege)


def platzhalter_eintraege(titel, gruppe=None):
    """Neue Platzhalter (seit 10.12.2026): eigene feste id, ohne Drive Datei. Leere Zeilen fallen weg. Timeline Namen aus StageCut
    („3. Makler Provision“) zeigen den Titel ohne Nummer, der ganze Name bleibt als datei, damit eine Datei „3. Makler Provision_V1“
    genauso passt wie „Makler Provision.mp4“."""
    raus = []
    for x in titel or []:
        x = " ".join(str(x or "").split())
        if not x:
            continue
        m = re.fullmatch(r"\d{1,3}\s*[.)]\s+(.+)", x)
        raus.append({"id": "p-" + secrets.token_hex(5), "titel": (m.group(1) if m else x)[:120], "platzhalter": True,
                     **({"datei": x[:160]} if m else {}), **({"gruppe": gruppe} if gruppe else {})})
    return raus


def b_neu(a):
    platzhalter = platzhalter_eintraege(getattr(a, "platzhalter", None))
    eintraege = eintraege_aus(a) if (a.ordner or a.video or getattr(a, "quelle", None)) else []
    if not eintraege and not platzhalter:
        fehler("keine Videos gefunden (--ordner oder --video angeben, beim Pipeline Link geht auch nur --platzhalter)")
    if platzhalter and eintraege:  # Exporte, die schon im Ordner liegen, füllen gleich ihren Platzhalter (seit 10.12.2026)
        for pv, k in platzhalter_paare({"videos": platzhalter}, eintraege):
            platzhalter[platzhalter.index(pv)] = {**k, "titel": pv["titel"], **({"gruppe": pv["gruppe"]} if pv.get("gruppe") else {})}
            eintraege = [e for e in eintraege if e is not k]
    eintraege = platzhalter + eintraege  # Reihenfolge der Timeline zuerst, übrige Videos danach
    k = kunde_finden(a.kunde) if a.kunde else {"name": "Stagecraft", "firma": "", "ordner": "stagecraft"}
    titel = a.titel
    schluessel = a.schluessel or f"{k['ordner']}-{slug(titel)}"
    projekt_anlegen(schluessel, {"titel": titel, "kunde": a.anzeige or k["name"], "firma": a.firma if a.firma is not None else k.get("firma", ""),
                                 "kunde_ordner": k["ordner"], "dreh": a.dreh, "hinweis": a.hinweis,
                                 "darstellung": "youtube" if a.darstellung == "youtube" else None,
                                 "art": "pipeline" if getattr(a, "art", None) == "pipeline" or (platzhalter and not getattr(a, "art", None)) else None,
                                 "quellen": quellen_aus(a)}, eintraege, a.warten)


def quellen_aus(a):
    """Die gewählten Drive Ordner, damit „Drive abgleichen“ später neue Videos darin findet (seit 22.11.2026)."""
    tief = bool(a.unterordner or getattr(a, "gruppen_aus_ordnern", False))
    raus = []
    for o in a.ordner or []:
        oid = drive_id(o)
        if oid and oid not in {q["ordner"] for q in raus}:
            raus.append({"ordner": oid, "tief": tief, "gruppen": bool(getattr(a, "gruppen_aus_ordnern", False))})
    return raus or None


def b_content_day(a):
    os_aktualisieren()
    k = kunde_finden(a.kunde)
    tage = content_days(k["ordner"])
    if not tage:
        fehler(f"keine Content Days in den Transkripten von {k['ordner']} (Feld content_day fehlt)")
    if a.name:
        tag = tage.get(a.name.capitalize()) or fehler(f"Content Day {a.name} nicht gefunden, da sind: {', '.join(tage)}")
    else:
        tag = max(tage.values(), key=lambda t: t["dreh"] or "")
    titel = f"Content Day {tag['name']}"
    name, firma = k["name"], k.get("firma", "")
    m = re.match(r"^(.*?)\s*\((.*)\)$", tag.get("kunde") or "")  # Transkripte schreiben "Justus Vogelsang (CoMakler)", schöner als das Register
    if m:
        name, firma = m.groups()
    print(f"{name}: {titel} (Dreh {tag['dreh'] or 'unbekannt'}), {len(tag['videos'])} Videos aus dem Content Brain")
    projekt_anlegen(f"{k['ordner']}-{slug(titel)}", {"titel": titel, "kunde": name, "firma": firma,
                                                      "kunde_ordner": k["ordner"], "dreh": tag["dreh"]}, tag["videos"], a.warten)


def b_dazu(a):
    s = nur_videolink(schluessel_fuer(a.projekt))
    eintraege = eintraege_aus(a)
    if a.titel and len(eintraege) == 1:
        eintraege[0]["titel"] = a.titel
    with Sperre():  # neue Ordner als Quelle dazu, damit der Drive Abgleich auch dort nach neuen Videos sieht
        p = lesen_json(projekt_datei(s), {})
        da = {q["ordner"] for q in p.get("quellen") or []}
        neu = [q for q in quellen_aus(a) or [] if q["ordner"] not in da]
        if neu:
            p["quellen"] = (p.get("quellen") or []) + neu
            schreiben_json(projekt_datei(s), p)
    projekt_anlegen(s, p, eintraege, a.warten)


ALLGEMEINE_ORDNER = re.compile(r"^(export|exports|final|finals|fertig|videos?|reels?|schnitt|cuts?|output|render)$", re.I)


def b_vorbereiten(a):
    """Für „Neuer Link“ im Dashboard (Ole, 16.11.2026): Drive Link einfügen, die Videos gehen sofort zu Mux, während Titel und Kunde
    noch eingetragen werden. Legt kein Projekt an. `neu` mit denselben Quellen nimmt die fertigen Assets danach einfach mit.
    Meldet sich in Zeilen „@ {json}“, die die API fürs Dashboard liest. Nimmt nach --aufheben Minuten niemand die neu angelegten
    Videos in einen Link, löscht es sie bei Mux wieder (Fenster zu, Seite zu), damit nichts Speicher kostet."""
    start = time.time()

    def melde(**d):
        print("@ " + json.dumps(d, ensure_ascii=False), flush=True)

    melde(phase="drive")
    vids, name, unter, tief = [], None, 0, False
    for q in a.quelle or []:
        f = drive_datei(drive_id(q))
        if ist_ordner(f):
            alle = drive_videos(f["id"], True)
            direkt = [x for x in alle if f["id"] in (x.get("parents") or [])]
            nimm = alle if (a.unterordner or not direkt) else direkt
            tief = tief or nimm is alle and len(alle) > len(direkt)
            unter += 0 if nimm is alle else len(alle) - len(direkt)
            if not name:  # Titelvorschlag: der Ordner, bei „Export“ und ähnlichen der Ordner darüber
                name = f["name"]
                if ALLGEMEINE_ORDNER.match(name.strip()) and f.get("parents"):
                    try:
                        name = drive_datei(f["parents"][0]).get("name") or name
                    except (SystemExit, Exception):
                        pass
            namen = [x["name"] for x in nimm]
            vids += [(x, titel_aus_dateiname(x["name"], namen)) for x in sorted(nimm, key=lambda x: x["name"].lower())]
        elif ist_video(f):
            name = name or titel_aus_dateiname(f["name"])
            vids.append((f, titel_aus_dateiname(f["name"])))
        else:
            fehler(f"„{f.get('name')}“ ist weder Ordner noch Video")
    if not vids:
        fehler("In dem Ordner sind keine Videos")
    melde(phase="gefunden", name=name, tief=tief, unterordner=unter,
          videos=[{"drive": f["id"], "titel": t, "groesse": int(f.get("size") or 0)} for f, t in vids])

    assets, meine, neu = mux_assets(), {}, []
    for f, t in vids:
        did, x = f["id"], assets.get(f["id"])
        if x and x.get("status") in ("ready", "preparing"):
            meine[did] = x["id"]
            continue
        try:
            link_freigeben(did)
        except Exception as e:
            print(f"Hinweis: Freigabe für {t} nicht geprüft ({str(e)[:120]})", flush=True)
        n = mux_neu(did, t)
        meine[did], neu = n["id"], neu + [did]
        melde(angelegt=n["id"], drive=did)

    letzte, ende = None, start + a.warten * 60
    while time.time() < ende:
        liste = {x["id"]: x for x in mux("/video/v1/assets?limit=100")["data"]}
        stand = {}
        for did, aid in meine.items():
            x = liste.get(aid) or mux(f"/video/v1/assets/{aid}")["data"]
            pr = x.get("progress") or {}
            stand[did] = {"status": x.get("status"), "zustand": pr.get("state"),
                          "prozent": 100 if x.get("status") == "ready" else max(0, min(99, int(pr.get("progress") or 0)))}
        if stand != letzte:
            melde(phase="mux", stand=stand)
            letzte = stand
        if all(s["status"] in ("ready", "errored") for s in stand.values()):
            break
        time.sleep(4)
    fehlt = [d for d, s in (letzte or {}).items() if s["status"] == "errored"]
    melde(phase="fertig", fehler=len(fehlt))

    # Aufräumen: neu angelegte Videos, die keiner in einen Link nimmt, nach einer Weile wieder löschen
    benutzt = lambda: benutzte_drives()
    while neu and time.time() < start + a.aufheben * 60:
        if all(d in benutzt() for d in neu):
            melde(phase="verwendet")
            return
        time.sleep(30)
    frei = [d for d in neu if d not in benutzt()]
    for d in frei:
        mux(f"/video/v1/assets/{meine[d]}", "DELETE")
    if frei:
        melde(phase="aufgeraeumt", geloescht=len(frei))


def benutzte_drives():
    """Drive Dateien, die in einem Link stecken: die Videos und seit 10.12.2026 ihre früheren Versionen."""
    raus = set()
    for p in alle_projekte().values():
        for v in p.get("videos", []) + (p.get("drive_weg") or []):
            raus.add(v.get("drive"))
            raus |= {x.get("drive") for x in v.get("versionen") or []} | set(v.get("vorher") or [])
    return raus - {None}


# ---------------------------------------------------------------- Drive Abgleich (seit 22.11.2026)
# Ole, 22.11.2026: „einen Drive Update Button, wo er neue Videos neu erkennt, die im selben Ordner liegen“ und „das soll einfach
# immer aktiv aktualisiert werden, dass wenn ein Video nicht mehr im Ordner ist, es nicht mehr angezeigt wird“.
# Immer (alle 5 Minuten für alle Links, Cron von hermes): Videos, die im Papierkorb liegen, gelöscht oder aus ihrem Ordner
# verschoben sind, verschwinden von der Seite (Liste drive_weg im Projekt, Nummer und Kommentare bleiben). Liegen sie wieder
# im Ordner, kommen sie von selbst an ihren alten Platz zurück. Auf Knopfdruck (--neue) dazu neue Videos aus dem Ordner.
# Vorsicht eingebaut: nur eindeutige Antworten vom Drive zählen (Fehler = nichts ändern), und ein Link wird nie ganz leer
# geräumt (dann eher ein Hinweis, z.B. wenn der Agent den Zugriff auf den Ordner verloren hat).

def drive_info(did):
    """(datei, klar): datei None und klar True heißt gelöscht oder nicht mehr sichtbar, klar False heißt Fehler, nichts ändern."""
    try:
        return drive().files().get(fileId=did, fields="id,name,parents,trashed,createdTime,modifiedTime,size,md5Checksum,mimeType",
                                   **ALLE).execute(), True
    except Exception as e:
        return None, ("404" in str(e) or "notFound" in str(e))


def zeitpunkt(iso):
    try:
        return datetime.fromisoformat(str(iso).replace("Z", "+00:00"))
    except ValueError:
        return None


# Versionsangabe am Ende des Namens (seit 10.12.2026): Trenner (Leerzeichen . _ - oder Klammer), dann v, version oder fassung, dann
# die Zahl. „Reel 3_V2“, „Reel 3.v2“, „Reel 3 V2“, „Reel 3-v02“, „Reel 3 (V2)“, „Reel 3 Version 2“ = 2. „ReelV2“ ohne Trenner zählt nicht
VERSION_RE = re.compile(r"[\s._\-(]+(?:v|version|fassung)\s*[._-]?\s*(\d{1,3})\)?$", re.I)


def version_aus(name):
    """Versionsnummer aus einem Dateinamen oder Titel, ohne Angabe None."""
    basis = re.sub(r"\.(mp4|mov|m4v|webm)$", "", unicodedata.normalize("NFC", str(name or "")).strip(), flags=re.I)
    m = VERSION_RE.search(basis)
    return int(m.group(1)) if m and int(m.group(1)) > 0 else None


def kern_ohne_version(name):
    """Wie name_kern, dazu ohne Versionsangabe am Ende („Reel 3.v2“, „Reel 3 V2“, „Reel 3_v10“ = „reel 3“), für Platzhalter und Versionen."""
    return VERSION_RE.sub("", name_kern(name)).strip(" ._-")


def versionen_kette(v):
    """Frühere Versionen eines Videos, älteste zuerst, jede mit Nummer (nr), und die Nummer der laufenden (seit 10.12.2026).
    Frühere sind versionen (seit 10.12.2026, mit Mux Wiedergabe oder Drive Datei) und davor gemerkte Dateien aus vorher (bis 09.12.2026
    ohne Nummer). Nummer aus dem Dateinamen, wenn sie größer ist als die davor, sonst eins mehr."""
    mit = {x.get("drive") for x in v.get("versionen") or [] if x.get("drive")}
    kette = [{"drive": d} for d in v.get("vorher") or [] if d not in mit] + [dict(x) for x in v.get("versionen") or []]
    zuletzt = 0
    for x in kette:
        n = x.get("version") or version_aus(x.get("datei"))
        x["nr"] = n if n and n > zuletzt else zuletzt + 1
        zuletzt = x["nr"]
    n = version_aus(v.get("datei"))
    return kette, (n if n and n > zuletzt else zuletzt + 1)


def version_eintrag(a, nr, drive=None, datei=None, groesse=None):
    """Die bisherige Version eines Videos merken, bevor eine neue ihren Platz nimmt. a = Mux Asset der bisherigen (oder None)."""
    a = a or {}
    pid = next((p["id"] for p in a.get("playback_ids", []) if p.get("policy") == "public"), None)
    try:
        am = datetime.fromtimestamp(int(a.get("created_at")), timezone.utc).isoformat(timespec="seconds")
    except (TypeError, ValueError):
        am = None
    werte = {"version": nr, "drive": drive, "datei": datei, "groesse": groesse if drive else None, "asset": a.get("id") if pid else None, "playback_id": pid,
             "dauer": round(a.get("duration") or 0, 1) or None, "aspect_ratio": a.get("aspect_ratio") if pid else None, "am": am}
    return {k: w for k, w in werte.items() if w}


def versionen_buendeln(eintraege):
    """Mehrere Versionen desselben Videos im selben Ordner („Reel.v1“ und „Reel.v2“, auch „Reel“ und „Reel_v2“): nur die höchste kommt auf
    die Seite, die anderen hängen als frühere Versionen daran (gehen mit zu Mux). Zweimal dieselbe Nummer: alles bleibt, wie es ist."""
    gruppen = {}
    for e in eintraege:
        if e.get("drive") and e.get("datei") and not e.get("platzhalter"):
            gruppen.setdefault((e.get("ordner"), kern_ohne_version(e["datei"])), []).append(e)
    weg = set()
    for (_, kern), liste in gruppen.items():
        if len(liste) < 2 or not kern or not any(version_aus(e["datei"]) for e in liste):
            continue
        nr = lambda e: version_aus(e["datei"]) or 1
        if len({nr(e) for e in liste}) != len(liste):
            continue
        liste.sort(key=nr)
        kopf = liste[-1]
        kopf["versionen"] = (kopf.get("versionen") or []) + [
            {"version": nr(e), "drive": e["drive"], "datei": e["datei"], **({"groesse": e["groesse"]} if e.get("groesse") else {})} for e in liste[:-1]]
        weg |= {e["drive"] for e in liste[:-1]}
    return [e for e in eintraege if e.get("drive") not in weg]


def platzhalter_paare(p, kandidaten):
    """Neue Drive Videos, die zu einem Platzhalter passen (gleicher Name ohne Version, Ole 10.12.2026: „eine Fassung mit gleichem
    Namen ersetzt den Platzhalter“). Nur eindeutige Paare, sonst bleibt alles, wie es ist."""
    plz = [v for v in p.get("videos", []) if v.get("platzhalter") and v.get("id")]
    if not plz or not kandidaten:
        return []
    def kerne_p(v):
        return {k for k in (kern_ohne_version(v.get("titel")), kern_ohne_version(v.get("datei"))) if k}
    def kerne_k(k):
        return {x for x in (kern_ohne_version(k.get("datei")), kern_ohne_version(k.get("titel"))) if x}
    paare = []
    nr = lambda k: version_aus(k.get("datei")) or 1
    for v in plz:  # passen mehrere Dateien (V1 und V2), gewinnt die eine mit der höchsten Version (seit 10.12.2026)
        treffer = [k for k in kandidaten if kerne_p(v) & kerne_k(k)]
        if not treffer:
            continue
        beste = [k for k in treffer if nr(k) == max(nr(x) for x in treffer)]
        if len(beste) != 1:
            continue
        k = beste[0]
        if sum(1 for v2 in plz if kerne_p(v2) & kerne_k(k)) != 1 or any(k is pk for _, pk in paare):
            continue
        paare.append((v, k))
    return paare


def name_kern(name):
    """Dateiname zum Vergleichen: ohne Video Endung, klein, Leerzeichen zusammengefasst („Reel 3.MOV“ = „reel 3“)."""
    n = unicodedata.normalize("NFC", str(name or "")).strip().lower()
    return " ".join(re.sub(r"\.(mp4|mov|m4v|webm)$", "", n).split())


def neue_fassung_melden(code, video, alt=None, still=False):
    """Kommentar Dienst: mit alt Kommentare, Freigabe Status und Verlauf auf die neue Drive Datei umziehen, ohne still ein Eintrag im
    Verlauf. None, wenn der Dienst nicht antwortet (dann bleibt alles, wie es ist, und der nächste Abgleich versucht es noch einmal)."""
    team = env_datei(HAUS / "videos-api.env").get("VIDEOS_TEAM_KEY", "")
    daten = {"video": video, **({"alt": alt} if alt else {}), **({"still": True} if still else {})}
    req = urllib.request.Request(f"{API}/admin/projekt/{code}/neue-fassung", method="POST", data=json.dumps(daten).encode(),
                                 headers={"Content-Type": "application/json", "X-Team": team})
    try:
        return json.load(urllib.request.urlopen(req, timeout=20))
    except Exception as e:
        print(f"  Hinweis: Kommentar Dienst nicht erreicht ({type(e).__name__}), neue Fassung beim nächsten Abgleich", flush=True)
        return None


def drive_abgleich(s, neue=False, trocken=False, warten=0, leise=False, nur_platzhalter=False):
    """Gleicht einen Link mit dem Drive ab. Gibt {weg, zurueck, neu, ersetzt, fertig, hinweis} mit Titeln zurück.

    Neue Fassung (seit 25.11.2026, Ole: „wenn das alte Video mit einem neuen Video mit dem selben Namen replaced wurde, erkennt das
    StageView noch nicht“), zwei Wege:
      a) dieselbe Drive Datei mit neuem Inhalt (Drive „Vorhandene Datei ersetzen“, neuer Export über Google Drive am Mac), erkannt an
         der Prüfsumme (md5). Videos von vorher haben noch keine: dann zählt eine andere Größe, wenn die Datei nach dem letzten Mux
         Upload geändert wurde, sonst wird die Prüfsumme nur nachgetragen.
      b) eine neue Datei mit demselben Namen im selben Ordner. Die alte liegt im Papierkorb, ist gelöscht (beides prüft auch der Cron)
         oder liegt noch daneben (nur mit --neue, also über den Knopf, und nur wenn die neue später kam).
    Beides ersetzt das Video an seinem Platz: Nummer, Link, Titel, Kommentare und Freigabe Status bleiben. Bis Mux fertig ist, spielt
    die Seite die bisherige Fassung (fassung_offen, bei b über vorher), danach wechselt sie von selbst (spätestens im nächsten Cron)."""
    p = lesen_json(projekt_datei(s), {})
    code = code_fuer(s, False)
    raus = {"weg": [], "zurueck": [], "neu": [], "ersetzt": [], "fertig": [], "hinweis": None, "hinweis_neu": False}
    if not code:
        return raus
    vids = [v for v in p.get("videos", []) if v.get("drive")]
    ausgeblendet = [w for w in p.get("drive_weg") or [] if w.get("drive")]
    # Cron (seit 10.12.2026): Pipeline Links mit offenen Platzhaltern schauen auch ohne --neue nach Dateien mit deren Namen, alles
    # andere Neue bleibt wie bisher dem Knopf „Drive abgleichen“ vorbehalten
    nur_platzhalter = nur_platzhalter and not neue and p.get("art") == "pipeline" and bool(p.get("quellen")) \
        and any(v.get("platzhalter") for v in p.get("videos", []))
    if not vids and not ausgeblendet and not neue and not nur_platzhalter:
        return raus
    bekannte_ordner = {v["ordner"] for v in vids + ausgeblendet if v.get("ordner")} | {q["ordner"] for q in p.get("quellen") or []}

    stand, ordner_neu, infos = {}, {}, {}  # drive → da | weg | unklar | weg404 ; drive → Ordner ; drive → Datei im Drive
    for v in vids + ausgeblendet:
        f, klar = drive_info(v["drive"])
        if f:
            infos[v["drive"]] = f
        if not klar:
            stand[v["drive"]] = "unklar"
        elif f is None:
            stand[v["drive"]] = "weg404"
        elif f.get("trashed"):
            stand[v["drive"]] = "weg"
        else:
            eltern = f.get("parents") or []
            if not v.get("ordner"):  # ältere Videos: Ordner beim ersten Abgleich nachtragen
                stand[v["drive"]] = "da"
                if eltern:
                    ordner_neu[v["drive"]] = eltern[0]
            elif v["ordner"] in eltern:
                stand[v["drive"]] = "da"
            elif set(eltern) & bekannte_ordner:  # nur in einen anderen Ordner des Links gewandert (z.B. andere Kategorie)
                stand[v["drive"]] = "da"
                ordner_neu[v["drive"]] = next(e for e in eltern if e in bekannte_ordner)
            else:
                stand[v["drive"]] = "weg"
    sichtbar = any(stand.get(v["drive"]) == "da" for v in vids + ausgeblendet)
    # 404 zählt nur, wenn der Agent im selben Link andere Videos sieht (sonst eher Zugriff verloren als gelöscht)
    weg = [v for v in vids if stand.get(v["drive"]) == "weg" or (stand.get(v["drive"]) == "weg404" and sichtbar)]
    zurueck = [w for w in ausgeblendet if stand.get(w["drive"]) == "da"]
    nummern = lesen_json(DATEN / "nummern.json", {}).get(code) or {}
    bekannt = ({v["drive"] for v in vids} | {w["drive"] for w in ausgeblendet} | set(nummern) | set(p.get("entfernt") or [])
               | {x for v in vids + ausgeblendet for x in v.get("vorher") or []}
               | {x.get("drive") for v in vids + ausgeblendet for x in v.get("versionen") or [] if x.get("drive")})

    # a) dieselbe Datei, neuer Inhalt. Nebenbei Prüfsumme, Größe und Dateiname nachtragen (nachtrag, ohne neu zu bauen)
    neu_inhalt, nachtrag, mux_alle = [], {}, None
    for v in vids:
        f = infos.get(v["drive"])
        if stand.get(v["drive"]) != "da" or not f:
            continue
        md5, groesse = f.get("md5Checksum"), int(f.get("size") or 0) or None
        if v.get("md5"):
            if md5 and md5 != v["md5"]:
                neu_inhalt.append(v)
        elif md5 and v.get("groesse") and groesse and groesse != v["groesse"]:
            if mux_alle is None:
                mux_alle = mux_assets(alle=True)
            zuletzt = max((int(x.get("created_at") or 0) for x in mux_alle.get(v["drive"]) or []), default=0)
            geaendert = zeitpunkt(f.get("modifiedTime"))
            if zuletzt and geaendert and geaendert.timestamp() > zuletzt + 60:
                neu_inhalt.append(v)
        werte = {k: w for k, w in (("md5", md5), ("groesse", groesse), ("datei", f.get("name"))) if w}
        if any(v.get(k) != w for k, w in werte.items()):
            nachtrag[v["drive"]] = werte

    kandidaten = []
    if neue or nur_platzhalter:
        if p.get("quellen"):  # gewählte Ordner: alles Neue darin, wie beim Anlegen (Unterordner, Kategorien)
            for q in p["quellen"]:
                ns = argparse.Namespace(ordner=[q["ordner"]], video=None, quelle=None, unterordner=q.get("tief"),
                                        gruppen_aus_ordnern=q.get("gruppen"), gruppe=None)
                kandidaten += [e for e in eintraege_aus(ns) if e["drive"] not in bekannt and e["drive"] not in {k["drive"] for k in kandidaten}]
        else:
            # Ältere Links ohne gemerkten Ordner: nur Ordner, aus denen der Link damals alle Videos genommen hat. Liegen dort
            # andere Videos von vor dem Anlegen (gemeinsamer Export Ordner eines Kunden), bleibt der Ordner außen vor.
            # Videos, die schon in einem anderen Link stecken, zählen in beiden Fällen nicht
            andere = {v.get("drive") for s2, p2 in alle_projekte().items() if s2 != s for v in p2.get("videos", [])}
            angelegt = zeitpunkt(p.get("angelegt"))
            ordner = {ordner_neu.get(v["drive"]) or v.get("ordner") for v in vids if stand.get(v["drive"]) == "da"} - {None}
            for o in sorted(ordner):
                kinder = [f for f in drive_kinder(o) if ist_video(f) and f["id"] not in andere]
                frueher = [f for f in kinder if angelegt and (zeitpunkt(f.get("createdTime")) or angelegt) <= angelegt]
                if not angelegt or any(f["id"] not in bekannt for f in frueher):
                    continue
                gruppen = [v.get("gruppe") for v in vids if (ordner_neu.get(v["drive"]) or v.get("ordner")) == o]
                gruppe = max(set(gruppen), key=gruppen.count) if gruppen else None
                namen = [f["name"] for f in kinder]
                for f in kinder:
                    if f["id"] not in bekannt:
                        kandidaten.append({"drive": f["id"], "titel": titel_aus_dateiname(f["name"], namen),
                                           "groesse": int(f.get("size") or 0) or None, "ordner": o, "gruppe": gruppe,
                                           "datei": f["name"], "md5": f.get("md5Checksum")})
            kandidaten = versionen_buendeln(kandidaten)

    # b) neue Datei mit demselben Namen im selben Ordner. Ohne --neue nur in den Ordnern von Videos, die gerade fehlen
    fehlen, zurueck_ids = {v["drive"] for v in weg}, {w["drive"] for w in zurueck}
    alte = [(v, "weg" if v["drive"] in fehlen else "da") for v in vids if v["drive"] in fehlen or (neue and stand.get(v["drive"]) == "da")]
    alte += [(w, "aus") for w in ausgeblendet if w["drive"] not in zurueck_ids]
    ordner_von = lambda v: ordner_neu.get(v["drive"]) or v.get("ordner") or ((infos.get(v["drive"]) or {}).get("parents") or [None])[0]
    # Versionen (seit 10.12.2026): jedes Video des Links, egal ob seine Datei noch da ist
    alle_v = [(v, "weg" if v["drive"] in fehlen else "da") for v in vids] + [(w, "aus") for w in ausgeblendet if w["drive"] not in zurueck_ids]
    kern_v = lambda v: kern_ohne_version(v.get("datei") or (infos.get(v["drive"]) or {}).get("name") or v.get("titel"))
    kerne_link = {kern_v(v) for v, _ in alle_v} - {""}
    frische = list(kandidaten)
    ordner_fehlend = {ordner_von(v) for v, art in alte if art != "da"} - {None}
    # In den übrigen Ordnern des Links (auch im Cron) nur Dateien mit Versionsangabe, deren Name zu einem Video passt
    for o in sorted(ordner_fehlend | ({ordner_von(v) for v, _ in alle_v} - {None})):
        try:
            kinder = drive_kinder(o)
        except Exception:
            continue
        for f in kinder:
            if ist_video(f) and f["id"] not in bekannt and f["id"] not in {k["drive"] for k in frische}:
                if o not in ordner_fehlend and not (version_aus(f["name"]) and kern_ohne_version(f["name"]) in kerne_link):
                    continue
                frische.append({"drive": f["id"], "groesse": int(f.get("size") or 0) or None, "ordner": o, "datei": f["name"],
                                "md5": f.get("md5Checksum")})
    paare, neue_version = [], set()
    # Neue Version: gleicher Name ohne Version, höhere Nummer als die laufende. Ersetzt auch, wenn die alte Datei noch daneben liegt,
    # im Cron wie über den Knopf. Liegen mehrere neue Versionen da (V2 und V3), nimmt die höchste den Platz
    vnr = lambda k: version_aus(k.get("datei"))
    for k in frische:
        kern, n = kern_ohne_version(k.get("datei")), vnr(k)
        if not n or not kern:
            continue
        gleich = [x for x in frische if kern_ohne_version(x.get("datei")) == kern]
        if n != max(vnr(x) or 0 for x in gleich) or sum(1 for x in gleich if vnr(x) == n) != 1:
            continue
        treffer = [(v, art) for v, art in alle_v if kern_v(v) == kern]
        if len(treffer) != 1:
            continue
        v, art = treffer[0]
        if n <= versionen_kette(v)[1] or any(v is pv for pv, _, _ in paare):
            continue
        paare.append((v, k, art))
        neue_version.add(k["drive"])
    for k in frische:
        if k["drive"] in neue_version:
            continue
        kern = name_kern(k.get("datei"))
        if not kern or sum(1 for x in frische if x["ordner"] == k["ordner"] and name_kern(x.get("datei")) == kern) != 1:
            continue
        def passt(v):
            alt_name = v.get("datei") or (infos.get(v["drive"]) or {}).get("name")
            if alt_name:
                return name_kern(alt_name) == kern
            return name_kern(v.get("titel")) == name_kern(titel_aus_dateiname(k["datei"]))  # endgültig gelöscht, ohne gemerkten Namen
        treffer = [(v, art) for v, art in alte if ordner_von(v) == k["ordner"] and passt(v)]
        if len(treffer) != 1 or any(v is pv for pv, _, _ in paare):
            continue
        v, art = treffer[0]
        if art == "da":  # die alte Datei liegt noch daneben: nur, wenn die neue später ins Drive kam
            alt_t = zeitpunkt((infos.get(v["drive"]) or {}).get("createdTime"))
            neu_t = zeitpunkt((drive_info(k["drive"])[0] or {}).get("createdTime"))
            if not (alt_t and neu_t and neu_t > alt_t):
                continue
        paare.append((v, k, art))
    ersetzt_ids = {v["drive"] for v, _, _ in paare}
    weg = [v for v in weg if v["drive"] not in ersetzt_ids]
    gepaart = {k2["drive"] for _, k2, _ in paare}
    # Eine ältere oder gleiche Version eines Videos auf der Seite (z.B. V1 neben der laufenden V2) wird nie ein eigenes Video
    alte_version = {k["drive"] for k in kandidaten if k["drive"] not in gepaart and kern_ohne_version(k.get("datei")) in kerne_link
                    and (vnr(k) or any(versionen_kette(v)[1] > 1 for v, _ in alle_v if kern_v(v) == kern_ohne_version(k.get("datei"))))}
    kandidaten = [k for k in kandidaten if k["drive"] not in gepaart | alte_version]
    platz = platzhalter_paare(p, kandidaten)  # seit 10.12.2026: neue Datei mit dem Namen eines Platzhalters nimmt dessen Platz ein
    kandidaten = [k for k in kandidaten if k["drive"] not in {k2["drive"] for _, k2 in platz}] if neue else []
    if vids and weg and len(weg) == len(vids):
        raus["hinweis"] = (f"Alle {len(vids)} Videos fehlen im Drive (Papierkorb oder kein Zugriff). Die Seite bleibt, wie sie ist, "
                           "bitte prüfen, ob das so gewollt ist")
        weg = []

    # Neue Fassungen von früher, die bei Mux inzwischen fertig sind (oder gescheitert)
    fertig_ids, fehl_ids = set(), set()
    for v in vids:
        if v.get("fassung_offen") and v["drive"] not in {x["drive"] for x in neu_inhalt} | ersetzt_ids:
            try:
                st = mux(f"/video/v1/assets/{v['fassung_offen']}")["data"].get("status")
            except SystemExit:
                st = "errored"
            if st == "ready":
                fertig_ids.add(v["drive"])
            elif st == "errored":
                fehl_ids.add(v["drive"])
                print(f"  Mux konnte die neue Fassung von {v.get('titel')} nicht verarbeiten, die bisherige läuft weiter", flush=True)

    titel = lambda v: v.get("titel") or v["drive"]
    raus.update(weg=[titel(v) for v in weg], zurueck=[titel(w) for w in zurueck], neu=[k["titel"] for k in kandidaten],
                ersetzt=[titel(v) for v in neu_inhalt] + [titel(v) for v, _, _ in paare] + [v.get("titel") or "" for v, _ in platz],
                fertig=[titel(v) for v in vids if v["drive"] in fertig_ids])
    # Hinweis am Link merken (App und Dashboard zeigen ihn), ins Protokoll nur, wenn er neu ist
    raus["hinweis_neu"] = bool(raus["hinweis"]) and raus["hinweis"] != p.get("drive_hinweis")
    etwas = weg or zurueck or kandidaten or ordner_neu or nachtrag or neu_inhalt or paare or fertig_ids or fehl_ids or platz
    if not trocken and raus["hinweis"] != p.get("drive_hinweis") and not etwas:
        with Sperre():
            p = lesen_json(projekt_datei(s), {})
            if raus["hinweis"]:
                p["drive_hinweis"] = raus["hinweis"]
            else:
                p.pop("drive_hinweis", None)
            schreiben_json(projekt_datei(s), p)
    if trocken or not etwas:
        return raus

    # Bisherige Versionen merken (seit 10.12.2026 bleiben sie auf der Seite wählbar), solange ihr Mux Asset noch das laufende ist
    vor_assets = mux_assets(alle=True) if neu_inhalt or paare else {}
    bisher = lambda did: next((x for x in vor_assets.get(did) or [] if x.get("status") == "ready"), None)
    # Neue Fassungen zu Mux, bevor etwas am Link geändert wird (klappt das nicht, versucht es der nächste Abgleich)
    hochgeladen = {}  # Drive Datei der neuen Fassung → Mux Asset
    for did, name in [(v["drive"], titel(v)) for v in neu_inhalt] + [(k["drive"], titel(v)) for v, k, _ in paare]:
        try:
            if link_freigeben(did):
                print(f"  Drive Link freigegeben: {name}")
        except Exception as e:
            print(f"  Hinweis: Freigabe für {name} nicht geprüft ({str(e)[:120]})")
        try:
            hochgeladen[did] = mux_neu(did, name)["id"]
            print(f"  neue Fassung zu Mux: {name}", flush=True)
        except (SystemExit, Exception) as e:
            print(f"  neue Fassung von {name} nicht zu Mux ({type(e).__name__}), beim nächsten Abgleich noch einmal", flush=True)
    for v in neu_inhalt:
        if v["drive"] not in hochgeladen:
            nachtrag.pop(v["drive"], None)  # Prüfsumme nicht nachtragen, sonst sähe der nächste Abgleich die Änderung nicht mehr

    jetzt_iso = datetime.now(timezone.utc).isoformat(timespec="seconds")
    doppelt, umgezogen, inhalt_ok = [], [], {}
    # ausblenden: was fehlt (nach der Prüfung „alle fehlen“) und fehlende, deren neue Fassung gerade nicht zu Mux kam
    weg_ids = {v["drive"] for v in weg} | {v["drive"] for v, k, art in paare if art == "weg" and k["drive"] not in hochgeladen}
    with Sperre():  # frisch lesen, damit nichts überschrieben wird, was in der Zwischenzeit dazukam
        p = lesen_json(projekt_datei(s), {})
        alle_nr = lesen_json(DATEN / "nummern.json", {})
        feste = alle_nr.setdefault(code, {})
        jetzt_da = {v.get("drive"): v for v in p.get("videos", []) + (p.get("drive_weg") or []) if v.get("drive")}
        ersatz = {}
        for v, k, art in paare:
            if k["drive"] not in hochgeladen:
                continue
            if v["drive"] not in jetzt_da or k["drive"] in jetzt_da:  # ein anderer Abgleich war schneller
                doppelt.append(hochgeladen[k["drive"]])
                continue
            if neue_fassung_melden(code, k["drive"], alt=v["drive"]) is None:  # Kommentare zuerst, sonst hingen sie an der alten Datei
                doppelt.append(hochgeladen[k["drive"]])
                continue
            ersatz[v["drive"]] = k
            umgezogen.append((v["drive"], k["drive"]))
        for v in neu_inhalt:
            jetzt = jetzt_da.get(v["drive"])
            if v["drive"] not in hochgeladen:
                continue
            if not jetzt or (jetzt.get("md5") and jetzt["md5"] == (nachtrag.get(v["drive"]) or {}).get("md5")):
                doppelt.append(hochgeladen[v["drive"]])  # schon von einem anderen Abgleich ersetzt
                continue
            inhalt_ok[v["drive"]] = hochgeladen[v["drive"]]

        def tauschen(v):
            k, alt = ersatz[v["drive"]], v["drive"]
            v["versionen"] = (v.get("versionen") or []) + [version_eintrag(bisher(alt), versionen_kette(v)[1], drive=alt, datei=v.get("datei"), groesse=v.get("groesse"))]
            v["versionen"] += [x for x in k.get("versionen") or [] if x.get("drive") not in bekannt]  # gebündelte Zwischenversionen
            v["vorher"] = [x for x in v.get("vorher") or [] if x not in (alt, k["drive"])] + [alt]
            v.update({x: k[x] for x in ("drive", "ordner", "groesse", "md5", "datei") if k.get(x)})
            v["fassung_offen"] = hochgeladen[k["drive"]]
            if alt in feste and k["drive"] not in feste:  # gleiche Nummer, gleicher Link /<code>/<nr>
                feste[k["drive"]] = feste.pop(alt)
            return v

        bleibt, raus_neu = [], []
        for i, v in enumerate(p.get("videos", [])):
            did = v.get("drive")
            if did in ordner_neu:
                v["ordner"] = ordner_neu[did]
            if did in ersatz:
                bleibt.append(tauschen(v))
                continue
            if did in nachtrag:
                v.update(nachtrag[did])
            if did in fertig_ids or did in fehl_ids:
                v.pop("fassung_offen", None)
            if did in inhalt_ok:  # dieselbe Datei, neuer Inhalt: die bisherige Version bleibt über ihr Mux Asset wählbar
                v["versionen"] = (v.get("versionen") or []) + [version_eintrag(bisher(did), versionen_kette(v)[1], datei=v.get("datei"))]
                v["fassung_offen"] = inhalt_ok[did]
                (DATEN / "transkripte" / f"{did}.json").unlink(missing_ok=True)  # Transkript der alten Fassung
            if did in weg_ids:
                raus_neu.append({**v, "stelle": i, "weg_am": jetzt_iso})
            else:
                bleibt.append(v)
        rest = []
        for w in sorted(p.get("drive_weg") or [], key=lambda w: w.get("stelle", 0)):
            if w.get("drive") in ersatz:
                v = tauschen({k: x for k, x in w.items() if k not in ("stelle", "weg_am")})
                bleibt.insert(min(w.get("stelle", len(bleibt)), len(bleibt)), v)
            elif w.get("drive") in zurueck_ids and w["drive"] not in {v.get("drive") for v in bleibt}:
                v = {k: x for k, x in w.items() if k not in ("stelle", "weg_am")}
                if w["drive"] in ordner_neu:
                    v["ordner"] = ordner_neu[w["drive"]]
                bleibt.insert(min(w.get("stelle", len(bleibt)), len(bleibt)), v)
            elif w.get("drive") not in zurueck_ids:
                rest.append(w)
        p["videos"] = bleibt
        if raus["hinweis"]:
            p["drive_hinweis"] = raus["hinweis"]
        else:
            p.pop("drive_hinweis", None)
        if rest + raus_neu:
            p["drive_weg"] = rest + raus_neu
        else:
            p.pop("drive_weg", None)
        videos_aufnehmen(p, kandidaten)
        platz_ok = []  # Platzhalter → Video an derselben Stelle, Nummer, Titel, Kategorie und Posting bleiben
        for pv, k in platz:
            i = next((j for j, v in enumerate(p["videos"]) if v.get("id") == pv["id"] and v.get("platzhalter")), None)
            if i is None or k["drive"] in {v.get("drive") for v in p["videos"]}:
                continue
            alt = p["videos"][i]
            p["videos"][i] = {**{x: k[x] for x in ("drive", "groesse", "ordner", "datei", "md5", "versionen") if k.get(x)},
                              **{x: alt[x] for x in ("titel", "gruppe", "posting", "slug") if alt.get(x)}}
            if alt["id"] in feste and k["drive"] not in feste:
                feste[k["drive"]] = feste.pop(alt["id"])
            platz_ok.append((alt["id"], k["drive"], alt.get("titel") or ""))
        schreiben_json(projekt_datei(s), p)
        if ersatz or platz_ok:
            schreiben_json(DATEN / "nummern.json", alle_nr)
    for aid in doppelt:  # nur, was dieser Lauf eben selbst angelegt hat und nirgends steckt
        try:
            mux(f"/video/v1/assets/{aid}", "DELETE")
        except SystemExit:
            pass
    raus["ersetzt"] = [titel(v) for v in neu_inhalt if v["drive"] in inhalt_ok] + [titel(v) for v, _, _ in paare if v["drive"] in ersatz]
    for did in inhalt_ok:
        neue_fassung_melden(code, did)
    for alt_id, neu_id, _ in platz_ok:  # Kommentare, Status und Verlauf vom Platzhalter auf das Video
        neue_fassung_melden(code, neu_id, alt=alt_id)
    raus["ersetzt"] += [t for _, _, t in platz_ok]
    neu_bauen = weg_ids or zurueck or kandidaten or ersatz or inhalt_ok or fertig_ids or platz_ok
    if ersatz:  # sofort bauen: die Kommentare hängen schon an der neuen Datei, die Seite spielt bis Mux fertig ist die alte
        with Sperre():
            bauen(s)
        for alt, neu in umgezogen:  # was in den Sekunden dazwischen noch an der alten Datei landete
            neue_fassung_melden(code, neu, alt=alt, still=True)
    if kandidaten or platz_ok or any(x.get("drive") and not x.get("playback_id") for k in ersatz.values() for x in k.get("versionen") or []):
        nach_mux(p, warten)
    offen_ids = [a for d, a in hochgeladen.items() if a not in doppelt and (d in inhalt_ok or d in {k["drive"] for k in ersatz.values()})]
    if offen_ids and warten:
        fertig_jetzt = set(offen_ids) - mux_warten(offen_ids, warten)
        if fertig_jetzt:
            with Sperre():
                p = lesen_json(projekt_datei(s), {})
                for v in p.get("videos", []):
                    if v.get("fassung_offen") in fertig_jetzt:
                        v.pop("fassung_offen", None)
                schreiben_json(projekt_datei(s), p)
        elif not kandidaten:
            print("  neue Fassung noch bei Mux in Arbeit, bis dahin läuft die bisherige, danach wechselt die Seite von selbst", flush=True)
    if neu_bauen:
        with Sperre():
            ergebnis = bauen(s)
        if not leise:
            melden(ergebnis)
    for _, neu_id, t in platz_ok:  # das Video ist da: Zur Freigabe (Status setzt nur das Team, hier mit dem Team Schlüssel)
        try:
            api(code, "status", "POST", {"eintraege": [{"video": neu_id, "status": "freigabe"}], "name": "Stagecraft"})
        except SystemExit:
            print(f"  Hinweis: Status von {t} nicht gesetzt", flush=True)
    return raus


def abgleich_text(r):
    teile = []
    if r.get("ersetzt"):
        n = len(r["ersetzt"])
        teile.append(f"{n} {'Video durch eine neue Fassung' if n == 1 else 'Videos durch neue Fassungen'} ersetzt")
    if r.get("fertig"):
        n = len(r["fertig"])
        teile.append(f"{n} {'neue Fassung' if n == 1 else 'neue Fassungen'} jetzt auf der Seite")
    if r["neu"]:
        teile.append(f"{len(r['neu'])} {'neues Video' if len(r['neu']) == 1 else 'neue Videos'} dazu")
    if r["weg"]:
        teile.append(f"{len(r['weg'])} nicht mehr im Drive, ausgeblendet")
    if r["zurueck"]:
        teile.append(f"{len(r['zurueck'])} wieder im Drive, zurück auf der Seite")
    return ", ".join(teile)


def b_marker(a):
    """Kommentare eines Videos als Marker für DaVinci Resolve (seit 23.11.2026): EDL zum Importieren (Timeline > Import > Timeline
    Markers from EDL) oder JSON für den direkten Weg über Resolve (Bild ab Timeline Anfang, Farbe, Text)."""
    s = schluessel_fuer(a.projekt)
    code = code_fuer(s, False) or fehler("Link hat noch keinen Code")
    team = env_datei(HAUS / "videos-api.env").get("VIDEOS_TEAM_KEY", "")
    url = f"{API}/admin/projekt/{code}/video/{a.nr}/marker?format={a.format}&start={urllib.parse.quote(a.start)}"
    try:
        inhalt = urllib.request.urlopen(urllib.request.Request(url, headers={"X-Team": team}), timeout=20).read().decode()
    except urllib.error.HTTPError as e:
        fehler(f"Marker: {e.code} {e.read().decode()[:200]}")
    if a.datei:
        Path(a.datei).write_text(inhalt, encoding="utf-8")
        print(f"Marker gespeichert: {a.datei}")
    else:
        print(inhalt)


def drive_ordner_liste(s):
    """Die Drive Ordner eines Links für „Im Drive öffnen“ (Ole, 01.12.2026: „ein In Drive öffnen Button bei einem Projekt oder Video,
    nur als Admin“). Gewählte Ordner (quellen) zuerst, dazu jeder Ordner, aus dem Videos kommen. Ein Unterordner einer Quelle (Kategorien)
    zählt zu ihr. Pro Ordner Name, Name des Ordners darüber (bei gleichen Namen wie EXPORT) und Zahl der Videos auf der Seite."""
    p = lesen_json(projekt_datei(s), {})
    quellen = [q["ordner"] for q in p.get("quellen") or [] if q.get("ordner")]
    zahl = {}
    for v in p.get("videos") or []:
        if v.get("ordner"):
            zahl[v["ordner"]] = zahl.get(v["ordner"], 0) + 1
    infos = {}
    def info(oid):
        if oid not in infos:
            try:
                infos[oid] = drive().files().get(fileId=oid, fields="id,name,parents", **ALLE).execute()
            except Exception:  # kein Zugriff oder gelöscht: Ordner trotzdem zeigen, Drive sagt beim Öffnen selbst Bescheid
                infos[oid] = {"id": oid, "name": "", "parents": []}
        return infos[oid]
    raus = {}
    def eintrag(oid):
        i = info(oid)
        oben = (i.get("parents") or [None])[0]
        return {"id": oid, "name": i.get("name") or "Ordner im Drive", "oben": info(oben).get("name") if oben else "",
                "url": f"https://drive.google.com/drive/folders/{oid}", "videos": 0}
    for oid in quellen:
        raus.setdefault(oid, eintrag(oid))
    for oid, n in zahl.items():
        ziel = oid if oid in raus else next((q for q in quellen if q in (info(oid).get("parents") or [])), None)
        if ziel is None:
            raus[oid] = eintrag(oid)
            ziel = oid
        raus[ziel]["videos"] += n
    return list(raus.values())


def b_link_drive_ordner(a):
    liste = drive_ordner_liste(schluessel_fuer(a.projekt))
    if a.json:
        print(json.dumps({"ordner": liste}, ensure_ascii=False))
        return
    for o in liste:
        print(f"{o['name']}{' (in ' + o['oben'] + ')' if o['oben'] else ''} · {o['videos']} Video{'' if o['videos'] == 1 else 's'} · {o['url']}")


def b_drive_abgleich(a):
    if a.alle:
        liste = [s for s in alle_projekte() if code_fuer(s, False)]
    else:
        liste = [schluessel_fuer(a.projekt or fehler("Link angeben oder --alle"))]
    summe = {"weg": 0, "zurueck": 0, "neu": 0, "ersetzt": 0}
    for s in liste:
        try:
            r = drive_abgleich(s, neue=a.neue and not a.alle, trocken=a.trocken, warten=a.warten, leise=a.alle, nur_platzhalter=a.alle)
        except (SystemExit, Exception) as e:  # ein Link mit Fehler hält die anderen nicht auf
            if not a.alle:
                raise
            print(f"{datetime.now().isoformat(timespec='seconds')} {code_fuer(s, False)}: übersprungen ({type(e).__name__})", flush=True)
            continue
        for k in summe:
            summe[k] += len(r[k])
        text = abgleich_text(r)
        if a.alle:  # Cron Protokoll: nur Code und Zahlen, und nur wenn sich etwas tut
            if text or r["hinweis_neu"]:
                print(f"{datetime.now().isoformat(timespec='seconds')} {code_fuer(s, False)}: {text or 'Hinweis'}"
                      f"{' (Probe)' if a.trocken else ''}", flush=True)
            continue
        for titel in r["ersetzt"]:
            print(f"  neue Fassung: {titel}")
        for titel in r["neu"]:
            print(f"  neu: {titel}")
        for titel in r["weg"]:
            print(f"  nicht mehr im Drive: {titel}")
        for titel in r["zurueck"]:
            print(f"  wieder da: {titel}")
        print("@ " + json.dumps({"phase": "fertig", **{k: len(r[k]) for k in summe}, "hinweis": r["hinweis"]}, ensure_ascii=False))
        ende = text or ("keine neuen Videos oder Fassungen im Ordner, alles aktuell" if a.neue else "alles aktuell")
        if r["hinweis"]:  # letzte Zeile zeigen App und Dashboard, deshalb der Hinweis dort
            ende = f"{text}. {r['hinweis']}" if text else r["hinweis"]
        print(f"Drive geprüft{' (Probe, nichts geändert)' if a.trocken else ''}: {ende}", flush=True)


def b_versatz(a):
    """Lippensynchron prüfen (seit 16.11.2026): pro Video, ob die Drive Datei Bild und Ton per Edit List verschiebt und bei Mux
    deshalb versetzt läuft. Schon bereinigte (Direct Upload) zählen als in Ordnung. --reparieren bringt die betroffenen bereinigt
    neu zu Mux: Nummern, Links und Kommentare bleiben, die Seite nimmt die neue Fassung, sobald sie fertig ist (asset_rang),
    die alten danach mit `stageview mux --aufraeumen --ja` löschen."""
    nur = schluessel_fuer(a.projekt) if a.projekt else None
    alle, gesehen, betroffen = mux_assets(alle=True), set(), []
    for s, p in alle_projekte().items():
        if nur and s != nur:
            continue
        code = code_fuer(s, False)
        for v in p.get("videos", []):
            did = v.get("drive")
            if not did or did in gesehen:
                continue
            gesehen.add(did)
            beste = (alle.get(did) or [{}])[0]
            if beste.get("upload_id"):
                print(f"  ok (bereinigt)  {code} {v.get('titel')}")
                continue
            try:
                w = edit_versatz(did)
            except Exception as e:
                print(f"  ?               {code} {v.get('titel')} ({str(e)[:80]})")
                continue
            if abs(w) > VERSATZ_GRENZE:
                betroffen.append((s, did, v.get("titel") or did))
                print(f"  versetzt {w:+.2f} s {code} {v.get('titel')}")
            else:
                print(f"  ok              {code} {v.get('titel')}")
    print(f"{len(betroffen)} von {len(gesehen)} Videos laufen bei Mux versetzt")
    if not betroffen or not a.reparieren:
        if betroffen:
            print("Reparieren mit --reparieren (lädt jedes betroffene Video einmal auf VPS 2, verpackt es neu und lädt es zu Mux)")
        return
    angelegt = []
    for s, did, titel in betroffen:
        print(f"  bereinigt zu Mux: {titel}", flush=True)
        angelegt.append(mux_bereinigt(did)["id"])
    offen = mux_warten(angelegt, a.warten) if a.warten else set(angelegt)
    # Alle Links neu bauen, in denen eins der Videos steckt (ein Drive Video kann in mehreren Links sein, z.B. Test Links)
    ids = {did for _, did, _ in betroffen}
    with Sperre():
        for s in sorted(s for s, p in alle_projekte().items() if any(v.get("drive") in ids for v in p.get("videos", []))):
            melden(bauen(s))
    if offen:
        print(f"{len(offen)} noch in Arbeit bei Mux, später `stageview bauen`")


def b_mux_weg(a):
    """Assets bei Mux löschen, die in keinem Link stecken (für Abbrechen im Dashboard). Benutzte bleiben immer."""
    benutzt = benutzte_drives()
    weg = 0
    for aid in a.asset:
        if not re.fullmatch(r"[A-Za-z0-9]{10,80}", aid):
            continue
        try:
            x = mux(f"/video/v1/assets/{aid}")["data"]
        except SystemExit:
            continue  # schon weg
        did = str(x.get("passthrough") or "").removeprefix("drive:")
        if did in benutzt:
            print(f"bleibt (steckt in einem Link): drive:{did}")
            continue
        mux(f"/video/v1/assets/{aid}", "DELETE")
        weg += 1
    print(f"{weg} gelöscht")


def b_gruppe(a):
    """Videos einer Kategorie zuordnen (Nummern wie auf der Seite), mit --weg wieder herausnehmen, mit --reihenfolge die
    Kategorien sortieren. Links, Nummern und Kommentare bleiben, die Seite wird neu gebaut."""
    s = schluessel_fuer(a.projekt)
    if a.umbenennen or a.aufloesen:  # seit 01.12.2026: eine Kategorie umbenennen oder auflösen, ohne die anderen anzufassen
        alt = (a.umbenennen or a.aufloesen).strip()
        neu = re.sub(r"\s+", " ", (a.name or "")).strip()[:60]
        if a.umbenennen and not neu:
            fehler("--name \"Neuer Name\" fehlt")
        with Sperre():
            p = lesen_json(projekt_datei(s), {})
            gruppen = p.get("gruppen") or []
            treffer = next((g for g in gruppen + [v.get("gruppe") for v in p["videos"]] if g and g.lower() == alt.lower()), None)
            if not treffer:
                fehler(f"Kategorie „{alt}“ gibt es nicht. Da sind: " + (", ".join(gruppen) or "keine"))
            if a.umbenennen and neu.lower() != treffer.lower() and any(g.lower() == neu.lower() for g in gruppen):
                fehler(f"Kategorie „{neu}“ gibt es schon")
            for v in p["videos"]:
                if v.get("gruppe") == treffer:
                    if a.aufloesen:
                        v.pop("gruppe", None)
                    else:
                        v["gruppe"] = neu
            p["gruppen"] = [g for g in ((neu if g == treffer else g) for g in gruppen) if not (a.aufloesen and g == treffer)]
            schreiben_json(projekt_datei(s), p)
            melden(bauen(s))
        print(f"Kategorie „{treffer}“ aufgelöst, die Videos sind ohne Kategorie" if a.aufloesen else f"Kategorie „{treffer}“ heißt jetzt „{neu}“")
        return
    if not a.nr and not a.reihenfolge:
        fehler("Nummern der Videos fehlen (z.B. 1 2 5 oder 1,2,5)")
    if a.nr and not (a.name or a.weg):
        fehler("--name \"Kategorie\" oder --weg angeben")
    pj = projekt_json(code_fuer(s, False))
    nach_nr = {str(v["nr"]): v["id"] for v in pj["videos"]}
    nrs = [n for x in a.nr for n in re.split(r"[,\s]+", x) if n]
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        for n in nrs:
            vid = nach_nr.get(n) or fehler(f"Video {n} ist nicht auf der Seite")
            for v in p["videos"]:
                if vid in (v.get("drive"), v.get("id"), v.get("playback_id")):
                    if a.weg:
                        v.pop("gruppe", None)
                    else:
                        v["gruppe"] = a.name.strip()
        if a.reihenfolge:
            p["gruppen"] = [g.strip() for g in a.reihenfolge if g.strip()]
        schreiben_json(projekt_datei(s), p)
        melden(bauen(s))
    print(("ohne Kategorie: " if a.weg else f"Kategorie „{a.name}“: ") + ", ".join(nrs) if nrs else "Reihenfolge gesetzt")


def b_kategorien(a):
    """Kategorien eines Links lesen (seit 01.12.2026, für Claude, TESS und Alfred): Reihenfolge, Videos mit Nummer, Titel und Format,
    dazu die ohne Kategorie. YouTube Video und Shorts ordnet die Seite in jedem Abschnitt mit Quer- und Hochformat selbst an."""
    s = schluessel_fuer(a.projekt)
    pj = projekt_json(code_fuer(s, False))
    vids = pj.get("videos") or []
    form = lambda v: "Querformat" if (v.get("seitenverhaeltnis") or 0.56) >= 1 else "Hochformat"
    zeile = lambda v: f"  {v['nr']:>3}  {v.get('titel') or ''}  ({form(v)})"
    gruppen = [g for g in (pj.get("gruppen") or []) if any(v.get("gruppe") == g for v in vids)]
    if a.json:
        print(json.dumps({"gruppen": [{"name": g, "videos": [v["nr"] for v in vids if v.get("gruppe") == g]} for g in gruppen],
                          "ohne": [v["nr"] for v in vids if v.get("gruppe") not in gruppen]}, ensure_ascii=False))
        return
    print(f"{pj.get('titel') or s}  {BASIS_URL}/{code_fuer(s, False)}")
    ohne = [v for v in vids if v.get("gruppe") not in gruppen]
    if not gruppen:
        print("Noch keine Kategorien.")
    if ohne:
        print("Ohne Kategorie" if gruppen else "Videos")
        print("\n".join(zeile(v) for v in ohne))
    for g in gruppen:
        print(g)
        print("\n".join(zeile(v) for v in vids if v.get("gruppe") == g))
    print("Ändern: kategorien-setzen CODE --json '[{\"name\": \"Reels\", \"videos\": [1, 4]}]' (ganze Aufteilung, --trocken zeigt sie vorher), "
          "gruppe CODE 1 2 --name X, gruppe CODE --umbenennen ALT --name NEU, gruppe CODE --aufloesen NAME, gruppe CODE --reihenfolge A B")


def b_kategorien_setzen(a):
    """Alle Kategorien eines Links auf einmal (seit 01.12.2026, Ole: „Kategorien anlegen und die Videos reinziehen, über die UI und
    nicht nur Claude“): Ordnen auf der Kundenseite und im Admin Dashboard schicken die ganze Aufteilung als JSON
    {"gruppen": [{"name": "Reels", "videos": [1, 4]}, …]} in der Reihenfolge der Abschnitte. Videos der Seite, die in keiner Kategorie
    stehen, sind danach ohne Kategorie. Leere Kategorien fallen weg. Links, Nummern, Kommentare und Freigaben bleiben."""
    s = schluessel_fuer(a.projekt)
    if not a.datei and not a.json:
        fehler('--json \'[{"name": "Reels", "videos": [1, 4]}]\' oder --datei angeben')
    try:
        d = json.loads(a.json if a.json else Path(a.datei).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        fehler("Kategorien nicht lesbar (JSON)")
    gruppen = d.get("gruppen") if isinstance(d, dict) else d if isinstance(d, list) else None
    if not isinstance(gruppen, list) or len(gruppen) > 50:
        fehler("gruppen fehlt (Liste mit name und videos)")
    pj = projekt_json(code_fuer(s, False))
    nach_nr = {str(v["nr"]): v["id"] for v in pj["videos"]}
    ziel, namen = {}, []
    for g in gruppen:
        name = re.sub(r"\s+", " ", str((g or {}).get("name") or "")).strip()[:60]
        if not name:
            fehler("Jede Kategorie braucht einen Namen")
        if name.lower() in (n.lower() for n in namen):
            fehler(f"Kategorie „{name}“ gibt es doppelt")
        nrs = [str(n) for n in (g.get("videos") or [])]
        for n in nrs:
            vid = nach_nr.get(n) or fehler(f"Video {n} ist nicht auf der Seite")
            if vid in ziel:
                fehler(f"Video {n} steht in zwei Kategorien")
            ziel[vid] = name
        if nrs:
            namen.append(name)
    auf_seite = set(nach_nr.values())
    if a.trocken:
        titel = {v["id"]: v.get("titel") or "" for v in pj["videos"]}
        for name in namen:
            nrs = [n for n, vid in nach_nr.items() if ziel.get(vid) == name]
            print(f"{name}: " + ", ".join(f"{n} {titel[nach_nr[n]]}" for n in sorted(nrs, key=int)))
        ohne = [n for n, vid in nach_nr.items() if vid not in ziel]
        if ohne:
            print("Ohne Kategorie: " + ", ".join(sorted(ohne, key=int)))
        print("(trocken, nichts geändert)")
        return
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        for v in p["videos"]:
            vid = next((x for x in (v.get("drive"), v.get("id"), v.get("playback_id")) if x in auf_seite), None)
            if not vid:
                continue  # noch bei Mux oder ausgeblendet: bleibt, wie es ist
            if vid in ziel:
                v["gruppe"] = ziel[vid]
            else:
                v.pop("gruppe", None)
        p["gruppen"] = namen
        schreiben_json(projekt_datei(s), p)
        melden(bauen(s))
    print(f"Kategorien gesetzt: {', '.join(namen) or 'keine'} ({len(ziel)} von {len(auf_seite)} Videos in einer Kategorie)")


def b_titel(a):
    a.titel = a.titel_option or a.titel
    if not a.titel:
        fehler("neuer Titel fehlt")
    s = schluessel_fuer(a.projekt)
    code = code_fuer(s, False)
    pj = projekt_json(code)
    ziel = next((v for v in pj["videos"] if str(v["nr"]) == str(a.nr)), None) or fehler(f"Video {a.nr} nicht im Projekt")
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        for v in p["videos"]:
            if (v.get("drive") or v.get("id") or v.get("playback_id")) == ziel["id"]:
                v["titel"] = a.titel
        schreiben_json(projekt_datei(s), p)
        melden(bauen(s))


def b_entfernen(a):
    s = schluessel_fuer(a.projekt)
    code = code_fuer(s, False)
    pj = projekt_json(code)
    ziel = next((v for v in pj["videos"] if str(v["nr"]) == str(a.nr)), None) or fehler(f"Video {a.nr} nicht im Projekt")
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        p["videos"] = [v for v in p["videos"] if (v.get("drive") or v.get("id") or v.get("playback_id")) != ziel["id"]]
        if ziel["id"] not in (p.get("entfernt") or []):  # der Drive Abgleich holt es nie von selbst zurück
            p["entfernt"] = (p.get("entfernt") or []) + [ziel["id"]]
        schreiben_json(projekt_datei(s), p)
        melden(bauen(s))
    print(f"„{ziel['titel']}“ ist von der Seite runter (Nummer {a.nr} bleibt reserviert, Kommentare bleiben gespeichert)")


def b_projekt_titel(a):
    s = nur_videolink(schluessel_fuer(a.projekt))
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        if a.kunde_id:  # Kunde aus der Liste zuteilen: Name, Ordner und (ohne --firma) die Firma des Kunden
            k = kunde_aus_liste(a.kunde_id)
            p.update(kunde=k["name"], kunde_ordner=k["id"])
            if a.firma is None:
                p["firma"] = k["firma"]
        for feld in ("titel", "kunde", "firma", "hinweis"):
            wert = getattr(a, feld)
            if wert is not None:
                p[feld] = wert
        if getattr(a, "art", None):  # seit 10.12.2026: nur das Feld, Platzhalter, Status und Posting bleiben immer gespeichert
            if a.art == "pipeline":
                if p.get("art") != "pipeline" and "kalender" not in p and kunde_einstellung(p.get("kunde_ordner")).get("kalender"):
                    p["kalender"] = True  # Standard des Kunden für Pipeline Links
                p["art"] = "pipeline"
            else:
                p.pop("art", None)
        if getattr(a, "online_auto", None):  # seit 12.12.2026: Online aus Metricool an oder aus (wieder an hebt die Ruhe auf)
            for feld in ("online_ruht", "online_fertig_seit"):
                p.pop(feld, None)
            p["online_auto"] = a.online_auto == "an"
            if p["online_auto"]:
                p["online_letzter_treffer"] = datetime.now(BERLIN).strftime("%Y-%m-%d")
        if getattr(a, "kalender", None):  # Content Kalender im Link an oder aus (seit 14.12.2026 Standard aus, Ole: „standardmäßig Nein“)
            p["kalender"] = a.kalender == "an"
        if getattr(a, "darstellung", None):  # seit 17.11.2026: abschnitte (Standard) oder youtube (Langvideo groß, Shorts daneben)
            if a.darstellung == "youtube":
                p["darstellung"] = "youtube"
            else:
                p.pop("darstellung", None)
        schreiben_json(projekt_datei(s), p)
        melden(bauen(s))


def b_platzhalter(a):
    """Platzhalter dazu (seit 10.12.2026, Ole: „Platzhalter dazu“ im Dashboard, eine Zeile pro Video aus der Timeline)."""
    s = nur_videolink(schluessel_fuer(a.projekt))
    neu = platzhalter_eintraege(a.titel, (a.gruppe or "").strip() or None)
    if not neu:
        fehler("Titel fehlt")
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        if neu[0].get("gruppe") and neu[0]["gruppe"] not in (p.get("gruppen") or []):
            p["gruppen"] = (p.get("gruppen") or []) + [neu[0]["gruppe"]]
        videos_aufnehmen(p, neu)
        schreiben_json(projekt_datei(s), p)
        ergebnis = bauen(s)
    code = code_fuer(s, False)
    pj = lesen_json(WEB / code / "projekt.json", {})
    ids = {e["id"] for e in neu}
    eintraege = [{**v, "status": "unbearbeitet", "offen": 0, "kommentare": 0} for v in pj.get("videos", []) if v["id"] in ids]
    if a.json:
        print(json.dumps(eintraege, ensure_ascii=False))
    else:
        melden(ergebnis)
        for v in eintraege:
            print(f"  Platzhalter {v['nr']}: {v['titel']}  {BASIS_URL}/{code}/{v['nr']}")


def b_version(a):
    """Neue Version von Hand (seit 10.12.2026, Ole: „drei Punkte, neue Version hochladen, Link einfügen, als V2 auf demselben Platz“).
    Eine Drive Videodatei wird die neue Version eines Videos oder füllt einen Platzhalter. Nummer, Link, Titel, Kategorie, Status,
    Posting und Kommentare bleiben, die bisherige Version bleibt auf der Seite wählbar. Bis Mux fertig ist, läuft die bisherige."""
    s = schluessel_fuer(a.projekt)
    code = code_fuer(s, False) or fehler("Link hat noch keinen Code")
    ziel = next((v for v in projekt_json(code)["videos"] if str(v["nr"]) == str(a.nr)), None) or fehler(f"Video {a.nr} nicht im Projekt")
    f = drive_datei(drive_id(a.quelle))
    if not ist_video(f):
        fehler(f"„{f.get('name')}“ ist keine Videodatei. Bitte den Link zur Datei selbst, nicht zum Ordner")
    did = f["id"]
    p = lesen_json(projekt_datei(s), {})
    schon_da = next((v for v in p.get("videos", []) if v.get("drive") == did), None)
    if schon_da and did == ziel["id"]:
        # Ole, 12.12.2026: Datei im Drive ersetzt (gleicher Name, ohne V2), der Drive Abgleich hat sie schon eingesetzt, danach
        # kam „Neue Version hochladen“ mit derselben Datei. Kein Fehler, nur sagen, dass es schon erledigt ist
        nr_jetzt = versionen_kette(schon_da)[1]
        print(f"Schon erledigt: „{f.get('name')}“ ist bereits Version V{nr_jetzt} von Video {ziel['nr']}"
              + (", Mux bereitet sie gerade noch vor, bis dahin läuft die vorige" if schon_da.get("fassung_offen") else "")
              + ". Der Drive Abgleich hat sie von selbst eingesetzt.")
        return
    if schon_da:
        andere = next((v for v in projekt_json(code)["videos"] if v["id"] == did), {})
        fehler(f"Diese Datei ist schon Video {andere.get('nr', '?')} „{andere.get('titel') or schon_da.get('titel')}“ auf dieser Seite")
    k = {"drive": did, "groesse": int(f.get("size") or 0) or None, "ordner": (f.get("parents") or [None])[0], "datei": f["name"],
         "md5": f.get("md5Checksum")}
    vor_assets = mux_assets(alle=True)
    try:
        if link_freigeben(did):
            print(f"  Drive Link freigegeben: {f['name']}")
    except Exception as e:
        print(f"  Hinweis: Freigabe nicht geprüft ({str(e)[:120]})")
    schon = next((x for x in vor_assets.get(did) or [] if x.get("status") in ("ready", "preparing")), None)
    asset = schon["id"] if schon else mux_neu(did, ziel.get("titel"))["id"]  # schon bei Mux (z.B. aus einem anderen Link): mitnehmen
    print(f"  {'schon bei Mux' if schon else 'zu Mux'}: {f['name']}", flush=True)
    weg_damit = lambda: None if schon else mux(f"/video/v1/assets/{asset}", "DELETE")
    alt = ziel["id"]
    if neue_fassung_melden(code, did, alt=alt) is None:  # Kommentare, Status und Verlauf zuerst auf die neue Datei
        weg_damit()
        fehler("Kommentar Dienst nicht erreicht, nichts geändert. Bitte gleich noch einmal")
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        alle_nr = lesen_json(DATEN / "nummern.json", {})
        feste = alle_nr.setdefault(code, {})
        i = next((j for j, v in enumerate(p["videos"]) if (v.get("drive") or v.get("id")) == alt), None)
        if i is None:
            neue_fassung_melden(code, alt, alt=did, still=True)
            weg_damit()
            fehler("Das Video ist inzwischen nicht mehr auf der Seite, nichts geändert")
        v = p["videos"][i]
        if v.get("platzhalter"):
            p["videos"][i] = {**{x: k[x] for x in ("drive", "groesse", "ordner", "datei", "md5") if k.get(x)},
                              **{x: v[x] for x in ("titel", "gruppe", "posting", "slug") if v.get(x)}}
            neu_nr = versionen_kette(p["videos"][i])[1]
        else:
            vor = next((x for x in vor_assets.get(alt) or [] if x.get("status") == "ready"), None)
            v["versionen"] = (v.get("versionen") or []) + [version_eintrag(vor, versionen_kette(v)[1], drive=alt, datei=v.get("datei"), groesse=v.get("groesse"))]
            v["vorher"] = [x for x in v.get("vorher") or [] if x not in (alt, did)] + [alt]
            v.update({x: k[x] for x in ("drive", "groesse", "ordner", "datei", "md5") if k.get(x)})
            v["fassung_offen"] = asset
            neu_nr = versionen_kette(v)[1]
        if alt in feste and did not in feste:  # gleiche Nummer, gleicher Link /<code>/<nr>
            feste[did] = feste.pop(alt)
        schreiben_json(projekt_datei(s), p)
        schreiben_json(DATEN / "nummern.json", alle_nr)
        bauen(s)
    neue_fassung_melden(code, did, alt=alt, still=True)  # was in den Sekunden dazwischen noch an der alten Datei landete
    if ziel.get("platzhalter"):
        try:
            api(code, "status", "POST", {"eintraege": [{"video": did, "status": "freigabe"}], "name": "Stagecraft"})
        except SystemExit:
            print("  Hinweis: Status nicht auf Zur Freigabe gesetzt", flush=True)
    print(f"V{neu_nr} von „{ziel.get('titel')}“ eingesetzt: {BASIS_URL}/{code}/{ziel['nr']}", flush=True)
    if a.warten and not mux_warten([asset], a.warten):
        with Sperre():
            p = lesen_json(projekt_datei(s), {})
            for v in p.get("videos", []):
                if v.get("fassung_offen") == asset:
                    v.pop("fassung_offen", None)
            schreiben_json(projekt_datei(s), p)
            bauen(s)
        print("  Mux ist fertig, die neue Version läuft auf der Seite", flush=True)
    else:
        print("  Mux arbeitet noch, bis dahin läuft die bisherige Version, danach wechselt die Seite von selbst", flush=True)


def b_posting(a):
    """Posting Datum von Hand (seit 10.12.2026). Nur Datum = 00:00, gilt dann als Tag ohne Uhrzeit."""
    s = schluessel_fuer(a.projekt)
    code = code_fuer(s, False)
    pj = projekt_json(code)
    ziel = next((v for v in pj["videos"] if str(v["nr"]) == str(a.nr)), None) or fehler(f"Video {a.nr} nicht im Projekt")
    wert = None
    if a.datum not in ("weg", "-", ""):
        m = re.fullmatch(r"(\d{4}-\d{2}-\d{2})(?:[T ](\d{2}):(\d{2}))?", a.datum.strip())
        if not m:
            m2 = re.fullmatch(r"(\d{1,2})\.(\d{1,2})\.(\d{4})(?:\s+(\d{1,2}):(\d{2}))?", a.datum.strip())
            if not m2:
                fehler("Datum bitte als 2026-12-14, 2026-12-14T18:00 oder 14.12.2026")
            t, mo, j, h, mi = m2.groups()
            wert = f"{j}-{int(mo):02d}-{int(t):02d}T{int(h or 0):02d}:{mi or '00'}"
        else:
            wert = f"{m.group(1)}T{m.group(2) or '00'}:{m.group(3) or '00'}"
        try:
            datetime.strptime(wert, "%Y-%m-%dT%H:%M")
        except ValueError:
            fehler("Dieses Datum gibt es nicht")
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        for v in p["videos"]:
            if (v.get("drive") or v.get("id") or v.get("playback_id")) == ziel["id"]:
                if wert:
                    v["posting"] = wert
                    v.pop("posting_gesperrt", None)
                else:
                    v.pop("posting", None)
                    # Ole, 12.12.2026: gelöscht heißt, der Abgleich setzt kein Datum aus dem jetzigen Plan mehr, erst wieder,
                    # wenn in Metricool ein Plan verschoben, gelöscht oder neu ist (Stand der Pläne vom letzten Abgleich)
                    v["posting_gesperrt"] = dict(v.get("metricool_plan") or {})
                v.pop("posting_metricool", None)
        schreiben_json(projekt_datei(s), p)
        if not termine_eintragen(s, p):
            melden(bauen(s))
    print(f"{ziel['titel']}: Posting {wert[8:10] + '.' + wert[5:7] + '.' + wert[:4] + ('' if wert.endswith('T00:00') else ' ' + wert[11:]) if wert else 'entfernt'}")


def b_offline(a):
    """Projekt vom Netz nehmen: Link zeigt danach 404. Daten wandern ins Archiv, Kommentare bleiben in der Datenbank.
    Seit 17.11.2026 auch aus dem Dashboard („Link löschen“, Ole), dann mit --von. Zurück mit `stageview wiederherstellen`."""
    if not a.ja:
        fehler("nimmt den Link für alle vom Netz, nur mit --ja (und nur, wenn Ole es will)")
    s = schluessel_fuer(a.projekt)
    code = code_fuer(s, False)
    with Sperre():
        ziel = DATEN / "archiv" / f"{s}-{datetime.now().strftime('%Y%m%d-%H%M%S')}.json"
        ziel.parent.mkdir(parents=True, exist_ok=True)
        os.replace(projekt_datei(s), ziel)
        p = lesen_json(ziel, {})
        p["geloescht"] = {"am": datetime.now().isoformat(timespec="seconds"), "von": (getattr(a, "von", None) or "stageview").strip()[:60]}
        schreiben_json(ziel, p)
        if code and (WEB / code).is_dir():
            shutil.rmtree(WEB / code)
    print(f"{s} ist offline ({BASIS_URL}/{code} zeigt jetzt 404), Daten im Archiv: {ziel.name}")


def b_wiederherstellen(a):
    """Gelöschten Link zurückholen (seit 17.11.2026): neueste Fassung aus dem Archiv, gleicher Code, gleiche Nummern, gleiche
    Kommentare. Ohne Angabe: Liste der gelöschten Links. Achtung: hat Ole inzwischen `mux --aufraeumen` laufen lassen, können
    die Videos bei Mux weg sein, dann fehlen sie auf der Seite."""
    archiv, codes = DATEN / "archiv", lesen_json(DATEN / "codes.json", {})
    dateien = sorted(archiv.glob("*.json"), key=lambda f: f.stat().st_mtime, reverse=True) if archiv.is_dir() else []
    ohne_zeit = lambda f: re.sub(r"-\d{8}-\d{6}$", "", f.stem)
    if not a.projekt:
        if not dateien:
            print("Keine gelöschten Links im Archiv.")
        for f in dateien[:40]:
            p, s = lesen_json(f, {}), ohne_zeit(f)
            g = p.get("geloescht") or {}
            online = " (wieder online)" if projekt_datei(s).exists() else ""
            print(f"{codes.get(s, '?'):8} {p.get('titel') or s}  ·  {p.get('kunde') or ''}  ·  gelöscht {g.get('am', '?')} von {g.get('von', '?')}  ·  {f.name}{online}")
        return
    t = a.projekt.strip()
    if "stagecraft.media" in t:
        t = [x for x in t.split("stagecraft.media", 1)[1].split("?")[0].split("/") if x][0]
    s = next((k for k, c in codes.items() if c == t), None) or ohne_zeit(Path(t))
    treffer = [f for f in dateien if f.stem == t.removesuffix(".json") or ohne_zeit(f) == s]
    if not treffer:
        fehler(f"Nichts im Archiv für {a.projekt} (stageview wiederherstellen ohne Angabe zeigt die Liste)")
    f = treffer[0]
    s = ohne_zeit(f)
    if projekt_datei(s).exists():
        fehler(f"{s} ist schon online: {BASIS_URL}/{codes.get(s, '')}")
    with Sperre():
        p = lesen_json(f, {})
        p.pop("geloescht", None)
        schreiben_json(projekt_datei(s), p)
        f.unlink()
        melden(bauen(s))
    print(f"{s} ist wieder online: {BASIS_URL}/{code_fuer(s, False)}")


def b_bauen(a):
    with Sperre():
        if not a.projekt:
            for k, s_, code, neu in kalenderlinks_sichern():
                if neu:
                    print(f"  Kalenderlink neu für {k['name']}: {kalender_url(code)}")
        melden(bauen(schluessel_fuer(a.projekt) if a.projekt else None))


def b_kalenderlink(a):
    """Kalenderlink eines Kunden (oder aller) zeigen. Fehlt einer, wird er angelegt und gebaut (seit 14.12.2026)."""
    with Sperre():
        if a.kunde:
            k = kunde_finden(a.kunde)
            k = kunde_aus_liste(k["ordner"])
            reihe = [(k, *kalenderlink_sichern(k))]
        else:
            reihe = kalenderlinks_sichern()
        neu = [s_ for _, s_, _, n in reihe if n]
        for s_ in neu:
            bauen(s_, assets={})
    if a.json:
        print(json.dumps([{"kunde": k["id"], "name": k["name"], "code": code, "link": kalender_url(code), "neu": n}
                          for k, _, code, n in reihe], ensure_ascii=False))
        return
    for k, _, code, n in reihe:
        print(f"{k['name']:<28} {kalender_url(code)}{'  (neu angelegt)' if n else ''}")
    if a.kunde:
        print("Der Kalender fragt zuerst das Passwort des Kunden (dasselbe wie bei Stage Reply und in allen Apps), danach merkt sich der Browser es 30 Tage.\n"
              "Der Link öffnet sich immer im Browser, nie in der StageView App.")


def b_kommentare(a):
    code = code_fuer(schluessel_fuer(a.projekt), False)
    pj, d = projekt_json(code), api(code)
    titel = {v["id"]: (v["nr"], v["titel"]) for v in pj["videos"]}
    oben = [k for k in d["kommentare"] if not k.get("antwort_auf") and (a.alle or not k["erledigt"])]
    if a.karte:
        reihe = [v["id"] for v in pj["videos"]]
        oben.sort(key=lambda k: (reihe.index(k["video"]) if k["video"] in reihe else 99, k.get("zeit") if k.get("zeit") is not None else 1e9))
        videos = {k["video"] for k in oben}
        if len(videos) == 1:
            nr, t = titel[next(iter(videos))]
            return karte_drucken(kommentar_karte([notiz(k.get("zeit"), k["text"], k["name"], f"{BASIS_URL}/{code}/{nr}") for k in oben],
                                                 t, f"{BASIS_URL}/{code}/{nr}"))
        if not oben:
            print("Keine offenen Kommentare." if not a.alle else "Keine Kommentare.")
            return
        return karte_drucken(kommentar_karte([notiz(k.get("zeit"), k["text"], k["name"], f"{BASIS_URL}/{code}/{titel[k['video']][0]}",
                                                    titel[k["video"]][1]) for k in oben if k["video"] in titel],
                                             pj.get("titel") or "", f"{BASIS_URL}/{code}"))
    if not oben:
        print("Keine offenen Kommentare." if not a.alle else "Keine Kommentare.")
    for vid in [v["id"] for v in pj["videos"]]:
        ks = [k for k in oben if k["video"] == vid]
        if not ks:
            continue
        nr, t = titel[vid]
        print(f"\nVideo {nr}: {t}  ({BASIS_URL}/{code}/{nr})")
        for k in ks:
            stelle = dauer_text(k["zeit"]) if k.get("zeit") is not None else "-"
            print(f"  [{k['id']}] {stelle}  {k['name']}{' (Stagecraft)' if k.get('rolle') == 'team' else ''}: {k['text']}{'  ✓ erledigt' if k['erledigt'] else ''}")
            for r in [x for x in d["kommentare"] if x.get("antwort_auf") == k["id"]]:
                print(f"      ↳ [{r['id']}] {r['name']}{' (Stagecraft)' if r.get('rolle') == 'team' else ''}: {r['text']}")


def kommentar_projekt(a, kid):
    code = code_fuer(schluessel_fuer(a.projekt), False)
    d = api(code)
    k = next((x for x in d["kommentare"] if x["id"] == kid), None) or fehler(f"Kommentar {kid} nicht in {code}")
    return code, k


def b_antworten(a):
    code, k = kommentar_projekt(a, a.id)
    r = api(code, "kommentare", "POST", {"video": k["video"], "text": a.text, "name": a.als, "antwort_auf": k.get("antwort_auf") or k["id"]})
    print(f"Antwort gespeichert ({r['id']}) als {a.als} mit Abzeichen Stagecraft")


def gleicher_text(t):
    return re.sub(r"\s+", " ", (t or "").strip()).casefold()


def kommentar_setzen(code, v, zeit, text, als, vorhanden):
    """Ein Kommentar vom Team. Gibt es denselben Text an diesem Video schon, wird er nicht doppelt gesetzt (z.B. nach einem Abbruch)."""
    alt = next((k for k in vorhanden if k["video"] == v["id"] and not k.get("antwort_auf") and gleicher_text(k["text"]) == gleicher_text(text)), None)
    stelle = dauer_text(zeit) if zeit is not None else "ohne Stelle"
    if alt:
        print(f"  schon da [{alt['id']}] {stelle}: {text[:70]}")
        return None
    r = api(code, "kommentare", "POST", {"video": v["id"], "zeit": zeit, "text": text, "name": als})
    print(f"  gesetzt [{r['id']}] {stelle} als {als}: {text[:70]}")
    return r


def b_kommentar(a):
    """Neuer Kommentar vom Team an einer Stelle im Video (z.B. Feedback aus dem Team einsortieren, 16.11.2026). Ohne --zeit ohne Stelle."""
    code, _, v = video_aus(a.projekt, a.nr)
    zeit = zeit_lesen(a.zeit, v.get("dauer"))
    if kommentar_setzen(code, v, zeit, a.text, a.als, api(code)["kommentare"]):
        print(f"Sichtbar für alle mit dem Link, mit Abzeichen Stagecraft: {BASIS_URL}/{code}/{v['nr']}")


def b_kommentare_setzen(a):
    """Mehrere Kommentare auf einmal aus einer JSON Liste [{"zeit": "1:08", "text": "…"}, {"zeit": null, "text": "…"}].
    Erst wird alles geprüft (Zeiten, Texte), dann gesetzt, so bleibt nie die Hälfte liegen. Mit --trocken nur die Vorschau."""
    code, _, v = video_aus(a.projekt, a.nr)
    try:
        roh = json.loads(sys.stdin.read() if a.datei == "-" else Path(a.datei).read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        fehler(f"Liste nicht lesbar: {e}")
    if isinstance(roh, dict):
        roh = roh.get("kommentare") or []
    if not isinstance(roh, list) or not roh:
        fehler('Erwartet eine Liste wie [{"zeit": "1:08", "text": "…"}]')
    plan = []
    for i, k in enumerate(roh, 1):
        if not isinstance(k, dict) or not str(k.get("text") or "").strip():
            fehler(f"Eintrag {i} hat keinen Text")
        plan.append((zeit_lesen(k.get("zeit"), v.get("dauer")), str(k["text"]).strip(), str(k.get("als") or a.als)))
    plan.sort(key=lambda p: (p[0] is None, p[0] or 0))
    link = f"{BASIS_URL}/{code}/{v['nr']}"
    if a.karte and a.trocken:
        return karte_drucken(kommentar_karte([notiz(z, t, n, link) for z, t, n in plan], v["titel"], link, a.als, vorschau=True))
    print(f"{v['titel']} (Video {v['nr']}): {len(plan)} Kommentare{' (Vorschau, nichts gesetzt)' if a.trocken else ''}")
    if a.trocken:
        for zeit, text, als in plan:
            print(f"  {dauer_text(zeit) if zeit is not None else 'ohne Stelle':>11}  {als}: {text}")
        return
    vorhanden = api(code)["kommentare"]
    neu = sum(1 for zeit, text, als in plan if kommentar_setzen(code, v, zeit, text, als, vorhanden))
    print(f"{neu} neu gesetzt, sichtbar für alle mit dem Link: {BASIS_URL}/{code}/{v['nr']}")
    if a.karte:
        karte_drucken(kommentar_karte([notiz(z, t, n, link) for z, t, n in plan], v["titel"], link, a.als, neu=True))


def b_kontext(a):
    """Alles, um Feedback ohne Ansehen an die richtigen Stellen zu setzen: Transkript, Schnitte, Lautheit, Bildbögen, Kommentare."""
    code, _, v = video_aus(a.projekt, a.nr)
    start = time.time()
    tr = lesen_json(transkript_datei(v), None)
    if tr and (a.neu or tr.get("sprache") != a.sprache):
        tr = None
    spur = None if tr else transkript_anfragen(v, a.sprache)   # Mux schreibt, während ffmpeg das Video durchschaut
    ordner, ana = analyse_holen(code, v, a.abstand, a.neu)
    if spur:
        tr = transkript_abholen(v, *spur, a.sprache, start + a.warten)
    text = kontext_text(code, v, ordner, ana, tr, api(code)["kommentare"])
    schreiben(ordner / "kontext.md", text)
    print(text + f"\n(gespeichert: {ordner}/kontext.md)")


def b_transkript(a):
    code, _, v = video_aus(a.projekt, a.nr)
    tr = transkript_holen(v, a.sprache, a.warten, a.neu)
    if not tr:
        print("Mux schreibt noch am Transkript. In 1 bis 2 Minuten denselben Befehl noch einmal.")
        return
    print(f"# Transkript: {v['titel']} (Video {v['nr']}, {BASIS_URL}/{code}/{v['nr']}), Mux Spracherkennung")
    for s in (tr["stuecke"] if a.roh else saetze(tr["stuecke"])):
        print(f"{dauer_text(s['von'])} bis {dauer_text(s['bis'])}  {s['text']}")


def b_lautheit(a):
    code, _, v = video_aus(a.projekt, a.nr)
    _, ana = analyse_holen(code, v)
    print(f"{v['titel']} (Video {v['nr']}): gesamt {lufs_text(lufs(ana['lautheit']))} integriert (EBU R128)")
    for b in a.bereiche:
        teile = re.split(r"\s*(?:-|bis)\s*", b.strip(), maxsplit=1)
        if len(teile) != 2:
            fehler(f"Bereich {b!r}: bitte als 1:08-1:46 angeben")
        von, bis = zeit_lesen(teile[0], v.get("dauer")), zeit_lesen(teile[1], v.get("dauer"))
        if von is None or bis is None or bis <= von:
            fehler(f"Bereich {b!r}: Ende muss nach dem Anfang liegen")
        print(f"  {dauer_text(von)} bis {dauer_text(bis)}: {lufs_text(lufs(ana['lautheit'], von, bis))}")


def b_kommentar_aendern(a):
    """Text eines Stagecraft Kommentars ändern (seit 16.11.2026, z.B. ein von TESS gesetzter Punkt). Kundenkommentare lehnt der Dienst ab."""
    code, k = kommentar_projekt(a, a.id)
    r = api(code, f"kommentare/{k['id']}/text", "POST", {"text": a.text})
    print(f"Kommentar {k['id']} geändert ({dauer_text(r['zeit']) if r.get('zeit') is not None else 'ohne Stelle'}): {r['text'][:90]}")


def b_erledigt(a):
    code, k = kommentar_projekt(a, a.id)
    api(code, f"kommentare/{k.get('antwort_auf') or k['id']}/erledigt", "POST", {"erledigt": not a.wieder_offen, "name": a.als})
    print("Kommentar samt Antworten " + ("wieder offen" if a.wieder_offen else "abgehakt"))


def b_loeschen(a):
    code, k = kommentar_projekt(a, a.id)
    api(code, f"kommentare/{k['id']}", "DELETE")
    print(f"Kommentar {k['id']} gelöscht ({k['name']}: {k['text'][:60]}), Antworten darauf auch")


def b_status(a):
    code = code_fuer(schluessel_fuer(a.projekt), False)
    if a.karte:
        eintrag, videos = link_karte(lesen_json(projekt_datei(schluessel_fuer(a.projekt)), {}), code, True)
        return karte_drucken({"art": "stageview", "titel": "Stand", "eintraege": [eintrag], "videos": videos})
    pj, d = projekt_json(code), api(code)
    offen = {}
    for k in d["kommentare"]:
        if not k.get("antwort_auf") and not k["erledigt"]:
            offen[k["video"]] = offen.get(k["video"], 0) + 1
    zaehl = {}
    for v in pj["videos"]:
        st = status_von(d, v)
        zaehl[st] = zaehl.get(st, 0) + 1
        von = (d["status"].get(v["id"]) or {}).get("von")
        n_offen = offen.get(v["id"], 0)
        extra = (f"  ({von})" if von else "") + (f"  · {n_offen} offene Kommentare" if n_offen else "")
        print(f"  {v['nr']:>3}  {STATUS[st]:<16} {v['titel']}{'  (Platzhalter)' if v.get('platzhalter') else ''}{extra}")
    print("\n" + ", ".join(f"{zaehl[k]} {STATUS[k]}" for k in STATUS if zaehl.get(k)) + f", {sum(offen.values())} offene Kommentare")


def b_freigabe(a):
    code = code_fuer(schluessel_fuer(a.projekt), False)
    pj = projekt_json(code)
    v = next((x for x in pj["videos"] if str(x["nr"]) == str(a.nr)), None) or fehler(f"Video {a.nr} nicht im Projekt")
    api(code, "status", "POST", {"video": v["id"], "status": a.status, "name": a.als})
    print(f"{v['titel']}: {STATUS[a.status]}")


# ---------------------------------------------------------------- Online aus Metricool (seit 12.12.2026)
# Ole: „Knopf bei StageView, dass er selber checkt, ob Videos online sind … selber den Status auf Online setzen, aber nur Pipeline
# Links und nur da, wo die Funktion aktiviert ist“, „mit einem Script, aber TESS einmal am Tag drüberschauen“, „zu alte oder klar
# inaktive Links abschalten für die Performance“. Ohne KI: Zuordnung über die Dateigröße (Metricool speichert die Drive Datei
# bytegleich, an Clemens am 12.12.2026 alle 37 Posts geprüft), auch über frühere Versionen. Setzt nur auf Online und das Posting
# Datum aus Metricool, setzt nie zurück. Feld am Projekt: online_auto (fehlt = an, false = aus), online_ruht {seit, grund} wenn der
# Lauf ihn selbst abgeschaltet hat, online_fertig_seit, online_letzter_treffer, online_check {am, gesetzt, posting, offen}.
# Stündlich 8 bis 22 Uhr (Cron von hermes, `online-check --alle`), Bericht für TESS in data/stageview/online-check.json.
METRICOOL_BEFEHL = Path.home() / ".local" / "bin" / "metricool"
GROESSEN_DATEI = DATEN / "metricool-groessen.json"
GROESSEN_SOCIAL = HAUS / "data" / "social" / "metricool-groessen.json"  # gleicher Cache des Content Boards, nur gelesen
ONLINE_BERICHT = DATEN / "online-check.json"
ONLINE_PROTOKOLL = DATEN / "online-check.jsonl"
RUHE_FERTIG_TAGE = 7       # alle Videos online und nichts mehr geplant: nach 7 Tagen ruht die Prüfung
RUHE_ALT_TAGE = 60         # Link älter als 60 Tage und seit 45 Tagen kein Treffer mehr: ruht
RUHE_OHNE_TREFFER_TAGE = 45
NICHT_RAUS_STUNDEN = 2     # Posting Datum so lange vorbei und nicht online: für TESS
NICHT_GEPLANT_STUNDEN = 48 # Posting Datum so bald, aber in Metricool nichts eingeplant: für TESS (seit 12.12.2026 abends)
OHNE_DATEI_TAGE = 21       # Posts ohne passende Datei im Drive: so weit zurück zeigt der Lauf sie TESS zum Zuordnen
METRICOOL_ZUORDNUNGEN = DATEN / "metricool-zuordnungen.jsonl"  # Protokoll: wer welchen Post welchem Video zugeordnet hat (Wochenbericht)
METRICOOL_IGNORIERT = DATEN / "metricool-ignoriert.json"  # Posts, die zu keinem Video gehören (TESS oder Ole), {id: {grund, von, am}}


def online_an(p):
    return p.get("art") == "pipeline" and p.get("online_auto") is not False


def kunde_eintrag(p):
    k = next((x for x in kunden() if p.get("kunde_ordner") and x.get("key") == p.get("kunde_ordner")), None)
    if not k:
        reg = next((r for r in register_kunden() if r.get("ordner") == p.get("kunde_ordner")), {})
        k = next((x for x in kunden() if reg and x.get("kunde_id") == reg.get("id")), None)
    return k or {}


def metricool_marke(p):
    return kunde_eintrag(p).get("metricool_brand_id")


class MetricoolGroessen:
    """Dateigröße der Videos in Metricool (HEAD, einmal pro URL, ändert sich nie)."""
    def __init__(self):
        self.cache = {**lesen_json(GROESSEN_SOCIAL, {}), **lesen_json(GROESSEN_DATEI, {})}
        self.neu = False

    def __call__(self, url):
        if not (url or "").startswith("http"):
            return None
        if url not in self.cache or not self.cache[url]:
            try:
                r = urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=20)
                self.cache[url] = int(r.headers.get("Content-Length") or 0) or None
            except Exception:  # noqa: BLE001  beim nächsten Lauf nochmal
                return None
            self.neu = True
        return self.cache[url]

    def sichern(self):
        if self.neu:
            schreiben_json(GROESSEN_DATEI, {u: g for u, g in self.cache.items() if g})


# Recycled Content (Ole 14.12.2026): Posts mit dem Metricool Label „Recycled Content“ sind interne Reposts der Recycling Engine
# (z. B. TikTok Reposts mit der Test Reel Datei). StageView sieht sie nicht: sie setzen kein Posting Datum und kein Online, gelten
# nicht als Post ohne Datei und lassen sich nicht zuordnen. Der Content Kalender blendet sie genauso aus (STAGECRAFT_STAGEBOARD).
RECYCLED_LABEL = "recycled content"


def ist_recycled(q):
    return any(str((t or {}).get("name") or "").strip().lower() == RECYCLED_LABEL for t in (q.get("brandTags") or []))


# Aus dem Content Kalender genommen (Ole 15.12.2026, „Videos wieder ins noch nicht eingeplant ziehen“): der Post bleibt in Metricool als
# Entwurf mit dem Label „Noch ohne Termin“ (STAGECRAFT_STAGEBOARD, kalender.mjs herausnehmen). Er ist kein Plan: kein Posting Datum, nicht
# offen. Er zählt aber weiter als Post des Videos, sonst hielte der Abgleich ein schon gelaufenes Test Reel mit derselben Datei für den
# echten Post und setzte das Video auf Online.
# Seit 17.12.2026 genauso: im Content Kalender gelöscht (Label „Gelöscht“, 30 Tage, dann löscht der Kalender Server den Post selbst).
OHNE_TERMIN_LABEL = "noch ohne termin"
GELOESCHT_LABEL = "gelöscht"


def ist_herausgenommen(q):
    namen = {unicodedata.normalize("NFC", str((t or {}).get("name") or "")).strip().lower() for t in (q.get("brandTags") or [])}
    return bool(q.get("draft")) and bool(namen & {OHNE_TERMIN_LABEL, GELOESCHT_LABEL})


def metricool_posts(marke, von, bis):
    r = subprocess.run([str(METRICOOL_BEFEHL), "posts", str(marke), von.strftime("%Y-%m-%d"), bis.strftime("%Y-%m-%d"), "--json"],
                       capture_output=True, text=True, timeout=240)
    if r.returncode:
        raise RuntimeError(f"Metricool: {(r.stderr or r.stdout).strip()[:200]}")
    d = json.loads(r.stdout or "[]")
    posts = d if isinstance(d, list) else d.get("posts") or d.get("data") or []
    return [q for q in posts if not ist_recycled(q)]


def post_kurz(q, groessen):
    zeit = ((q.get("publicationDate") or {}).get("dateTime") or "")[:16]
    prov = q.get("providers") or []
    return {"id": q.get("id"), "zeit": zeit, "heraus": ist_herausgenommen(q), "trial": (q.get("instagramData") or {}).get("type") == "TRIAL_REEL",
            "links": {x.get("network"): x.get("publicUrl") for x in prov if x.get("publicUrl")},
            "status": sorted({x.get("status") or "" for x in prov}), "text": (q.get("text") or "")[:120],
            "caption": (q.get("text") or "")[:600], "netze": sorted({x.get("network") or "" for x in prov} - {""}),
            "video": bool(re.search(r"\.(mp4|mov|m4v)(\?|$)", ((q.get("media") or [""])[0] or "").lower())),
            "groesse": groessen((q.get("media") or [""])[0])}


def metricool_treffer(v, posts):
    """Posts eines Videos: gleiche Datei (Größe, auch frühere Versionen) oder von TESS bzw. Ole zugeordnet (metricool_posts, seit
    12.12.2026 abends: für Posts mit einer Datei, die nicht im Drive liegt)"""
    gr, eigene = video_groessen(v), {str(x) for x in (v.get("metricool_posts") or [])}
    return [q for q in posts if (q["groesse"] and q["groesse"] in gr) or str(q.get("id")) in eigene]


def video_schluessel(v):
    """Kennung eines Videos wie in projekt.json: Drive ID, beim Platzhalter seine eigene id"""
    return v.get("drive") or (v.get("id") if v.get("platzhalter") else None)


def video_groessen(v):
    frueher = [x for x in (v.get("versionen") or []) + (v.get("vorher") or []) if isinstance(x, dict)]  # vorher kann auch nur Drive IDs haben
    g = {v.get("groesse")} | {x.get("groesse") for x in frueher}
    return {int(x) for x in g if x}


def online_pruefen(s, posts, trocken=False):
    """Ein Pipeline Link gegen die Metricool Posts seines Kunden. Gibt zurück, was gesetzt wurde und was offen ist."""
    p = lesen_json(projekt_datei(s), {})
    code = code_fuer(s, False)
    jetzt = datetime.now(BERLIN).replace(tzinfo=None)
    d = api(code)
    pj = projekt_json(code)
    nr_von = {v["id"]: v["nr"] for v in pj["videos"]}
    erg = {"schluessel": s, "code": code, "titel": p.get("titel"), "kunde": p.get("kunde"), "gesetzt": [], "posting": [], "offen": [],
           "nicht_geplant": [], "unfertig_geplant": [], "plan_weg": [], "ohne_post": []}
    posting_neu, geplant_neu, sperre_neu, plan_neu = {}, {}, {}, {}
    jetzt_t = jetzt.strftime("%Y-%m-%dT%H:%M")
    for v in p.get("videos", []):
        vid = video_schluessel(v)
        if not vid or vid not in nr_von:
            continue
        treffer = metricool_treffer(v, posts)
        feed = [q for q in treffer if not q["trial"]]
        basis = feed or treffer  # ein Trial zählt nur, wenn die Datei nie als Feed Post geplant ist (Trial Reel Dateien)
        online = [q for q in basis if q["links"]]
        st = status_von(d, {"id": vid})
        nr = nr_von[vid]
        if treffer:
            erg.setdefault("treffer", 0)
            erg["treffer"] += 1
        if online and st != "online":
            erg["gesetzt"].append({"nr": nr, "titel": v.get("titel"), "zeit": min(q["zeit"] for q in online),
                                   "link": next(iter(sorted(online, key=lambda q: q["zeit"])[0]["links"].values()))})
            if not trocken:
                api(code, "status", "POST", {"video": vid, "status": "online", "name": "Metricool"})
        # Posting Datum (Ole, 12.12.2026 mittags): online = erster echter Post. Nicht online: nur ein Plan in der ZUKUNFT, ein
        # Termin in der Vergangenheit ist nie ein Posting Datum (Post hängt oder ist nur ein Entwurf). Hat jemand das Datum gelöscht
        # („Datum löschen“, posting_gesperrt = Pläne zu dem Zeitpunkt), bleibt es leer, bis ein Plan verschoben, gelöscht oder neu ist.
        kommend = sorted((q for q in basis if not q["links"] and not q["heraus"] and q["zeit"] >= jetzt_t), key=lambda q: q["zeit"])
        plan = {str(q.get("id")): q["zeit"] for q in kommend}
        sperre = v.get("posting_gesperrt")
        ziel, sperre_weg = None, False
        if online:
            ziel, sperre_weg = min(q["zeit"] for q in online), sperre is not None
        elif kommend:
            if sperre is not None and plan and all(sperre.get(i) == z for i, z in plan.items()):
                ziel = None  # gelöscht und seitdem nichts Neues in Metricool: Datum bleibt leer
            else:
                ziel, sperre_weg = kommend[0]["zeit"], sperre is not None
        grenze_t = (jetzt - timedelta(hours=NICHT_RAUS_STUNDEN)).strftime("%Y-%m-%dT%H:%M")
        if ziel and v.get("posting") != ziel:
            posting_neu[vid] = ziel
            erg["posting"].append({"nr": nr, "titel": v.get("titel"), "vorher": v.get("posting"), "jetzt": ziel})
        elif not ziel and st != "online" and v.get("posting_metricool") and (v.get("posting") or "9999") <= grenze_t:
            posting_neu[vid] = None  # Datum kam aus einem Plan, der vorbei ist und nicht rausging: weg statt Vergangenheit
            erg["posting"].append({"nr": nr, "titel": v.get("titel"), "vorher": v.get("posting"), "jetzt": None})
        if sperre_weg:
            sperre_neu[vid] = None
        if plan != (v.get("metricool_plan") or {}):
            plan_neu[vid] = plan
        # Posting Datum aus Metricool (gepostet oder geplant): Zeichen „In Metricool geplant“ auf Seite, Dashboard und App
        if bool(ziel) != bool(v.get("posting_metricool")):
            geplant_neu[vid] = bool(ziel)
        kurz = {"nr": nr, "titel": v.get("titel"), "status": st, "platzhalter": bool(v.get("platzhalter"))}
        if v.get("posting_metricool") and not basis and st != "online":  # war geplant, ist aus Metricool verschwunden
            erg["plan_weg"].append({**kurz, "posting": v.get("posting")})
        if not basis and st != "online":
            erg["ohne_post"].append({**kurz, "posting": v.get("posting")})  # Kandidaten für Posts ohne passende Datei
            pz0 = v.get("posting")
            if pz0 and jetzt_t <= pz0 <= (jetzt + timedelta(hours=NICHT_GEPLANT_STUNDEN)).strftime("%Y-%m-%dT%H:%M"):
                erg["nicht_geplant"].append({**kurz, "posting": pz0})
        if kommend and st in ("unbearbeitet", "bearbeitung"):  # eingeplant, aber noch nicht fertig geschnitten
            q0 = min(kommend, key=lambda q: q["zeit"])
            erg["unfertig_geplant"].append({**kurz, "posting": q0["zeit"], "post": q0.get("id")})
        # Für TESS: Posting vorbei, aber nicht online (Post hängt, ist fehlgeschlagen oder fehlt in Metricool). Der vergangene
        # Termin kommt aus Metricool, auch wenn er seit 12.12.2026 nicht mehr als Posting Datum auf der Seite steht
        vorbei = [q["zeit"] for q in basis if not q["links"] and not q["heraus"] and q["zeit"] <= grenze_t]
        pz = (max(vorbei) if vorbei and not kommend else None) or (posting_neu[vid] if vid in posting_neu else v.get("posting"))
        if not online and st != "online" and pz and pz <= grenze_t:
            erg["offen"].append({"nr": nr, "titel": v.get("titel"), "posting": pz,
                                 "grund": ("Post in Metricool ohne Link, Status " + "/".join(sorted({x for q in basis for x in q["status"]})))
                                 if basis else "kein Post mit dieser Datei in Metricool"})
    erg["treffer_ids"] = sorted({str(q.get("id")) for v in p.get("videos", []) if video_schluessel(v) for q in metricool_treffer(v, posts)})
    if not trocken:
        with Sperre():
            p = lesen_json(projekt_datei(s), {})
            for v in p.get("videos", []):
                k = video_schluessel(v)
                if k in posting_neu:
                    if posting_neu[k]:
                        v["posting"] = posting_neu[k]
                    else:
                        v.pop("posting", None)
                if k in sperre_neu:
                    v.pop("posting_gesperrt", None)
                if k in plan_neu:
                    if plan_neu[k]:
                        v["metricool_plan"] = plan_neu[k]
                    else:
                        v.pop("metricool_plan", None)
                if k in geplant_neu:
                    if geplant_neu[k]:
                        v["posting_metricool"] = True
                    else:
                        v.pop("posting_metricool", None)
            if erg["gesetzt"] or posting_neu:  # zuletzt etwas Neues aus Metricool (für die Ruhe Regel)
                p["online_letzter_treffer"] = jetzt.strftime("%Y-%m-%d")
            p["online_check"] = {"am": jetzt.strftime("%Y-%m-%dT%H:%M"), "gesetzt": len(erg["gesetzt"]), "posting": len(erg["posting"]),
                                 "offen": len(erg["offen"])}
            schreiben_json(projekt_datei(s), p)
            if posting_neu or geplant_neu:
                bauen(s)
    return erg


def ruhe_pruefen(s, trocken=False):
    """Link klar fertig oder inaktiv: Prüfung ruht (online_auto false plus online_ruht). Der Link selbst bleibt online."""
    p = lesen_json(projekt_datei(s), {})
    code = code_fuer(s, False)
    heute = datetime.now(BERLIN).date()
    d, pj = api(code), projekt_json(code)
    echte = [v for v in pj["videos"] if not v.get("platzhalter")]
    alle_online = bool(echte) and not any(v.get("platzhalter") for v in pj["videos"]) and all(status_von(d, v) == "online" for v in echte)
    zukunft = any((v.get("posting") or "") > datetime.now(BERLIN).strftime("%Y-%m-%dT%H:%M") for v in pj["videos"])
    grund = None
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        if alle_online and not zukunft:
            seit = p.get("online_fertig_seit") or heute.isoformat()
            p["online_fertig_seit"] = seit
            if (heute - datetime.fromisoformat(seit).date()).days >= RUHE_FERTIG_TAGE:
                grund = f"alle Videos online seit {RUHE_FERTIG_TAGE} Tagen"
        else:
            p.pop("online_fertig_seit", None)
        angelegt = (p.get("angelegt") or "")[:10]
        letzter = p.get("online_letzter_treffer") or angelegt
        if not grund and angelegt and (heute - datetime.fromisoformat(angelegt).date()).days >= RUHE_ALT_TAGE \
                and letzter and (heute - datetime.fromisoformat(letzter).date()).days >= RUHE_OHNE_TREFFER_TAGE and not zukunft:
            grund = f"älter als {RUHE_ALT_TAGE} Tage und seit {RUHE_OHNE_TREFFER_TAGE} Tagen nichts Neues in Metricool"
        if grund and not trocken:
            p["online_auto"] = False
            p["online_ruht"] = {"seit": heute.isoformat(), "grund": grund}
        if not trocken:
            schreiben_json(projekt_datei(s), p)
    return grund


def ohne_datei_finden(projekte, posts_je_marke, ergebnisse, heute):
    """Video Posts in Metricool (letzte OHNE_DATEI_TAGE Tage und geplant), die zu keinem Video eines Pipeline Links des Kunden
    passen, meist weil die Datei so nicht im Drive liegt (neu exportiert, direkt hochgeladen). TESS ordnet sie über Titel, Caption
    und Transkript selbst zu (`stageview metricool-zuordnen`), im Zweifel fragt sie Ole (Ole, 12.12.2026 abends)."""
    ignoriert = lesen_json(METRICOOL_IGNORIERT, {})
    grenze = (heute - timedelta(days=OHNE_DATEI_TAGE)).strftime("%Y-%m-%dT%H:%M")
    aus_lauf = {e.get("schluessel"): e for e in ergebnisse if not e.get("fehler") and not e.get("hinweis")}
    raus = []
    for marke, posts in posts_je_marke.items():
        alle_links = {s: p for s, p in projekte.items() if code_fuer(s, False) and metricool_marke(p) == marke}
        links = {s: p for s, p in alle_links.items() if p.get("art") == "pipeline"}
        bekannt = set()
        for s, p in alle_links.items():  # auch Galerie und ruhende Links: ihre Posts sind zugeordnet, nicht „ohne Datei“
            bekannt |= {str(q.get("id")) for v in p.get("videos", []) if video_schluessel(v) for q in metricool_treffer(v, posts)}
        offen = [q for q in posts if q["video"] and not q["heraus"] and q["zeit"] >= grenze and str(q.get("id")) not in bekannt
                 and str(q.get("id")) not in ignoriert]
        if not offen:
            continue
        kandidaten = [{"link": f"{BASIS_URL}/{e['code']}/{o['nr']}", "code": e["code"], "link_titel": e.get("titel"), **o}
                      for s, e in aus_lauf.items() if s in links for o in e.get("ohne_post", [])]
        k = next((x for x in kunden() if x.get("metricool_brand_id") == marke), {})
        # Trial und Feed Post mit derselben Caption sind ein Video: zusammen als ein Eintrag
        gruppen = {}
        for q in sorted(offen, key=lambda q: q["zeit"]):
            schl = re.sub(r"\W+", " ", q["caption"].lower()).strip()[:80] or str(q.get("id"))
            gruppen.setdefault(schl, []).append(q)
        for qs in gruppen.values():
            raus.append({"posts": [{"id": str(q.get("id")), "zeit": q["zeit"], "trial": q["trial"], "netze": q["netze"],
                                    "status": q["status"], "links": q["links"]} for q in qs],
                         "marke": marke, "kunde": next(iter(links.values()), {}).get("kunde") or k.get("name"),
                         "caption": qs[0]["caption"], "kandidaten": kandidaten})
    return raus


def b_metricool_zuordnen(a):
    """Post aus Metricool von Hand einem Video zuordnen (TESS oder Ole), wenn die Datei nicht im Drive liegt. Danach prüft der Link
    sofort neu (Online, Posting Datum). --weg nimmt die Zuordnung wieder heraus."""
    s = schluessel_fuer(a.projekt)
    code = code_fuer(s, False)
    pj = projekt_json(code)
    ziel = next((v for v in pj["videos"] if str(v["nr"]) == str(a.nr)), None) or fehler(f"Video {a.nr} nicht im Projekt")
    pid = str(a.post).strip()
    if not re.fullmatch(r"\d{3,}", pid):
        fehler("Post ID aus Metricool bitte als Zahl (steht in stageview online-check --alle --json unter ohne_datei)")
    with Sperre():
        p = lesen_json(projekt_datei(s), {})
        for v in p["videos"]:
            if video_schluessel(v) == ziel["id"]:
                ids = [str(x) for x in (v.get("metricool_posts") or [])]
                if a.weg:
                    ids = [x for x in ids if x != pid]
                elif pid not in ids:
                    ids.append(pid)
                if ids:
                    v["metricool_posts"] = ids
                else:
                    v.pop("metricool_posts", None)
                if a.weg:
                    v.pop("posting_metricool", None)
        schreiben_json(projekt_datei(s), p)
    if not a.weg:  # zugeordnet heißt: gehört zu einem Video, nicht mehr ignoriert
        ign = lesen_json(METRICOOL_IGNORIERT, {})
        if ign.pop(pid, None) is not None:
            schreiben_json(METRICOOL_IGNORIERT, ign)
    with open(METRICOOL_ZUORDNUNGEN, "a", encoding="utf-8") as f:
        f.write(json.dumps({"am": datetime.now(BERLIN).strftime("%Y-%m-%dT%H:%M"), "code": code, "nr": ziel["nr"], "titel": ziel.get("titel"),
                            "post": pid, "von": a.von or "TESS", "weg": bool(a.weg)}, ensure_ascii=False) + "\n")
    print(f"Post {pid} {'gehört nicht mehr zu' if a.weg else 'gehört jetzt zu'} Video {ziel['nr']} „{ziel.get('titel')}“ ({BASIS_URL}/{code}/{ziel['nr']})")
    marke = metricool_marke(lesen_json(projekt_datei(s), {}))
    if marke and lesen_json(projekt_datei(s), {}).get("art") == "pipeline":
        heute = datetime.now(BERLIN).replace(tzinfo=None)
        groessen = MetricoolGroessen()
        posts = [post_kurz(q, groessen) for q in metricool_posts(marke, heute - timedelta(days=180), heute + timedelta(days=60))]
        groessen.sichern()
        e = online_pruefen(s, posts)
        for g in e["gesetzt"]:
            print(f"  Online gesetzt: {g['titel']} ({g['link']})")
        for g in e["posting"]:
            print(f"  Posting Datum: {g['titel']} {g['vorher'] or 'leer'} → {g['jetzt'] or 'weg'}")


def b_metricool_ignorieren(a):
    """Post aus Metricool gehört zu keinem Video in StageView (z.B. Bild, Karussell, Video ohne Link): TESS fragt nicht mehr danach."""
    ign = lesen_json(METRICOOL_IGNORIERT, {})
    pid = str(a.post).strip()
    if a.weg:
        ign.pop(pid, None)
        print(f"Post {pid} wird wieder geprüft")
    else:
        ign[pid] = {"grund": a.grund or "", "von": a.von or "TESS", "am": datetime.now(BERLIN).strftime("%Y-%m-%dT%H:%M")}
        print(f"Post {pid} gehört zu keinem Video, wird nicht mehr gemeldet")
    schreiben_json(METRICOOL_IGNORIERT, ign)


def b_online_check(a):
    if not a.projekt and not a.alle:
        fehler("Link angeben oder --alle")
    projekte = alle_projekte()
    if a.projekt:
        s = schluessel_fuer(a.projekt)
        if projekte[s].get("art") != "pipeline":
            fehler("Nur Pipeline Links prüfen Metricool (stageview projekt CODE --art pipeline)")
        ziele = [s]
    else:
        ziele = [s for s, p in projekte.items() if online_an(p) and code_fuer(s, False)]
    groessen, posts_je_marke, ergebnisse, ruhen = MetricoolGroessen(), {}, [], []
    heute = datetime.now(BERLIN).replace(tzinfo=None)
    for s in ziele:
        p = projekte[s]
        marke = metricool_marke(p)
        if not marke:
            ergebnisse.append({"schluessel": s, "code": code_fuer(s, False), "titel": p.get("titel"), "kunde": p.get("kunde"),
                               "hinweis": "übersprungen, Kunde hat keine Metricool Marke (kunden.json)"})
            continue
        try:
            if marke not in posts_je_marke:
                roh = metricool_posts(marke, heute - timedelta(days=180), heute + timedelta(days=60))
                posts_je_marke[marke] = [post_kurz(q, groessen) for q in roh]
            e = online_pruefen(s, posts_je_marke[marke], a.trocken)
            e["kalender_abgleich"] = bool(kunde_eintrag(p).get("data_source"))  # Notion Content Kalender fragt „nicht in Metricool“ schon
            ergebnisse.append(e)
            if a.alle:
                grund = ruhe_pruefen(s, a.trocken)
                if grund:
                    ruhen.append({"schluessel": s, "code": code_fuer(s, False), "titel": p.get("titel"), "grund": grund})
        except (Exception, SystemExit) as e:  # noqa: BLE001  ein Link mit Fehler hält die anderen nicht auf
            ergebnisse.append({"schluessel": s, "code": code_fuer(s, False), "titel": p.get("titel"), "kunde": p.get("kunde"),
                               "fehler": str(e)[:300] or "Fehler"})
    ohne_datei = ohne_datei_finden(projekte, posts_je_marke, ergebnisse, heute) if a.alle else []
    groessen.sichern()
    lauf = {"am": heute.strftime("%Y-%m-%dT%H:%M"), "trocken": bool(a.trocken), "links": ergebnisse, "ruhen": ruhen,
            "ohne_datei": ohne_datei}
    if not a.trocken:
        with open(ONLINE_PROTOKOLL, "a", encoding="utf-8") as f:
            f.write(json.dumps(lauf, ensure_ascii=False) + "\n")
        if a.alle:  # Bericht für TESS (täglicher Blick): letzter Lauf mit allem, was offen ist
            schreiben_json(ONLINE_BERICHT, lauf)
    if a.json:
        return print(json.dumps(lauf, ensure_ascii=False))
    if not ziele:
        print("Kein Pipeline Link mit eingeschaltetem Online Abgleich")
    for e in ergebnisse:
        print(f"{e.get('titel')} · {e.get('kunde')}  {BASIS_URL}/{e.get('code')}")
        if e.get("fehler") or e.get("hinweis"):
            print(f"  FEHLER: {e['fehler']}" if e.get("fehler") else f"  {e['hinweis']}")
            continue
        for g in e["gesetzt"]:
            print(f"  {g['nr']:>3}  Online gesetzt: {g['titel']} ({g['zeit'][8:10]}.{g['zeit'][5:7]}. {g['zeit'][11:]}, {g['link']})")
        for g in e["posting"]:
            print(f"  {g['nr']:>3}  Posting Datum: {g['titel']} {g['vorher'] or 'leer'} → {g['jetzt'] or 'weg (Plan vorbei, nicht online)'}")
        for g in e["offen"]:
            print(f"  {g['nr']:>3}  NICHT ONLINE: {g['titel']} (Posting {g['posting']}, {g['grund']})")
        for g in e.get("nicht_geplant", []):
            print(f"  {g['nr']:>3}  NICHT EINGEPLANT: {g['titel']} (Posting {g['posting']}, in Metricool nichts)")
        for g in e.get("unfertig_geplant", []):
            print(f"  {g['nr']:>3}  GEPLANT, ABER {g['status'].upper()}: {g['titel']} (Metricool {g['posting']})")
        for g in e.get("plan_weg", []):
            print(f"  {g['nr']:>3}  PLAN WEG: {g['titel']} (war {g['posting']}, in Metricool nicht mehr)")
        if not (e["gesetzt"] or e["posting"] or e["offen"] or e.get("nicht_geplant") or e.get("unfertig_geplant") or e.get("plan_weg")):
            print("  nichts zu tun")
    for r in ruhen:
        print(f"Prüfung ruht jetzt: {r['titel']} ({r['grund']}), wieder an: stageview projekt {r['code']} --online-auto an")
    for o in ohne_datei:
        print(f"Post ohne passende Datei: {o['kunde']} {o['posts'][0]['zeit']} (Posts {', '.join(x['id'] for x in o['posts'])}): "
              f"{o['caption'][:70].replace(chr(10), ' ')}")
    if a.trocken:
        print("(Trockenlauf, nichts geändert)")


# Drive
def zeile(f):
    art = "Ordner" if ist_ordner(f) else (mb(int(f.get("size") or 0)) or f["mimeType"].split("/")[-1])
    vm = f.get("videoMediaMetadata") or {}
    extra = f"  {vm.get('width')}x{vm.get('height')} {dauer_text(int(vm.get('durationMillis', 0)) / 1000)}" if vm.get("width") else ""
    return f"{f['id']}  {art:>8}  {f.get('modifiedTime', '')[:10]}  {f['name']}{extra}"


def b_drive_ordner(a):
    for f in drive_kinder(drive_id(a.ordner)):
        print(zeile(f))


def b_drive_kunde(a):
    k = kunde_finden(a.kunde)
    if not k.get("drive_export"):
        fehler(f"für {k['name']} ist kein Drive Export Ordner hinterlegt (kunden.json, drive_export)")
    print(f"{k['name']}: Export Ordner {k['drive_export']}")
    for f in drive_kinder(drive_id(k["drive_export"])):
        print(zeile(f))


def b_drive_suchen(a):
    q = f"name contains '{a.text.replace(chr(39), chr(92) + chr(39))}' and trashed = false"
    r = drive().files().list(q=q, fields=f"files({FELDER})", includeItemsFromAllDrives=True, supportsAllDrives=True,
                             corpora="allDrives", orderBy="modifiedTime desc", pageSize=a.max).execute()
    for f in r.get("files", []):
        print(zeile(f))


def b_drive_umbenennen(a):
    f = drive().files().update(fileId=drive_id(a.datei), body={"name": a.name}, fields="id,name", **ALLE).execute()
    print(f"umbenannt: {f['name']}")


def b_drive_verschieben(a):
    did = drive_id(a.datei)
    alt = ",".join(drive_datei(did).get("parents", []))
    f = drive().files().update(fileId=did, addParents=drive_id(a.ziel), removeParents=alt, fields="id,name,parents", **ALLE).execute()
    print(f"verschoben: {f['name']}")


def b_drive_neuer_ordner(a):
    f = drive().files().create(body={"name": a.name, "mimeType": "application/vnd.google-apps.folder", "parents": [drive_id(a.in_ordner)]},
                               fields="id,name,webViewLink", **ALLE).execute()
    print(f"Ordner angelegt: {f['name']}  {f['id']}  {f.get('webViewLink', '')}")


def b_drive_freigeben(a):
    print("Link Freigabe gesetzt" if link_freigeben(drive_id(a.datei)) else "war schon per Link freigegeben")


def b_mux(a):
    alle = mux_assets(alle=True)
    if a.aufraeumen:
        # Ältere Fassungen eines Videos (z.B. 1080p nach dem Umstieg auf 4K) löschen, nur wenn die beste fertig ist. Seit 10.12.2026
        # bleiben frühere Versionen (versionen, vorher) immer, die Seite zeigt sie zum Wählen (Ole: „alle Versionen durchklicken“)
        projekte = alle_projekte().values()
        geschuetzt = {x.get("asset") for p in projekte for v in p.get("videos", []) + (p.get("drive_weg") or [])
                      for x in v.get("versionen") or [] if x.get("asset")}
        weg = [(did, x, f"behalten: {liste[0].get('max_resolution_tier')}") for did, liste in alle.items()
               if liste[0].get("status") == "ready" for x in liste[1:] if x["id"] not in geschuetzt]
        weg = list({x["id"]: (did, x, grund) for did, x, grund in weg}.values())
        if not weg:
            print("Nichts aufzuräumen, pro Video gibt es nur eine Fassung bei Mux")
            return
        for did, x, grund in weg:
            print(f"{'lösche' if a.ja else 'würde löschen'}: {x.get('max_resolution_tier')} {x['status']} drive:{did} ({grund})")
            if a.ja:
                mux(f"/video/v1/assets/{x['id']}", "DELETE")
        if not a.ja:
            print("Zum Löschen mit --ja (offene Seiten, die gerade die alte Fassung abspielen, laden sie danach neu)")
        return
    for did, liste in sorted(alle.items(), key=lambda kv: int(kv[1][0].get("created_at") or 0)):
        x = liste[0]
        mehr = f"  (+{len(liste) - 1} ältere)" if len(liste) > 1 else ""
        print(f"{x['status']:<10} {x.get('max_resolution_tier', ''):>5} {dauer_text(x.get('duration')):>6}  {x.get('aspect_ratio', ''):>5}  drive:{did}{mehr}")


def b_hochstufen(a):
    """Videos, deren Original größer als 1080p ist, noch einmal in 4K zu Mux bringen (Standard seit 14.11.2026).
    Bis Mux fertig ist, spielt die Seite die bisherige Fassung. Danach wechselt sie von selbst, Nummern, Links und Kommentare bleiben."""
    nur = schluessel_fuer(a.projekt) if a.projekt else None
    alle = mux_assets(alle=True)
    ziele = {}
    for s, p in alle_projekte().items():
        if nur and s != nur:
            continue
        for v in p["videos"]:
            did = v.get("drive")
            if not did or did in ziele:
                continue
            if any(x.get("max_resolution_tier") == "2160p" and x.get("status") in ("ready", "preparing") for x in alle.get(did) or []):
                continue
            m = drive_datei(did).get("videoMediaMetadata") or {}
            if min(int(m.get("width") or 0), int(m.get("height") or 0)) <= 1080:
                continue  # Original nicht größer als 1080p, mehr gibt es nicht
            ziele[did] = v.get("titel") or did
    if not ziele:
        print("Alles schon in der höchsten Stufe, die das Original hergibt")
        return
    angelegt = []
    for did, titel in ziele.items():
        try:
            link_freigeben(did)
        except Exception as e:
            print(f"  Hinweis: Freigabe für {titel} nicht geprüft ({str(e)[:120]})")
        angelegt.append(mux_neu(did, titel)["id"])
        print(f"  zu Mux in 4K: {titel}", flush=True)
    offen = mux_warten(angelegt, a.warten) if a.warten else set(angelegt)
    with Sperre():
        melden(bauen(nur))
    if offen:
        print(f"  {len(offen)} Video(s) noch in Arbeit bei Mux, später `stageview bauen`, bis dahin läuft die bisherige Fassung")
    print("Alte Fassungen bei Mux danach mit `stageview mux --aufraeumen --ja` löschen (Speicher wird ohnehin mindestens einen Monat berechnet)")


def main():
    ap = argparse.ArgumentParser(prog="stageview", description="StageView Videoseiten (videos.stagecraft.media)")
    sub = ap.add_subparsers(dest="befehl", required=True)

    p = sub.add_parser("liste", help="alle Links, das neueste zuerst (--kunde, --neueste N, --videos)")
    p.add_argument("--kunde", help="nur die Links eines Kunden, z.B. Justus"); p.add_argument("--neueste", type=int, help="nur die N neuesten")
    p.add_argument("--videos", action="store_true", help="mit jedem Video Link und der Drive Datei")
    p.add_argument("--karte", action="store_true", help="als Karte für die TESS App"); p.set_defaults(f=b_liste)
    p = sub.add_parser("neueste", help="der neueste Link mit allen Video Links (--kunde für den eines Kunden)")
    p.add_argument("--kunde"); p.add_argument("--karte", action="store_true", help="als Karte für die TESS App")
    p.set_defaults(f=b_liste, neueste=1, videos=True)
    p = sub.add_parser("zeigen", help="Videos eines Projekts mit Nummern und Links"); p.add_argument("projekt"); p.set_defaults(f=b_zeigen)

    def quellen(p):
        p.add_argument("--ordner", action="append", help="Drive Ordner (Link oder ID), alle Videos darin")
        p.add_argument("--unterordner", action="store_true", help="auch Videos in Unterordnern")
        p.add_argument("--video", action="append", help="einzelnes Drive Video (Link oder ID), mehrfach möglich")
        p.add_argument("--quelle", action="append", help="Drive Ordner oder Video, wird selbst erkannt (mehrfach möglich)")
        p.add_argument("--warten", type=int, default=20, help="Minuten auf Mux warten (Standard 20, 0 = nicht warten)")
        p.add_argument("--gruppe", help="Kategorie für alle Videos dieses Aufrufs (z.B. \"Baby Boomer\")")
        p.add_argument("--gruppen-aus-ordnern", dest="gruppen_aus_ordnern", action="store_true",
                       help="jeder Unterordner wird eine Kategorie (nimmt Unterordner mit, ELEMENTE und Ähnliches nie)")

    p = sub.add_parser("neu", help="neues Projekt aus Drive Ordner oder Videos")
    p.add_argument("--titel", required=True); p.add_argument("--kunde", help="Kunde (Ordnername, SC-ID oder Name)")
    p.add_argument("--anzeige", help="Name oben auf der Seite, falls anders als im Kundenregister")
    p.add_argument("--firma"); p.add_argument("--dreh", help="Drehtag JJJJ-MM-TT"); p.add_argument("--hinweis")
    p.add_argument("--darstellung", choices=DARSTELLUNGEN, help="ohne Wirkung seit 01.12.2026: YouTube Video groß und Shorts daneben passiert automatisch")
    p.add_argument("--art", choices=["pipeline", "galerie"], help="Pipeline Link (Platzhalter, Status, Posting) oder Galerie Link (Standard)")
    p.add_argument("--platzhalter", action="append", help="ein Platzhalter pro Angabe (Titel aus der Timeline), mehrfach möglich")
    p.add_argument("--schluessel"); quellen(p); p.set_defaults(f=b_neu)

    p = sub.add_parser("content-day", help="Projekt für einen Content Day aus dem Content Brain (Standard: der letzte)")
    p.add_argument("kunde"); p.add_argument("--name", help="z.B. Oktober"); p.add_argument("--warten", type=int, default=20)
    p.set_defaults(f=b_content_day)

    p = sub.add_parser("dazu", help="Videos zu einem Projekt hinzufügen"); p.add_argument("projekt"); p.add_argument("--titel")
    quellen(p); p.set_defaults(f=b_dazu)
    p = sub.add_parser("marker", help="Kommentare eines Videos als Marker für DaVinci (EDL zum Importieren oder JSON)")
    p.add_argument("projekt"); p.add_argument("nr"); p.add_argument("--format", choices=("edl", "json"), default="edl")
    p.add_argument("--start", default="01:00:00:00", help="Start Timecode der Timeline (Resolve Standard 01:00:00:00)")
    p.add_argument("--datei", help="in eine Datei statt auf den Bildschirm"); p.set_defaults(f=b_marker)
    p = sub.add_parser("drive-ordner", help="Die Drive Ordner eines Links (für „Im Drive öffnen“ im Dashboard und auf der Seite)")
    p.add_argument("projekt", help="Code, Link oder Schlüssel"); p.add_argument("--json", action="store_true"); p.set_defaults(f=b_link_drive_ordner)
    p = sub.add_parser("drive-abgleich", help="Link mit dem Drive abgleichen: nicht mehr da = ausblenden, wieder da = zurück, --neue holt neue Videos")
    p.add_argument("projekt", nargs="?"); p.add_argument("--alle", action="store_true", help="alle Links (Cron, nur ausblenden und zurückholen)")
    p.add_argument("--neue", action="store_true", help="auch neue Videos aus dem Ordner dazu (wie der Knopf Drive abgleichen)")
    p.add_argument("--trocken", action="store_true", help="nur zeigen, was passieren würde")
    p.add_argument("--warten", type=int, default=0, help="Minuten auf Mux warten"); p.set_defaults(f=b_drive_abgleich)
    p = sub.add_parser("vorbereiten", help="für das Dashboard: Videos aus dem Drive schon zu Mux bringen, bevor der Link angelegt wird")
    p.add_argument("--quelle", action="append", required=True, help="Drive Ordner oder Video (mehrfach möglich)")
    p.add_argument("--unterordner", action="store_true", help="auch Videos aus Unterordnern (ohne Videos direkt im Ordner sowieso)")
    p.add_argument("--warten", type=int, default=30, help="Minuten auf Mux warten")
    p.add_argument("--aufheben", type=int, default=120, help="nach so vielen Minuten ungenutzte neue Videos bei Mux wieder löschen")
    p.set_defaults(f=b_vorbereiten)
    p = sub.add_parser("mux-weg", help="Mux Assets löschen, die in keinem Link stecken"); p.add_argument("asset", nargs="+")
    p.set_defaults(f=b_mux_weg)
    p = sub.add_parser("versatz", help="prüfen, ob Bild und Ton bei Mux versetzt laufen (Edit Lists aus Resolve), mit --reparieren beheben")
    p.add_argument("projekt", nargs="?"); p.add_argument("--reparieren", action="store_true"); p.add_argument("--warten", type=int, default=30)
    p.set_defaults(f=b_versatz)
    p = sub.add_parser("gruppe", help="Videos einer Kategorie zuordnen (Abschnitt auf der Seite), --weg nimmt sie heraus")
    p.add_argument("projekt"); p.add_argument("nr", nargs="*", help="Nummern der Videos, z.B. 1 2 5")
    p.add_argument("--name", help="Name der Kategorie"); p.add_argument("--weg", action="store_true")
    p.add_argument("--reihenfolge", nargs="+", help="Kategorien in dieser Reihenfolge zeigen")
    p.add_argument("--umbenennen", metavar="ALT", help="Kategorie ALT umbenennen in --name")
    p.add_argument("--aufloesen", metavar="NAME", help="Kategorie auflösen, ihre Videos sind danach ohne Kategorie")
    p.set_defaults(f=b_gruppe)
    p = sub.add_parser("kategorien", help="Kategorien eines Links lesen: Reihenfolge, Videos mit Nummer und Format (--json)")
    p.add_argument("projekt"); p.add_argument("--json", action="store_true"); p.set_defaults(f=b_kategorien)
    p = sub.add_parser("kategorien-setzen", help="Alle Kategorien eines Links auf einmal (wie Ordnen auf der Seite, im Dashboard und in der App)")
    p.add_argument("projekt"); p.add_argument("--json", help='[{"name": "Reels", "videos": [1, 4]}, …] in der Reihenfolge der Abschnitte')
    p.add_argument("--datei", help='JSON Datei, {"gruppen": [...]} oder die Liste'); p.add_argument("--trocken", action="store_true")
    p.set_defaults(f=b_kategorien_setzen)
    p = sub.add_parser("titel", help="Titel eines Videos ändern"); p.add_argument("projekt"); p.add_argument("nr"); p.add_argument("titel", nargs="?")
    p.add_argument("--titel", dest="titel_option", help="statt des dritten Arguments")
    p.set_defaults(f=b_titel)
    p = sub.add_parser("projekt", help="Titel, Kunde, Firma oder Hinweis eines Projekts ändern"); p.add_argument("projekt")
    for feld in ("titel", "kunde", "firma", "hinweis"):
        p.add_argument("--" + feld)
    p.add_argument("--kunde-id", dest="kunde_id", help="Kunde aus `stageview kunden` zuteilen")
    p.add_argument("--darstellung", choices=DARSTELLUNGEN, help="ohne Wirkung seit 01.12.2026: YouTube Video groß und Shorts daneben passiert automatisch")
    p.add_argument("--art", choices=["pipeline", "galerie"], help="Pipeline Link oder Galerie Link (löscht nie etwas)")
    p.add_argument("--online-auto", dest="online_auto", choices=["an", "aus"], help="Online aus Metricool für diesen Pipeline Link an oder aus")
    p.add_argument("--kalender", choices=["an", "aus"], help="Content Kalender (StageBoard, ganzer Plan des Kunden, verschieben nach einmal Passwort) in der Kalender Ansicht dieses Pipeline Links an oder aus (seit 14.12.2026 Standard aus)")
    p.set_defaults(f=b_projekt_titel)
    p = sub.add_parser("online-check", help="Metricool Abgleich: gepostete Videos auf Online, Posting Datum aus Metricool (nur Pipeline Links, Schalter an)")
    p.add_argument("projekt", nargs="?"); p.add_argument("--alle", action="store_true", help="alle Pipeline Links mit Schalter an, ruhige Links schalten sich ab")
    p.add_argument("--trocken", action="store_true"); p.add_argument("--json", action="store_true"); p.set_defaults(f=b_online_check)
    p = sub.add_parser("metricool-zuordnen", help="Post aus Metricool einem Video zuordnen, wenn die Datei nicht im Drive liegt (TESS, Ole)")
    p.add_argument("projekt"); p.add_argument("nr"); p.add_argument("post", help="Post ID aus Metricool")
    p.add_argument("--von", help="wer zuordnet (TESS, Ole)")
    p.add_argument("--weg", action="store_true", help="Zuordnung wieder heraus"); p.set_defaults(f=b_metricool_zuordnen)
    p = sub.add_parser("metricool-ignorieren", help="Post aus Metricool gehört zu keinem Video in StageView, nicht mehr melden")
    p.add_argument("post"); p.add_argument("--grund"); p.add_argument("--von")
    p.add_argument("--weg", action="store_true", help="wieder prüfen"); p.set_defaults(f=b_metricool_ignorieren)
    p = sub.add_parser("platzhalter", help="Platzhalter zu einem Link (Pipeline): ein Titel pro Angabe")
    p.add_argument("projekt"); p.add_argument("titel", nargs="+"); p.add_argument("--gruppe", help="Kategorie")
    p.add_argument("--json", action="store_true", help="neue Einträge als JSON (für das Dashboard)"); p.set_defaults(f=b_platzhalter)
    p = sub.add_parser("version", help="neue Version eines Videos (oder Inhalt eines Platzhalters) aus einer Drive Datei, gleicher Platz, V1 bleibt wählbar")
    p.add_argument("projekt"); p.add_argument("nr"); p.add_argument("--quelle", required=True, help="Drive Link zur Videodatei")
    p.add_argument("--warten", type=int, default=0, help="Minuten auf Mux warten"); p.set_defaults(f=b_version)
    p = sub.add_parser("posting", help="Posting Datum eines Videos setzen (2026-12-14 oder 2026-12-14T18:00) oder mit weg entfernen")
    p.add_argument("projekt"); p.add_argument("nr"); p.add_argument("datum"); p.set_defaults(f=b_posting)
    sub.add_parser("kunden", help="alle Kunden in StageView mit Zahl der Links").set_defaults(f=b_kunden)
    p = sub.add_parser("kunde-neu", help="neuen Kunden anlegen (nur in StageView, nicht im Content Brain)"); p.add_argument("name"); p.add_argument("--firma")
    p.set_defaults(f=b_kunde_neu)
    p = sub.add_parser("kunde-aendern", help="Name oder Firma eines Kunden ändern, gilt für alle seine Links"); p.add_argument("id")
    p.add_argument("--kalender-standard", choices=["an", "aus"], help="neue Pipeline Links dieses Kunden mit Content Kalender (Standard aus)")
    p.add_argument("--name"); p.add_argument("--firma"); p.set_defaults(f=b_kunde_aendern)
    p = sub.add_parser("kunde-weg", help="Kunden aus StageView löschen (nur ohne Links)"); p.add_argument("id"); p.set_defaults(f=b_kunde_weg)
    p = sub.add_parser("entfernen", help="Video von der Seite nehmen (Drive und Mux bleiben)"); p.add_argument("projekt"); p.add_argument("nr")
    p.set_defaults(f=b_entfernen)
    p = sub.add_parser("offline", help="Projekt vom Netz nehmen, Daten ins Archiv (nur mit --ja), wie „Link löschen“ im Dashboard")
    p.add_argument("projekt"); p.add_argument("--ja", action="store_true"); p.add_argument("--von", help="wer löscht (steht im Archiv)")
    p.set_defaults(f=b_offline)
    p = sub.add_parser("wiederherstellen", help="gelöschten Link aus dem Archiv zurückholen, ohne Angabe die Liste der gelöschten")
    p.add_argument("projekt", nargs="?", help="Code, Link oder Archiv Datei"); p.set_defaults(f=b_wiederherstellen)
    p = sub.add_parser("wartung", help="Wartungsarbeiten: Admin Dashboard und App nur für Ole (an), wieder für alle (aus), Stand (status)")
    p.add_argument("was", nargs="?", choices=["an", "aus", "status"], default="status")
    p.add_argument("--erlaubt", help="wer trotzdem rein darf, Komma getrennt (Standard ole, z.B. ole,jonas)")
    p.add_argument("--text", help="eigener Text auf der Wartungsseite"); p.set_defaults(f=b_wartung)
    p = sub.add_parser("bauen", help="Seiten neu bauen (alle oder eins)"); p.add_argument("projekt", nargs="?"); p.set_defaults(f=b_bauen)
    p = sub.add_parser("kalenderlink", help="Kalenderlink (Einplanungslink) eines Kunden oder aller zeigen, fehlende werden angelegt")
    p.add_argument("kunde", nargs="?", help="z.B. Clemens; ohne Angabe alle Kunden")
    p.add_argument("--json", action="store_true"); p.set_defaults(f=b_kalenderlink)
    p = sub.add_parser("mux", help="alle Videos bei Mux mit Status und Stufe"); p.add_argument("--aufraeumen", action="store_true", help="ältere Fassungen löschen")
    p.add_argument("--ja", action="store_true"); p.set_defaults(f=b_mux)
    p = sub.add_parser("hochstufen", help="Videos mit 4K Original noch einmal in 4K zu Mux bringen"); p.add_argument("projekt", nargs="?")
    p.add_argument("--warten", type=int, default=30); p.set_defaults(f=b_hochstufen)

    p = sub.add_parser("kommentare", help="offene Kommentare eines Projekts"); p.add_argument("projekt"); p.add_argument("--alle", action="store_true")
    p.add_argument("--karte", action="store_true", help="als Karte für die TESS App")
    p.set_defaults(f=b_kommentare)
    p = sub.add_parser("antworten", help="auf einen Kommentar antworten (Abzeichen Stagecraft)"); p.add_argument("projekt"); p.add_argument("id", type=int)
    p.add_argument("text"); p.add_argument("--als", default="Stagecraft"); p.set_defaults(f=b_antworten)
    p = sub.add_parser("kommentar", help="neuer Kommentar vom Team an einer Stelle (Abzeichen Stagecraft)"); p.add_argument("projekt"); p.add_argument("nr")
    p.add_argument("text"); p.add_argument("--zeit", help="Stelle im Video, z.B. 1:08 (ohne: Kommentar ohne Stelle)")
    p.add_argument("--als", default="Stagecraft"); p.set_defaults(f=b_kommentar)
    p = sub.add_parser("kommentare-setzen", help="mehrere Kommentare vom Team aus einer JSON Liste, erst geprüft, dann gesetzt")
    p.add_argument("projekt"); p.add_argument("nr", nargs="?"); p.add_argument("--datei", required=True, help='JSON [{"zeit": "1:08", "text": "…"}], - liest von stdin')
    p.add_argument("--als", default="Stagecraft", help="Name am Kommentar, z.B. Jonas"); p.add_argument("--trocken", action="store_true", help="nur Vorschau")
    p.add_argument("--karte", action="store_true", help="Vorschau bzw. Ergebnis als Karte für die TESS App")
    p.set_defaults(f=b_kommentare_setzen)
    p = sub.add_parser("kontext", help="Transkript, Schnitte, Lautheit und Bildbögen eines Videos, um Feedback an die richtigen Stellen zu setzen")
    p.add_argument("projekt", help="Code oder Link, auch der Link auf ein Video"); p.add_argument("nr", nargs="?")
    p.add_argument("--sprache", default="de", help="Sprache für die Spracherkennung (de, en, auto …)")
    p.add_argument("--abstand", type=int, help="Sekunden zwischen den Bildern (Standard je nach Länge)")
    p.add_argument("--warten", type=int, default=150, help="so lange höchstens auf Mux warten (Sekunden)")
    p.add_argument("--neu", action="store_true", help="alles neu, auch das Transkript"); p.set_defaults(f=b_kontext)
    p = sub.add_parser("transkript", help="Transkript eines Videos mit Zeiten (Mux Spracherkennung, einmal erstellt, dann gespeichert)")
    p.add_argument("projekt"); p.add_argument("nr", nargs="?"); p.add_argument("--sprache", default="de")
    p.add_argument("--warten", type=int, default=150); p.add_argument("--neu", action="store_true")
    p.add_argument("--roh", action="store_true", help="Untertitel Stücke statt Sätze"); p.set_defaults(f=b_transkript)
    p = sub.add_parser("lautheit", help="Lautheit (LUFS) eines Videos, gesamt und für Bereiche wie 1:08-1:46")
    p.add_argument("projekt"); p.add_argument("nr"); p.add_argument("bereiche", nargs="*"); p.set_defaults(f=b_lautheit)
    p = sub.add_parser("kommentar-aendern", help="Text eines Stagecraft Kommentars ändern (nie den eines Kunden)")
    p.add_argument("projekt"); p.add_argument("id", type=int); p.add_argument("text"); p.set_defaults(f=b_kommentar_aendern)
    p = sub.add_parser("erledigt", help="Kommentar samt Antworten abhaken"); p.add_argument("projekt"); p.add_argument("id", type=int)
    p.add_argument("--wieder-offen", action="store_true"); p.add_argument("--als", default="Stagecraft"); p.set_defaults(f=b_erledigt)
    p = sub.add_parser("loeschen", help="Kommentar löschen (z.B. Spam), nur wenn Ole es will"); p.add_argument("projekt"); p.add_argument("id", type=int)
    p.set_defaults(f=b_loeschen)
    p = sub.add_parser("status", help="Freigabe Stand aller Videos"); p.add_argument("projekt")
    p.add_argument("--karte", action="store_true", help="als Karte für die TESS App"); p.set_defaults(f=b_status)
    p = sub.add_parser("freigabe", help="Status eines Videos setzen: unbearbeitet, bearbeitung, freigabe, online (seit 10.12.2026)"); p.add_argument("projekt"); p.add_argument("nr")
    p.add_argument("status", choices=list(STATUS)); p.add_argument("--als", default="Stagecraft"); p.set_defaults(f=b_freigabe)

    d = sub.add_parser("drive", help="Google Drive (auch geteilte Ablagen)").add_subparsers(dest="drive_befehl", required=True)
    p = d.add_parser("ordner", help="Inhalt eines Ordners"); p.add_argument("ordner"); p.set_defaults(f=b_drive_ordner)
    p = d.add_parser("kunde", help="Export Ordner eines Kunden"); p.add_argument("kunde"); p.set_defaults(f=b_drive_kunde)
    p = d.add_parser("suchen", help="Dateien nach Namen suchen"); p.add_argument("text"); p.add_argument("--max", type=int, default=20)
    p.set_defaults(f=b_drive_suchen)
    p = d.add_parser("umbenennen"); p.add_argument("datei"); p.add_argument("name"); p.set_defaults(f=b_drive_umbenennen)
    p = d.add_parser("verschieben"); p.add_argument("datei"); p.add_argument("ziel"); p.set_defaults(f=b_drive_verschieben)
    p = d.add_parser("neuer-ordner"); p.add_argument("name"); p.add_argument("--in", dest="in_ordner", required=True)
    p.set_defaults(f=b_drive_neuer_ordner)
    p = d.add_parser("freigeben", help="Link Freigabe (Jeder mit dem Link: Betrachter)"); p.add_argument("datei"); p.set_defaults(f=b_drive_freigeben)

    a = ap.parse_args()
    a.f(a)


if __name__ == "__main__":
    main()
