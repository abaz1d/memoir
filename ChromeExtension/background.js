// Memoir Bridge — service worker.
//
// Alur:
//   1. Tersambung ke aplikasi Memoir lewat native messaging (host "local.memoir.bridge").
//   2. Mengirim daftar tab setiap kali ada perubahan.
//   3. Memoir minta rekam tab X. Kalau tab itu masih punya izin dari klik sebelumnya, langsung direkam.
//   4. Kalau belum: tab X diaktifkan dan ikon Memoir berubah jadi suar merah muda. Satu klik pada ikon
//      (atau shortcut-nya) langsung merekam, tanpa popup. Aplikasi Memoir menyorot ikonnya di layar.
//      (Chrome hanya mengizinkan rekam tab setelah Anda sendiri memanggil ekstensi di tab itu.)
//   5. Potongan rekaman (1 detik) dikirim langsung ke Memoir, yang menyimpannya ke ~/Movies/Memoir.

const HOST = 'local.memoir.bridge';
const OFFSCREEN_URL = 'offscreen.html';
const IS_ID = /^id\b/i.test(chrome.i18n?.getUILanguage?.() || navigator.language || '');
const t = (id, en) => (IS_ID ? id : en);

let port = null;
let appConnected = false; // aplikasi Memoir sedang berjalan & tersambung
let pending = null;       // { requestId, tabId, windowId, title, url, favIconUrl, audioOnly, maxHeight }
let active = null;        // { requestId, tabId, title, url, favIconUrl, startedAt, audioOnly, prevAutoDiscardable }
let lastError = null;     // alasan terakhir sambungan gagal / putus
let appGoneTimer = null;  // jeda singkat sebelum menghentikan rekaman bila bridge putus sesaat

// Service worker bisa ditidurkan Chrome. Simpan pending/active di storage.session supaya
// tetap ada saat ia bangun lagi (dipulihkan di bagian Startup).
function saveState() {
  chrome.storage.session.set({ pending, active }).catch(() => {});
}

// ---------- Sambungan ke Memoir ----------

function connect() {
  if (port) return;
  let p;
  try {
    p = chrome.runtime.connectNative(HOST);
  } catch (e) {
    console.warn('[Memoir] connectNative gagal:', e);
    return;
  }
  port = p;
  p.onMessage.addListener(onHostMessage);
  p.onDisconnect.addListener(() => {
    const err = chrome.runtime.lastError?.message;
    if (err) console.warn('[Memoir] bridge terputus:', err);
    if (port !== p) return; // sambungan lama yang sengaja diputus
    port = null;
    lastError = err || t('Sambungan ke Memoir terputus.', 'Connection to Memoir was lost.');
    onAppGone();
  });
  updateBadge();
}

function send(msg) {
  if (!port) return;
  try {
    port.postMessage(msg);
  } catch (e) {
    console.warn('[Memoir] gagal kirim:', e);
  }
}

function clearAppGoneTimer() {
  if (!appGoneTimer) return;
  clearTimeout(appGoneTimer);
  appGoneTimer = null;
}

function setTabAutoDiscardable(tabId, value) {
  if (typeof tabId !== 'number') return;
  chrome.tabs.update(tabId, { autoDiscardable: !!value }).catch(() => {});
}

function onAppGone() {
  appConnected = false;
  pending = null;
  // Tunggu sebentar sebelum menghentikan rekaman: koneksi relay bisa pulih cepat setelah SW bangun.
  if (active && !appGoneTimer) {
    appGoneTimer = setTimeout(() => {
      appGoneTimer = null;
      if (port && appConnected) return;
      if (!active) return;
      if (active.armed) abortArmedCapture();
      else stopRecorder();
    }, 2500);
  }
  updateBadge();
}

