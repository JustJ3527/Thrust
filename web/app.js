// Interface de la fenêtre : affiche l'état envoyé par l'app et renvoie les actions.
import {createWorld, COLORS} from './world.js';

const $ = s => document.querySelector(s);
const stage = $('#stage'), canvas = $('#gl');
const calm = matchMedia('(prefers-reduced-motion: reduce)');
const scheme = matchMedia('(prefers-color-scheme: dark)');
const errors = [];
addEventListener('error', e => errors.push(String(e.message)));
addEventListener('unhandledrejection', e => errors.push(String(e.reason)));
const send = message => window.webkit?.messageHandlers.thrust.postMessage(message);

// Les noms de processus et de dossiers viennent du système : toujours échappés.
const esc = v => String(v).replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
const num = (n, d = 0) => n.toFixed(d).replace('.', ',');
const gib = b => b / 1073741824, gb = b => b / 1e9;
const mem = b => gib(b) >= 1 ? num(gib(b), 1) + ' Go' : num(gib(b) * 1024) + ' Mo';
const disk = b => gb(b) >= 100 ? num(gb(b)) + ' Go' : gb(b) >= 1 ? num(gb(b), 1) + ' Go' : num(b / 1e6) + ' Mo';
const deg = t => t == null ? '–' : num(t) + ' °C', watt = w => w == null ? '–' : num(Math.abs(w), Math.abs(w) < 10 ? 1 : 0) + ' W';
const sensors = () => state.snapshot.sensors || {fans: [], thermalState: 0};
const rate = b => b >= 1e6 ? num(b / 1e6, 1) + ' Mo/s' : num(b / 1e3) + ' ko/s';
const short = (t, n = 22) => t.length > n ? t.slice(0, n - 1) + '…' : t;
const age = start => { if (!start) return 'depuis le démarrage'; const m = Math.max(0, Math.floor((Date.now() / 1000 - start) / 60));
  return m < 60 ? `${m} min` : m < 1440 ? `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')}` : `${Math.floor(m / 1440)} j`; };

const NAME = {systeme: 'Système', puce: 'Puce', memoire: 'Mémoire', stockage: 'Stockage', energie: 'Énergie', thermique: 'Thermique'};
const CAT = {dev: '#c4532d', photos: '#d8a066', apps: '#9b7a55', documents: '#b8432a', system: '#6d5646', other: '#b89a78', used: '#c4532d', free: '#f4e8d4'};
const ORDER = Object.keys(NAME);
let state = null, view = 'systeme', appId = null, sheet = null, sort = 'memory', query = '';
let hiMem = -1, hiDisk = null, clean = false, lastApp = null;

const world = createWorld(canvas, $('#labels'), {calm: calm.matches, onPick: target => go(target), blocked: () => blocked()});
const app = () => state?.apps.find(a => a.id === appId) || lastApp;
const color = id => COLORS[Math.max(0, world.planetIds().indexOf(id)) % COLORS.length];
const icon = a => `<div class="ic" style="background:${color(a.id)}">${esc(a.name.charAt(0).toUpperCase())}</div>`;
const card = h => `<div class="g">${h}</div>`;
const spark = (values, max, stroke = 'var(--acc)') => {
  if (values.length < 2) return '<div class="s">Mesure en cours…</div>';
  const top = max || Math.max(1, ...values);
  const d = values.map((v, i) => (i ? 'L' : 'M') + (i * 302 / (values.length - 1)).toFixed(1) + ' ' + (60 - Math.min(1, v / top) * 56).toFixed(1)).join('');
  return `<svg width="100%" viewBox="0 0 302 62" style="display:block;overflow:visible"><path d="${d}" fill="none" style="stroke:${stroke}" stroke-width="1.8"/></svg>`;
};
// Met à jour le contenu seulement s'il change, pour ne pas perdre un clic en cours.
const fill = (el, html) => { if (el && el._html !== html) { el.innerHTML = el._html = html; } };
const live = (id, html) => fill($('#' + id), html);

// Place la pastille d'un sélecteur sur le bouton actif ; elle n'est animée qu'après son premier placement.
function slide(el) {
  if (!el) return;
  let thumb = el.querySelector(':scope > .thumb');
  if (!thumb) { thumb = document.createElement('i'); thumb.className = 'thumb'; el.prepend(thumb); }
  const on = el.querySelector(':scope > [aria-pressed=true]');
  thumb.style.opacity = on ? 1 : 0;
  if (!on || !on.offsetWidth) return;
  thumb.style.width = on.offsetWidth + 'px';
  thumb.style.transform = `translateX(${on.offsetLeft}px)`;
  if (!thumb.classList.contains('live')) requestAnimationFrame(() => thumb.classList.add('live'));
}
function choose(el, key, value) {
  for (const b of el.querySelectorAll('button')) b.setAttribute('aria-pressed', String(b.dataset[key] === value));
  slide(el);
}
const progress = input => input.style.setProperty('--p', ((input.value - input.min) / (input.max - input.min) * 100) + '%');

