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
  }

  function run(rawQuery) {
    var query = (rawQuery || '').trim();
    var list = document.getElementById('search-results');
    var status = document.getElementById('search-status');

    if (!query) {
      if (list) list.innerHTML = '';
      if (status) { status.textContent = ''; status.hidden = true; }
      return;
    }

    load(function () {
      if (!list) return;
      if (state.failed || !state.index) {
        if (status) { status.hidden = false; status.textContent = window.t('search.failed'); }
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

  if (window.Turbo) document.addEventListener('turbo:load', init);
  else if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