function onHostMessage(msg) {
  switch (msg?.type) {
    case 'app': // dikirim relay saat aplikasi Memoir tersambung / terputus
      if (msg.connected) {
        clearAppGoneTimer();
        appConnected = true;
        lastError = null;
        send({ type: 'hello', browser: browserName(), version: chrome.runtime.getManifest().version });
        sendTabs();
        updateBadge();
      } else {
        onAppGone();
      }
      break;
    case 'getTabs':
      clearAppGoneTimer();
      appConnected = true;
      lastError = null;
      sendTabs();
      updateBadge();
      break;
    case 'capture':
      requestCapture(msg.tabId, msg.requestId, !!msg.audioOnly, msg.maxHeight || 1080, !!msg.deferStart);
      break;
    case 'begin':
      beginArmedCapture(msg.requestId);
      break;
    case 'cancel':
      if (pending?.requestId === msg.requestId) {
        pending = null;
        updateBadge();
      } else if (active?.requestId === msg.requestId) {
        if (active.armed) abortArmedCapture();
        else stopRecorder(); // Memoir sudah membatalkan; jangan biarkan tab terus direkam
      }
      break;
    case 'pause':
    case 'resume':
      if (active?.requestId === msg.requestId && !active.armed) {
        chrome.runtime.sendMessage({ target: 'offscreen', type: msg.type }).catch(() => {});
      }
      break;
    case 'previewDetail': // notch dibuka/ditutup: gambar PiP tajam & mulus, atau kecil & jarang
      if (active?.requestId === msg.requestId) {
        chrome.runtime.sendMessage({ target: 'offscreen', type: 'previewDetail', open: !!msg.open }).catch(() => {});
      }
      break;
    case 'stop':
      if (active?.requestId === msg.requestId) {
        if (active.armed) {
          abortArmedCapture();
          send({ type: 'status', requestId: msg.requestId, state: 'cancelled' });
        } else {
          stopRecorder();
        }
      } else if (pending?.requestId === msg.requestId) {
        pending = null;
        updateBadge();
        send({ type: 'status', requestId: msg.requestId, state: 'cancelled' });
      }
      break;
    case 'annotate':
      handleAnnotateFromHost(msg);
      break;
    case 'controlState':
      if (active?.requestId === msg.requestId) {
        active.controls = {
          paused: !!msg.paused,
          muted: !!msg.muted,
          usesMic: !!msg.usesMic,
          annotating: !!msg.annotating,
          canAnnotate: msg.canAnnotate !== false,
          tool: msg.tool || 'pen',
          color: msg.color || 'red',
          canUndo: !!msg.canUndo,
          hasStrokes: !!msg.hasStrokes,
          markFlash: !!msg.markFlash,
          elapsed: typeof msg.elapsed === 'number' ? msg.elapsed : 0,
          syncedAt: Date.now(),
        };
        saveState();
        chrome.runtime.sendMessage({ target: 'popup', type: 'controlState', controls: active.controls }).catch(() => {});
      }
      break;
    case 'focusTab':
      if (typeof msg.tabId === 'number') { focusBrowserTab(msg.tabId); }
      break;
  }
}

async function focusBrowserTab(tabId) {
  try {
    const tab = await chrome.tabs.get(tabId);
    await chrome.tabs.update(tabId, { active: true });
    await chrome.windows.update(tab.windowId, { focused: true });
  } catch (e) {
    console.warn('[Memoir] gagal mengaktifkan tab:', e);
  }
}

function browserName() {
  const brands = navigator.userAgentData?.brands?.map((b) => b.brand) || [];
  return brands.find((b) => !/not.?a.?brand|chromium/i.test(b)) || 'Chromium';
}

/** Putus lalu sambung ulang; tunggu sampai aplikasi Memoir menjawab (maks. 3 detik). */
async function reconnect() {
  if (port) {
    const old = port;
    port = null;
    appConnected = false;
    try {
      old.disconnect();
    } catch {}
  }
  lastError = null;
  connect();
  for (let i = 0; i < 30 && port && !appConnected; i++) await sleep(100);
  updateBadge();
  const connected = !!port && appConnected;
  if (!connected && port && !lastError) {
    lastError = t(
      'Penghubung Memoir berjalan, tapi aplikasi Memoir tidak menjawab. Pastikan Memoir sedang berjalan.',
      'The Memoir relay is running, but the Memoir app did not respond. Make sure Memoir is open.',
    );
  }
  return { connected, error: connected ? null : lastError };
}

// ---------- Daftar tab ----------

let tabsTimer = null;

function scheduleTabs() {
  clearTimeout(tabsTimer);
  tabsTimer = setTimeout(sendTabs, 250);
}

