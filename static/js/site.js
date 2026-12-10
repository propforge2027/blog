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
    if (window.scrollY > 10) return;
    var top = Math.round(title.getBoundingClientRect().top);
    if (top > 40) toc.style.top = top + 'px';
  }

  function bindResize() {
    if (window.__resizeBound) return;
    window.__resizeBound = true;
    window.addEventListener('resize', alignToc, { passive: true });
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
    bindScroll();
    bindAnchors();
    bindResize();
    alignToc();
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