/* ---------- données dérivées ---------- */
function towers() {
  const d = state.snapshot.disk, unit = brick();
  const bricks = b => Math.max(b > 0 ? 1 : 0, Math.round(gb(b) / unit));
  const cats = state.report ? state.report.categories.filter(c => c.bytes > 0) : [{id: 'used', name: 'Utilisé', bytes: d.total - d.free}];
  let reclaim = state.report ? bricks(state.report.reclaimable) : 0;
  const list = cats.map(c => ({id: c.id, name: c.name, bytes: c.bytes, bricks: bricks(c.bytes), color: CAT[c.id]}));
  for (const id of ['dev', 'other']) { const t = list.find(t => t.id === id); if (t) { t.reclaim = Math.min(reclaim, t.bricks); reclaim -= t.reclaim; } }
  return [...list, {id: 'free', name: 'Libre', bytes: d.free, bricks: bricks(d.free), color: CAT.free}];
}
const brick = () => Math.max(1, Math.ceil(gb(state.snapshot.disk.total) / 500));
function issues() {
  const s = state.snapshot, list = [];
  if (s.disk.free < state.rules.disk.threshold * 1e9) list.push(['stockage', `Le disque est presque plein : ${disk(s.disk.free)} libres.`]);
  if (s.memory.pressure > 1) list.push(['memoire', 'La mémoire est sous tension.']);
  else if (s.memory.swapUsed > s.memory.total * .25) list.push(['memoire', `La mémoire déborde sur le disque : ${mem(s.memory.swapUsed)} de swap.`]);
  if (s.cpu.user + s.cpu.system > 85) list.push(['puce', 'Le processeur travaille très fort.']);
  if (sensors().thermalState >= 2) list.push(['thermique', 'macOS ralentit le Mac pour le refroidir.']);
  else if (sensors().cpu >= state.rules.heat.threshold) list.push(['thermique', `Le processeur chauffe : ${deg(sensors().cpu)}.`]);
  return list;
}
const cpu = () => state.snapshot.cpu.user + state.snapshot.cpu.system;
const memUsed = () => { const m = state.snapshot.memory; return m.app + m.wired + m.compressed; };

/* ---------- vues ---------- */
const HEAD = {
  systeme: () => ['Votre Mac,<br>en orbite.', 'Chaque planète est une app : plus elle est grosse, plus elle prend de mémoire. Les mondes au loin sont la mémoire, le stockage et l’énergie.'],
  puce: () => [`La puce ${esc(state.snapshot.chip.replace('Apple ', ''))}`, 'Chaque colonne est un cœur. Plus elle est haute et rouge, plus il travaille.'],
  memoire: () => ['Mémoire', `Un réservoir de ${num(gib(state.snapshot.memory.total))} Go. Ce qui est rempli est occupé.`],
  stockage: () => ['Stockage', `Une ville où chaque brique vaut ${brick()} Go. Les briques claires sont la place libre.`],
  energie: () => ['Énergie', state.snapshot.battery ? 'La capsule contient ce qu’il reste dans la batterie.' : 'Ce Mac n’a pas de batterie.'],
  thermique: () => ['Thermique', 'Chaque tube est un capteur. La turbine tourne à la vitesse du ventilateur, son cœur brille avec la puissance consommée.'],
  app: () => [esc(app().name), app().count > 1 ? 'Ses satellites sont ses processus les plus lourds.' : 'Cette app tient en un seul processus.'],
};
const PANEL = {
  systeme: () => card('<div class="k">Santé du Mac</div><div id="health"></div>')
    + card('<div class="k" style="margin-bottom:6px">Les plus gourmands</div><div id="top"></div>')
    + card('<div id="quick"></div>'),
  app: () => card('<div id="who"></div><div id="figures"></div><div class="k" style="margin:4px 0 6px">Processeur de l’app</div><div id="appSpark"></div>')
    + card('<div class="k" style="margin-bottom:6px">Ses satellites</div><div id="kids"></div>')
    + card('<div id="acts"></div>'),
  puce: () => card('<div class="k">En clair</div><div id="say"></div>')
    + card('<div class="k" style="margin-bottom:12px">Comment lire</div><div class="scale"></div><div class="row sp s" style="margin-top:6px"><span>au repos</span><span>actif</span><span>à fond</span></div><div class="s" style="margin-top:12px"><b>Cœurs performance</b> : les tâches lourdes.<br><b>Cœurs efficacité</b> : les tâches de fond, peu d’énergie.<br><b>GPU</b> : l’affichage. macOS ne donne qu’une mesure globale.</div>')
    + card('<div id="chipNums"></div><div id="chipSpark" style="margin-top:12px"></div>'),
  memoire: () => card('<div id="memNum"></div>')
    + card('<div class="k" style="margin-bottom:6px">Touchez une couche pour l’isoler</div><div id="layers"></div>')
    + card('<div id="swap"></div>'),
  stockage: () => card('<div id="freeNum"></div>')
    + card('<div class="k" style="margin-bottom:6px">Les quartiers</div><div id="cats"></div>')
    + card('<div id="scan"></div>') + '<div id="folders" class="g"></div>',
  energie: () => card('<div id="batt"></div>')
    + card('<div class="k" style="margin-bottom:10px">Batterie · 24 h</div><div id="day"></div>')
    + card('<div class="k" style="margin-bottom:10px">Réseau</div><div id="net"></div>'),
  thermique: () => card('<div id="heatNum"></div><div id="heatSpark" style="margin-top:10px"></div>')
    + card('<div id="fan"></div>')
    + card('<div class="k" style="margin-bottom:8px">Puissance</div><div id="power"></div><div id="powerSpark" style="margin-top:10px"></div>'),
};

