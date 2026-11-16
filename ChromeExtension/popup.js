// Popup Memoir: status sambungan, konfirmasi rekam tab yang diminta dari notch, dan tombol berhenti.

const app = document.getElementById('app');
const ask = (type, extra = {}) => chrome.runtime.sendMessage({ target: 'background', type, ...extra });
const sendControl = (action, extra = {}) => ask('control', { action, ...extra });
const close = () => window.close();
const IS_ID = /^id\b/i.test(chrome.i18n?.getUILanguage?.() || navigator.language || '');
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
  stop: [['rect', { x: '5', y: '5', width: '14', height: '14', rx: '2', fill: 'currentColor', stroke: 'none' }]],
  pointer: [['polygon', { points: '5 3 19 12 12 13 9 20 5 3', fill: 'currentColor', stroke: 'none' }]],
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

function pill(kind, label) {
  const p = el('span', `pill ${kind}`);
  p.append(el('i'), document.createTextNode(label));
  return p;
}

function tabCard(tab, tag) {
  const card = el('div', 'tab');
  if (/^https?:/.test(tab.favIconUrl || '')) {
    const img = el('img');
    img.src = tab.favIconUrl;
    img.alt = '';
    img.onerror = () => img.replaceWith(el('span', 'globe'));
    card.append(img);
  } else {
    card.append(el('span', 'globe'));
  }
  const text = el('div', 'text');
  text.append(el('div', 'title', tab.title));
  let host = '';
  try {
    host = new URL(tab.url).host;
  } catch {}
  if (host) text.append(el('div', 'host', host));
  if (tag) text.append(el('span', 'tag', tag));
  card.append(text);
  return card;
}

function view({ status, title, note, body = [], actions = [], wide = false }) {
  clearInterval(timer);
  onControlUpdate = null;
  document.body.classList.toggle('recording', !!wide);
  app.replaceChildren();
  const wrap = el('div', 'wrap');

  const top = el('div', 'top');
  const brand = el('div', 'brand');
  const logo = el('img');
  logo.src = 'icons/icon32.png';
  logo.alt = '';
  brand.append(logo, document.createTextNode('Memoir'));
  top.append(brand, status);
  wrap.append(top);

  if (title) wrap.append(el('h1', null, title));
  if (note) wrap.append(el('p', 'note', note));
  body.forEach((b) => wrap.append(b));

  if (actions.length) {
    const row = el('div', 'actions');
    for (const a of actions) {
      const b = el('button', a.kind || '', a.label);
      b.addEventListener('click', () => a.run(b));
      row.append(b);
    }
    wrap.append(row);
  }
  app.append(wrap);
}

function busy(button, label) {
  button.disabled = true;
  button.textContent = label;
}

// ---------- Tampilan per keadaan ----------

