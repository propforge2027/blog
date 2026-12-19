(function () {
  var NS = 'shengyu-blog-6f3a';
  var API = 'https://abacus.jasoncameron.dev';

  function read(path) {
    return fetch(API + path).then(function (r) {
      if (!r.ok) return { value: 0 };
      return r.json();
    });
  }

  function fmt(n) {
    var v = Number(n);
    if (!isFinite(v)) return '–';
    return v.toLocaleString('en-US');
  }

  // 页脚的全站总浏览数：每次页面加载自增一次
  function footerStats() {
    var el = document.getElementById('site-views');
    if (!el || el.dataset.loaded) return;
    el.dataset.loaded = '1';
    read('/hit/' + NS + '/views-site-total').then(function (d) {
      if (d && typeof d.value === 'number') el.textContent = fmt(d.value);
    }).catch(function () {});
  }

  function init() {
    footerStats();

    var article = document.querySelector('[data-slug]');
    if (!article) return;

    var slug = article.getAttribute('data-slug');
    var viewsEl = document.getElementById('view-count');
    var likesEl = document.getElementById('like-count');
    var btn = document.getElementById('like-btn');
    var likedKey = 'liked:' + slug;

    if (viewsEl) {
      read('/hit/' + NS + '/views-' + slug).then(function (d) {
        viewsEl.textContent = d.value;
      }).catch(function () {});
    }

    if (likesEl && btn) {
      read('/get/' + NS + '/likes-' + slug).then(function (d) {
        likesEl.textContent = d.value;
      }).catch(function () {});

      if (localStorage.getItem(likedKey)) {
        btn.classList.add('liked');
        btn.querySelector('.heart').textContent = '♥';
      }

      if (!btn.dataset.bound) {
        btn.dataset.bound = '1';
        btn.addEventListener('click', function () {
          if (btn.disabled || localStorage.getItem(likedKey)) return;
          btn.disabled = true;
          read('/hit/' + NS + '/likes-' + slug).then(function (d) {
            likesEl.textContent = d.value;
            btn.classList.add('liked');
            btn.querySelector('.heart').textContent = '♥';
            localStorage.setItem(likedKey, '1');
          }).catch(function () {
            btn.disabled = false;
          });
        });
      }
    }
  }

  if (window.Turbo) document.addEventListener('turbo:load', init);
  else if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