function updatePanel() {
  if (!state) return;
  const s = state.snapshot, top = [...state.apps].sort((a, b) => b.memory - a.memory);
  if (view === 'systeme') {
    const list = issues();
    live('health', list.length ? `<div class="h" style="margin:8px 0 8px">${list.length} point${list.length > 1 ? 's' : ''} à surveiller</div>${list.map(([go, t]) => `<button class="lr" data-go="${go}"><i style="background:var(--acc)"></i><span>${t}</span><span class="s">→</span></button>`).join('')}`
      : '<div class="h" style="margin:8px 0 6px">Tout va bien</div><div class="s">Aucun point à surveiller.</div>');
    live('top', top.slice(0, 4).map(a => `<button class="lr" data-go="app:${esc(a.id)}"><i style="background:${color(a.id)}"></i><span class="ell">${esc(a.name)}</span><span class="s">${mem(a.memory)} →</span></button>`).join(''));
    live('quick', `<div class="row sp"><div><div class="k">Stockage</div><div class="h" style="margin-top:4px">${disk(s.disk.free)} libres</div></div><button class="btn" data-go="stockage">Explorer</button></div>`);
  } else if (view === 'app') {
    const a = app();
    live('who', `<div class="row">${icon(a)}<div style="min-width:0"><div class="h ell">${esc(a.name)}</div><div class="s">${a.start ? 'Ouverte depuis ' : ''}${age(a.start)} · ${a.count} processus</div></div></div>`);
    live('figures', `<div class="row" style="gap:36px;margin:16px 0"><div><div class="num" style="font-size:44px">${mem(a.memory).replace(' ', '<small>') + '</small>'}</div><div class="s">mémoire</div></div><div><div class="num" style="font-size:44px">${num(a.cpu)}<small>%</small></div><div class="s">d’un cœur</div></div></div>`);
    live('appSpark', spark(appTrail, 0));
    live('kids', a.processes.map(p => `<div class="lr"><i style="background:${color(a.id)}"></i><span class="ell">${esc(p.name)}</span><span class="s">${mem(p.memory)}</span></div>`).join(''));
    live('acts', a.protected ? '<div class="s">🔒 Processus système protégé : Thrust ne le quitte pas.</div>'
      : `<div class="row sp"><button class="btn" data-quit="${esc(a.id)}">Quitter</button><button class="btn q" data-force="${esc(a.id)}">Forcer à quitter</button></div>`);
  } else if (view === 'puce') {
    const perf = s.cpu.performance, eff = s.cpu.efficiency, busy = perf.filter(v => v >= 50).length;
    const avg = l => l.reduce((a, b) => a + b, 0) / (l.length || 1);
    const heavy = [...state.apps].sort((a, b) => b.cpu - a.cpu)[0];
    live('say', `<div class="h" style="margin:6px 0">${busy ? `${busy} cœur${busy > 1 ? 's' : ''} rapide${busy > 1 ? 's' : ''} travaille${busy > 1 ? 'nt' : ''} fort` : cpu() > 40 ? 'La puce est occupée' : 'La puce est au calme'}</div><div class="s">${heavy && heavy.cpu > 5 ? `Surtout pour ${esc(heavy.name)}. ` : ''}Cœurs performance à ${num(avg(perf))} %, cœurs efficacité à ${num(avg(eff))} %.</div>`);
    live('chipNums', `<div class="row sp"><div><div class="k">Processeur</div><div class="num" style="font-size:40px;margin-top:4px">${num(cpu())}<small>%</small></div></div><div><div class="k">Graphiques · ${s.gpu.cores} cœurs</div><div class="num" style="font-size:40px;margin-top:4px">${num(s.gpu.usage)}<small>%</small></div></div></div>`);
    live('chipSpark', spark(state.recent.cpu, 100));
  } else if (view === 'memoire') {
    const m = s.memory, parts = [['Apps', 'Ce que vos apps utilisent', m.app, '#c4532d'], ['Système', 'Réservé par macOS', m.wired, '#d8a066'], ['Compressée', 'Rangée plus serré', m.compressed, '#8a6f4d'], ['Disponible', 'Prête à servir', m.total - memUsed(), '#efe3cd']];
    live('memNum', `<div class="num" style="font-size:56px">${num(gib(memUsed()), 1)}<small>Go sur ${num(gib(m.total))}</small></div><div class="s" style="margin-top:4px">${['', 'Pression normale.', 'Pression élevée.', '', 'Pression critique.'][m.pressure] || ''}</div>`);
    live('layers', parts.map(([n, t, v, c], i) => `<button class="lr" data-mem="${i < 3 ? i : -1}" aria-pressed="${hiMem === i}"><i style="background:${c}"></i><span>${n}<br><span class="s">${t}</span></span><span>${mem(v)}</span></button>`).join(''));
    live('swap', `<div class="row sp"><div class="s">Swap sur le disque : ${mem(m.swapUsed)}</div><button class="btn" data-sheet="liste">Voir les apps</button></div>`);
  } else if (view === 'stockage') {
    const list = towers(), r = state.report;
    live('freeNum', `<div class="num" style="font-size:56px">${num(gb(s.disk.free + (clean && r ? r.reclaimable : 0)))}<small>Go libres sur ${num(gb(s.disk.total))}</small></div><div class="s" style="margin-top:4px">${clean ? 'Simulation : rien n’a été supprimé.' : `Disque occupé à ${num((s.disk.total - s.disk.free) / s.disk.total * 100)} %.`}</div>`);
    live('cats', list.map(t => `<button class="lr" data-disk="${t.id}" aria-pressed="${hiDisk === t.id}" style="padding:5px 8px"><i style="background:${t.color}"></i><span>${t.name}</span><span class="s">${disk(t.bytes)}</span></button>`).join(''));
    live('scan', state.scanning ? `<div class="s ell">Analyse de ${esc(state.scanning)}…</div><button class="btn q" data-do="stopScan" style="margin-top:10px">Arrêter</button>`
      : !r ? '<div class="s" style="margin-bottom:10px">L’analyse lit la taille de vos dossiers, sans rien modifier. macOS peut demander votre accord.</div><button class="btn" data-do="scan">Analyser le disque</button>'
      : `<div class="s" style="margin-bottom:10px">${r.reclaimable > 5e8 ? `${disk(r.reclaimable)} de caches et de fichiers recréables. ` : ''}Analyse du ${new Date(r.date).toLocaleDateString('fr-FR', {day: 'numeric', month: 'long'})}.${r.unreadable.length ? ' Dossiers non lus : ' + esc(r.unreadable.join(', ')) + '.' : ''}</div><div class="row">${r.reclaimable > 5e8 ? `<button class="btn" data-do="clean">${clean ? 'Annuler la simulation' : 'Simuler le nettoyage'}</button>` : ''}<button class="btn q" data-do="scan">Relancer</button></div>`);
    $('#folders').hidden = !r?.folders.length;
    if (r) live('folders', '<div class="k" style="margin-bottom:6px">Les plus gros dossiers</div>' + r.folders.slice(0, 6).map(f => `<div class="lr" style="grid-template-columns:1fr auto;padding:5px 0"><span class="ell" title="${esc(f.path)}">${esc(f.name)}<br><span class="s">${disk(f.bytes)}${f.rebuildable ? ' · recréable' : ''}</span></span><button class="btn q mini" data-reveal="${esc(f.path)}">Afficher</button></div>`).join(''));
  } else if (view === 'thermique') {
    const t = sensors(), fan = t.fans[0];
    live('heatNum', `<div class="num" style="font-size:52px">${t.cpu == null ? '–' : num(t.cpu)}<small>°C au processeur</small></div><div class="s" style="margin-top:4px">${['Température normale.', 'Le Mac est tiède, sans ralentissement.', 'macOS ralentit le Mac pour le refroidir.', 'Chaleur critique.'][t.thermalState]} Point le plus chaud : ${deg(t.cpuHottest)}.</div>`);
    live('heatSpark', spark(state.recent.heat, 105));
    updateFan(fan);
    const line = (name, value) => `<div class="row sp" style="padding:3px 0"><span class="s">${name}</span><span>${value}</span></div>`;
    live('power', `<div class="num" style="font-size:40px;margin-bottom:6px">${t.systemPower == null ? '–' : num(t.systemPower)}<small>W pour tout le Mac</small></div>` + line('Graphiques', watt(t.gpuPower)) + line('Fourni par le secteur', watt(t.adapterPower)) + (t.batteryPower == null ? '' : line(t.batteryPower < -.05 ? 'Tiré de la batterie' : 'Vers la batterie', watt(t.batteryPower))));
    live('powerSpark', spark(state.recent.power, 0, '#8a6f4d'));
  } else if (view === 'energie') {
    const b = s.battery;
    live('batt', b ? `<div class="num" style="font-size:56px">${b.percent}<small>% de batterie</small></div><div class="s" style="margin:4px 0 14px">${b.charging ? 'En charge.' : b.pluggedIn ? 'Branché sur secteur.' : 'Sur batterie.'}</div><div class="row sp"><div><div class="k">Santé</div><div class="num" style="font-size:36px;margin-top:4px">${b.health ?? '–'}<small>%</small></div></div><div><div class="k">Cycles</div><div class="num" style="font-size:36px;margin-top:4px">${b.cycles ?? '–'}</div></div></div>` : '<div class="h">Sur secteur</div>');
    live('day', spark(state.day.filter(p => p.battery != null).map(p => p.battery), 100, '#8a6f4d'));
    live('net', `<div class="row sp" style="margin-bottom:10px"><span>↓ ${rate(s.network.inPerSecond)}</span><span>↑ ${rate(s.network.outPerSecond)}</span></div>${spark(state.recent.net, 0)}<div class="s" style="margin-top:12px">Disque : lecture ${rate(s.disk.readPerSecond)}, écriture ${rate(s.disk.writePerSecond)}</div>`);
  }
}