async function sendTabs() {
  if (!port) return;
  const [tabs, wins] = await Promise.all([
    chrome.tabs.query({}),
    chrome.windows ? chrome.windows.getAll().catch(() => []) : Promise.resolve([]),
  ]);
  send({
    type: 'tabs',
    windows: (wins || []).map((w) => ({
      id: w.id,
      left: w.left ?? 0,
      top: w.top ?? 0,
      width: w.width ?? 0,
      height: w.height ?? 0,
      focused: !!w.focused,
      incognito: !!w.incognito,
    })),
    tabs: tabs
      .filter((t) => typeof t.id === 'number' && t.id >= 0)
      .map((t) => ({
        id: t.id,
        windowId: t.windowId,
        index: t.index,
        title: t.title || t.url || 'Tab',
        url: t.url || '',
        active: !!t.active,
        audible: !!t.audible,
        // Hanya favicon http(s); data: URL bisa sangat besar.
        favIconUrl: /^https?:/.test(t.favIconUrl || '') && t.favIconUrl.length < 2000 ? t.favIconUrl : '',
      })),
  });
}

chrome.tabs.onCreated.addListener(scheduleTabs);
chrome.tabs.onActivated.addListener(scheduleTabs);
chrome.tabs.onMoved.addListener(scheduleTabs);
chrome.tabs.onAttached.addListener(scheduleTabs);
chrome.tabs.onDetached.addListener(scheduleTabs);
chrome.windows?.onCreated?.addListener(scheduleTabs);
chrome.windows?.onRemoved?.addListener(scheduleTabs);
chrome.windows?.onFocusChanged?.addListener(scheduleTabs);
chrome.windows?.onBoundsChanged?.addListener(scheduleTabs);
chrome.tabs.onUpdated.addListener((tabId, info) => {
  if ('title' in info || 'url' in info || 'audible' in info || 'favIconUrl' in info || info.status === 'complete') {
    scheduleTabs();
  }
});
chrome.tabs.onRemoved.addListener((tabId) => {
  if (pending?.tabId === tabId) {
    send({ type: 'status', requestId: pending.requestId, state: 'error', message: t('Tab ditutup sebelum dikonfirmasi.', 'Tab was closed before confirmation.') });
    pending = null;
    updateBadge();
  }
  if (active?.armed && active.tabId === tabId) {
    const requestId = active.requestId;
    abortArmedCapture();
    send({ type: 'status', requestId, state: 'error', message: t('Tab ditutup sebelum rekaman dimulai.', 'Tab was closed before recording started.') });
  }
  scheduleTabs();
});

// ---------- Permintaan rekam dari Memoir ----------

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function requestCapture(tabId, requestId, audioOnly, maxHeight, deferStart) {
  const fail = (message) => send({ type: 'status', requestId, state: 'error', message });
  if (active) return fail(t('Masih ada tab lain yang sedang direkam.', 'Another tab is already being recorded.'));

  let tab;
  try {
    tab = await chrome.tabs.get(tabId);
  } catch {
    return fail(t('Tab sudah ditutup.', 'The tab has already been closed.'));
  }
  pending = {
    requestId,
    tabId,
    windowId: tab.windowId,
    title: tab.title || tab.url || 'Tab',
    url: tab.url || '',
    favIconUrl: tab.favIconUrl || '',
    audioOnly,
    maxHeight,
    deferStart,
  };

  // Izin dari klik sebelumnya berlaku sampai tab ditutup atau pindah situs: coba dulu tanpa bertanya.
  const direct = await confirmCapture();
  if (!direct.needsIconClick) return;
  if (pending?.requestId !== requestId) return; // keburu dibatalkan

  updateBadge();
  await focusBrowserTab(tabId);
  const [settings, cmds] = await Promise.all([
    Promise.resolve(chrome.action.getUserSettings?.()).catch(() => null),
    Promise.resolve(chrome.commands?.getAll?.()).catch(() => null),
  ]);
  // Dibaca setelah tabnya tampil: tinggi tab yang tidak aktif bisa belum diperbarui.
  const [shown, win] = await Promise.all([
    chrome.tabs.get(tabId).catch(() => null),
    chrome.windows.get(tab.windowId).catch(() => null),
  ]);
  if (pending?.requestId !== requestId) return;
  send({
    type: 'status',
    requestId,
    state: 'confirm',
    topHeight: win?.height && shown?.height ? win.height - shown.height : undefined,
    isOnToolbar: settings?.isOnToolbar ?? true,
    shortcut: cmds?.find((c) => c.name === '_execute_action')?.shortcut || '',
  });
}

