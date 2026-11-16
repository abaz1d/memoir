// Popup Memoir: status sambungan, konfirmasi rekam tab yang diminta dari notch, dan tombol berhenti.

const app = document.getElementById('app');
const ask = (type) => chrome.runtime.sendMessage({ target: 'background', type });
const close = () => window.close();

let timer = null;

// ---------- Helper DOM (pakai textContent, jangan innerHTML: judul tab bisa berisi apa saja) ----------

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

function view({ status, title, note, body = [], actions = [] }) {
  clearInterval(timer);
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

  if (st?.active) {
    const timerPill = pill('rec timer', 'Merekam 00:00');
    const tick = () => {
      const s = Math.max(0, Math.floor((Date.now() - st.active.startedAt) / 1000));
      const mm = String(Math.floor(s / 60)).padStart(2, '0');
      const ss = String(s % 60).padStart(2, '0');
      timerPill.lastChild.textContent = `Merekam ${mm}:${ss}`;
    };
    view({
      status: timerPill,
      title: 'Sedang merekam tab ini',
      body: [tabCard(st.active, st.active.audioOnly ? 'Suara saja' : 'Video + suara')],
      actions: [
        {
          label: 'Berhenti & simpan',
          kind: 'primary',
          run: async (b) => {
            busy(b, 'Menyimpan…');
            await ask('stop');
            close();
          },
        },
      ],
    });
    tick();
    timer = setInterval(tick, 1000);
    return;
  }

  if (st?.pending) {
    return view({
      status: pill('wait', 'Menunggu Anda'),
      title: 'Rekam tab ini?',
      note: 'Diminta dari notch Memoir.',
      body: [tabCard(st.pending, st.pending.audioOnly ? 'Suara saja' : 'Video + suara')],
      actions: [
        {
          label: 'Batal',
          run: async () => {
            await ask('cancel');
            close();
          },
        },
        { label: 'Rekam', kind: 'primary', run: confirm },
      ],
    });
  }

  if (!st?.connected) return disconnectedView(st);

  view({
    status: pill('ok', 'Terhubung'),
    title: 'Siap merekam',
    note: 'Pilih tab yang mau direkam dari notch Memoir di MacBook Anda. Setelah itu klik ikon ini, lalu Rekam.',
  });
}

function disconnectedView(st, error = st?.error) {
  view({
    status: pill('', 'Belum terhubung'),
    title: 'Memoir belum terhubung',
    note: 'Pastikan aplikasi Memoir sedang berjalan di Mac ini, lalu klik Hubungkan.',
    body: error ? [el('div', 'error', explain(error, st?.id))] : [],
    actions: [{ label: 'Hubungkan', kind: 'blue', run: connect }],
  });
}

async function connect(button) {
  busy(button, 'Menghubungkan…');
  const res = await ask('reconnect');
  if (res?.connected) return render();
  disconnectedView(await ask('popupState'), res?.error);
}

async function confirm(button) {
  busy(button, 'Memulai…');
  const res = await ask('confirm');
  if (res?.ok) return close();

  if (res?.needsIconClick) {
    return view({
      status: pill('wait', 'Menunggu Anda'),
      title: 'Klik ikon Memoir sekali lagi',
      note: 'Chrome hanya mengizinkan rekam tab dari klik Anda pada ikon Memoir di toolbar. Tutup jendela ini, klik ikonnya, lalu Rekam.',
      actions: [{ label: 'Oke', kind: 'blue', run: close }],
    });
  }

  view({
    status: pill('', 'Gagal'),
    title: 'Gagal merekam',
    body: [el('div', 'error', res?.error || 'Terjadi kesalahan.')],
    actions: [{ label: 'Tutup', run: close }],
  });
}

/** Pesan error Chrome -> penjelasan yang bisa ditindaklanjuti. */
function explain(error, id) {
  if (/not found/i.test(error)) {
    return 'Memoir belum terdaftar di Chrome. Jalankan Memoir (./build.sh run), lalu klik Hubungkan lagi.';
  }
  if (/forbidden/i.test(error)) {
    return `ID ekstensi ini (${id}) tidak diizinkan Memoir. Pasang ulang dari folder ChromeExtension; ID harus neplfdlhkfgdbfpplbainciicpfecejh.`;
  }
  if (/exited|communicating/i.test(error)) {
    return `Penghubung Memoir gagal berjalan (${error}). Buka Memoir, lalu di notch klik Hubungkan pada halaman Google Chrome.`;
  }
  return error;
}

render();