// La carte reste en place : seules les valeurs changent, pour ne pas interrompre un réglage.
function updateFan(fan) {
  if (!fan) { live('fan', '<div class="k">Ventilateur</div><div class="s" style="margin-top:4px">Ce Mac n’en a pas.</div>'); return; }
  live('fan', `<div class="row sp"><div><div class="k">Ventilateur</div><div class="h" id="fanRpm" style="margin-top:4px"></div></div><div class="seg" id="fanMode"><button data-fan="auto">Auto</button><button data-fan="manual">Manuel</button></div></div><div id="fanManual" hidden><input type="range" id="fanRange" aria-label="Vitesse du ventilateur" style="width:100%;margin-top:10px" min="${Math.ceil(fan.min)}" max="${Math.floor(fan.max)}" step="1"><div class="row sp s"><span>${num(fan.min)}</span><b id="fanTarget"></b><span>${num(fan.max)} tr/min</span></div></div><div class="s" id="fanNote" style="margin-top:8px"></div>`);
  const c = state.fanControl, manual = c.state === 'manual' || c.state === 'starting';
  $('#fanRpm').textContent = fan.rpm < 1 ? 'À l’arrêt' : num(fan.rpm) + ' tr/min';
  choose($('#fanMode'), 'fan', manual ? 'manual' : 'auto');
  $('#fanManual').hidden = !manual;
  const range = $('#fanRange');
  if (manual && document.activeElement !== range) { range.value = c.target; progress(range); $('#fanTarget').textContent = num(c.target) + ' demandés'; }
  $('#fanNote').textContent = c.state === 'starting' ? (c.installed ? 'macOS cède la main en 5 à 15 secondes…' : 'Saisissez votre mot de passe pour installer l’assistant, une seule fois.')
    : c.message || (manual ? 'Retour en automatique quand vous quittez Thrust, ou au-delà de 95 °C.' : c.installed ? 'macOS règle la vitesse.' : 'macOS règle la vitesse. La première fois, le mode manuel demande votre mot de passe.');
}
// Vitesse proposée en passant en manuel : jamais moins que la vitesse actuelle.
function setFan(mode, rpm) {
  const fan = sensors().fans[0];
  send({type: 'fan', mode, rpm: rpm ?? Math.round(Math.max(fan.rpm, fan.min + (fan.max - fan.min) / 4))});
}