/** Ikon diklik (atau shortcut-nya ditekan) selagi menunggu. Popup dimatikan saat itu, jadi event ini yang datang. */
chrome.action.onClicked.addListener(async (tab) => {
  await restored;
  const p = pending;
  if (!p) {
    updateBadge();
    return;
  }
  // Izin Chrome berlaku per tab: kalau yang diklik tab lain, kembali dulu ke tab yang diminta.
  if (tab?.id !== p.tabId) {
    focusBrowserTab(p.tabId);
    return;
  }
  const res = await confirmCapture();
  if (!res.needsIconClick || pending?.requestId !== p.requestId) return;
  // Sudah diklik tapi tetap ditolak: halaman bawaan browser memang tidak bisa direkam.
  pending = null;
  updateBadge();
  send({
    type: 'status',
    requestId: p.requestId,
    state: 'error',
    message: t('Chrome tidak mengizinkan halaman ini direkam. Pilih tab lain.', 'Chrome does not allow this page to be recorded. Choose another tab.'),
  });
});

let confirming = false;

async function confirmCapture() {
  if (confirming) return { ok: false };
  confirming = true;
  try {
    return await startPendingCapture();
  } finally {
    confirming = false;
  }
}

async function startPendingCapture() {
  const p = pending;
  if (!p) return { ok: false, error: t('Tidak ada permintaan rekam dari Memoir.', 'No recording request from Memoir.') };
  try {
    const streamId = await chrome.tabCapture.getMediaStreamId({ targetTabId: p.tabId });
    await ensureOffscreen();
    const res = await chrome.runtime.sendMessage({
      target: 'offscreen',
      type: 'start',
      streamId,
      requestId: p.requestId,
      audioOnly: p.audioOnly,
      maxHeight: p.maxHeight,
      deferStart: !!p.deferStart,
    });
    if (!res?.ok) throw new Error(res?.error || t('Gagal mulai merekam.', 'Failed to start recording.'));
    const tabInfo = await chrome.tabs.get(p.tabId).catch(() => null);
    const prevAutoDiscardable = tabInfo?.autoDiscardable !== false;
    setTabAutoDiscardable(p.tabId, false);
    pending = null;
    active = {
      requestId: p.requestId,
      tabId: p.tabId,
      windowId: p.windowId,
      title: p.title,
      url: p.url,
      favIconUrl: p.favIconUrl,
      audioOnly: p.audioOnly,
      prevAutoDiscardable,
      armed: !!p.deferStart,
      startedAt: p.deferStart ? null : Date.now(),
      controls: {
        paused: false,
        muted: true,
        usesMic: false,
        annotating: false,
        canAnnotate: !p.audioOnly,
        tool: 'pen',
        color: 'red',
        canUndo: false,
        hasStrokes: false,
        markFlash: false,
        elapsed: 0,
        syncedAt: Date.now(),
      },
    };
    if (p.deferStart) {
      updateBadge();
      send({ type: 'status', requestId: p.requestId, state: 'confirmed', mime: res.mime });
      return { ok: true };
    }
    if (!p.audioOnly) {
      await ensureAnnotateScript(p.tabId);
    }
    updateBadge();
    send({ type: 'status', requestId: p.requestId, state: 'recording', mime: res.mime });
    return { ok: true };
  } catch (e) {
    const message = e?.message || String(e);
    // Chrome hanya mengizinkan rekam tab setelah ikon ekstensi diklik langsung oleh Anda.
    if (/invoked|activeTab/i.test(message)) {
      return { ok: false, needsIconClick: true, error: message };
    }
    pending = null;
    updateBadge();
    await closeOffscreen();
    send({ type: 'status', requestId: p.requestId, state: 'error', message });
    return { ok: false, error: message };
  }
}

async function beginArmedCapture(requestId) {
  if (!active || active.requestId !== requestId || !active.armed) return;
  try {
    const res = await chrome.runtime.sendMessage({ target: 'offscreen', type: 'begin', requestId });
    if (!res?.ok) throw new Error(res?.error || t('Gagal mulai merekam.', 'Failed to start recording.'));
    if (!active || active.requestId !== requestId) return;
    active.armed = false;
    active.startedAt = Date.now();
    if (active.controls) {
      active.controls.elapsed = 0;
      active.controls.syncedAt = active.startedAt;
    }
    if (!active.audioOnly) {
      await ensureAnnotateScript(active.tabId);
    }
    updateBadge();
    send({ type: 'status', requestId, state: 'recording', mime: res.mime });
  } catch (e) {
    const message = e?.message || String(e);
    abortArmedCapture();
    send({ type: 'status', requestId, state: 'error', message });
  }
}

