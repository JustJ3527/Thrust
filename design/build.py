#!/usr/bin/env python3
"""Génère propositions.html : ajoute une image fixe de chaque modèle 3D, visible sans WebGL.

Usage : python3 build.py [capture.png]
"""
import pathlib
import re
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

src = (HERE / "propositions.src.html").read_text()
work = pathlib.Path(tempfile.mkdtemp())


def chrome(*args):
    flags = [
        "--headless=new", f"--user-data-dir={work / 'profile'}", "--hide-scrollbars",
        "--use-angle=metal", "--enable-gpu", "--ignore-gpu-blocklist",
        "--force-prefers-reduced-motion", "--virtual-time-budget=20000",
        "--blink-settings=preferredColorScheme=0",
    ]
    return subprocess.run([CHROME, *flags, *args], capture_output=True, text=True, timeout=120).stdout


# 1. Rendre la scène et récupérer chaque canvas et les étiquettes calculées.
dump = """<script type="module">setTimeout(()=>{
const l=document.getElementById('labels').innerHTML;
document.body.innerHTML=[...document.querySelectorAll('canvas')].map(c=>'@@'+c.id+'='+c.toDataURL('image/webp',.7)+'@@').join('')
+'<template>%%'+l+'%%</template>'},4000)</script></body>"""
(work / "dump.html").write_text(src.replace("</body>", dump))
dom = chrome("--dump-dom", (work / "dump.html").as_uri())
images = dict(re.findall(r"@@(c-\w+)=(data:image/webp;base64,[^@]+)@@", dom))
labels = re.search(r"<template>%%(.*?)%%</template>", dom, re.S).group(1)
if len(images) != 5:
    sys.exit(f"Rendu 3D incomplet : {sorted(images)}")

# 2. Intégrer les images de secours ; la version animée les remplace si WebGL marche.
stills = "const STILLS=" + repr(images) + ",LABELS=" + repr(labels) + ";\n"
fallback = """for(const[id,u]of Object.entries(STILLS)){const c=document.getElementById(id);c.insertAdjacentHTML('beforebegin',`<img class="still" data-for="${id}" alt="" src="${u}">`)}
document.getElementById('labels').innerHTML=LABELS;
"""
out = src.replace("const fit=()=>", stills + fallback + "const fit=()=>", 1)
out = out.replace(
    "  const v={c,r,s,cam};",
    "  document.querySelector(`[data-for=\"${c.id}\"]`)?.remove();if(k==='i')document.getElementById('labels').innerHTML='';\n  const v={c,r,s,cam};",
)
(HERE / "propositions.html").write_text(out)
print(f"propositions.html : {len(out) // 1024} Ko")

if len(sys.argv) > 1:
    chrome("--window-size=1280,7400", f"--screenshot={sys.argv[1]}", (HERE / "propositions.html").as_uri())
