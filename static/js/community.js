(function () {
  const base = document.querySelector('meta[name="community-api"]').content.replace(/\/$/, '');
  const store = {
    get(key) { try { return localStorage.getItem(key); } catch { return null; } },
    set(key, value) { try { localStorage.setItem(key, value); } catch {} },
    remove(key) { try { localStorage.removeItem(key); } catch {} }
  };
  const visitor = store.get('isle-visitor') || crypto.randomUUID();
  store.set('isle-visitor', visitor);

  async function api(path, data, signal) {
    const response = await fetch(base + '/api/' + path, data && {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data), signal
    });
    if (!response.ok) throw new Error(String(response.status));
    return response.json();
  }
  window.community = { api, store };

  function reading(page, track, signal) {
    const end = document.getElementById('reading-end');
    if (!end) return;
    const key = 'reading:' + page;
    const saved = Number(store.get(key));
    let resume;
    if (saved > 0 && !location.hash && window.scrollY < 20) {
      resume = document.createElement('button');
      resume.className = 'resume';
      resume.textContent = window.t('c.resume');
      resume.onclick = () => {
        window.scrollTo({ top: end.getBoundingClientRect().top + window.scrollY - saved, behavior: 'instant' });
        resume.remove();
      };
      document.querySelector('.post-meta').append(resume);
      signal.addEventListener('abort', () => resume.remove());
      document.addEventListener('uilangchange', () => { resume.textContent = window.t('c.resume'); }, { signal });
    }

    let active = 0;
    let finished = false;
    let read = false;
    let last = performance.now();
    function measure() {
      const now = performance.now();
      const bottom = end.getBoundingClientRect().top;
      const top = end.parentElement.getBoundingClientRect().top;
      if (!document.hidden && now - last < 3000 && top < innerHeight && bottom > 0) active += now - last;
      last = now;
      if (!document.hidden && top < innerHeight && scrollY > 100) {
        if (resume?.isConnected) resume.remove();
        if (bottom > innerHeight) store.set(key, String(Math.round(bottom)));
        else store.remove(key);
      }
      if (!read && active >= 30000) {
        read = true;
        track('read').catch(() => {});
      }
      if (!finished && !document.hidden && bottom <= innerHeight && (bottom > 0 || !location.hash)) {
        finished = true;
        track('finish').catch(() => {});
      }
    }
    const timer = setInterval(measure, 1000);
    document.addEventListener('scrollend', measure, { signal });
    signal.addEventListener('abort', () => clearInterval(timer));
  }

  let lifecycle;
  function stop() { lifecycle?.abort(); }
  function init() {
    if (document.documentElement.hasAttribute('data-turbo-preview')) return;
    stop();
    lifecycle = new AbortController();
    const signal = lifecycle.signal;
    const page = document.querySelector('meta[name="page-key"]').content;
    const article = !!document.getElementById('reading-end');
    const counters = Array.from(document.querySelectorAll('[data-count-for]'));
    const pages = [...new Set(counters.map(el => el.dataset.countFor))].slice(0, 200);
    const track = (event, extra) => api('stats', { page, visitor, event, ...extra });
    const btn = document.getElementById('like-btn');
    const footer = document.getElementById('site-views');
    const show = (id, n) => {
      const el = document.getElementById(id);
      if (el && Number.isFinite(n)) el.textContent = n.toLocaleString('en-US');
    };
    function likes(data) {
      show('like-count', data.likes);
      btn.classList.toggle('liked', !!data.liked);
      btn.setAttribute('aria-pressed', String(!!data.liked));
      btn.querySelector('.heart').textContent = data.liked ? '♥' : '♡';
    }
    if (btn) {
      btn.disabled = true;
      btn.onclick = async () => {
        btn.disabled = true;
        try {
          const result = await track('like', { liked: !btn.classList.contains('liked') });
          if (!signal.aborted) likes(result);
        } catch { btn.title = window.t('c.failed'); }
        finally { btn.disabled = false; }
      };
    }
    function view() {
      if (signal.aborted || document.hidden || !footer) return;
      document.removeEventListener('visibilitychange', view);
      if (article) reading(page, track, signal);
      track('view', { article, pages }).then(data => {
        if (signal.aborted) return;
        show('site-views', data.siteViews);
        show('view-count', data.views);
        if (!document.querySelector('[data-total]:not(:empty)')) show('site-comments', data.siteComments);
        if (btn) { likes(data); btn.disabled = false; }
        function translateCounts() {
          counters.forEach(el => {
            el.hidden = !pages.includes(el.dataset.countFor);
            el.textContent = (data.counts[el.dataset.countFor] || 0) + ' ' + window.t('stats.comments');
          });
        }
        translateCounts();
        document.addEventListener('uilangchange', translateCounts, { signal });
      }).catch(() => { footer.title = window.t('c.failed'); });
    }
    if (document.hidden) document.addEventListener('visibilitychange', view, { signal });
    else view();
  }
  document.addEventListener('turbo:before-cache', stop);
  document.addEventListener('turbo:before-render', stop);
  document.addEventListener('turbo:load', init);
  if (!window.Turbo) document.addEventListener('DOMContentLoaded', init);
})();
