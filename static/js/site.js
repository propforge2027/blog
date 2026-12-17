(function () {
  var root = document.documentElement;

  function applyTheme() {
    var saved = localStorage.getItem('theme');
    if (saved) root.setAttribute('data-theme', saved);
    else if (window.matchMedia('(prefers-color-scheme: dark)').matches) root.setAttribute('data-theme', 'dark');
  }

  function tickClock() {
    var clock = document.getElementById('clock');
    if (!clock) return;
    var now = new Date().toLocaleTimeString('zh-CN', {
      hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'Asia/Shanghai'
    });
    clock.textContent = (window.__lang === 'en' ? 'Guangzhou ' : '广州 ') + now;
  }
  window.__refreshClock = tickClock;

  if (!window.__clockTimer) window.__clockTimer = setInterval(tickClock, 30000);

  function enhanceCode() {
    document.querySelectorAll('.highlight').forEach(function (block) {
      if (block.classList.contains('code-block')) return;
      block.classList.add('code-block');
      var code = block.querySelector('code');
      var lang = code ? (code.getAttribute('data-lang') || '') : '';
      var bar = document.createElement('div');
      bar.className = 'code-bar';

      var label = document.createElement('span');
      label.textContent = lang.toUpperCase();

      var btn = document.createElement('button');
      btn.className = 'copy';
      btn.setAttribute('data-i18n', 'copy');
      btn.textContent = window.t ? window.t('copy') : '复制';

      bar.appendChild(label);
      bar.appendChild(btn);
      block.insertBefore(bar, block.firstChild);

      btn.addEventListener('click', function () {
        var text = code ? code.textContent : '';
        navigator.clipboard.writeText(text).then(function () {
          btn.textContent = window.t ? window.t('copied') : '已复制';
          setTimeout(function () { btn.textContent = window.t ? window.t('copy') : '复制'; }, 1500);
        });
      });
    });
  }

  function enhanceTables() {
    document.querySelectorAll('.prose table').forEach(function (table) {
      if (table.parentElement && table.parentElement.classList.contains('table-wrap')) return;
      var wrap = document.createElement('div');
      wrap.className = 'table-wrap';
      table.parentNode.insertBefore(wrap, table);
      wrap.appendChild(table);
    });
  }

  function bindScroll() {
    if (window.__scrollBound) return;
    window.__scrollBound = true;
    window.addEventListener('scroll', function () {
      var h = document.documentElement;
      var max = h.scrollHeight - h.clientHeight;
      var progress = document.getElementById('progress');
      var topBtn = document.getElementById('top-btn');
      if (progress) progress.style.width = (max > 0 ? (h.scrollTop / max) * 100 : 0) + '%';
      if (topBtn) topBtn.classList.toggle('show', h.scrollTop > 500);
      updateTocSpy();
    }, { passive: true });
    document.addEventListener('click', function (e) {
      if (e.target.closest('#top-btn')) window.scrollTo({ top: 0, behavior: 'smooth' });
    });
  }

  function highlightNote() {
    document.querySelectorAll('.note-hit').forEach(function (el) {
      el.classList.remove('note-hit');
    });
    var hash = location.hash;
    if (hash.indexOf('#note-') !== 0) return;
    var target = document.getElementById(hash.slice(1));
    if (target) target.classList.add('note-hit');
  }

  function alignToc() {
    var toc = document.querySelector('.toc-side');
    var title = document.querySelector('.post-head h1');
    if (!toc || !title) return;
    // 固定定位的目录要和文章标题的文档位置对齐；用文档坐标计算，滚动过也能算对
    var top = Math.round(title.getBoundingClientRect().top + window.scrollY);
    toc.style.top = Math.max(64, top) + 'px';
  }

  function linkId(a) {
    var href = a.getAttribute('href') || '';
    try { return decodeURIComponent(href.slice(1)); } catch (e) { return href.slice(1); }
  }

  function initTocSpy() {
    var links = Array.prototype.slice.call(
      document.querySelectorAll('.toc nav a[href^="#"], .toc-side nav a[href^="#"]')
    );
    var entries = [];
    var seen = {};
    links.forEach(function (a) {
      var id = linkId(a);
      var el = document.getElementById(id);
      if (!el) return;
      if (!seen[id]) { seen[id] = 1; entries.push({ id: id, el: el }); }
    });
    window.__toc = entries.length ? { entries: entries, links: links, active: '' } : null;
    if (!entries.length) return;
    updateTocSpy();
  }

  function updateTocSpy() {
    var st = window.__toc;
    if (!st) return;
    var offset = 150; // 标题顶部进入视口上方 150px 内即视为当前小节
    var current = st.entries[0].id;
    for (var i = 0; i < st.entries.length; i++) {
      if (st.entries[i].el.getBoundingClientRect().top - offset <= 0) current = st.entries[i].id;
      else break;
    }
    var doc = document.documentElement;
    if (window.innerHeight + window.scrollY >= doc.scrollHeight - 4) {
      current = st.entries[st.entries.length - 1].id;
    }
    if (current === st.active) return;
    st.active = current;
    st.links.forEach(function (a) {
      var on = linkId(a) === current;
      a.classList.toggle('is-active', on);
      if (!on) return;
      var nav = a.closest('nav');
      if (!nav || nav.scrollHeight <= nav.clientHeight + 4) return;
      var top = a.getBoundingClientRect().top - nav.getBoundingClientRect().top + nav.scrollTop;
      nav.scrollTo({
        top: Math.max(0, top - nav.clientHeight / 2 + a.offsetHeight / 2),
        behavior: 'smooth'
      });
    });
  }

  function bindResize() {
    if (window.__resizeBound) return;
    window.__resizeBound = true;
    window.addEventListener('resize', alignToc, { passive: true });
    window.addEventListener('resize', updateTocSpy, { passive: true });
  }

  function bindAnchors() {
    if (window.__anchorBound) return;
    window.__anchorBound = true;
    document.addEventListener('click', function (event) {
      var link = event.target.closest && event.target.closest('a[href^="#"]');
      if (!link) return;
      var href = link.getAttribute('href');
      if (!href || href === '#') return;
      var id;
      try { id = decodeURIComponent(href.slice(1)); } catch (e) { id = href.slice(1); }
      var target = document.getElementById(id);
      if (!target) return;
      event.preventDefault();
      event.stopPropagation();
      target.scrollIntoView({ behavior: 'smooth', block: 'start' });
      history.pushState(null, '', href);
    }, true);
  }

  function guardImages() {
    if (window.__imgGuardBound) return;
    window.__imgGuardBound = true;
    function onImage(event) {
      return event.target && event.target.closest && event.target.closest('img');
    }
    document.addEventListener('contextmenu', function (event) {
      if (onImage(event)) event.preventDefault();
    });
    document.addEventListener('dragstart', function (event) {
      if (onImage(event)) event.preventDefault();
    });
  }

  function init() {
    applyTheme();

    var themeBtn = document.getElementById('theme-btn');
    if (themeBtn && !themeBtn.dataset.bound) {
      themeBtn.dataset.bound = '1';
      themeBtn.addEventListener('click', function () {
        var next = root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
        root.setAttribute('data-theme', next);
        localStorage.setItem('theme', next);
        document.dispatchEvent(new CustomEvent('themetoggle'));
      });
    }

    tickClock();
    enhanceCode();
    enhanceTables();
    bindScroll();
    bindAnchors();
    bindResize();
    alignToc();
    initTocSpy();
    if (document.readyState !== 'complete') window.addEventListener('load', alignToc, { once: true });
    highlightNote();

    var progress = document.getElementById('progress');
    if (progress) progress.style.width = '0%';
  }

  bindAnchors();
  guardImages();

  if (window.Turbo) document.addEventListener('turbo:load', init);
  else if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
