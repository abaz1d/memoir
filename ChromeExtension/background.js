// Memoir Bridge — service worker.
//
// Alur:
//   1. Tersambung ke aplikasi Memoir lewat native messaging (host "local.memoir.bridge").
//   2. Mengirim daftar tab setiap kali ada perubahan.
//   3. Memoir minta rekam tab X  -> tab X diaktifkan, ikon Memoir berkedip oranye.
//   4. Anda klik ikon lalu "Rekam" -> offscreen document merekam tab X.
//      (Chrome hanya mengizinkan rekam tab dari klik Anda sendiri pada ikon ekstensi; popup yang
//       dibuka otomatis tidak dihitung, jadi popup tidak lagi dibuka otomatis.)
//   5. Potongan rekaman (1 detik) dikirim langsung ke Memoir, yang menyimpannya ke ~/Movies/Memoir.

const HOST = 'local.memoir.bridge';
const OFFSCREEN_URL = 'offscreen.html';
const IS_ID = /^id\b/i.test(chrome.i18n?.getUILanguage?.() || navigator.language || '');
const t = (id, en) => (IS_ID ? id : en);

let port = null;
let appConnected = false; // aplikasi Memoir sedang berjalan & tersambung
let pending = null;       // { requestId, tabId, windowId, title, url, favIconUrl, audioOnly, maxHeight }
let active = null;        // { requestId, tabId, title, url, favIconUrl, startedAt, audioOnly }
let lastError = null;     // alasan terakhir sambungan gagal / putus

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

function onAppGone() {
  appConnected = false;
  if (pending?.tabId) hideHint(pending.tabId);
  pending = null;
  // Tanpa Memoir, rekaman tidak punya tempat disimpan: hentikan.
  if (active) {
    if (active.armed) abortArmedCapture();
    else stopRecorder();
  }
  updateBadge();
}

function onHostMessage(msg) {
  switch (msg?.type) {
    case 'app': // dikirim relay saat aplikasi Memoir tersambung / terputus
      if (msg.connected) {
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
        hideHint(pending.tabId);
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
    case 'stop':
      if (active?.requestId === msg.requestId) {
        if (active.armed) {
          abortArmedCapture();
          send({ type: 'status', requestId: msg.requestId, state: 'cancelled' });
        } else {
          stopRecorder();
        }
      } else if (pending?.requestId === msg.requestId) {
        hideHint(pending.tabId);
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
  if (pending?.tabId === tabId && info.status === 'complete') {
    showHint(tabId);
  }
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
  updateBadge();

  await focusBrowserTab(tabId);

  if (pending?.requestId !== requestId) return; // keburu dibatalkan
  await showHint(tabId);
  if (pending?.requestId !== requestId) {
    hideHint(tabId);
    return;
  }
  send({ type: 'status', requestId, state: 'confirm', needsIconClick: true });
}

async function confirmCapture() {
  const p = pending;
  if (!p) return { ok: false, error: t('Tidak ada permintaan rekam dari Memoir.', 'No recording request from Memoir.') };
  try {
    const streamId = await chrome.tabCapture.getMediaStreamId({ targetTabId: p.tabId });
    await hideHint(p.tabId);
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
    pending = null;
    active = {
      requestId: p.requestId,
      tabId: p.tabId,
      windowId: p.windowId,
      title: p.title,
      url: p.url,
      favIconUrl: p.favIconUrl,
      audioOnly: p.audioOnly,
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
      send({ type: 'status', requestId: p.requestId, state: 'confirm', needsIconClick: true });
      return { ok: false, needsIconClick: true, error: message };
    }
    pending = null;
    hideHint(p.tabId);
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
  active = null;
  updateBadge();
  chrome.runtime.sendMessage({ target: 'offscreen', type: 'abort' }).catch(() => {});
  closeOffscreen();
}

function cancelPending() {
  if (!pending) return;
  hideHint(pending.tabId);
  send({ type: 'status', requestId: pending.requestId, state: 'cancelled' });
  pending = null;
  updateBadge();
}

async function showHint(tabId) {
  try {
    const [settings, cmds] = await Promise.all([
      chrome.action.getUserSettings?.().catch(() => ({ isOnToolbar: true })),
      chrome.commands.getAll?.().catch(() => []),
    ]);
    const isOnToolbar = settings?.isOnToolbar ?? true;
    const shortcut = cmds?.find((c) => c.name === '_execute_action')?.shortcut || '';
    await chrome.scripting.executeScript({ target: { tabId }, files: ['hint.js'] });
    await chrome.tabs.sendMessage(tabId, { target: 'hint', cmd: 'show', isOnToolbar, shortcut });
  } catch {
    // Halaman chrome:// atau Web Store tidak mengizinkan injeksi script; abaikan.
  }
}

async function hideHint(tabId) {
  if (typeof tabId !== 'number') return;
  await chrome.tabs.sendMessage(tabId, { target: 'hint', cmd: 'hide' }).catch(() => {});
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
      // Selalu teruskan ke Memoir, supaya notch pasti kembali normal walau state di sini hilang.
      send({ type: 'done', requestId: msg.requestId, mime: msg.mime, error: msg.error });
      if (active?.requestId === msg.requestId) {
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

let blinkTimer = null;

function updateBadge() {
  saveState();
  let text = ' ';
  let color = '#1e8e3e'; // hijau: terhubung ke Memoir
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
    text = '?';
    color = '#f29900';
    title = t('Memoir: klik di sini untuk mulai merekam tab ini', 'Memoir: click here to start recording this tab');
  } else if (!port || !appConnected) {
    text = '!';
    color = '#5f6368';
    title = t('Memoir: aplikasi Memoir belum terhubung', 'Memoir: Memoir app not connected');
  }
  chrome.action.setBadgeText({ text });
  chrome.action.setBadgeBackgroundColor({ color });
  chrome.action.setTitle({ title });

  // Saat menunggu konfirmasi, badge berkedip supaya mudah ditemukan.
  if (pending && !blinkTimer) {
    let on = true;
    blinkTimer = setInterval(() => {
      on = !on;
      chrome.action.setBadgeBackgroundColor({ color: on ? '#f29900' : '#fbbc04' });
      chrome.action.setBadgeText({ text: on ? '?' : '!' });
    }, 600);
  } else if (!pending && blinkTimer) {
    clearInterval(blinkTimer);
    blinkTimer = null;
  }
}

// ---------- Startup ----------

// Pulihkan state bila service worker baru bangun.
chrome.storage.session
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
