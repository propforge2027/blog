(function () {
  var player = null;
  var titleEl = null;
  var toggleBtn = null;
  var closeBtn = null;
  var tracks = null;
  var home = '';
  var currentId = null;
  var PREF = 'music-pref';
  var pref = localStorage.getItem(PREF) || '';
  var userPaused = pref !== '';
  var off = pref === 'off';
  var audio = window.__musicAudio || null;

  function load() {
    player = document.getElementById('music-player');
    if (!player) return false;

    if (tracks === null) {
      try {
        tracks = JSON.parse(player.getAttribute('data-tracks') || '[]');
      } catch (e) {
        tracks = [];
      }
      if (!Array.isArray(tracks)) tracks = [];
      home = player.getAttribute('data-home') || '';
    }

    titleEl = document.getElementById('player-title');
    toggleBtn = document.getElementById('player-toggle');
    closeBtn = document.getElementById('player-close');

    if (toggleBtn && !toggleBtn.dataset.bound) {
      toggleBtn.dataset.bound = '1';
      toggleBtn.addEventListener('click', toggle);
    }
    if (closeBtn && !closeBtn.dataset.bound) {
      closeBtn.dataset.bound = '1';
      closeBtn.addEventListener('click', close);
    }
    return true;
  }

  function find(id) {
    if (!id) return null;
    for (var i = 0; i < tracks.length; i++) {
      if (tracks[i] && tracks[i].id === id) return tracks[i];
    }
    return null;
  }

  function ensureAudio() {
    if (audio) return;
    audio = window.__musicAudio = new Audio();
    audio.loop = true;
    audio.volume = 0.5;
    audio.addEventListener('play', render);
    audio.addEventListener('pause', render);
  }

  function render() {
    if (!player) return;
    if (!audio || !currentId) {
      player.hidden = true;
      return;
    }
    player.hidden = false;
    player.classList.toggle('off', off);

    var en = window.__lang === 'en';
    var track = find(currentId);
    if (titleEl) titleEl.textContent = track ? track.title : '';

    if (off) {
      if (toggleBtn) {
        toggleBtn.textContent = '♪';
        toggleBtn.setAttribute('aria-label', en ? 'Enable music' : '开启音乐');
      }
      return;
    }

    var playing = !audio.paused;
    if (toggleBtn) {
      toggleBtn.textContent = playing ? '❚❚' : '▶';
      toggleBtn.setAttribute('aria-label', playing ? (en ? 'Pause' : '暂停') : (en ? 'Play' : '播放'));
    }
  }

  function tryPlay() {
    if (!audio) return;
    var p = audio.play();
    if (p && p.catch) p.catch(function () { render(); });
  }

  function toggle() {
    if (!audio || !currentId) return;

    if (off) {
      off = false;
      userPaused = false;
      localStorage.removeItem(PREF);
      tryPlay();
    } else if (audio.paused) {
      userPaused = false;
      localStorage.removeItem(PREF);
      tryPlay();
    } else {
      userPaused = true;
      localStorage.setItem(PREF, 'paused');
      audio.pause();
    }
    render();
  }

  function close() {
    if (!audio || !currentId) return;
    off = true;
    userPaused = true;
    audio.pause();
    localStorage.setItem(PREF, 'off');
    render();
  }

  function sync() {
    if (!load()) return;
    ensureAudio();

    var pageId = document.body.getAttribute('data-music') || '';
    var track = find(pageId) || find(home);

    if (!track) {
      if (audio) audio.pause();
      currentId = null;
      player.hidden = true;
      return;
    }

    if (track.id !== currentId) {
      currentId = track.id;
      audio.src = track.src;
      audio.load();
      if (!userPaused) tryPlay();
    }
    render();
  }

  function onGesture(e) {
    if (e.target && e.target.closest && e.target.closest('#music-player')) return;
    if (audio && currentId && audio.paused && !userPaused && !off) tryPlay();
  }

  document.addEventListener('pointerdown', onGesture);
  document.addEventListener('keydown', onGesture);

  if (window.Turbo) document.addEventListener('turbo:load', sync);
  else if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', sync);
  else sync();
})();
