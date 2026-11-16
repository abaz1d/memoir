// Content script corat-coret di dalam tab Chrome yang sedang direkam Memoir.
// Kanvas menempel di DOM tab agar otomatis ikut terekam oleh chrome.tabCapture,
// sementara toolbar kendalinya tetap berada di aplikasi Memoir (tidak ikut masuk video).

(() => {
  if (window.__memoirAnnotateLoaded) return;
  window.__memoirAnnotateLoaded = true;

  const state = {
    active: false,
    tool: 'pen',
    color: '#ea4335',
    requestId: null,
    strokes: [],
    draft: null,
    drawing: false,
    pointerId: null,
  };

  let host = null;
  let canvas = null;
  let ctx = null;

  function ensureCanvas() {
    if (host && document.documentElement.contains(host)) return;
    host = document.createElement('div');
    host.id = 'memoir-annotate-host';
    Object.assign(host.style, {
      position: 'fixed',
      inset: '0',
      width: '100vw',
      height: '100vh',
      zIndex: '2147483647',
      pointerEvents: 'none',
      margin: '0',
      padding: '0',
      background: 'transparent',
    });

    const shadow = host.attachShadow({ mode: 'open' });
    canvas = document.createElement('canvas');
    Object.assign(canvas.style, {
      display: 'block',
      width: '100%',
      height: '100%',
      touchAction: 'none',
    });
    shadow.appendChild(canvas);
    ctx = canvas.getContext('2d');

    canvas.addEventListener('pointerdown', onDown);
    canvas.addEventListener('pointermove', onMove);
    canvas.addEventListener('pointerup', onUp);
    canvas.addEventListener('pointercancel', onUp);

    document.documentElement.appendChild(host);
    resizeCanvas();
  }

  function resizeCanvas() {
    if (!canvas || !ctx) return;
    const dpr = window.devicePixelRatio || 1;
    const w = Math.max(window.innerWidth, 1);
    const h = Math.max(window.innerHeight, 1);
    canvas.width = Math.round(w * dpr);
    canvas.height = Math.round(h * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    redraw();
  }

  function syncPointerPolicy() {
    if (!host) return;
    const drawMode = state.active && state.tool !== 'pointer';
    host.style.pointerEvents = drawMode ? 'auto' : 'none';
    host.style.cursor = drawMode ? 'crosshair' : 'default';
  }

  function normPoint(e) {
    const w = Math.max(window.innerWidth, 1);
    const h = Math.max(window.innerHeight, 1);
    return { x: e.clientX / w, y: e.clientY / h };
  }

  function pxPoint(pt) {
    return { x: pt.x * window.innerWidth, y: pt.y * window.innerHeight };
  }

  function onDown(e) {
    if (!state.active || state.tool === 'pointer' || e.button !== 0) return;
    e.preventDefault();
    e.stopPropagation();
    state.drawing = true;
    state.pointerId = e.pointerId;
    try {
      canvas.setPointerCapture(e.pointerId);
    } catch {}
    state.draft = {
      tool: state.tool,
      color: state.color,
      lineWidth: 4,
      points: [normPoint(e)],
    };
    redraw();
  }

  function onMove(e) {
    if (!state.drawing || !state.draft || e.pointerId !== state.pointerId) return;
    e.preventDefault();
    const pt = normPoint(e);
    const pts = state.draft.points;
    if (state.draft.tool === 'pen') {
      const last = pts[pts.length - 1];
      const dx = (pt.x - last.x) * window.innerWidth;
      const dy = (pt.y - last.y) * window.innerHeight;
      if (Math.hypot(dx, dy) < 1.5) return;
      pts.push(pt);
    } else {
      if (pts.length >= 2) pts[1] = pt;
      else pts.push(pt);
    }
    redraw();
  }

  function onUp(e) {
    if (!state.drawing || e.pointerId !== state.pointerId) return;
    state.drawing = false;
    state.pointerId = null;
    if (state.draft) {
      state.strokes.push(state.draft);
      state.draft = null;
      redraw();
      reportCount();
    }
  }

  function onKeyDown(e) {
    if (!state.active || state.tool === 'pointer') return;
    if (e.key === 'Escape') {
      state.tool = 'pointer';
      state.draft = null;
      state.drawing = false;
      syncPointerPolicy();
      redraw();
      chrome.runtime.sendMessage({ target: 'background', type: 'annotateEscape', requestId: state.requestId }).catch(() => {});
      return;
    }
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z' && state.strokes.length > 0) {
      e.preventDefault();
      state.strokes.pop();
      redraw();
      reportCount();
    }
  }

  function drawStroke(stroke) {
    if (!ctx || !stroke.points.length) return;
    ctx.save();
    ctx.strokeStyle = stroke.color;
    ctx.fillStyle = stroke.color;
    ctx.lineWidth = stroke.lineWidth || 4;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';

    const pts = stroke.points.map(pxPoint);
    if (stroke.tool === 'pen') {
      if (pts.length === 1) {
        ctx.beginPath();
        ctx.arc(pts[0].x, pts[0].y, (stroke.lineWidth || 4) * 0.55, 0, Math.PI * 2);
        ctx.fill();
      } else {
        ctx.beginPath();
        ctx.moveTo(pts[0].x, pts[0].y);
        if (pts.length === 2) {
          ctx.lineTo(pts[1].x, pts[1].y);
        } else {
          for (let i = 1; i < pts.length - 1; i++) {
            const mx = (pts[i].x + pts[i + 1].x) * 0.5;
            const my = (pts[i].y + pts[i + 1].y) * 0.5;
            ctx.quadraticCurveTo(pts[i].x, pts[i].y, mx, my);
          }
          const last = pts[pts.length - 1];
          ctx.lineTo(last.x, last.y);
        }
        ctx.stroke();
      }
    } else if (stroke.tool === 'rect' && pts.length >= 2) {
      const a = pts[0];
      const b = pts[pts.length - 1];
      const x = Math.min(a.x, b.x);
      const y = Math.min(a.y, b.y);
      const w = Math.abs(b.x - a.x);
      const h = Math.abs(b.y - a.y);
      if (w > 1 && h > 1) {
        const r = Math.min(4, Math.min(w, h) * 0.25);
        ctx.beginPath();
        ctx.roundRect(x, y, w, h, r);
        ctx.stroke();
      }
    } else if (stroke.tool === 'arrow' && pts.length >= 2) {
      const a = pts[0];
      const b = pts[pts.length - 1];
      const len = Math.hypot(b.x - a.x, b.y - a.y);
      if (len >= 2) {
        const head = Math.min(Math.max(len * 0.28, 12), 24);
        const angle = Math.atan2(b.y - a.y, b.x - a.x);
        const spread = Math.PI / 6.5;
        ctx.beginPath();
        ctx.moveTo(a.x, a.y);
        ctx.lineTo(b.x, b.y);
        ctx.moveTo(b.x - head * Math.cos(angle - spread), b.y - head * Math.sin(angle - spread));
        ctx.lineTo(b.x, b.y);
        ctx.lineTo(b.x - head * Math.cos(angle + spread), b.y - head * Math.sin(angle + spread));
        ctx.stroke();
      }
    }
    ctx.restore();
  }

  function redraw() {
    if (!ctx || !canvas) return;
    ctx.clearRect(0, 0, window.innerWidth, window.innerHeight);
    for (const stroke of state.strokes) drawStroke(stroke);
    if (state.draft) drawStroke(state.draft);
  }

  function reportCount() {
    chrome.runtime
      .sendMessage({ target: 'background', type: 'annotateCount', requestId: state.requestId, count: state.strokes.length })
      .catch(() => {});
  }

  function destroy() {
    state.active = false;
    state.strokes = [];
    state.draft = null;
    state.drawing = false;
    window.removeEventListener('resize', resizeCanvas);
    window.removeEventListener('keydown', onKeyDown, true);
    if (host) host.remove();
    host = null;
    canvas = null;
    ctx = null;
    window.__memoirAnnotateLoaded = false;
  }

  window.addEventListener('resize', resizeCanvas);
  window.addEventListener('keydown', onKeyDown, true);

  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (msg?.target !== 'annotate') return;
    switch (msg.cmd) {
      case 'state':
        if (msg.requestId) state.requestId = msg.requestId;
        state.active = !!msg.active;
        if (msg.tool) state.tool = msg.tool;
        if (msg.color) state.color = msg.color;
        if (state.active) {
          ensureCanvas();
          syncPointerPolicy();
          redraw();
        } else {
          syncPointerPolicy();
        }
        sendResponse({ ok: true, count: state.strokes.length });
        return;
      case 'undo':
        if (state.strokes.length > 0) {
          state.strokes.pop();
          redraw();
        }
        reportCount();
        sendResponse({ ok: true, count: state.strokes.length });
        return;
      case 'clear':
        state.strokes = [];
        state.draft = null;
        redraw();
        reportCount();
        sendResponse({ ok: true, count: 0 });
        return;
      case 'destroy':
        destroy();
        sendResponse({ ok: true });
        return;
    }
  });
})();
