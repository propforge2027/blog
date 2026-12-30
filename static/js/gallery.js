(function () {
  'use strict';

  var lightbox = null;
  var lbImg = null;
  var lbCap = null;
  var photos = [];
  var index = 0;

  function root() {
    return document.getElementById('albums');
  }

  // 共用同一批按钮，按缩略图原比例排照片流，灯箱和键盘仍按时间顺序浏览。
  var flowObserver;
  function placeShots(entries) {
    entries.forEach(function (entry) {
      if (!entry.contentRect.height) return;
      var rows = Math.ceil((entry.contentRect.height + 10) / 4);
      entry.target.style.setProperty('--photo-rows', rows);
    });
  }

  function setView(panel, view, remember) {
    var key = 'gallery-view:' + panel.dataset.albumPanel;
    if (!view) {
      try { view = localStorage.getItem(key); } catch {}
      if (view !== 'timeline' && view !== 'flow') view = panel.dataset.view;
    }
    if (flowObserver) flowObserver.disconnect();
    panel.dataset.view = view;
    panel.querySelectorAll('[data-view]').forEach(function (btn) {
      btn.setAttribute('aria-pressed', String(btn.dataset.view === view));
    });
    var grid = panel.querySelector('.gallery');
    if (grid && view === 'flow' && window.ResizeObserver) {
      flowObserver ||= new ResizeObserver(placeShots);
      grid.classList.add('flow-layout');
      grid.querySelectorAll('.shot').forEach(function (shot) { flowObserver.observe(shot); });
    }
    if (remember) {
      try { localStorage.setItem(key, view); } catch {}
    }
  }

  function showOverview(push) {
    flowObserver?.disconnect();
    var el = root();
    if (!el) return;
    el.classList.remove('album-open');
    var overview = document.getElementById('album-overview');
    if (overview) overview.hidden = false;
    var panels = el.querySelectorAll('[data-album-panel]');
    for (var i = 0; i < panels.length; i++) panels[i].hidden = true;
    if (push && location.hash) {
      history.pushState(null, '', location.pathname + location.search);
    }
  }

  function showAlbum(id, push) {
    var el = root();
    if (!el) return;
    var panels = el.querySelectorAll('[data-album-panel]');
    var target = null;
    for (var i = 0; i < panels.length; i++) {
      if (panels[i].getAttribute('data-album-panel') === id) target = panels[i];
    }
    if (!target) {
      showOverview(false);
      return;
    }
    var overview = document.getElementById('album-overview');
    if (overview) overview.hidden = true;
    el.classList.add('album-open');
    for (var j = 0; j < panels.length; j++) panels[j].hidden = panels[j] !== target;
    setView(target);
    if (push && location.hash !== '#' + id) location.hash = id;
    window.scrollTo(0, 0);
  }

  function ensureLightbox() {
    // Turbo 换页会整个替换 <body>，之前创建的灯箱会变成游离节点，需要重新挂到新 body 上
    if (lightbox && document.body.contains(lightbox)) return;
    lightbox = null;
    lbImg = null;
    lbCap = null;
    lightbox = document.createElement('dialog');
    lightbox.className = 'lightbox';
    lightbox.hidden = true;
    lightbox.innerHTML =
      '<button type="button" class="lb-close" aria-label="关闭">✕</button>' +
      '<button type="button" class="lb-prev" aria-label="上一张">‹</button>' +
      '<button type="button" class="lb-next" aria-label="下一张">›</button>' +
      '<figure><div class="lb-count" aria-live="polite"></div><img alt=""><figcaption></figcaption></figure>';
    document.body.appendChild(lightbox);

    lbImg = lightbox.querySelector('img');
    lbCap = lightbox.querySelector('figcaption');

    lightbox.querySelector('.lb-close').addEventListener('click', closeLightbox);
    lightbox.querySelector('.lb-prev').addEventListener('click', function (e) {
      e.stopPropagation();
      step(-1);
    });
    lightbox.querySelector('.lb-next').addEventListener('click', function (e) {
      e.stopPropagation();
      step(1);
    });
    lightbox.addEventListener('cancel', closeLightbox);
    lightbox.addEventListener('click', function (e) {
      if (e.target === lightbox) closeLightbox();
    });

    var startX = null;
    lightbox.addEventListener('touchstart', function (e) {
      if (e.touches.length === 1) startX = e.touches[0].clientX;
    }, { passive: true });
    lightbox.addEventListener('touchend', function (e) {
      if (startX === null) return;
      var endX = e.changedTouches && e.changedTouches[0] ? e.changedTouches[0].clientX : startX;
      var dx = endX - startX;
      startX = null;
      if (Math.abs(dx) < 40) return;
      step(dx > 0 ? -1 : 1);
    });
  }

  function renderPhoto() {
    var shot = photos[index];
    if (!shot) return;
    lbImg.src = shot.getAttribute('data-full') || '';
    lbImg.alt = shot.getAttribute('data-caption') || '';
    var counter = lightbox.querySelector('.lb-count');
    counter.textContent = (index + 1) + ' / ' + photos.length;
    lightbox.querySelector('.lb-prev').hidden = lightbox.querySelector('.lb-next').hidden = photos.length < 2;
    lbCap.replaceChildren();
    var sources = shot.querySelector('template[data-sources]');
    if (sources) {
      var kind = shot.closest('[data-album-panel]').dataset.albumPanel;
      lbCap.append(window.t('albums.from') + ' ', sources.content.cloneNode(true));
      var hint = document.createElement('span');
      hint.className = 'lb-hint';
      hint.textContent = window.t(kind === 'note-photos' ? 'albums.readNote' : 'albums.read');
      lbCap.append(hint);
    } else {
      lbCap.textContent = [shot.dataset.date, shot.dataset.caption].filter(Boolean).join(' · ');
    }
    lbCap.hidden = !lbCap.textContent;
  }

  function openLightbox(shot) {
    ensureLightbox();
    // 相册里的照片和碎念九宫格共用灯箱，各自在一组内左右切换
    var group = shot.closest('[data-album-panel]') || shot.closest('[data-note-gallery]');
    if (!group) return;
    photos = Array.prototype.slice.call(group.querySelectorAll('[data-full]'));
    index = photos.indexOf(shot);
    if (index < 0) index = 0;
    renderPhoto();
    ['close', 'prev', 'next'].forEach(function (name) {
      lightbox.querySelector('.lb-' + name).setAttribute('aria-label', window.t('albums.' + name));
    });
    lightbox.hidden = false;
    lightbox.showModal();
    document.body.style.overflow = 'hidden';
  }

  function closeLightbox() {
    if (!lightbox || !lightbox.open) return;
    lightbox.close();
    lightbox.hidden = true;
    lbImg.removeAttribute('src');
    lbCap.replaceChildren();
    photos = [];
    document.body.style.overflow = '';
  }

  function step(delta) {
    if (!photos.length) return;
    index = (index + delta + photos.length) % photos.length;
    renderPhoto();
  }

  function syncRoute() {
    var el = root();
    if (!el) {
      closeLightbox();
      return;
    }
    closeLightbox();
    var id = decodeURIComponent(location.hash.replace(/^#/, ''));
    if (id) showAlbum(id, false);
    else showOverview(false);
  }

  function bind() {
    if (window.__galleryBound) return;
    window.__galleryBound = true;

    document.addEventListener('click', function (event) {
      if (!event.target || !event.target.closest) return;
      var el = root();
      if (el) {
        var toggle = event.target.closest('.album-views button');
        if (toggle && el.contains(toggle)) {
          setView(toggle.closest('[data-album-panel]'), toggle.dataset.view, true);
          return;
        }
        var card = event.target.closest('[data-album-card]');
        if (card && el.contains(card)) {
          showAlbum(card.getAttribute('data-album-card'), true);
          return;
        }

        var back = event.target.closest('[data-album-back]');
        if (back && el.contains(back)) {
          event.preventDefault();
          showOverview(true);
          return;
        }
      }

      var shot = event.target.closest('[data-full]');
      if (shot && !(lightbox && lightbox.contains(shot))) openLightbox(shot);
    });

    document.addEventListener('keydown', function (event) {
      if (!lightbox || lightbox.hidden) return;
      if (event.key === 'Escape') closeLightbox();
      else if (event.key === 'ArrowLeft') step(-1);
      else if (event.key === 'ArrowRight') step(1);
    });

    window.addEventListener('hashchange', syncRoute);
    document.addEventListener('uilangchange', function () {
      if (lightbox?.open) renderPhoto();
    });
    document.addEventListener('turbo:before-cache', function () {
      closeLightbox();
      flowObserver?.disconnect();
      lightbox?.remove();
      lightbox = null;
    });
    document.addEventListener('turbo:before-render', closeLightbox);
  }

  // 每次 Turbo 换页后重新挂载灯箱并同步路由；相册页额外同步相册路由。
  function boot() {
    if (!root() && !document.querySelector('[data-note-gallery]')) {
      closeLightbox();
      return;
    }
    ensureLightbox();
    if (root()) syncRoute();
  }

  bind();
  document.addEventListener('turbo:load', boot);
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
