// Offscreen document: tempat MediaRecorder berjalan (service worker tidak punya akses media).
// Rekaman dipotong per detik dan tiap potongan langsung dikirim ke Memoir lewat background,
// jadi tidak menumpuk di memori. Untuk rekaman video, gambar kecil (PiP) ikut dikirim berkala.

// MP4 (H.264 + AAC) dicoba dulu supaya Memoir bisa menggabungkannya dengan mic.
const VIDEO_MIMES = [
  'video/mp4;codecs=avc1.640028,mp4a.40.2',
  'video/mp4;codecs=avc1,mp4a.40.2',
  'video/webm;codecs=vp9,opus',
  'video/webm;codecs=vp8,opus',
  'video/webm',
];
const AUDIO_MIMES = ['audio/mp4;codecs=mp4a.40.2', 'audio/mp4', 'audio/webm;codecs=opus', 'audio/webm'];

// Preview untuk PiP di notch. Terbuka: seukuran lebar panel (~514pt), ~10 fps.
// Tertutup: gambarnya hanya selebar 36pt, jadi cukup kecil dan jarang.
const PREVIEW_OPEN = { width: 480, interval: 100 };
const PREVIEW_CLOSED = { width: 144, interval: 400 };
const PREVIEW_QUALITY = 0.62;
const LEVEL_INTERVAL_MS = 120;

/** Resolusi rekaman (tinggi maksimum) -> lebar maksimum & bitrate. */
const RESOLUTIONS = {
  2160: { width: 3840, bitrate: 8_000_000 },
  1080: { width: 1920, bitrate: 4_000_000 },
  720: { width: 1280, bitrate: 2_500_000 },
};

let recorder = null;
let stream = null;
let audioCtx = null;
let previewTimer = null;
let previewVideo = null;
let previewSize = PREVIEW_OPEN; // aplikasi versi lama tidak mengirim previewDetail: tetap seperti semula
let drawPreview = null;         // menggambar & mengirim satu gambar, dipakai lagi saat notch dibuka
let levelTimer = null;
let levelTick = null; // fungsi pengukur level, dipakai lagi saat lanjut dari jeda
let armed = null;     // { requestId, audioOnly, source, mime } saat menunggu countdown di notch
let stopRequested = false;
let stopError = null;

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (msg?.target !== 'offscreen') return;
  if (msg.type === 'start') {
    start(msg.streamId, msg.requestId, !!msg.audioOnly, msg.maxHeight, !!msg.deferStart).then(
      (mime) => sendResponse({ ok: true, mime }),
      (e) => sendResponse({ ok: false, error: e?.message || String(e) }),
    );
    return true; // jawaban async
  }
  if (msg.type === 'begin') {
    try {
      const mime = begin(msg.requestId);
      sendResponse({ ok: true, mime });
    } catch (e) {
      sendResponse({ ok: false, error: e?.message || String(e) });
    }
    return;
  }
  if (msg.type === 'abort') abort();
  if (msg.type === 'stop') {
    stopRequested = true;
    stop();
  }
  if (msg.type === 'previewDetail') setPreviewOpen(!!msg.open);
  // Jeda dari notch Memoir: bagian yang dijeda tidak masuk ke rekaman.
  // Saat dijeda, level suara tidak dikirim (gelombang di notch juga diam).
  if (msg.type === 'pause' && recorder?.state === 'recording') {
    recorder.pause();
    stopLevelLoop();
  }
  if (msg.type === 'resume' && recorder?.state === 'paused') {
    recorder.resume();
    startLevelLoop();
  }
});

async function start(streamId, requestId, audioOnly, maxHeight, deferStart) {
  if (recorder) throw new Error(/^id\b/i.test(navigator.language || '') ? 'Masih ada rekaman yang berjalan.' : 'A recording is already in progress.');

  const constraints = {
    audio: { mandatory: { chromeMediaSource: 'tab', chromeMediaSourceId: streamId } },
  };
  const height = RESOLUTIONS[maxHeight] ? maxHeight : 1080;
  const res = RESOLUTIONS[height];
  if (!audioOnly) {
    constraints.video = {
      mandatory: {
        chromeMediaSource: 'tab',
        chromeMediaSourceId: streamId,
        maxWidth: res.width,
        maxHeight: height,
        maxFrameRate: 30,
      },
    };
  }
  stream = await navigator.mediaDevices.getUserMedia(constraints);

  // Chrome membisukan tab yang sedang direkam. Putar ulang audionya supaya meeting tetap terdengar.
  audioCtx = new AudioContext();
  const source = audioCtx.createMediaStreamSource(stream);
  source.connect(audioCtx.destination);

  const mimeType = (audioOnly ? AUDIO_MIMES : VIDEO_MIMES).find((t) => MediaRecorder.isTypeSupported(t));
  const rec = new MediaRecorder(stream, {
    mimeType,
    videoBitsPerSecond: audioOnly ? undefined : res.bitrate,
    audioBitsPerSecond: 128_000,
  });
  const mime = rec.mimeType || mimeType || (audioOnly ? 'audio/webm' : 'video/webm');

  // Kirim potongan berurutan.
  let seq = 0;
  let chain = Promise.resolve();
  rec.ondataavailable = (e) => {
    if (!e.data || e.data.size === 0) return;
    const n = seq++;
    const blob = e.data;
    chain = chain
      .then(async () => {
        const data = await toBase64(blob);
        await chrome.runtime.sendMessage({ target: 'background', type: 'chunk', requestId, seq: n, data });
      })
      .catch((err) => console.error('[Memoir] chunk', err));
  };
  recorder = rec;
  stopRequested = false;
  stopError = null;
  previewSize = PREVIEW_OPEN;
  rec.onerror = (e) => {
    stopError = e?.error?.message || 'MediaRecorder error';
    console.error('[Memoir] MediaRecorder error:', stopError);
  };
  rec.onstop = () => {
    const err = stopError;
    cleanup();
    chain = chain
      .then(() => chrome.runtime.sendMessage({ target: 'background', type: 'done', requestId, mime, error: err || undefined }))
      .catch((err) => console.error('[Memoir] done', err));
  };

  // Tab ditutup / di-discard -> stream berakhir -> rekaman disimpan (atau dibatalkan bila masih hitung mundur).
  stream.getTracks().forEach((t) => t.addEventListener('ended', () => {
    if (recorder && recorder.state !== 'inactive') {
      if (!stopRequested && !stopError) {
        stopError = /^id\b/i.test(navigator.language || '')
          ? 'Tab ditutup, di-discard, atau dihentikan browser.'
          : 'Tab was closed, discarded, or stopped by the browser.';
      }
      stop();
    } else if (armed?.requestId === requestId) {
      abort();
      chrome.runtime.sendMessage({ target: 'background', type: 'aborted', requestId }).catch(() => {});
    }
  }));

  if (deferStart) {
    armed = { requestId, audioOnly, source, mime };
    return mime;
  }

  startLevel(source, requestId);
  rec.start(1000);
  if (!audioOnly) startPreview(requestId);
  return mime;
}

