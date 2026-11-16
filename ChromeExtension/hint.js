// Banner petunjuk sementara di pojok kanan atas tab saat Memoir menunggu konfirmasi di Chrome.
// Dihapus sebelum rekaman dimulai sehingga tidak pernah ikut terekam.

(() => {
  if (window.__memoirHintLoaded) return;
  window.__memoirHintLoaded = true;

  const IS_ID = /^id\b/i.test(navigator.language || '');
  const t = (id, en) => (IS_ID ? id : en);

  let host = null;

  function hide() {
    host?.remove();
    host = null;
  }

  function show({ isOnToolbar, shortcut }) {
    hide();
    host = document.createElement('div');
    host.id = 'memoir-hint-host';
    Object.assign(host.style, {
      position: 'fixed',
      top: '12px',
      right: '16px',
      zIndex: '2147483647',
      margin: '0',
      padding: '0',
    });

    const shadow = host.attachShadow({ mode: 'open' });
    const style = document.createElement('style');
    style.textContent = `
      .card {
        width: 288px;
        padding: 12px 13px;
        border-radius: 12px;
        background: rgba(18, 18, 20, 0.96);
        border: 1px solid rgba(255, 255, 255, 0.14);
        box-shadow: 0 12px 32px rgba(0, 0, 0, 0.45);
        color: #f5f5f7;
        font: 12.5px/1.45 -apple-system, BlinkMacSystemFont, 'SF Pro Text', sans-serif;
        -webkit-font-smoothing: antialiased;
        backdrop-filter: blur(12px);
        animation: memoirIn 0.16s ease-out;
      }
      @keyframes memoirIn {
        from { opacity: 0; transform: translateY(-6px); }
      }
      .top {
        display: flex;
        align-items: center;
        gap: 7px;
        margin-bottom: 6px;
      }
      .dot {
        width: 8px;
        height: 8px;
        border-radius: 50%;
        background: #ff9f0a;
        flex: none;
        animation: memoirPulse 1.1s ease-in-out infinite;
      }
      @keyframes memoirPulse {
        50% { opacity: 0.35; }
      }
      .brand {
        font-weight: 600;
        font-size: 13px;
      }
      .kbd {
        margin-left: auto;
        padding: 2px 6px;
        border-radius: 6px;
        font-size: 11px;
        font-weight: 600;
        background: rgba(255, 255, 255, 0.1);
        color: rgba(255, 255, 255, 0.85);
      }
      .title {
        font-weight: 600;
        margin-bottom: 2px;
      }
      .sub {
        color: rgba(255, 255, 255, 0.68);
        font-size: 12px;
      }
      .actions {
        display: flex;
        align-items: center;
        justify-content: space-between;
        gap: 8px;
        margin-top: 10px;
      }
      .tip {
        font-size: 11px;
        color: rgba(255, 255, 255, 0.5);
      }
      button {
        border: 0;
        height: 26px;
        padding: 0 11px;
        border-radius: 7px;
        background: rgba(255, 255, 255, 0.12);
        color: #fff;
        font: inherit;
        font-size: 11.5px;
        font-weight: 600;
        cursor: pointer;
      }
      button:hover {
        background: rgba(255, 255, 255, 0.2);
      }
    `;

    const card = document.createElement('div');
    card.className = 'card';

    const top = document.createElement('div');
    top.className = 'top';
    const dot = document.createElement('span');
    dot.className = 'dot';
    const brand = document.createElement('span');
    brand.className = 'brand';
    brand.textContent = 'Memoir';
    top.append(dot, brand);
    if (shortcut) {
      const kbd = document.createElement('span');
      kbd.className = 'kbd';
      kbd.textContent = shortcut;
      top.append(kbd);
    }

    const title = document.createElement('div');
    title.className = 'title';
    title.textContent = isOnToolbar
      ? t('Klik ikon Memoir di toolbar atas', 'Click the Memoir icon in the toolbar')
      : t('Klik ikon puzzle (🧩) di kanan atas', 'Click the puzzle icon (🧩) at top-right');

    const sub = document.createElement('div');
    sub.className = 'sub';
    sub.textContent = isOnToolbar
      ? t('Lalu tekan Rekam untuk mulai merekam tab ini.', 'Then press Record to start capturing this tab.')
      : t('Pilih Memoir → tekan Rekam (disarankan pin ikonnya).', 'Choose Memoir → press Record (pinning the icon helps).');

    const actions = document.createElement('div');
    actions.className = 'actions';
    const tip = document.createElement('span');
    tip.className = 'tip';
    tip.textContent = shortcut
      ? t(`Atau tekan ${shortcut}`, `Or press ${shortcut}`)
      : '';
    const cancel = document.createElement('button');
    cancel.textContent = t('Batal', 'Cancel');
    cancel.addEventListener('click', () => {
      hide();
      chrome.runtime.sendMessage({ target: 'background', type: 'cancel' }).catch(() => {});
    });
    actions.append(tip, cancel);

    card.append(top, title, sub, actions);
    shadow.append(style, card);
    document.documentElement.append(host);
  }

  chrome.runtime.onMessage.addListener((msg) => {
    if (msg?.target !== 'hint') return;
    if (msg.cmd === 'show') show(msg);
    else if (msg.cmd === 'hide') hide();
  });
})();
