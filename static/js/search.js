(function () {
  'use strict';

  var state = { index: null, loading: false, failed: false };

  function escapeHTML(value) {
    return String(value)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function escapeRegExp(value) {
    return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  }

  function highlight(text, query) {
    var safe = escapeHTML(text);
    if (!query) return safe;
    try {
      var word = escapeRegExp(escapeHTML(query));
      return safe.replace(new RegExp('(' + word + ')', 'gi'), '<mark>$1</mark>');
    } catch (e) {
      return safe;
    }
  }

  function makeSnippet(item, query) {
    var text = item.text || '';
    var lower = text.toLowerCase();
    var q = query.toLowerCase();
    var index = lower.indexOf(q);
    if (index < 0) return text.slice(0, 110) + (text.length > 110 ? '…' : '');
    var start = Math.max(0, index - 36);
    var end = Math.min(text.length, index + q.length + 90);
    return (start > 0 ? '…' : '') + text.slice(start, end) + (end < text.length ? '…' : '');
  }

  function load(done) {
    if (state.index) return done();
    if (state.loading) return;
    var page = document.querySelector('.search-page');
    if (!page) return;

    state.loading = true;
    fetch(page.getAttribute('data-index'), { headers: { Accept: 'application/json' } })
      .then(function (response) { return response.json(); })
      .then(function (data) {
        state.index = data;
        state.loading = false;
        done();
      })
      .catch(function () {
        state.loading = false;
        state.failed = true;
        done();
      });
  }

  function render(results, query) {
    var list = document.getElementById('search-results');
    var status = document.getElementById('search-status');
    if (!list) return;

    active = -1;
    list.innerHTML = results.map(function (item) {
      var tags = (item.tags || []).map(function (tag) {
        return '#' + escapeHTML(tag);
      }).join(' ');
      var badge = item.lang === 'en' ? ' <span class="badge">EN</span>' : '';
      var kind = escapeHTML(window.t('search.type.' + (item.kind || 'post')) || '');
      var meta = [];
      if (item.date) meta.push(item.date);
      if (kind) meta.push(kind);
      if (tags) meta.push(tags);
      var snippet = item.kind === 'note'
        ? ''
        : '<p>' + highlight(makeSnippet(item, query), query) + '</p>';
      return '<li><a href="' + item.url + '">' +
        '<h3>' + highlight(item.title, query) + badge + '</h3>' +
        '<div class="search-meta">' + meta.join(' · ') + '</div>' +
        snippet +
        '</a></li>';
    }).join('');

    if (status) {
      status.hidden = false;
      status.textContent = results.length
        ? window.t('search.found').replace('{n}', results.length)
        : window.t('search.empty');
    }
    suggest(results.length === 0);
  }

  /* 无结果时给出高频标签，点一下就能搜 */
  function suggest(show) {
    var box = document.getElementById('search-suggest');
    if (!box) return;
    if (!show || !state.index || !state.index.length) {
      box.hidden = true;
      box.innerHTML = '';
      return;
    }
    var counts = {};
    state.index.forEach(function (item) {
      (item.tags || []).forEach(function (tag) {
        counts[tag] = (counts[tag] || 0) + 1;
      });
    });
    var top = Object.keys(counts).sort(function (a, b) {
      return counts[b] - counts[a] || a.localeCompare(b);
    }).slice(0, 6);
    if (!top.length) {
      box.hidden = true;
      box.innerHTML = '';
      return;
    }
    box.hidden = false;
    box.innerHTML = '<p>' + escapeHTML(window.t('search.try')) + '</p><div class="chips">' +
      top.map(function (tag) {
        return '<button type="button" data-tag="' + escapeHTML(tag) + '">#' + escapeHTML(tag) + '</button>';
      }).join('') + '</div>';
  }

  /* 键盘上下选择结果 */
  var active = -1;

  function resultLinks() {
    return Array.prototype.slice.call(document.querySelectorAll('#search-results li a'));
  }

  function moveActive(step) {
    var links = resultLinks();
    if (!links.length) return;
    active = (active + step + links.length) % links.length;
    links.forEach(function (link, index) {
      link.classList.toggle('active', index === active);
    });
    links[active].scrollIntoView({ block: 'nearest' });
  }

  function run(rawQuery) {
    var query = (rawQuery || '').trim();
    var list = document.getElementById('search-results');
    var status = document.getElementById('search-status');

    if (!query) {
      if (list) list.innerHTML = '';
      if (status) { status.textContent = ''; status.hidden = true; }
      suggest(false);
      return;
    }

    load(function () {
      if (!list) return;
      if (state.failed || !state.index) {
        if (status) { status.hidden = false; status.textContent = window.t('search.failed'); }
        suggest(false);
        return;
      }

      var q = query.toLowerCase();
      var results = state.index.filter(function (item) {
        var haystack = item.title + ' ' + (item.tags || []).join(' ') + ' ' + (item.text || '');
        return haystack.toLowerCase().indexOf(q) >= 0;
      }).map(function (item) {
        var title = (item.title || '').toLowerCase();
        var tags = (item.tags || []).join(' ').toLowerCase();
        var score = title.indexOf(q) >= 0 ? 2 : tags.indexOf(q) >= 0 ? 1 : 0;
        return { item: item, score: score };
      }).sort(function (a, b) {
        if (a.score !== b.score) return b.score - a.score;
        return a.item.date < b.item.date ? 1 : -1;
      }).slice(0, 30).map(function (entry) {
        return entry.item;
      });

      render(results, query);
    });
  }

  function syncURL(value) {
    var url = new URL(location.href);
    var query = value.trim();
    if (query) url.searchParams.set('q', query);
    else url.searchParams.delete('q');
    history.replaceState(null, '', url.toString());
  }

  var timer = null;

  function init() {
    var input = document.getElementById('search-input');
    if (!input || input.dataset.bound) return;
    input.dataset.bound = '1';

    var initial = new URLSearchParams(location.search).get('q') || '';
    if (initial) input.value = initial;

    /* 从别的页面按 / 跳过来的，落地后直接聚焦输入框 */
    var wantFocus = false;
    try {
      wantFocus = sessionStorage.getItem('focus-search') === '1';
      if (wantFocus) sessionStorage.removeItem('focus-search');
    } catch (e) {}
    if (wantFocus) input.focus();

    input.addEventListener('input', function () {
      var value = input.value;
      clearTimeout(timer);
      timer = setTimeout(function () {
        run(value);
        syncURL(value);
      }, 120);
    });

    input.addEventListener('keydown', function (event) {
      if (event.key === 'Escape') {
        input.value = '';
        run('');
        syncURL('');
      } else if (event.key === 'ArrowDown') {
        event.preventDefault();
        moveActive(1);
      } else if (event.key === 'ArrowUp') {
        event.preventDefault();
        moveActive(-1);
      } else if (event.key === 'Enter') {
        var links = resultLinks();
        if (active >= 0 && links[active]) {
          event.preventDefault();
          location.href = links[active].href;
        }
      }
    });

    load(function () {
      if (input.value.trim()) run(input.value);
    });
  }

  document.addEventListener('uilangchange', function () {
    var input = document.getElementById('search-input');
    if (input && input.value.trim()) run(input.value);
  });

  /* 点击建议标签直接搜 */
  document.addEventListener('click', function (event) {
    var btn = event.target.closest('#search-suggest button[data-tag]');
    var input = document.getElementById('search-input');
    if (!btn || !input) return;
    var tag = btn.getAttribute('data-tag');
    input.value = tag;
    run(tag);
    syncURL(tag);
    input.focus();
  });

  /* 全站按 / 聚焦搜索；不在搜索页则跳转过去 */
  document.addEventListener('keydown', function (event) {
    if (event.key !== '/' || event.metaKey || event.ctrlKey || event.altKey) return;
    var target = event.target;
    if (target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.isContentEditable)) return;
    var input = document.getElementById('search-input');
    if (input) {
      event.preventDefault();
      input.focus();
      input.select();
      return;
    }
    var link = document.querySelector('.nav a.nav-search, a.search-mobile');
    if (link) {
      event.preventDefault();
      try { sessionStorage.setItem('focus-search', '1'); } catch (e) {}
      location.href = link.href;
    }
  });

  if (window.Turbo) document.addEventListener('turbo:load', init);
  else if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