function begin(requestId) {
  if (!recorder || !armed || armed.requestId !== requestId || recorder.state !== 'inactive') {
    throw new Error(/^id\b/i.test(navigator.language || '') ? 'Sesi rekaman belum siap.' : 'Recording session is not ready.');
  }
  const { audioOnly, source, mime } = armed;
  armed = null;
  startLevel(source, requestId);
  recorder.start(1000);
  if (!audioOnly) startPreview(requestId);
  return mime;
}

function abort() {
  armed = null;
  if (recorder) {
    recorder.ondataavailable = null;
    recorder.onstop = null;
    if (recorder.state !== 'inactive') recorder.stop();
  }
  cleanup();
}

/** Level suara tab (0...1, skala dB) untuk gelombang di notch Memoir. */
function startLevel(source, requestId) {
  const analyser = audioCtx.createAnalyser();
  analyser.fftSize = 1024;
  source.connect(analyser);
  const buffer = new Float32Array(analyser.fftSize);
  levelTick = () => {
    analyser.getFloatTimeDomainData(buffer);
    let sum = 0;
    for (const v of buffer) sum += v * v;
    const rms = Math.sqrt(sum / buffer.length);
    const db = rms > 0 ? 20 * Math.log10(rms) : -100;
    const value = Math.min(Math.max((db + 50) / 50, 0), 1);
    chrome.runtime.sendMessage({ target: 'background', type: 'level', requestId, value }).catch(() => {});
  };
  startLevelLoop();
}

function startLevelLoop() {
  if (levelTimer || !levelTick) return;
  levelTimer = setInterval(levelTick, LEVEL_INTERVAL_MS);
}

function stopLevelLoop() {
  clearInterval(levelTimer);
  levelTimer = null;
}

/** Gambar kecil tab untuk PiP di notch Memoir. */
function startPreview(requestId) {
  previewVideo = document.createElement('video');
  previewVideo.muted = true;
  previewVideo.srcObject = new MediaStream(stream.getVideoTracks());
  previewVideo.play().catch(() => {});
  const canvas = document.createElement('canvas');
  const ctx = canvas.getContext('2d');

  drawPreview = () => {
    const v = previewVideo;
    if (!v || !v.videoWidth) return;
    const w = previewSize.width;
    const h = Math.round((w * v.videoHeight) / v.videoWidth);
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
    }
    ctx.drawImage(v, 0, 0, w, h);
    const url = canvas.toDataURL('image/jpeg', PREVIEW_QUALITY);
    chrome.runtime
      .sendMessage({ target: 'background', type: 'preview', requestId, data: url.slice(url.lastIndexOf(',') + 1) })
      .catch(() => {});
  };
  startPreviewLoop();
}

function startPreviewLoop() {
  clearInterval(previewTimer);
  previewTimer = setInterval(() => {
    if (recorder?.state !== 'paused') drawPreview?.();
  }, previewSize.interval);
}

/** Notch dibuka atau ditutup. Saat dibuka, gambar tajam langsung dikirim (juga ketika rekaman dijeda). */
function setPreviewOpen(open) {
  const next = open ? PREVIEW_OPEN : PREVIEW_CLOSED;
  if (previewSize === next) return;
  previewSize = next;
  if (!drawPreview) return;
  startPreviewLoop();
  if (open) drawPreview();
}

function stop() {
  if (recorder && recorder.state !== 'inactive') recorder.stop();
}

function cleanup() {
  stopLevelLoop();
  levelTick = null;
  clearInterval(previewTimer);
  previewTimer = null;
  drawPreview = null;
  if (previewVideo) previewVideo.srcObject = null;
  previewVideo = null;
  stream?.getTracks().forEach((t) => t.stop());
  audioCtx?.close();
  stream = null;
  audioCtx = null;
  recorder = null;
}

function toBase64(blob) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => {
      // Ambil setelah koma TERAKHIR: tipe MIME bisa mengandung koma
      // ("video/mp4;codecs=avc1.640028,mp4a.40.2"), sedangkan base64 tidak pernah berisi koma.
      const url = String(reader.result);
      resolve(url.slice(url.lastIndexOf(',') + 1));
    };
    reader.onerror = () => reject(reader.error);
    reader.readAsDataURL(blob);
  });
}