function abortArmedCapture() {
  clearAppGoneTimer();
  if (active?.prevAutoDiscardable) setTabAutoDiscardable(active.tabId, true);
  active = null;
  updateBadge();
  chrome.runtime.sendMessage({ target: 'offscreen', type: 'abort' }).catch(() => {});
  closeOffscreen();
}

function cancelPending() {
  if (!pending) return;
  send({ type: 'status', requestId: pending.requestId, state: 'cancelled' });
  pending = null;
  updateBadge();
}

function stopRecorder() {
  if (active?.tabId) {
    chrome.tabs.sendMessage(active.tabId, { target: 'annotate', cmd: 'destroy' }).catch(() => {});
  }
  chrome.runtime.sendMessage({ target: 'offscreen', type: 'stop' }).catch(() => {});
}

// ---------- Corat-coret di tab (Content Script) ----------

async function ensureAnnotateScript(tabId) {
  try {
    await chrome.scripting.executeScript({ target: { tabId }, files: ['annotate.js'] });
    return true;
  } catch (e) {
    console.warn('[Memoir] annotate script gagal disuntikkan:', e?.message || e);
    return false;
  }
}

async function handleAnnotateFromHost(msg) {
  if (!active || active.requestId !== msg.requestId || active.audioOnly) return;
  const tabId = active.tabId;
  if (msg.cmd === 'focus' || (msg.cmd === 'state' && msg.active && msg.tool !== 'pointer')) {
    chrome.tabs.get(tabId).then((tab) => {
      if (!tab.active) chrome.tabs.update(tabId, { active: true }).catch(() => {});
    }).catch(() => {});
    if (active.windowId) {
      chrome.windows.get(active.windowId).then((win) => {
        if (!win.focused) chrome.windows.update(active.windowId, { focused: true }).catch(() => {});
      }).catch(() => {});
    }
  }
  const payload = { target: 'annotate', ...msg };
  try {
    await chrome.tabs.sendMessage(tabId, payload);
  } catch {
    const ok = await ensureAnnotateScript(tabId);
    if (!ok) {
      send({ type: 'annotateState', requestId: active.requestId, supported: false, count: 0 });
      return;
    }
    chrome.tabs.sendMessage(tabId, payload).catch(() => {
      send({ type: 'annotateState', requestId: active.requestId, supported: false, count: 0 });
    });
  }
}

// ---------- Offscreen document ----------

async function hasOffscreen() {
  const contexts = await chrome.runtime.getContexts({
    contextTypes: ['OFFSCREEN_DOCUMENT'],
    documentUrls: [chrome.runtime.getURL(OFFSCREEN_URL)],
  });
  return contexts.length > 0;
}

async function ensureOffscreen() {
  if (await hasOffscreen()) return;
  await chrome.offscreen.createDocument({
    url: OFFSCREEN_URL,
    reasons: ['USER_MEDIA'],
    justification: 'Merekam video dan audio tab dengan MediaRecorder.',
  });
}

async function closeOffscreen() {
  try {
    if (await hasOffscreen()) await chrome.offscreen.closeDocument();
  } catch (e) {
    console.warn('[Memoir] closeOffscreen:', e);
  }
}

