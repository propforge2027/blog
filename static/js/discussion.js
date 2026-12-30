(function () {
  const { api, store } = window.community;
  const t = key => window.t('c.' + key);
  function el(tag, cls, value = '') {
    const node = document.createElement(tag);
    node.className = cls;
    node.textContent = value;
    return node;
  }

  function avatar(item) {
    const frame = el('div', 'portrait', Array.from(item.nickname)[0].toUpperCase());
    frame.style.setProperty('--hue', parseInt(item.avatar_hash.slice(0, 4), 16) % 360);
    if (item.avatar_hash.startsWith('github:')) return frame;
    const photo = new Image(40, 40);
    photo.referrerPolicy = 'no-referrer';
    photo.loading = 'lazy';
    photo.alt = '';
    photo.onerror = () => {
      if (photo.src.includes('cravatar.cn')) photo.src = 'https://secure.gravatar.com/avatar/' + item.avatar_hash + '?s=96&d=404';
      else photo.remove();
    };
    photo.onload = () => photo.classList.add('loaded');
    photo.src = 'https://cravatar.cn/avatar/' + item.avatar_hash + '?s=96&d=404';
    frame.append(photo);
    return frame;
  }

  function render(item, reply) {
    const row = el('div', item.parent_id ? 'message nested' : 'message');
    row.id = 'message-' + item.id;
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
    if (item.floor) top.append(el('span', 'floor', t('floor').replace('{n}', item.floor)));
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
    bottom.append(el('span', '', [place, item.browser, item.os].filter(Boolean).join(' · ')));
    const action = el('button', '', t('reply'));
    action.type = 'button';
    action.onclick = () => reply(item);
    bottom.append(action);
    main.append(top, body, bottom);
    row.append(avatar(item), main);
    return row;
  }

  let turnstileReady;
  function challenge() {
    if (window.turnstile) return Promise.resolve(window.turnstile);
    if (!turnstileReady) turnstileReady = new Promise((resolve, reject) => {
      const script = document.createElement('script');
      script.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
      script.onload = () => window.turnstile.ready(() => resolve(window.turnstile));
      script.onerror = () => { turnstileReady = null; reject(new Error()); };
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
    let parent = null;
    let comments = [];
    let next;
    let widget;
    let stopped = false;
    let key;
    function choose(item) {
      parent = item;
      target.hidden = !parent;
      target.firstElementChild.textContent = parent ? t('reply') + ' @' + parent.nickname : '';
      if (item) fields.body.focus();
    }
    function draw() {
      list.replaceChildren(...comments.map(item => render(item, choose)));
      status.textContent = comments.length ? '' : t('empty');
      choose(parent);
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
        send.disabled = false;
        comments = before ? comments.concat(data.comments) : data.comments;
        next = data.next;
        more.hidden = !next;
        find('[data-total]').textContent = data.count;
        const count = document.getElementById('comment-count');
        if (count) count.textContent = data.count;
        document.getElementById('site-comments').textContent = data.total;
        draw();
      } catch {
        status.textContent = t('failed');
        more.hidden = false;
        more.textContent = t('retry');
      }
    }
    more.onclick = () => load(next);
    find('[data-cancel]').onclick = () => choose(null);
    find('[data-toggle]').onclick = event => {
      emojis.hidden = !emojis.hidden;
      event.currentTarget.setAttribute('aria-expanded', String(!emojis.hidden));
    };
    for (const face of ['🙂','😂','🥹','😍','😎','🤔','🙌','👍','👏','❤️','🎉','🌿','☕','🏝️']) {
      const btn = el('button', '', face);
      btn.type = 'button';
      btn.onclick = () => {
        const box = fields.body;
        if (box.value.length + face.length <= box.maxLength) box.setRangeText(face, box.selectionStart, box.selectionEnd, 'end');
        box.focus();
      };
      emojis.append(btn);
    }
    fields.remember.onchange = () => { if (!fields.remember.checked) store.remove('isle-profile'); };

    async function publish(token) {
      const profile = { name: fields.name.value.trim(), email: fields.email.value.trim(), website: fields.website.value.trim() };
      try {
        await api('comments', { page, ...profile, body: fields.body.value.trim(), parent: parent?.id,
          trap: fields.trap.value, notify: fields.notify.checked, token });
        if (stopped) return;
        if (fields.remember.checked) store.set('isle-profile', JSON.stringify(profile));
        fields.body.value = '';
        choose(null);
        feedback.textContent = t('pending');
      } catch (error) {
        feedback.textContent = t(error.message === '409' ? 'conflict' : error.message === '403' ? 'check' : 'failed');
      } finally {
        if (widget != null) {
          window.turnstile.remove(widget);
          widget = null;
        }
        send.disabled = false;
      }
    }
    form.onsubmit = async event => {
      event.preventDefault();
      if (send.disabled || !fields.body.value.trim()) return;
      send.disabled = true;
      feedback.textContent = '';
      if (!key) return publish('');
      const reset = () => {
        feedback.textContent = t('check');
        send.disabled = false;
        if (widget != null) window.turnstile.remove(widget);
        widget = null;
      };
      try {
        const ts = await challenge();
        if (stopped) return;
        widget = ts.render(find('[data-check]'), { sitekey: key, action: 'comment', size: 'flexible',
          callback: publish, 'error-callback': reset, 'expired-callback': reset });
      } catch { reset(); }
    };
    document.addEventListener('uilangchange', draw);
    cleanup = () => {
      stopped = true;
      document.removeEventListener('uilangchange', draw);
      if (widget != null) window.turnstile?.remove(widget);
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
