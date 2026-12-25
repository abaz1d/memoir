// Popup Memoir: status sambungan, konfirmasi rekam tab yang diminta dari notch, dan tombol berhenti.

const app = document.getElementById('app');
const ask = (type, extra = {}) => chrome.runtime.sendMessage({ target: 'background', type, ...extra });
const sendControl = (action, extra = {}) => ask('control', { action, ...extra });
const close = () => window.close();
const IS_ID = /^id\b/i.test(chrome.i18n?.getUILanguage?.() || navigator.language || '');
document.documentElement.lang = IS_ID ? 'id' : 'en';
const t = (id, en) => (IS_ID ? id : en);

let timer = null;
let onControlUpdate = null;

chrome.runtime.onMessage.addListener((msg) => {
  if (msg?.target === 'popup' && msg.type === 'controlState' && onControlUpdate) {
    onControlUpdate(msg.controls);
  }
});

// ---------- Helper DOM & SVG (tanpa innerHTML) ----------

const SVG_NS = 'http://www.w3.org/2000/svg';
const ICONS = {
  trash: [
    ['polyline', { points: '3 6 5 6 21 6' }],
    ['path', { d: 'M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6' }],
    ['path', { d: 'M10 11v6M14 11v6' }],
    ['path', { d: 'M9 6V4a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v2' }],
  ],
  mic: [
    ['rect', { x: '9', y: '2', width: '6', height: '12', rx: '3' }],
    ['path', { d: 'M5 10a7 7 0 0 0 14 0' }],
    ['line', { x1: '12', y1: '17', x2: '12', y2: '22' }],
  ],
  micOff: [
    ['line', { x1: '2', y1: '2', x2: '22', y2: '22' }],
    ['path', { d: 'M18.89 13.23A7.12 7.12 0 0 0 19 10M5 10a7 7 0 0 0 12 4.95' }],
    ['path', { d: 'M15 9.34V5a3 3 0 0 0-5.68-1.33' }],
    ['path', { d: 'M9 9v1a3 3 0 0 0 5.12 2.12' }],
    ['line', { x1: '12', y1: '19', x2: '12', y2: '22' }],
  ],
  flag: [
    ['path', { d: 'M4 22V4' }],
    ['path', { d: 'M4 4h13l-2.5 4.5L17 13H4', fill: 'currentColor', stroke: 'none' }],
  ],
  scribble: [
    ['path', { d: 'M4 18c2.5-6 4.5-11 7.5-11s2 7.5 4.5 7.5c2 0 3.2-3 4.5-6.5' }],
    ['path', { d: 'M3 20h18' }],
  ],
  pause: [
    ['rect', { x: '6', y: '4', width: '4', height: '16', rx: '1', fill: 'currentColor', stroke: 'none' }],
    ['rect', { x: '14', y: '4', width: '4', height: '16', rx: '1', fill: 'currentColor', stroke: 'none' }],
  ],
  play: [['polygon', { points: '6 4 20 12 6 20 6 4', fill: 'currentColor', stroke: 'none' }]],
  stop: [['rect', { x: '5', y: '5', width: '14', height: '14', rx: '4', fill: 'currentColor', stroke: 'none' }]],
  pointer: [['polygon', { points: '5 3 19 12 12 13 9 20 5 3', fill: 'currentColor', stroke: 'none' }]],
  globe: [
    ['circle', { cx: '12', cy: '12', r: '9' }],
    ['path', { d: 'M3 12h18M12 3c3 3 3.5 6 3.5 9s-.5 6-3.5 9c-3-3-3.5-6-3.5-9s.5-6 3.5-9Z' }],
  ],
  pen: [['path', { d: 'M12 20h9M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4Z' }]],
  rect: [['rect', { x: '4', y: '5', width: '16', height: '14', rx: '2' }]],
  arrow: [
    ['line', { x1: '5', y1: '19', x2: '19', y2: '5' }],
    ['polyline', { points: '9 5 19 5 19 15' }],
  ],
  undo: [
    ['polyline', { points: '9 14 4 9 9 4' }],
    ['path', { d: 'M20 20v-7a4 4 0 0 0-4-4H4' }],
  ],
  clear: [
    ['path', { d: 'M3 6h18M8 6V4h8v2M6 6l1 14h10l1-14' }],
  ],
  close: [
    ['line', { x1: '6', y1: '6', x2: '18', y2: '18' }],
    ['line', { x1: '18', y1: '6', x2: '6', y2: '18' }],
  ],
};