/* ---------- feuilles : processus et réglages ---------- */
function openSheet(name) {
  sheet = name;
  const overlay = $('#overlay');
  if (!name) { overlay.replaceChildren(); buildDock(); return; }
  overlay.innerHTML = name === 'liste'
    ? `<div class="sheet" role="dialog" aria-modal="true" aria-label="Processus"><div class="g" style="width:780px;height:680px"><div class="row sp" style="margin-bottom:12px"><div class="h">Processus</div><div class="row"><input type="search" id="search" placeholder="Rechercher une app" value="${esc(query)}" autocomplete="off"><div class="seg" id="sortBtns"></div><button class="btn q" data-sheet="">Fermer</button></div></div><div class="scroll" id="rows"></div></div></div>`
    : `<div class="sheet" role="dialog" aria-modal="true" aria-label="Alertes et réglages"><div class="g" style="width:860px"><div class="row sp" style="margin-bottom:8px"><div class="h">Alertes et réglages</div><button class="btn q" data-sheet="">Fermer</button></div><div class="row scroll" style="align-items:flex-start;gap:34px"><div style="flex:1" id="rules"></div><div style="width:300px" id="prefs"></div></div></div></div>`;
  updateSheet();
  buildDock();
  $('#search')?.focus();
}
const RULES = [['disk', 'Disque presque plein', v => `moins de ${v} Go libres`, 1], ['memory', 'Mémoire saturée', v => `pression élevée pendant ${v} s`, 10], ['cpu', 'Processeur très sollicité', v => `plus de ${v} % pendant 5 min`, 1], ['app', 'App trop gourmande', v => `une app dépasse ${v} Go`, 1], ['battery', 'Batterie faible', v => `moins de ${v} %`, 1], ['heat', 'Mac trop chaud', v => `processeur à plus de ${v} °C pendant 1 min`, 1]];
function updateSheet() {
  if (!state || !sheet) return;
  if (sheet === 'liste') {
    live('sortBtns', [['memory', 'Mémoire'], ['cpu', 'Processeur']].map(([k, n]) => `<button data-sort="${k}">${n}</button>`).join(''));
    choose($('#sortBtns'), 'sort', sort);
    const q = query.trim().toLowerCase();
    const rows = state.apps.filter(a => a.name.toLowerCase().includes(q)).sort((a, b) => b[sort] - a[sort]);
    live('rows', rows.map(a => `<div class="pr">${icon(a)}<button class="ell" style="text-align:left" data-go="app:${esc(a.id)}">${esc(a.name)} <span class="s">${a.count > 1 ? a.count + ' processus' : ''}</span></button><span class="r">${num(a.cpu)} %</span><span class="r">${mem(a.memory)}</span><span class="acts">${a.protected ? '<span class="s" title="Processus protégé">🔒</span>' : `<button class="btn q mini" data-quit="${esc(a.id)}">Quitter</button><button class="btn q mini" data-force="${esc(a.id)}">Forcer</button>`}</span></div>`).join('') || '<div class="s">Aucune app ne correspond.</div>');
  } else {
    // La structure reste en place : seul l'état change, pour que les interrupteurs s'animent.
    live('rules', RULES.map(([k, title, , step]) => { const r = state.rules[k]; return `<div style="padding:12px 0;border-bottom:1px solid var(--line)"><div class="row sp"><div><div style="font-size:16px">${title}</div><div class="s" id="t-${k}"></div></div><input type="checkbox" data-rule="${k}" aria-label="${title}"></div><input type="range" style="width:100%;margin-top:6px" data-threshold="${k}" aria-label="Seuil : ${title}" min="${r.min}" max="${r.max}" step="${step}"></div>`; }).join(''));
    for (const [k, , text] of RULES) {
      const r = state.rules[k], box = $(`[data-rule="${k}"]`), range = $(`[data-threshold="${k}"]`);
      box.checked = r.enabled;
      if (document.activeElement !== range) { range.value = r.threshold; progress(range); $('#t-' + k).textContent = 'Prévenir : ' + text(r.threshold); }
    }
    const p = state.settings;
    const toggle = (key, label) => `<label class="row sp" style="padding:8px 0"><span>${label}</span><input type="checkbox" data-pref="${key}"></label>`;
    live('prefs', `<div class="k" style="margin:12px 0 8px">Apparence</div><div class="seg" id="themes">${[['auto', 'Auto'], ['light', 'Clair'], ['dark', 'Sombre']].map(([v, n]) => `<button data-theme="${v}">${n}</button>`).join('')}</div><div class="k" style="margin:20px 0 4px">Bureau</div>${toggle('showPanel', 'Panneau sur le bureau')}${toggle('compactPanel', 'Format compact')}${toggle('launchAtLogin', 'Ouvrir au démarrage')}<div class="k" style="margin:20px 0 6px">Dernières alertes</div>${state.alerts.slice(0, 4).map(a => `<div style="padding:6px 0"><div>${esc(a.title)}</div><div class="s">${new Date(a.date).toLocaleString('fr-FR', {weekday: 'long', hour: '2-digit', minute: '2-digit'})}</div></div>`).join('') || '<div class="s">Aucune pour le moment.</div>'}${state.fanControl.installed ? '<button class="btn q" data-do="removeFanHelper" style="margin-top:20px;margin-right:8px">Retirer l’assistant ventilateur</button>' : ''}<button class="btn q" data-do="quitApp" style="margin-top:20px">Quitter Thrust</button><div class="s" style="margin-top:6px">Fermer la fenêtre laisse Thrust dans la barre des menus.</div>`);
    for (const box of $('#prefs').querySelectorAll('[data-pref]')) box.checked = !!p[box.dataset.pref];
    choose($('#themes'), 'theme', p.theme);
  }
}
function confirmQuit(id, force) {
  const a = state.apps.find(a => a.id === id);
  if (!a) return;
  const el = document.createElement('div');
  el.className = 'sheet top2'; el.setAttribute('role', 'alertdialog'); el.setAttribute('aria-modal', 'true'); el.id = 'confirm';
  el.innerHTML = `<div class="g" style="width:420px;text-align:center;align-items:center"><div>${icon(a)}</div><div class="h" style="margin:14px 0 8px">${force ? 'Forcer à quitter' : 'Quitter'} ${esc(a.name)} ?</div><div class="s">${force ? 'Les modifications non enregistrées seront perdues.' : `Cela libérera environ ${mem(a.memory)}.`}</div><div class="row" style="justify-content:center;margin-top:20px"><button class="btn q" data-do="cancel">Annuler</button><button class="btn" data-do="confirm">Confirmer</button></div></div>`;
  el.dataset.id = id; el.dataset.force = force ? '1' : '';
  stage.appendChild(el);
  el.querySelector('[data-do=cancel]').focus();
}

