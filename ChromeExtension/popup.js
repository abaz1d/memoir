// Popup Memoir: status sambungan, konfirmasi rekam tab yang diminta dari notch, dan tombol berhenti.

const app = document.getElementById('app');
const ask = (type) => chrome.runtime.sendMessage({ target: 'background', type });
const close = () => window.close();
const IS_ID = /^id\b/i.test(chrome.i18n?.getUILanguage?.() || navigator.language || '');
const t = (id, en) => (IS_ID ? id : en);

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
    const recWord = t('Merekam', 'Recording');
    const timerPill = pill('rec timer', `${recWord} 00:00`);
    const tick = () => {
      const s = Math.max(0, Math.floor((Date.now() - st.active.startedAt) / 1000));
      const mm = String(Math.floor(s / 60)).padStart(2, '0');
      const ss = String(s % 60).padStart(2, '0');
      timerPill.lastChild.textContent = `${recWord} ${mm}:${ss}`;
    };
    view({
      status: timerPill,
      title: t('Sedang merekam tab ini', 'Recording this tab'),
      body: [tabCard(st.active, st.active.audioOnly ? t('Suara saja', 'Audio only') : t('Video + suara', 'Video + audio'))],
      actions: [
        {
          label: t('Berhenti & simpan', 'Stop & save'),
          kind: 'primary',
          run: async (b) => {
            busy(b, t('Menyimpan…', 'Saving…'));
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