async function render() {
  const st = await ask('popupState');

  if (st?.active?.armed) {
    return view({
      status: pill('wait', t('Hitung mundur', 'Countdown')),
      title: t('Bersiap merekam tab ini', 'Preparing to record this tab'),
      note: t('Hitung mundur sedang berjalan di notch Memoir.', 'Countdown is running in the Memoir notch.'),
      body: [tabCard(st.active, st.active.audioOnly ? t('Suara saja', 'Audio only') : t('Video + suara', 'Video + audio'))],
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

  if (st?.active) {
    renderRecording(st.active);
    return;
  }

  if (st?.pending) {
    return view({
      status: pill('wait', t('Menunggu Anda', 'Waiting for you')),
      title: t('Rekam tab ini?', 'Record this tab?'),
      note: t('Diminta dari notch Memoir.', 'Requested from the Memoir notch.'),
      body: [tabCard(st.pending, st.pending.audioOnly ? t('Suara saja', 'Audio only') : t('Video + suara', 'Video + audio'))],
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

  if (!st?.connected) return disconnectedView(st);

  view({
    status: pill('ok', t('Terhubung', 'Connected')),
    title: t('Siap merekam', 'Ready to record'),
    note: t(
      'Pilih tab yang mau direkam dari notch Memoir di MacBook Anda. Setelah itu klik ikon ini, lalu Rekam.',
      'Choose a tab to record from the Memoir notch on your Mac. Then click this icon and press Record.',
    ),
  });
}

function iconBtn(iconName, label, active, onClick) {
  const b = el('button', `icon-btn${active ? ' on' : ''}`);
  b.title = label;
  b.setAttribute('aria-label', label);
  b.append(iconSvg(iconName, 15));
  b.addEventListener('click', onClick);
  return b;
}

function renderRecording(active) {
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

  const timerPill = pill('rec timer', '');
  const controlsSlot = el('div');
  const traySlot = el('div');

  const currentElapsedSec = () => {
    const base = typeof controls.elapsed === 'number' ? controls.elapsed : 0;
    const extra = controls.paused ? 0 : Math.max(0, (Date.now() - (controls.syncedAt || Date.now())) / 1000);
    return Math.max(0, Math.floor(base + extra));
  };

  const tick = () => {
    const s = currentElapsedSec();
    const mm = String(Math.floor(s / 60)).padStart(2, '0');
    const ss = String(s % 60).padStart(2, '0');
    const word = controls.paused ? t('Dijeda', 'Paused') : t('Merekam', 'Recording');
    timerPill.className = `pill timer ${controls.paused ? 'paused' : 'rec'}`;
    timerPill.lastChild.textContent = `${word} ${mm}:${ss}`;
  };

  const renderControls = () => {
    if (confirmDiscard) {
      const row = el('div', 'discard-row');
      const ico = el('span', 'discard-ico');
      ico.append(iconSvg('trash', 13));
      const msg = el('span', 'discard-msg', t('Buang rekaman ini?', 'Discard this recording?'));
      const btns = el('div', 'discard-actions');
      const cancelBtn = el('button', null, t('Batal', 'Cancel'));
      cancelBtn.addEventListener('click', () => {
        confirmDiscard = false;
        renderControls();
      });
      const discardBtn = el('button', 'danger', t('Buang', 'Discard'));
      discardBtn.addEventListener('click', async () => {
        discardBtn.disabled = true;
        await sendControl('discard');
        close();
      });
      btns.append(cancelBtn, discardBtn);
      row.append(ico, msg, btns);
      controlsSlot.replaceChildren(row);
      return;
    }

    const row = el('div', 'rec-controls');
    row.append(
      iconBtn('trash', t('Buang rekaman', 'Discard recording'), false, () => {
        confirmDiscard = true;
        renderControls();
      }),
      iconBtn(
        controls.muted ? 'micOff' : 'mic',
        controls.muted ? t('Nyalakan mic', 'Unmute mic') : t('Bisukan mic', 'Mute mic'),
        controls.muted,
        () => sendControl('toggleMute'),
      ),
      iconBtn('flag', t('Tandai momen', 'Mark moment'), controls.markFlash, () => sendControl('mark')),
    );
    if (controls.canAnnotate) {
      row.append(
        iconBtn('scribble', t('Corat-coret', 'Annotate'), controls.annotating, () => sendControl('toggleAnnotate')),
      );
    }

    const split = el('div', 'split-btn');
    const pauseBtn = el('button', `split-pause${controls.paused ? ' on' : ''}`);
    pauseBtn.title = controls.paused ? t('Lanjutkan', 'Resume') : t('Jeda', 'Pause');
    pauseBtn.setAttribute('aria-label', pauseBtn.title);
    pauseBtn.append(iconSvg(controls.paused ? 'play' : 'pause', 13));
    pauseBtn.addEventListener('click', () => sendControl('togglePause'));

    const stopBtn = el('button', 'split-stop');
    stopBtn.append(iconSvg('stop', 11), document.createTextNode(t('Berhenti & simpan', 'Stop & save')));
    stopBtn.addEventListener('click', async () => {
      stopBtn.disabled = true;
      pauseBtn.disabled = true;
      stopBtn.textContent = t('Menyimpan…', 'Saving…');
      await sendControl('stop');
      close();
    });

    split.append(pauseBtn, stopBtn);
    row.append(split);
    controlsSlot.replaceChildren(row);
  };

  const renderTray = () => {
    if (!controls.canAnnotate || !controls.annotating) {
      traySlot.replaceChildren();
      return;
    }
    const tray = el('div', 'annotate-tray');
    const toolBtn = (tool, iconName, label) => {
      const b = el('button', `tray-btn${controls.tool === tool ? ' on' : ''}`);
      b.title = label;
      b.setAttribute('aria-label', label);
      b.append(iconSvg(iconName, 13));
      b.addEventListener('click', () => sendControl('annotateTool', { tool }));
      return b;
    };
    tray.append(
      toolBtn('pointer', 'pointer', t('Kursor', 'Pointer')),
      el('span', 'tray-div'),
      toolBtn('pen', 'pen', t('Pena', 'Pen')),
      toolBtn('rect', 'rect', t('Kotak', 'Rectangle')),
      toolBtn('arrow', 'arrow', t('Panah', 'Arrow')),
      el('span', 'tray-div'),
    );
    const colors = [
      ['red', '#ea4335', t('Merah', 'Red')],
      ['blue', '#4285f4', t('Biru', 'Blue')],
      ['green', '#34c759', t('Hijau', 'Green')],
      ['yellow', '#fbbc04', t('Kuning', 'Yellow')],
    ];
    for (const [id, hex, label] of colors) {
      const sw = el('button', `swatch${controls.color === id ? ' on' : ''}`);
      sw.title = label;
      sw.setAttribute('aria-label', label);
      const dot = el('span');
      dot.style.background = hex;
      sw.append(dot);
      sw.addEventListener('click', () => sendControl('annotateColor', { color: id }));
      tray.append(sw);
    }
    const spacer = el('span', 'tray-spacer');
    const undoBtn = el('button', 'tray-btn');
    undoBtn.title = t('Urungkan', 'Undo');
    undoBtn.disabled = !controls.canUndo;
    undoBtn.append(iconSvg('undo', 12));
    undoBtn.addEventListener('click', () => sendControl('annotateUndo'));

    const clearBtn = el('button', 'tray-btn');
    clearBtn.title = t('Hapus semua', 'Clear all');
    clearBtn.disabled = !controls.hasStrokes;
    clearBtn.append(iconSvg('clear', 12));
    clearBtn.addEventListener('click', () => sendControl('annotateClear'));

    const closeBtn = el('button', 'tray-close');
    closeBtn.title = t('Tutup corat-coret', 'Close annotation');
    closeBtn.append(iconSvg('close', 10));
    closeBtn.addEventListener('click', () => sendControl('annotateClose'));

    tray.append(spacer, undoBtn, clearBtn, closeBtn);
    traySlot.replaceChildren(tray);
  };

  view({
    wide: true,
    status: timerPill,
    title: t('Sedang merekam tab ini', 'Recording this tab'),
    body: [
      tabCard(active, active.audioOnly ? t('Suara saja', 'Audio only') : t('Video + suara', 'Video + audio')),
      controlsSlot,
      traySlot,
    ],
  });

  onControlUpdate = (next) => {
    if (!next) return;
    controls = next;
    tick();
    renderControls();
    renderTray();
  };

  tick();
  renderControls();
  renderTray();
  timer = setInterval(tick, 500);
}

function disconnectedView(st, error = st?.error) {
  view({
    status: pill('', t('Belum terhubung', 'Not connected')),
    title: t('Memoir belum terhubung', 'Memoir isn\'t connected'),
    note: t(
      'Pastikan aplikasi Memoir sedang berjalan di Mac ini, lalu klik Hubungkan.',
      'Make sure the Memoir app is running on this Mac, then click Connect.',
    ),
    body: error ? [el('div', 'error', explain(error, st?.id))] : [],
    actions: [{ label: t('Hubungkan', 'Connect'), kind: 'blue', run: connect }],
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

  if (res?.needsIconClick) {
    return view({
      status: pill('wait', t('Menunggu Anda', 'Waiting for you')),
      title: t('Klik ikon Memoir sekali lagi', 'Click the Memoir icon once more'),
      note: t(
        'Chrome hanya mengizinkan rekam tab dari klik Anda pada ikon Memoir di toolbar. Tutup jendela ini, klik ikonnya, lalu Rekam.',
        'Chrome only allows tab capture from a direct click on the Memoir toolbar icon. Close this popup, click the icon, then press Record.',
      ),
      actions: [{ label: t('Oke', 'OK'), kind: 'blue', run: close }],
    });
  }

  view({
    status: pill('', t('Gagal', 'Failed')),
    title: t('Gagal merekam', 'Recording failed'),
    body: [el('div', 'error', res?.error || t('Terjadi kesalahan.', 'Something went wrong.'))],
    actions: [{ label: t('Tutup', 'Close'), run: close }],
  });
}

/** Pesan error Chrome -> penjelasan yang bisa ditindaklanjuti. */
function explain(error, id) {
  if (/not found/i.test(error)) {
    return t(
      'Memoir belum terdaftar di Chrome. Jalankan Memoir (./build.sh run), lalu klik Hubungkan lagi.',
      'Memoir isn\'t registered in Chrome yet. Launch Memoir (./build.sh run), then click Connect again.',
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
      `Penghubung Memoir gagal berjalan (${error}). Buka Memoir, lalu di notch klik Hubungkan pada halaman Google Chrome.`,
      `The Memoir relay failed to run (${error}). Open Memoir, then click Connect on the Google Chrome page in the notch.`,
    );
  }
  return error;
}

render();