/* ---------- navigation ---------- */
function buildDock() {
  const dock = $('#dock');
  if (!dock.querySelector('button')) dock.insertAdjacentHTML('beforeend', [['systeme', '◎ Système'], ['puce', 'Puce'], ['memoire', 'Mémoire'], ['stockage', 'Stockage'], ['energie', 'Énergie'], ['thermique', 'Thermique']].map(([k, n]) => `<button data-go="${k}">${n}</button>`).join('')
    + '<button data-sheet="liste">≡ Processus</button><button data-sheet="reglages">⚙ Réglages</button>');
  for (const b of dock.querySelectorAll('button')) b.setAttribute('aria-pressed', String(sheet ? b.dataset.sheet === sheet : b.dataset.go === view));
  slide(dock);
}
// Zones de l'interface qu'une étiquette 3D ne doit pas recouvrir.
function blocked() {
  const zones = [], add = (el, x = 0, y = 0) => { if (el && el.offsetWidth) zones.push([x + el.offsetLeft, y + el.offsetTop, x + el.offsetLeft + el.offsetWidth, y + el.offsetTop + el.offsetHeight]); };
  const head = $('#head'), panel = $('#panel');
  for (const el of head.children) add(el, head.offsetLeft, head.offsetTop);
  for (const el of panel.children) add(el, panel.offsetLeft, panel.offsetTop - panel.scrollTop);
  add($('#dock')); add($('#hint')); add($('.top'));
  return zones;
}
function labels() {
  const list = [], add = (html, pos, id) => list.push({html: typeof html === 'function' ? html : () => html, pos, id});
  if (view === 'systeme') {
    add(() => `<b>${esc(state.snapshot.chip.replace('Apple ', 'Puce '))}</b><div class="s">${num(cpu())} %</div>`, () => world.home('systeme', -1.75));
    add(() => `<span class="h">Mémoire</span><div class="s">${num(gib(memUsed()), 1)} / ${num(gib(state.snapshot.memory.total))} Go</div>`, () => world.home('memoire', -2.75));
    add(() => `<span class="h">Stockage</span><div class="s">${disk(state.snapshot.disk.free)} libres</div>`, () => world.home('stockage', -1.95));
    add(() => `<span class="h">Énergie</span><div class="s">${state.snapshot.battery ? state.snapshot.battery.percent + ' %' : 'secteur'}</div>`, () => world.home('energie', -1.5));
    add(() => `<span class="h">Thermique</span><div class="s">${deg(sensors().cpu)} · ${watt(sensors().systemPower)}</div>`, () => world.home('thermique', -1.6));
    // Les plus gourmandes d'abord : en cas de manque de place, ce sont elles qui restent lisibles.
    const weight = id => state.apps.find(a => a.id === id)?.memory || 0;
    for (const id of world.planetIds().sort((a, b) => weight(b) - weight(a))) add(() => { const a = state.apps.find(a => a.id === id); return a ? `<b>${esc(short(a.name))}</b><div class="s">${mem(a.memory)}</div>` : ''; }, () => world.planet(id), id);
  } else if (view === 'app') {
    for (let i = 0; i < 3; i++) add(() => { const p = app()?.processes[i]; return p ? `<b>${esc(short(p.name, 18))}</b><div class="s">${mem(p.memory)}</div>` : ''; }, () => world.moon(appId, i), 'moon' + i);
  } else if (view === 'puce') {
    const P = state.snapshot.cpu.performance.length, E = state.snapshot.cpu.efficiency.length;
    add(`<b class="pill">${P} cœurs performance</b>`, () => world.chipPoint(-3.35, .1, -1.6));
    add(`<b class="pill">${E} cœurs efficacité</b>`, () => world.chipPoint(-3.35, .1, .15));
    add(`<b class="pill">GPU · ${state.snapshot.gpu.cores} cœurs</b>`, () => world.chipPoint(-3.35, .1, 1.75));
    for (let i = 0; i <= P + E; i++) add(() => `<b>${num(i < P ? state.snapshot.cpu.performance[i] : i < P + E ? state.snapshot.cpu.efficiency[i - P] : state.snapshot.gpu.usage)} %</b>`, () => world.column(i));
  } else if (view === 'memoire') {
    ['Apps', 'Système', 'Compressée'].forEach((n, i) => add(() => { const m = state.snapshot.memory; return `<b>${n}</b><div class="s">${mem([m.app, m.wired, m.compressed][i])}</div>`; }, () => world.layer(i)));
    add(() => `<b>Disponible</b><div class="s">${mem(state.snapshot.memory.total - memUsed())}</div>`, () => world.tankPoint(-2.35, (memUsed() / state.snapshot.memory.total + 1) / 2));
    for (let g = 0; g <= 4; g++) add(() => `<span class="s">${num(gib(state.snapshot.memory.total) * g / 4)} Go</span>`, () => world.tankPoint(2, g / 4));
  } else if (view === 'thermique') {
    [['Processeur', 'cpu'], ['Graphiques', 'gpu'], ['SSD', 'ssd'], ['Batterie', 'battery']].forEach(([n, k], i) => add(() => `<b>${n}</b><div class="s">${deg(sensors()[k])}</div>`, () => world.tube(i)));
    add(() => { const f = sensors().fans[0]; return `<b class="pill">${!f ? 'Sans ventilateur' : f.rpm < 1 ? 'Ventilateur à l’arrêt' : num(f.rpm) + ' tr/min'}</b>`; }, () => world.turbine(-2.15));
    add(() => `<span class="h">${watt(sensors().systemPower)}</span>`, () => world.turbine(2.15));
  } else if (view === 'stockage') {
    for (const t of towers()) add(() => { const c = towers().find(x => x.id === t.id); return c ? `<b>${c.name}</b><div class="s">${disk(c.bytes)}</div>` : ''; }, () => world.tower(t.id));
  }
  world.setLabels(list);
}
let labelKey = '';
const labelsChanged = () => { const k = view + ':' + (view === 'systeme' ? world.planetIds().join() : view === 'stockage' ? towers().map(t => t.id).join() : appId); const changed = k !== labelKey; labelKey = k; return changed; };