// ---------- Pesan dari popup & offscreen ----------

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (msg?.target !== 'background') return;
  switch (msg.type) {
    case 'popupState':
      sendResponse({ connected: !!port && appConnected, pending, active, error: lastError, id: chrome.runtime.id });

      return;
    case 'reconnect':
      reconnect().then(sendResponse);
      return true;
    case 'confirm':
      confirmCapture().then(sendResponse);
      return true; // jawaban async
    case 'cancel':
      cancelPending();
      sendResponse({ ok: true });
      return;
    case 'cancelArmed':
      if (active?.armed) {
        const requestId = active.requestId;
        abortArmedCapture();
        send({ type: 'status', requestId, state: 'cancelled' });
      }
      sendResponse({ ok: true });
      return;
    case 'aborted':
      if (active?.armed && active.requestId === msg.requestId) {
        abortArmedCapture();
        send({ type: 'status', requestId: msg.requestId, state: 'error', message: t('Tab ditutup sebelum rekaman dimulai.', 'Tab was closed before recording started.') });
      }
      return;
    case 'stop':
      stopRecorder();
      sendResponse({ ok: true });
      return;
    case 'control':
      if (active && !active.armed) {
        if (port && appConnected) {
          send({
            type: 'control',
            requestId: active.requestId,
            action: msg.action,
            tool: msg.tool,
            color: msg.color,
          });
        } else if (msg.action === 'stop' || msg.action === 'discard') {
          stopRecorder();
        }
      }
      sendResponse({ ok: true });
      return;
    // Diteruskan tanpa syarat: Memoir sendiri mencocokkan requestId. Dulu potongan dibuang bila
    // state di sini hilang (service worker sempat tidur) -> "Rekaman kosong".
    case 'preview':
    case 'level':
      send({ type: msg.type, requestId: msg.requestId, data: msg.data, value: msg.value });
      return;
    case 'chunk':
      send({ type: 'chunk', requestId: msg.requestId, seq: msg.seq, data: msg.data });
      return;
    case 'done':
      clearAppGoneTimer();
      // Selalu teruskan ke Memoir, supaya notch pasti kembali normal walau state di sini hilang.
      send({ type: 'done', requestId: msg.requestId, mime: msg.mime, error: msg.error });
      if (active?.requestId === msg.requestId) {
        if (active.prevAutoDiscardable) setTabAutoDiscardable(active.tabId, true);
        if (active.tabId) chrome.tabs.sendMessage(active.tabId, { target: 'annotate', cmd: 'destroy' }).catch(() => {});
        active = null;
      }
      updateBadge();
      closeOffscreen();
      return;
    case 'annotateCount':
      send({ type: 'annotateState', requestId: msg.requestId, supported: true, count: msg.count ?? 0 });
      return;
    case 'annotateEscape':
      send({ type: 'annotateState', requestId: msg.requestId, supported: true, escape: true });
      return;
  }
});

// ---------- Badge ----------

const ICONS = { 16: 'icons/icon16.png', 32: 'icons/icon32.png', 48: 'icons/icon48.png', 128: 'icons/icon128.png' };
let beaconOn = null; // null = belum diatur sejak service worker bangun

/** Suar: lingkaran merah muda dengan titik putih. Warnanya dicari aplikasi Memoir (Beacon di ToolbarGuide.swift). */
function beaconIcon(size) {
  const canvas = new OffscreenCanvas(size, size);
  const ctx = canvas.getContext('2d');
  const dot = (radius, color) => {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(size / 2, size / 2, radius, 0, Math.PI * 2);
    ctx.fill();
  };
  dot(size / 2, '#ff2d7d');
  dot(size * 0.17, '#ffffff');
  return ctx.getImageData(0, 0, size, size);
}

/** Selagi menunggu: ikon jadi suar dan popup dimatikan, supaya satu klik langsung merekam. */
function setBeacon(on) {
  if (beaconOn === on) return;
  beaconOn = on;
  chrome.action.setPopup({ popup: on ? '' : 'popup.html' });
  if (on) {
    chrome.action.setIcon({ imageData: { 16: beaconIcon(16), 32: beaconIcon(32) } });
  } else {
    chrome.action.setIcon({ path: ICONS });
  }
}

function updateBadge() {
  saveState();
  // Terhubung = ikon bersih tanpa badge, supaya gambarnya tidak tertutup. Badge hanya untuk yang perlu diperhatikan.
  let text = '';
  let color = '#5f6368';
  let title = t('Memoir: terhubung', 'Memoir: connected');
  if (active?.armed) {
    text = '…';
    color = '#f29900';
    title = t(`Memoir: bersiap merekam "${active.title}"`, `Memoir: preparing to record "${active.title}"`);
  } else if (active) {
    text = 'REC';
    color = '#d93025';
    title = t(`Memoir: merekam "${active.title}"`, `Memoir: recording "${active.title}"`);
  } else if (pending) {
    text = '';
    title = t('Memoir: klik di sini untuk mulai merekam tab ini', 'Memoir: click here to start recording this tab');
  } else if (!port || !appConnected) {
    text = '!';
    color = '#5f6368';
    title = t('Memoir: aplikasi Memoir belum terhubung', 'Memoir: Memoir app not connected');
  }
  chrome.action.setBadgeText({ text });
  chrome.action.setBadgeBackgroundColor({ color });
  chrome.action.setTitle({ title });
  setBeacon(!!pending && !active);
}

// ---------- Startup ----------

// Pulihkan state bila service worker baru bangun.
const restored = chrome.storage.session
  .get(['pending', 'active'])
  .then((saved) => {
    if (!pending && saved.pending) pending = saved.pending;
    if (!active && saved.active) active = saved.active;
    updateBadge();
  })
  .catch(() => {});

chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
chrome.alarms.create('memoir-connect', { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === 'memoir-connect') connect();
});
connect();