function iconSvg(name, size = 15) {
  const svg = document.createElementNS(SVG_NS, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('width', String(size));
  svg.setAttribute('height', String(size));
  svg.setAttribute('fill', 'none');
  svg.setAttribute('stroke', 'currentColor');
  svg.setAttribute('stroke-width', '2');
  svg.setAttribute('stroke-linecap', 'round');
  svg.setAttribute('stroke-linejoin', 'round');
  svg.setAttribute('aria-hidden', 'true');
  for (const [tag, attrs] of ICONS[name] || []) {
    const node = document.createElementNS(SVG_NS, tag);
    for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
    svg.append(node);
  }
  return svg;
}

function el(tag, cls, text) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

/** Tab yang (akan) direkam: ikon situs, judul, dan keterangan satu baris. */
function source(tab, detail) {
  const row = el('div', 'source');
  const globe = () => {
    const g = iconSvg('globe', 18);
    g.setAttribute('class', 'globe');
    return g;
  };
  if (/^https?:/.test(tab.favIconUrl || '')) {
    const img = el('img');
    img.src = tab.favIconUrl;
    img.alt = '';
    img.onerror = () => img.replaceWith(globe());
    row.append(img);
  } else {
    row.append(globe());
  }
  const words = el('div', 'words');
  const title = el('div', 'title', tab.title);
  title.title = tab.title;
  const line = el('div', 'detail', detail);
  words.append(title, line);
  row.append(words);
  return { row, line };
}

function kindOf(tab) {
  let host = '';
  try {
    host = new URL(tab.url).host;
  } catch {}
  const kind = tab.audioOnly ? t('Suara saja', 'Audio only') : t('Video dan suara', 'Video and audio');
  return host ? `${host} · ${kind}` : kind;
}

/** Ganti isi popup. `wide` = selebar baris kontrol rekaman. */
function show(children, { wide = false } = {}) {
  clearInterval(timer);
  onControlUpdate = null;
  document.body.classList.toggle('recording', wide);
  const panel = el('div', 'panel');
  panel.append(...children);
  app.replaceChildren(panel);
}

/** Kartu keadaan: logo, judul, penjelasan; tombol di bawahnya. */
function statusView({ title, notes = [], extra = [], actions = [] }) {
  const card = el('section', 'card status');
  const logo = el('img');
  logo.src = 'icons/icon128.png';
  logo.alt = '';
  const words = el('div');
  words.append(el('h1', null, title), ...notes.map((n) => el('p', null, n)));
  card.append(logo, words);
  const children = [card, ...extra];
  if (actions.length) {
    const row = el('div', 'actions');
    for (const a of actions) {
      const b = el('button', a.kind || '', a.label);
      b.addEventListener('click', () => a.run(b));
      row.append(b);
    }
    children.push(row);
  }
  show(children);
}

function tabSection(tab) {
  const card = el('section', 'card');
  card.append(source(tab, kindOf(tab)).row);
  return card;
}

function busy(button, label) {
  button.disabled = true;
  button.textContent = label;
}

// ---------- Tampilan per keadaan ----------

async function render() {
  const st = await ask('popupState');
  if (st?.active?.armed) return armedView(st.active);
  if (st?.active) return recordingView(st.active);
  if (st?.pending) return pendingView(st.pending);
  if (!st?.connected) return disconnectedView(st);
  statusView({
    title: t('Siap merekam', 'Ready to record'),
    notes: [
      t(
        'Pilih tab dari notch Memoir. Saat ikon ini berubah merah muda, klik sekali untuk mulai.',
        'Choose a tab in the Memoir notch. When this icon turns pink, click it once to start.',
      ),
    ],
  });
}

function armedView(tab) {
  statusView({
    title: t('Hitung mundur berjalan', 'Counting down'),
    notes: [t('Lihat angkanya di notch Memoir.', 'Watch the numbers in the Memoir notch.')],
    extra: [tabSection(tab)],
    actions: [
      {
        label: t('Batal', 'Cancel'),
        run: async () => {
          await ask('cancelArmed');
          close();
        },
      },
    ],
  });
}

/** Jarang terlihat: selagi menunggu, klik pada ikon langsung merekam tanpa membuka popup ini. */
function pendingView(tab) {
  statusView({
    title: t('Rekam tab ini?', 'Record this tab?'),
    notes: [t('Diminta dari notch Memoir.', 'Requested from the Memoir notch.')],
    extra: [tabSection(tab)],
    actions: [
      {
        label: t('Batal', 'Cancel'),
        run: async () => {
          await ask('cancel');
          close();
        },
      },
      { label: t('Rekam', 'Record'), kind: 'primary', run: confirm },
    ],
  });
}

function iconBtn(iconName, label, on, onClick, { size = 16, cls = 'round' } = {}) {
  const b = el('button', `${cls}${on ? ' on' : ''}`);
  b.title = label;
  b.setAttribute('aria-label', label);
  if (on !== null) b.setAttribute('aria-pressed', String(!!on));
  b.append(iconSvg(iconName, size));
  b.addEventListener('click', onClick);
  return b;
}

/** Isi baris diganti tiap keadaan berubah; fokus keyboard dikembalikan ke tombol yang sama. */
function swap(slot, node) {
  const index = [...slot.querySelectorAll('button')].indexOf(document.activeElement);
  slot.replaceChildren(...(node ? [node] : []));
  if (index >= 0) slot.querySelectorAll('button')[index]?.focus();
}

function recordingView(active) {
  let controls = active.controls || {
    paused: false,
    muted: true,
    usesMic: false,
    annotating: false,
    canAnnotate: !active.audioOnly,
    tool: 'pen',
    color: 'red',
    canUndo: false,
    hasStrokes: false,
    markFlash: false,
    elapsed: Math.max(0, (Date.now() - (active.startedAt || Date.now())) / 1000),
    syncedAt: Date.now(),
  };
  let confirmDiscard = false;

  const summary = el('section', 'card');
  const { row: sourceRow, line: detail } = source(active, kindOf(active));
  const clock = el('div', 'clock');
  const time = el('time');
  clock.append(el('i'), time);
  summary.append(sourceRow, clock);
  const controlsSlot = el('div');
  const traySlot = el('div');
  traySlot.hidden = true;

  const currentElapsedSec = () => {
    const base = typeof controls.elapsed === 'number' ? controls.elapsed : 0;
    const extra = controls.paused ? 0 : Math.max(0, (Date.now() - (controls.syncedAt || Date.now())) / 1000);
    return Math.max(0, Math.floor(base + extra));
  };

  const tick = () => {
    const total = currentElapsedSec();
    const two = (n) => String(n).padStart(2, '0');
    const hours = Math.floor(total / 3600);
    const rest = `${two(Math.floor(total / 60) % 60)}:${two(total % 60)}`;
    time.textContent = hours ? `${hours}:${rest}` : rest;
    clock.classList.toggle('paused', !!controls.paused);
    detail.textContent = controls.paused ? t('Dijeda', 'Paused') : kindOf(active);
  };

  const discardRow = () => {
    const row = el('div', 'discard');
    const cancelBtn = el('button', null, t('Batal', 'Cancel'));
    cancelBtn.addEventListener('click', () => {
      confirmDiscard = false;
      renderControls(true);
    });
    const discardBtn = el('button', 'danger', t('Buang', 'Discard'));
    discardBtn.addEventListener('click', async () => {
      discardBtn.disabled = true;
      await sendControl('discard');
      close();
    });
    row.append(el('span', null, t('Buang rekaman ini?', 'Discard this recording?')), cancelBtn, discardBtn);
    return row;
  };

  const controlsRow = () => {
    const row = el('div', 'controls');
    const left = el('div');
    left.append(
      iconBtn(
        controls.muted ? 'micOff' : 'mic',
        controls.muted ? t('Nyalakan mic', 'Unmute mic') : t('Bisukan mic', 'Mute mic'),
        controls.muted,
        () => sendControl('toggleMute'),
      ),
      iconBtn('trash', t('Buang rekaman', 'Discard recording'), null, () => {
        confirmDiscard = true;
        renderControls(true);
      }),
    );
    const middle = el('div');
    middle.append(
      iconBtn('flag', t('Tandai momen', 'Mark moment'), controls.markFlash, () => sendControl('mark')),
      iconBtn(
        controls.paused ? 'play' : 'pause',
        controls.paused ? t('Lanjut', 'Resume') : t('Jeda', 'Pause'),
        null,
        () => sendControl('togglePause'),
        { size: 20, cls: 'pause' },
      ),
    );
    if (controls.canAnnotate) {
      middle.append(
        iconBtn('scribble', t('Corat-coret', 'Annotate'), controls.annotating, () => sendControl('toggleAnnotate')),
      );
    } else {
      middle.append(el('span', 'balance')); // menjaga jeda tetap di tengah
    }
    const right = el('div');
    const stopBtn = el('button', 'stop');
    stopBtn.append(iconSvg('stop', 14), document.createTextNode(t('Selesai', 'Finish')));
    stopBtn.addEventListener('click', async () => {
      row.querySelectorAll('button').forEach((b) => (b.disabled = true));
      stopBtn.textContent = t('Menyimpan…', 'Saving…');
      await sendControl('stop');
      close();
    });
    right.append(stopBtn);
    row.append(left, middle, right);
    return row;
  };

  // Animasi masuk hanya saat barisnya berganti jenis, bukan tiap kali satu tombol berubah.
  const renderControls = (animated) => {
    const row = confirmDiscard ? discardRow() : controlsRow();
    if (!animated) row.style.animation = 'none';
    swap(controlsSlot, row);
  };

  const renderTray = () => {
    const visible = controls.canAnnotate && controls.annotating && !confirmDiscard;
    if (!visible) {
      traySlot.hidden = true;
      return swap(traySlot, null);
    }
    const tray = el('div', 'tools');
    if (!traySlot.hidden) tray.style.animation = 'none';
    traySlot.hidden = false;
    const tool = (id, icon, label) =>
      iconBtn(icon, label, controls.tool === id, () => sendControl('annotateTool', { tool: id }), { size: 14, cls: '' });
    tray.append(
      tool('pointer', 'pointer', t('Kursor', 'Pointer')),
      tool('pen', 'pen', t('Pena', 'Pen')),
      tool('rect', 'rect', t('Kotak', 'Rectangle')),
      tool('arrow', 'arrow', t('Panah', 'Arrow')),
      el('span', 'line'),
    );
    const colors = [
      ['red', '#ea4335', t('Merah', 'Red')],
      ['blue', '#4285f4', t('Biru', 'Blue')],
      ['green', '#34c759', t('Hijau', 'Green')],
      ['yellow', '#fbbc04', t('Kuning', 'Yellow')],
    ];
    for (const [id, hex, label] of colors) {
      const on = controls.color === id;
      const swatch = el('button', `swatch${on ? ' on' : ''}`);
      swatch.title = label;
      swatch.setAttribute('aria-label', label);
      swatch.setAttribute('aria-pressed', String(on));
      const dot = el('span');
      dot.style.background = hex;
      swatch.append(dot);
      swatch.addEventListener('click', () => sendControl('annotateColor', { color: id }));
      tray.append(swatch);
    }
    const action = (icon, label, name, disabled) => {
      const b = iconBtn(icon, label, null, () => sendControl(name), { size: 14, cls: '' });
      b.disabled = !!disabled;
      return b;
    };
    tray.append(
      el('span', 'gap'),
      action('undo', t('Urungkan', 'Undo'), 'annotateUndo', !controls.canUndo),
      action('clear', t('Hapus semua', 'Clear all'), 'annotateClear', !controls.hasStrokes),
      action('close', t('Tutup corat-coret', 'Close annotation'), 'annotateClose'),
    );
    swap(traySlot, tray);
  };

  show([summary, controlsSlot, traySlot], { wide: true });

  onControlUpdate = (next) => {
    if (!next) return;
    controls = next;
    tick();
    renderControls(false);
    renderTray();
  };

  tick();
  renderControls(false);
  renderTray();
  timer = setInterval(tick, 500);
}

function disconnectedView(st, error = st?.error) {
  statusView({
    title: t('Memoir belum terhubung', 'Memoir isn\'t connected'),
    notes: [
      error
        ? explain(error, st?.id)
        : t('Buka aplikasi Memoir di Mac ini, lalu klik Hubungkan.', 'Open the Memoir app on this Mac, then click Connect.'),
    ],
    actions: [{ label: t('Hubungkan', 'Connect'), kind: 'primary', run: connect }],
  });
}

async function connect(button) {
  busy(button, t('Menghubungkan…', 'Connecting…'));
  const res = await ask('reconnect');
  if (res?.connected) return render();
  disconnectedView(await ask('popupState'), res?.error);
}

async function confirm(button) {
  busy(button, t('Memulai…', 'Starting…'));
  const res = await ask('confirm');
  if (res?.ok) return close();
  statusView({
    title: t('Tab ini belum bisa direkam', 'This tab can\'t be recorded yet'),
    notes: [
      res?.needsIconClick
        ? t('Tutup popup ini, lalu klik ikon Memoir di toolbar sekali lagi.', 'Close this popup, then click the Memoir toolbar icon once more.')
        : res?.error || t('Coba pilih ulang tabnya dari notch Memoir.', 'Try choosing the tab again from the Memoir notch.'),
    ],
    actions: [{ label: t('Tutup', 'Close'), run: close }],
  });
}

/** Pesan error Chrome -> penjelasan yang bisa ditindaklanjuti. */
function explain(error, id) {
  if (/not found/i.test(error)) {
    return t(
      'Memoir belum dikenali browser ini. Buka aplikasi Memoir sekali, lalu klik Hubungkan lagi.',
      'This browser doesn\'t know Memoir yet. Open the Memoir app once, then click Connect again.',
    );
  }
  if (/forbidden/i.test(error)) {
    return t(
      `ID ekstensi ini (${id}) tidak diizinkan Memoir. Pasang ulang dari folder ChromeExtension; ID harus neplfdlhkfgdbfpplbainciicpfecejh.`,
      `This extension ID (${id}) isn't permitted by Memoir. Reinstall from the ChromeExtension folder; the ID must be neplfdlhkfgdbfpplbainciicpfecejh.`,
    );
  }
  if (/exited|communicating/i.test(error)) {
    return t(
      `Penghubung Memoir gagal berjalan (${error}). Buka Memoir, pilih browser ini di notch, lalu klik Hubungkan.`,
      `The Memoir relay failed to run (${error}). Open Memoir, choose this browser in the notch, then click Connect.`,
    );
  }
  return error;
}

render();
