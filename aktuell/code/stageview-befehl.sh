#!/bin/sh
# StageView (videos.stagecraft.media), Quelle: Stagecraft OS, Skill stagecraft-stageview, eingespielt mit engine/installieren.sh
# Befehle: neu (--art galerie|pipeline, --platzhalter), dazu, liste, neueste, zeigen, kommentare, status, freigabe CODE NR unbearbeitet|bearbeitung|freigabe|online (Status setzen), platzhalter (Pipeline Link, Platzhalter dazu), posting CODE NR DATUM|weg (Posting Datum), version CODE NR --quelle (neue Version V2, V3), projekt CODE --art pipeline|galerie (Pipeline Link, Galerie Link), kategorien, drive-abgleich, bauen … und wartung an|aus|status = StageView Wartungsarbeiten (StageView sperren, Wartungsmodus, Admin Dashboard und StageView App nur für Ole, wieder freigeben). Nicht die Server Wartung von VPS 1. online-check = Online aus Metricool (gepostete Videos auf Online setzen, Status online prüfen, Posting Datum aus Metricool, nur Pipeline Links, Schalter projekt --online-auto an|aus). kalenderlink [KUNDE] = Kalenderlink, Einplanungslink pro Kunde (nur der Content Kalender, Link zum Einplanen, fehlende werden angelegt).
exec /home/hermes/.local/bin/hermes-python -I -c "
import os, sys, runpy
os.environ.pop(\"PYTHONHOME\", None); os.environ.pop(\"PYTHONPATH\", None); os.environ.pop(\"VIRTUAL_ENV\", None)
sys.path.insert(0, \"/home/hermes/.hermes/hermes-agent\")
os.environ[\"HERMES_HOME\"] = os.environ.get(\"HERMES_HOME\") or \"/home/hermes/.hermes\"
import hermes_bootstrap
sys.argv = [\"stageview\"] + sys.argv[1:]
runpy.run_path(\"/home/hermes/.hermes/scripts/stageview/stageview.py\", run_name=\"__main__\")
" "$@"
