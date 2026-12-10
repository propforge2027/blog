(function () {
  var dict = window.I18N || { zh: {}, en: {} };

  window.__lang = window.__lang || 'zh';
  window.t = function (key) {
    return ((dict[window.__lang] || dict.zh) || {})[key] || '';
  };

  function relTime() {
    document.querySelectorAll('[data-rel]').forEach(function (el) {
      var raw = el.getAttribute('data-rel');
      var d = new Date(raw + 'T00:00:00+08:00');
      if (isNaN(d.getTime())) return;
      var days = Math.floor((Date.now() - d.getTime()) / 86400000);
      var text;
      if (days <= 0) text = window.t('rel.today');
      else if (days === 1) text = window.t('rel.oneday');
      else if (days < 30) text = window.t('rel.days').replace('{n}', days);
      else text = window.t('rel.months').replace('{n}', Math.round(days / 30));
      el.textContent = text;
    });
  }

  var lastLang = null;

  function apply(lang) {
    var changed = lastLang !== null && lastLang !== lang;
    lastLang = lang;
    window.__lang = lang;
    var d = dict[lang] || dict.zh;
    document.documentElement.lang = lang === 'en' ? 'en' : 'zh-CN';

    // 标签页标题跟随界面语言切换
    var titleEl = document.querySelector('title');
    if (titleEl) {
      var nextTitle = titleEl.getAttribute(lang === 'en' ? 'data-title-en' : 'data-title-zh');
      if (nextTitle) document.title = nextTitle;
    }

    document.querySelectorAll('[data-i18n]').forEach(function (el) {
      var v = d[el.getAttribute('data-i18n')];
      if (v !== undefined) el.textContent = v;
    });
    document.querySelectorAll('[data-i18n-placeholder]').forEach(function (el) {
      var v = d[el.getAttribute('data-i18n-placeholder')];
      if (v !== undefined) el.setAttribute('placeholder', v);
    });
    document.querySelectorAll('.lang button').forEach(function (b) {
      b.classList.toggle('on', b.getAttribute('data-lang') === lang);
    });
    localStorage.setItem('ui-lang', lang);
    if (window.__refreshClock) window.__refreshClock();
    relTime();
    if (changed) document.dispatchEvent(new CustomEvent('uilangchange'));
  }

  function currentLang() {
    var q = new URLSearchParams(location.search).get('lang');
    if (q === 'en' || q === 'zh') return q;
    return localStorage.getItem('ui-lang') || 'zh';
  }

  function boot() {
    apply(currentLang());
  }

  document.addEventListener('click', function (e) {
    var btn = e.target.closest('.lang button');
    if (btn) apply(btn.getAttribute('data-lang'));
  });

  if (window.Turbo) document.addEventListener('turbo:load', boot);
  else if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
