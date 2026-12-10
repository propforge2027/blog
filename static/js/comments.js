(function () {
  var SRC = 'https://giscus.app/client.js';

  function theme() {
    var el = document.getElementById('giscus');
    var dark = document.documentElement.getAttribute('data-theme') === 'dark';
    if (el) {
      var custom = el.getAttribute(dark ? 'data-theme-dark' : 'data-theme-light');
      if (custom) return custom;
    }
    return dark ? 'dark' : 'light';
  }

  function init() {
    var el = document.getElementById('giscus');
    if (!el) return;

    var lang = window.__lang === 'en' ? 'en' : 'zh-CN';
    el.innerHTML = '';

    var s = document.createElement('script');
    s.src = SRC;
    s.async = true;
    s.crossOrigin = 'anonymous';
    s.setAttribute('data-repo', el.getAttribute('data-repo'));
    s.setAttribute('data-repo-id', el.getAttribute('data-repo-id'));
    s.setAttribute('data-category', el.getAttribute('data-category'));
    s.setAttribute('data-category-id', el.getAttribute('data-category-id'));
    s.setAttribute('data-mapping', el.getAttribute('data-mapping') || 'pathname');
    var term = el.getAttribute('data-term');
    if (term) s.setAttribute('data-term', term);
    s.setAttribute('data-strict', '0');
    s.setAttribute('data-reactions-enabled', '0');
    s.setAttribute('data-emit-metadata', '0');
    s.setAttribute('data-input-position', 'top');
    s.setAttribute('data-theme', theme());
    s.setAttribute('data-lang', lang);
    s.setAttribute('data-loading', 'lazy');
    el.appendChild(s);
  }

  function syncTheme() {
    var iframe = document.querySelector('iframe.giscus-frame');
    if (!iframe) return;
    iframe.contentWindow.postMessage(
      { giscus: { setConfig: { theme: theme() } } },
      'https://giscus.app'
    );
  }

  document.addEventListener('turbo:load', init);
  document.addEventListener('uilangchange', init);
  document.addEventListener('themetoggle', syncTheme);
})();
