#!/usr/bin/env python3
"""Génère orbites.html : ajoute une image fixe de chaque scène 3D (claire et sombre),
visible quand WebGL est indisponible.

Usage : python3 build.py [dossier_de_captures]
"""
import json
import pathlib
import re
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
src = (HERE / "orbites.src.html").read_text()
work = pathlib.Path(tempfile.mkdtemp())


def chrome(*args):
    flags = [
        "--headless=new", f"--user-data-dir={work / 'profile'}", "--hide-scrollbars",
        "--use-angle=metal", "--enable-gpu", "--ignore-gpu-blocklist",
        "--force-prefers-reduced-motion", "--virtual-time-budget=15000",
    ]
    return subprocess.run([CHROME, *flags, *args], capture_output=True, text=True, timeout=120).stdout


hook = """<script type="module">setTimeout(()=>{document.body.innerHTML='<template>%%'+JSON.stringify(window.snap())+'%%</template>'},3000)</script></body>"""
(work / "dump.html").write_text(src.replace("</body>", hook))
dom = chrome("--dump-dom", (work / "dump.html").as_uri())
found = re.search(r"<template>%%(\{.*?\})%%</template>", dom, re.S)
if not found:
    sys.exit("Rendu 3D impossible : aucune image récupérée")
stills = json.loads(found.group(1))
out = src.replace("const STILLS={};/*STILLS*/", f"const STILLS={json.dumps(stills)};")
(HERE / "orbites.html").write_text(out)
print(f"orbites.html : {len(out) // 1024} Ko, {len(stills)} images")

if len(sys.argv) > 1:
    shots = pathlib.Path(sys.argv[1])
    shots.mkdir(parents=True, exist_ok=True)
    url = (HERE / "orbites.html").as_uri()
    for view in ["orbite", "processus", "puce", "memoire", "stockage", "energie", "alertes", "bureau"]:
        for theme in ["light", "dark"]:
            chrome("--window-size=1280,860", f"--screenshot={shots / f'{view}-{theme}.png'}", f"{url}#{view},{theme}")
