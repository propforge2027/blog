(function () {
  const { api, store } = window.community;
  const t = key => window.t('c.' + key);
  function el(tag, cls, value = '') {
    const node = document.createElement(tag);
    node.className = cls;
    node.textContent = value;
    return node;
  }

  function siteIcons(item) {
    if (item.is_author) {
      const icon = document.querySelector('link[rel~="icon"][sizes="32x32"]');
      return [icon?.href || '/favicon.ico'];
    }
    if (!item.website || !URL.canParse(item.website)) return [];
    const site = new URL(item.website);
    // 只使用域名，避免把个人路径、参数或凭据带进图标请求。
    if (!['http:', 'https:'].includes(site.protocol) || site.port || site.username || site.password ||
        !/^[a-z0-9.-]+\.(?:[a-z]{2,}|xn--[a-z0-9-]+)$/i.test(site.hostname) ||
        /\.(localhost|local|internal|lan|home|localdomain)$/i.test(site.hostname)) return [];
    const origin = 'https://' + site.hostname;
    return [origin + '/favicon.ico', origin + '/favicon.png'];
  }

  function avatar(item) {
    const initial = Array.from(item.nickname)[0];
    const frame = el('div', 'portrait', initial.toUpperCase());
    frame.style.setProperty('--hue', initial.codePointAt(0) % 360);
    const icons = siteIcons(item);
    if (!icons.length) return frame;
    const photo = new Image(40, 40);
    photo.referrerPolicy = 'no-referrer';
    photo.loading = 'lazy';
    photo.alt = '';
    function nextIcon() {
      if (icons.length) photo.src = icons.shift();
      else photo.remove();
    }
    photo.onerror = nextIcon;
    photo.onload = () => {
      // 极小的占位图即使返回 200，也不应盖住昵称首字。
      if (Math.min(photo.naturalWidth, photo.naturalHeight) < 8) return nextIcon();
      frame.firstChild.remove();
      photo.classList.add('loaded');
    };
    nextIcon();
    frame.append(photo);
    return frame;
  }

  // 接口按主楼分组、楼内按发表顺序返回。把每条二层回复及其后续对话排在一起。
  function threadOrder(items) {
    const groups = [];
    const branches = new Map();
    for (const item of items) {
      const branch = branches.get(item.parent_id) || [];
      if (!branch.length) groups.push(branch);
      branch.push(item);
      if (item.parent_id) branches.set(item.id, branch);
    }
    return groups.flat();
  }

  function render(item, reply) {
    const row = el('div', item.parent_id ? 'message nested' : 'message');
    if (item.parent_id && item.parent_id !== item.root_id) row.classList.add('deep');
    row.id = 'message-' + item.id;
    row.append(avatar(item), messageMain(item, reply));
    return row;
  }

  function messageMain(item, reply) {
    const main = el('div', 'message-main');
    const top = el('div', 'byline');
    const name = el(item.website ? 'a' : 'span', 'writer', item.nickname);
    if (item.website) {
      name.href = item.website;
      name.rel = 'ugc nofollow noopener noreferrer';
      name.target = '_blank';
    }
    top.append(name);
    if (item.is_author) top.append(el('span', 'writer-badge', t('author')));
    else top.append(el('span', 'level', 'Lv.' + Math.floor(Math.sqrt(item.level))));
    const time = el('time', '', new Date(item.created_at * 1000).toLocaleString(document.documentElement.lang,
      { dateStyle: 'medium', timeStyle: 'short' }));
    top.append(time);
    const body = el('div', 'message-body');
    if (item.reply_to) body.append(el('span', 'to-name', '@' + item.reply_to + ' '));
    for (const part of item.body.split(/(https?:\/\/[^\s<>"'，。！？]+)/ig)) {
      if (/^https?:\/\//i.test(part) && URL.canParse(part)) {
        const link = el('a', '', part);
        link.href = part;
        link.target = '_blank';
        link.rel = 'nofollow ugc noopener noreferrer';
        body.append(link);
      } else body.append(part);
    }
    const bottom = el('div', 'message-foot');
    const country = /^[A-Z]{2}$/.test(item.country) ?
      new Intl.DisplayNames([document.documentElement.lang], { type: 'region' }).of(item.country) : '';
    const place = [country, item.city].filter(Boolean).join(' ');
    const context = [place, item.browser, item.os].filter(Boolean).join(' · ');
    if (context) bottom.append(el('span', 'message-context', context));
    const actions = el('div', 'message-tools');
    if (item.floor) actions.append(el('span', 'floor', t('floor').replace('{n}', item.floor)));
    const action = el('button', '', t('reply'));
    action.type = 'button';
    action.onclick = () => reply(item, action.closest('.message'));
    actions.append(action);
    bottom.append(actions);
    main.append(top, body, bottom);
    return main;
  }

  let turnstileReady;
  function challenge() {
    if (window.turnstile?.render) return Promise.resolve(window.turnstile);
    if (!turnstileReady) turnstileReady = new Promise((resolve, reject) => {
      const script = document.createElement('script');
      // 动态加载时用 Turnstile 的 onload 回调；ready() 会拒绝异步脚本。
      const timer = setTimeout(failed, 10000);
      function failed() {
        clearTimeout(timer);
        script.remove();
        turnstileReady = null;
        reject(new Error('Turnstile script unavailable'));
      }
      window.isleTurnstileLoaded = () => {
        clearTimeout(timer);
        script.onerror = null;
        resolve(window.turnstile);
      };
      script.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit&onload=isleTurnstileLoaded';
      script.onerror = failed;
      document.head.append(script);
    });
    return turnstileReady;
  }

  let cleanup;
  function init() {
    cleanup?.();
    const section = document.querySelector('[data-thread]');
    if (!section || document.documentElement.hasAttribute('data-turbo-preview')) return;
    const page = section.dataset.thread || document.querySelector('meta[name="page-key"]').content;
    const find = selector => section.querySelector(selector);
    const form = find('form');
    const fields = form.elements;

    const list = find('[data-list]');
    const status = find('[data-status]');
    const feedback = find('[data-feedback]');
    const more = find('[data-more]');
    const send = find('[type=submit]');
    const target = find('[data-target]');
    const emojis = find('[data-emoji]');
    let saved;
    try { saved = JSON.parse(store.get('isle-profile')); } catch { store.remove('isle-profile'); }
    if (saved && typeof saved === 'object') {
      for (const name of ['name', 'email', 'website']) fields[name].value = saved[name];
      fields.remember.checked = true;
    }
    // 支持只填域名，补全协议后交给浏览器和 Worker 校验。
    fields.website.onchange = () => {
      const value = fields.website.value.trim();
      if (value && !value.includes(':') && !value.startsWith('/')) fields.website.value = 'https://' + value;
    };
    let parent = null;
    let comments = [];
    let next;
    let check;
    let waiting = false;
    let posting = false;
    let deadline;
    let stopped = false;
    let key;
    function updateTarget() {
      target.hidden = !parent;
      target.firstElementChild.textContent = parent ? t('reply') + ' @' + parent.nickname : '';
    }

    function choose(item, row) {
      if (item && (waiting || posting)) return;
      // 表单从上方移走时，补回高度差，让当前楼层留在原来的屏幕位置。
      const anchor = row || form.closest('.message');
      const top = anchor.getBoundingClientRect().top;
      parent = item;
      updateTarget();
      feedback.textContent = '';
      // 保留验证 iframe；旧浏览器移动表单时需要重新验证。
      if (form.moveBefore) (row || section).moveBefore(form, row ? null : list);
      else {
        clearCheck();
        (row || section).insertBefore(form, row ? null : list);
      }
      window.scrollBy({ top: anchor.getBoundingClientRect().top - top, behavior: 'instant' });
      if (item) {
        fields.body.focus({ preventScroll: true });
        fields.body.scrollIntoView({ block: 'nearest', behavior: 'instant' });
      } else {
        anchor.querySelector('.message-foot button').focus({ preventScroll: true });
      }
    }
    function translate() {
      // 原地更新楼层内容，保留正在编辑的表单和验证状态。
      comments.forEach((item, i) => {
        const row = list.children[i];
        row.querySelector('.message-main').replaceWith(messageMain(item, choose));
      });
      updateTarget();
      if (!comments.length) status.textContent = t('empty');
      fields.body.placeholder = t('prompt');
    }
    async function load(before) {
      more.hidden = true;
      status.textContent = t('loading');
      try {
        const data = await api('comments?page=' + encodeURIComponent(page) + '&before=' + (before || ''));
        if (stopped) return;
        key = data.siteKey;
        more.textContent = t('more');
        find('[data-notify]').hidden = !data.mail;
        send.disabled = waiting || posting;
        const entries = threadOrder(data.comments);
        comments = before ? comments.concat(entries) : entries;
        next = data.next;
        more.hidden = !next;
        find('[data-total]').textContent = data.count;
        const count = document.getElementById('comment-count');
        if (count) count.textContent = data.count;
        document.getElementById('site-comments').textContent = data.total;
        if (!before) list.replaceChildren();
        list.append(...entries.map(item => render(item, choose)));
        status.textContent = comments.length ? '' : t('empty');
      } catch {
        status.textContent = t('failed');
        more.hidden = false;
        more.textContent = t('retry');
      }
    }
    more.onclick = () => load(next);
    find('[data-cancel]').onclick = () => {
      if (!waiting && !posting) choose(null);
    };
    find('[data-toggle]').onclick = event => {
      emojis.hidden = !emojis.hidden;
      event.currentTarget.setAttribute('aria-expanded', String(!emojis.hidden));
    };
    const faces = [
      '🙂 😊 😄 😆 😂 🤣 😅 😍 🥰 😘 😋 😎 🥳 🤗',
      '🤔 🫡 🤭 🙈 🫠 😳 😮 😱 🥹 🥺 😭 😤 😴 🙃',
      '👍 👏 🙌 🤝 🙏 💪 👋 ✌️ 👌 🤞 🫶 ❤️ 💕 💯',
      '🎉 🎂 🎁 🔥 ✨ 🌟 🌙 🌿 🌸 ☕ 🍻 📷 🌊 🏝️'
    ];
    for (const face of faces.join(' ').split(' ')) {
      const btn = el('button', '', face);
      btn.type = 'button';
      btn.onclick = () => {
        const box = fields.body;
        const { selectionStart, selectionEnd } = box;
        if (box.value.length - (selectionEnd - selectionStart) + face.length <= box.maxLength) {
          box.setRangeText(face, selectionStart, selectionEnd, 'end');
        }
        box.focus();
      };
      emojis.append(btn);
    }
    fields.remember.onchange = () => { if (!fields.remember.checked) store.remove('isle-profile'); };

    function clearCheck() {
      clearTimeout(deadline);
      const id = check?.id;
      check = null;
      if (id != null) window.turnstile?.remove(id);
    }

    function verificationFailed(message) {
      clearCheck();
      if (!waiting || stopped) return;
      waiting = false;
      send.disabled = false;
      feedback.textContent = t(message);
    }

    async function prepareCheck() {
      if (!key || check || stopped || posting) return;
      const current = {};
      check = current;
      try {
        const ts = await challenge();
        if (current !== check) return;
        current.id = ts.render(find('[data-check]'), {
          sitekey: key, action: 'comment', size: 'flexible', appearance: 'interaction-only', retry: 'never',
          callback(token) {
            if (current !== check) return;
            current.token = token;
            if (waiting) publish(token);
          },
          'before-interactive-callback'() {
            if (current !== check) return;
            current.interactive = true;
            if (waiting) waitForCheck();
          },
          'error-callback'() {
            if (current === check) verificationFailed('check');
            return true;
          },
          'expired-callback'() { if (current === check) verificationFailed('check'); },
          'timeout-callback'() { if (current === check) verificationFailed('checkTimeout'); }
        });
      } catch {
        if (current === check) verificationFailed('checkUnavailable');
      }
    }

    function waitForCheck() {
      const interactive = check?.interactive;
      feedback.textContent = t(interactive ? 'interact' : 'checking');
      clearTimeout(deadline);
      deadline = setTimeout(() => verificationFailed('checkTimeout'), interactive ? 90000 : 20000);
    }

    // 读者填写表单时提前验证，拿到凭据后仍须明确点击发表。
    form.addEventListener('focusin', prepareCheck);
    async function publish(token) {
      if (stopped || posting) return;
      waiting = false;
      posting = true;
      clearTimeout(deadline);
      feedback.textContent = t('sending');
      const profile = { name: fields.name.value.trim(), email: fields.email.value.trim(), website: fields.website.value.trim() };
      try {
        await api('comments', { page, ...profile, body: fields.body.value.trim(), parent: parent?.id,
          trap: fields.trap.value, notify: fields.notify.checked, token }, AbortSignal.timeout(15000));
        if (stopped) return;
        if (fields.remember.checked) store.set('isle-profile', JSON.stringify(profile));
        fields.body.value = '';
        if (parent) {
          const row = form.closest('.message');
          choose(null);
          const notice = el('div', 'reply-notice', t('pending'));
          notice.setAttribute('role', 'status');
          row.append(notice);
        } else feedback.textContent = t('pending');
      } catch (error) {
        const reason = { 400: 'invalid', 409: 'conflict', 403: 'check', 429: 'rateLimited' }[error.message];
        feedback.textContent = t(reason || (error.name === 'TimeoutError' ? 'sendTimeout' : 'failed'));
      } finally {
        posting = false;
        send.disabled = false;
        clearCheck();
      }
    }
    form.onsubmit = event => {
      event.preventDefault();
      if (send.disabled || waiting || posting) return;
      if (!fields.body.value.trim()) {
        feedback.textContent = t('invalid');
        return;
      }
      send.disabled = true;
      if (!key) return publish('');
      if (check?.token) return publish(check.token);
      waiting = true;
      waitForCheck();
      prepareCheck();
    };
    document.addEventListener('uilangchange', translate);
    cleanup = () => {
      stopped = true;
      document.removeEventListener('uilangchange', translate);
      clearCheck();
      if (parent) {
        section.insertBefore(form, list);
        target.hidden = true;
      }
      form.removeEventListener('focusin', prepareCheck);
      feedback.textContent = '';
      cleanup = null;
    };
    load();
  }
  document.addEventListener('turbo:before-cache', () => {
    cleanup?.();
    document.querySelector('[data-thread] form')?.reset();
    document.querySelector('[data-emoji]')?.replaceChildren();
  });
  document.addEventListener('turbo:load', init);
  if (!window.Turbo) document.addEventListener('DOMContentLoaded', init);
})();