function ui() {
  if (!state) return;
  const [title, text] = HEAD[view]();
  const head = $('#head'), panel = $('#panel');
  head.className = 'enter' + (view === 'systeme' ? ' narrow' : '');
  head.innerHTML = `<h1>${title}</h1><p class="s">${text}</p>`;
  panel.className = ''; void panel.offsetWidth; panel.className = 'enter';
  panel.innerHTML = PANEL[view](); panel.scrollTop = 0;
  fill($('#crumb'), `<button class="h" data-go="systeme">Thrust</button>${view === 'systeme' ? '' : `<span class="s">/</span><button class="s" data-go="systeme">Système</button><span class="s">/</span><b class="ell">${view === 'app' ? esc(app().name) : NAME[view]}</b>`}`);
  $('#hint').textContent = view === 'systeme' ? 'Glissez pour tourner · pincez pour zoomer · cliquez une planète' : 'Échap : retour au système · ← → : monde suivant';
  buildDock(); updatePanel(); labelKey = ''; labelsChanged(); labels();
}
const appTrail = [];
function go(target) {
  const [next, id] = target.startsWith('app:') ? ['app', target.slice(4)] : [target, null];
  if (!state || (next === 'app' && !state.apps.some(a => a.id === id))) return;
  if (sheet) openSheet(null);
  if (next === view && id === appId) return;
  view = next; appId = id; hiMem = -1; hiDisk = null; clean = false; appTrail.length = 0;
  if (id) { lastApp = state.apps.find(a => a.id === id); appTrail.push(lastApp.cpu); }
  touch(); world.go(next, id); ui();
}

