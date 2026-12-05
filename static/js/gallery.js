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

  function showOverview(push) {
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
    if (push && location.hash !== '#' + id) location.hash = id;
    window.scrollTo(0, 0);
  }

  function ensureLightbox() {
    if (lightbox) return;
    lightbox = document.createElement('div');
    lightbox.className = 'lightbox';
    lightbox.hidden = true;
    lightbox.innerHTML =
      '<button type="button" class="lb-close" aria-label="关闭">✕</button>' +
      '<button type="button" class="lb-prev" aria-label="上一张">‹</button>' +
      '<button type="button" class="lb-next" aria-label="下一张">›</button>' +
      '<figure><img alt=""><figcaption></figcaption></figure>';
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
    var parts = [];
    var date = shot.getAttribute('data-date') || '';
    var cap = shot.getAttribute('data-caption') || '';
    if (date) parts.push(date);
    if (cap) parts.push(cap);
    lbCap.textContent = parts.join(' · ');
    lbCap.hidden = parts.length === 0;
  }

  function openLightbox(shot) {
    var panel = shot.closest('[data-album-panel]');
    if (!panel) return;
    photos = Array.prototype.slice.call(panel.querySelectorAll('[data-photo]'));
    index = photos.indexOf(shot);
    if (index < 0) index = 0;
    renderPhoto();
    lightbox.hidden = false;
    document.body.style.overflow = 'hidden';
  }

  function closeLightbox() {
    if (!lightbox || lightbox.hidden) return;
    lightbox.hidden = true;
    lbImg.removeAttribute('src');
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
    var id = decodeURIComponent(location.hash.replace(/^#/, ''));
    if (id) showAlbum(id, false);
    else showOverview(false);
  }

  function bind() {
    ensureLightbox();

    document.addEventListener('click', function (event) {
      var el = root();
      if (!el || !event.target || !event.target.closest) return;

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

      var shot = event.target.closest('[data-photo]');
      if (shot && el.contains(shot)) openLightbox(shot);
    });

    document.addEventListener('keydown', function (event) {
      if (!lightbox || lightbox.hidden) return;
      if (event.key === 'Escape') closeLightbox();
      else if (event.key === 'ArrowLeft') step(-1);
      else if (event.key === 'ArrowRight') step(1);
    });

    window.addEventListener('hashchange', syncRoute);
    document.addEventListener('turbo:before-render', closeLightbox);

    syncRoute();
  }

  document.addEventListener('turbo:load', syncRoute);
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', bind);
  else bind();
})();