stage.addEventListener('click', e => {
  const b = e.target.closest('button');
  if (!b) return;
  const d = b.dataset;
  if (d.go) go(d.go);
  else if (d.sheet !== undefined) openSheet(d.sheet && d.sheet !== sheet ? d.sheet : null);
  else if (d.sort) { sort = d.sort; updateSheet(); }
  else if (d.quit) confirmQuit(d.quit, false);
  else if (d.force) confirmQuit(d.force, true);
  else if (d.fan) { if ((d.fan === 'manual') !== (state.fanControl.state !== 'auto')) setFan(d.fan); }
  else if (d.do === 'cancel') $('#confirm').remove();
  else if (d.do === 'confirm') { const c = $('#confirm'); send({type: 'quit', id: c.dataset.id, force: !!c.dataset.force}); c.remove(); }
  else if (d.do === 'scan' || d.do === 'stopScan' || d.do === 'quitApp' || d.do === 'removeFanHelper') send({type: d.do});
  else if (d.do === 'clean') { clean = !clean; hiDisk = null; world.highlight({disk: null}); world.setClean(clean); updatePanel(); }
  else if (d.mem !== undefined) { hiMem = hiMem === +d.mem ? -1 : +d.mem; world.highlight({mem: hiMem}); updatePanel(); }
  else if (d.disk) { hiDisk = hiDisk === d.disk ? null : d.disk; world.highlight({disk: hiDisk}); updatePanel(); }
  else if (d.reveal) send({type: 'reveal', path: d.reveal});
  else if (d.theme) send({type: 'setting', key: 'theme', value: d.theme});
});
stage.addEventListener('input', e => {
  const t = e.target;
  if (t.id === 'search') { query = t.value; updateSheet(); }
  else if (t.id === 'fanRange') { progress(t); $('#fanTarget').textContent = num(+t.value) + ' demandés'; }
  else if (t.dataset.threshold) { progress(t); const r = RULES.find(r => r[0] === t.dataset.threshold); $('#t-' + r[0]).textContent = 'Prévenir : ' + r[2](+t.value); }
});
stage.addEventListener('change', e => {
  const t = e.target, d = t.dataset;
  if (t.id === 'fanRange') { setFan('manual', +t.value); t.blur(); }
  else if (d.pref) send({type: 'setting', key: d.pref, value: t.checked});
  else if (d.rule || d.threshold) {
    const kind = d.rule || d.threshold, rule = state.rules[kind];
    if (d.rule) rule.enabled = t.checked; else { rule.threshold = +t.value; t.blur(); }
    send({type: 'rule', kind, enabled: rule.enabled, threshold: rule.threshold});
  }
});
addEventListener('keydown', e => {
  if (e.key === 'Escape') { if ($('#confirm')) $('#confirm').remove(); else if (sheet) openSheet(null); else go('systeme'); }
  else if (!sheet && !$('#confirm') && (e.key === 'ArrowRight' || e.key === 'ArrowLeft')) {
    const i = Math.max(0, ORDER.indexOf(view)); go(ORDER[(i + (e.key === 'ArrowRight' ? 1 : ORDER.length - 1)) % ORDER.length]);
  }
});

/* ---------- taille, thème, boucle ---------- */
// L'app règle le zoom de la page et donne la densité de l'écran : le texte et la 3D restent nets.
let zoom = 1, density = devicePixelRatio;
function fit() {
  const w = innerWidth || 1280, h = innerHeight || 800;
  // Rendu aux pixels réels de l'écran, avec un plafond pour les très grandes surfaces.
  world.resize(w, h, Math.min(2, zoom * density, Math.sqrt(6e6 / (w * h))));
  slide($('#dock'));
}
document.fonts.ready.then(() => slide($('#dock')));
const theme = () => { stage.classList.toggle('dark', scheme.matches); world.setTheme(scheme.matches); };
addEventListener('resize', fit); scheme.addEventListener('change', theme);

let visible = true, running = false, last = 0, touched = performance.now();
const touch = () => { touched = performance.now(); };
for (const event of ['pointerdown', 'pointermove', 'wheel', 'keydown']) addEventListener(event, touch, {passive: true});
function loop(now) {
  if (!visible || document.hidden) { running = false; return; }
  requestAnimationFrame(loop);
  // La cadence suit ce qui bouge, pour ne pas consommer quand la scène est presque immobile.
  const rate = Math.max(world.rate(), now - touched < 4000 ? 30 : 15);
  if (now - last < 1000 / rate - 3) return;
  const dt = Math.min(.1, (now - last) / 1000); last = now;
  world.frame(dt);
}
const start = () => { if (!running && state && visible && !document.hidden) { running = true; last = performance.now() - 33; requestAnimationFrame(loop); } };
document.addEventListener('visibilitychange', start);

window.thrust = {
  errors,
  state(next) {
    const first = !state;
    state = next;
    state.towers = towers();
    world.setData(state);
    if (view === 'app') {
      const a = state.apps.find(a => a.id === appId);
      if (a) { lastApp = a; appTrail.push(a.cpu); if (appTrail.length > 40) appTrail.shift(); }
      else { go('systeme'); }
    }
    if (first) { ui(); start(); return; }
    updatePanel(); updateSheet();
    if (labelsChanged()) labels();
  },
  visible(on) { visible = on; if (on) fit(); start(); },
  scale(z, d) { zoom = z; density = d; fit(); },
  toast(text) { const t = $('#toast'); t.textContent = text; t.hidden = false; clearTimeout(t._timer); t._timer = setTimeout(() => t.hidden = true, 3000); },
  // Utilisé par les captures de développement.
  show(name) {
    if (name === 'liste' || name === 'reglages') { openSheet(name); return; }
    openSheet(null);
    go(name === 'app' ? 'app:' + [...state.apps].sort((a, b) => b.memory - a.memory)[0].id : name);
  },
};
theme(); fit();
send({type: 'ready'});
