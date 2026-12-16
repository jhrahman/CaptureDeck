(function () {
  'use strict';
  var $ = function (s, r) { return (r || document).querySelector(s); };
  var $$ = function (s, r) { return Array.prototype.slice.call((r || document).querySelectorAll(s)); };
  var root = document.documentElement;
  var reduce = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;

  /* Theme: the page head already applied the saved or system choice. */
  var toggle = $('#themeToggle');
  function setTheme(t) {
    root.setAttribute('data-theme', t);
    toggle.setAttribute('aria-label', t === 'light' ? 'Switch to dark mode' : 'Switch to light mode');
    try { localStorage.setItem('cd-theme', t); } catch (e) {}
  }
  toggle.setAttribute('aria-label', root.getAttribute('data-theme') === 'light' ? 'Switch to dark mode' : 'Switch to light mode');
  toggle.addEventListener('click', function () { setTheme(root.getAttribute('data-theme') === 'light' ? 'dark' : 'light'); });

  /* The real latest version and size on the download buttons; the link itself always points at releases/latest. */
  if (window.fetch) {
    fetch('https://api.github.com/repos/jhrahman/CaptureDeck/releases/latest')
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (j) {
        if (!j || !j.tag_name) return;
        var dmg = (j.assets || []).filter(function (a) { return a.name === 'CaptureDeck.dmg'; })[0];
                var v = 'Version ' + j.tag_name.replace(/^v/, '') + (dmg ? ', ' + (dmg.size / 1048576).toFixed(1) + ' MB' : '');
        var a = $('#dlSub'), b = $('#dlSub2');
        if (a) a.textContent = 'Version ' + j.tag_name.replace(/^v/, '') + ' for macOS 13 or later';
        if (b) b.textContent = v;
      })
      .catch(function () {});
  }

  /* Top bar: a rule appears once the page scrolls. */
  var bar = $('#top');
  function onScroll() { bar.classList.toggle('scrolled', window.scrollY > 8); }
  window.addEventListener('scroll', onScroll, { passive: true });
  onScroll();

  /* Which section is in view. */
  var links = {};
  $$('#nav a[href^="#"]').forEach(function (a) { links[a.getAttribute('href').slice(1)] = a; });
  if ('IntersectionObserver' in window) {
    var spy = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (!e.isIntersecting) return;
        Object.keys(links).forEach(function (k) { links[k].removeAttribute('aria-current'); });
        var a = links[e.target.id];
        if (a) a.setAttribute('aria-current', 'true');
      });
    }, { rootMargin: '-45% 0px -50% 0px' });
    $$('main > section[id]').forEach(function (s) { spy.observe(s); });
  }

  /* Small-screen menu. */
  var menuBtn = $('#menuBtn'), nav = $('#nav');
  function setMenu(open) {
    nav.classList.toggle('open', open);
    menuBtn.setAttribute('aria-expanded', String(open));
    menuBtn.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
    menuBtn.querySelector('path').setAttribute('d', open ? 'M6 6l12 12M18 6L6 18' : 'M4 7h16M4 12h16M4 17h16');
  }
  menuBtn.addEventListener('click', function () { setMenu(!nav.classList.contains('open')); });
  $$('a', nav).forEach(function (a) { a.addEventListener('click', function () { setMenu(false); }); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && nav.classList.contains('open')) { setMenu(false); menuBtn.focus(); } });
  window.addEventListener('resize', function () { if (window.innerWidth > 900) setMenu(false); });

  /* The brand film. It loads only when someone asks for it (27 MB), and the chapters are a clickable timeline. */
  (function () {
    var frame = $('#filmFrame'), video = $('#tvc'), start = $('#filmStart'), note = $('#filmNote'), label = $('#startLabel');
    if (!frame || !video) return;
    var poster = $('.poster', frame);
    var chaps = $$('.chap'), total = parseFloat(video.dataset.dur) || 177;
    var starts = chaps.map(function (c) { return +c.dataset.t; });
    var lite = navigator.connection && navigator.connection.saveData;
    function fmt(t) { t = Math.floor(t); return Math.floor(t / 60) + ':' + String(t % 60).padStart(2, '0'); }
    function load() {
      if (!video.getAttribute('src')) video.src = video.dataset.src;
      video.preload = 'auto';
    }
    function play(at) {
      note.hidden = true;
      load();
      video.hidden = false;
      video.controls = true;
      frame.dataset.state = 'playing';
      if (typeof at === 'number') {
        if (video.readyState >= 1) video.currentTime = at;
        else video.addEventListener('loadedmetadata', function () { video.currentTime = at; }, { once: true });
      } else if (video.ended) video.currentTime = 0;
      var p = video.play();
      if (p && p.catch) p.catch(function () {});          // the native controls are showing: the viewer can press play
    }
    start.addEventListener('click', function () { play(); video.focus({ preventScroll: true }); });
    // A little head start: on intent (not on page load) fetch just the file's header.
    function prefetch() {
      if (lite || video.getAttribute('src')) return;
      video.preload = 'metadata';
      video.src = video.dataset.src;
    }
    start.addEventListener('pointerenter', prefetch);
    start.addEventListener('focus', prefetch);
    chaps.forEach(function (c, i) {
      c.setAttribute('aria-label', 'Chapter ' + (i + 1) + ': ' + c.querySelector('b').textContent + ', from ' + fmt(starts[i]));
      c.addEventListener('click', function (e) { e.preventDefault(); play(+c.dataset.t); });
    });
    // Where the film is: highlight the chapter and fill its timeline segment.
    function sync() {
      var t = video.currentTime || 0, current = -1;
      chaps.forEach(function (c, i) {
        var from = starts[i], to = i + 1 < starts.length ? starts[i + 1] : total;
        if (t >= from) current = i;
        c.style.setProperty('--p', Math.max(0, Math.min(1, (t - from) / (to - from))) * 100 + '%');
      });
      chaps.forEach(function (c, i) {
        if (i === current && frame.dataset.state === 'playing') c.setAttribute('aria-current', 'true');
        else c.removeAttribute('aria-current');
      });
    }
    video.addEventListener('timeupdate', sync);
    video.addEventListener('seeked', sync);
    video.addEventListener('ended', function () {
      frame.dataset.state = 'ended';
      video.controls = false;
      video.hidden = true;
      label.textContent = 'Watch again';
      poster.style.display = 'block';
    });
    video.addEventListener('playing', function () { poster.style.display = ''; });
    video.addEventListener('error', function () {
      if (!video.getAttribute('src')) return;
      note.hidden = false;
      frame.dataset.state = 'idle';
      video.hidden = true;
    });
    sync();
  })();

  /* Editor tabs. */
  (function () {
    var DATA = {
      annotate: { d: 'Point at what matters and say what it is.', img: 'measure', w: 1000, h: 534, name: 'measure.png', size: '2770 × 1480', ar: '2770/1480',
        alt: 'The Measure tool: rulers reading 90.0 mm and 186 mm, stamps, a turned rectangle, and the unit buttons in the options bar',
        tools: ['Rectangle', 'Ellipse', 'Line', 'Arrow', 'Curved arrow', 'Pencil', 'Highlighter', 'Text', 'Speech bubble', 'Step numbers', 'Spotlight', 'Magnifier', 'Stamp', 'Measure'] },
      redact: { d: 'Hide emails, keys, passwords and faces before anything leaves your Mac.', img: 'auto-redact', w: 1600, h: 894, name: 'auto-redact.png', size: '3010 × 1680', ar: '3010/1680',
        alt: 'Auto-redact in the editor: a settings page with an email, two keys and a phone number outlined, and the findings listed in the panel',
        tools: ['Auto-redact', 'Hide Text', 'Redact brush', 'Blur', 'Pixelate', 'Erase'] },
      image: { d: 'Shape the capture to fit where it is going.', img: 'remove-background', w: 1600, h: 1017, name: 'remove-background.png', size: '2770 × 1760', ar: '2770/1760',
        alt: 'Remove background: the subject over a checkerboard, with Keep and Erase brushes in the panel',
        tools: ['Crop', 'Rotate and flip', 'Resize', 'Canvas size', 'Adjust', 'Remove background', 'Extract Text', 'Pick Color'] },
      beautify: { d: 'Turn a plain capture into something worth sharing.', img: 'beautify', w: 1600, h: 993, name: 'beautify.png', size: '2770 × 1720', ar: '2770/1720',
        alt: 'Beautify: a screenshot on a sunset gradient inside a Mac window, with looks along the top and backgrounds and window frames in the panel',
        tools: ['One-click looks', 'Backgrounds', 'Padding', 'Rounded corners', 'Shadow', 'Window frames', 'Social, square and slide sizes'] }
    };
    var tabs = $$('.tab'), panel = $('#tabPanel'), img = $('#editImg');
    function show(id, focus) {
      var t = DATA[id];
      tabs.forEach(function (b) {
        var on = b.dataset.tab === id;
        b.setAttribute('aria-selected', String(on));
        b.tabIndex = on ? 0 : -1;
        if (on && focus) b.focus();
      });
      panel.setAttribute('aria-labelledby', 'tab-' + id);
      $('#tabDesc').textContent = t.d;
      var ul = $('#tabTools'); ul.innerHTML = '';
      t.tools.forEach(function (n) { var li = document.createElement('li'); li.textContent = n; ul.appendChild(li); });
      img.src = 'images/' + t.img + '.webp'; img.width = t.w; img.height = t.h; img.alt = t.alt;
      img.style.setProperty('--ar', t.ar);
      $('#editName').textContent = t.name; $('#editSize').textContent = t.size;
    }
    tabs.forEach(function (b, i) {
      b.addEventListener('click', function () { show(b.dataset.tab); });
      b.addEventListener('keydown', function (e) {
        var k = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key], n;
        if (k) n = (i + k + tabs.length) % tabs.length; else if (e.key === 'Home') n = 0; else if (e.key === 'End') n = tabs.length - 1; else return;
        e.preventDefault(); show(tabs[n].dataset.tab, true);
      });
    });
  })();

  /* Auto-redact demo on a made-up dialog. Everything here is invented; the key is assembled so it is never written out whole. */
  (function () {
    var key = $('#mKey'), mail = $('#mMail'), pw = $('#mPw');
    if (!key) return;
    key.textContent = ['AIza', 'SyDfT3kLm9', 'qp2Rt7Vb4N', 'c8Wz1Yh5Gf', '6Ja0E'].join('');
    var items = [
      { el: key, reason: 'Google API key', tag: 'Key', c: '#FFB020' },
      { el: mail, reason: '', tag: 'Email', c: '#1D87A9' },
      { el: pw, reason: "Next to 'Password'", tag: 'Password', c: '#F15B30' }
    ];
    var status = $('#demoStatus'), list = $('#finds'), scan = $('#scanBtn'), hide = $('#hideBtn'), undo = $('#undoBtn');
    var checks = [];
    function count() { return checks.filter(function (c) { return c.checked; }).length; }
    function label() { var n = count(); hide.textContent = 'Hide ' + n + ' item' + (n === 1 ? '' : 's'); hide.disabled = n === 0; }
    function found() {
      status.textContent = 'Found ' + items.length + '. Left alone: API_KEY in the text above, which is only a placeholder.';
      list.innerHTML = ''; checks = [];
      items.forEach(function (it, i) {
        it.el.style.setProperty('--c', it.c); it.el.classList.add('hit');
        var li = document.createElement('li'), cb = document.createElement('input'), t = document.createElement('div'), tg = document.createElement('span');
        cb.type = 'checkbox'; cb.checked = true; cb.id = 'f' + i;
        cb.setAttribute('aria-label', 'Hide ' + it.tag.toLowerCase() + ' ' + it.el.textContent);
        cb.addEventListener('change', function () { it.el.classList.toggle('hit', cb.checked); label(); });
        t.className = 't';
        var b = document.createElement('b'); b.textContent = it.el.textContent; t.appendChild(b);
        if (it.reason) { var s = document.createElement('span'); s.textContent = it.reason; t.appendChild(s); }
        tg.className = 'tag'; tg.style.setProperty('--c', it.c); tg.textContent = it.tag;
        li.appendChild(cb); li.appendChild(t); li.appendChild(tg); list.appendChild(li); checks.push(cb);
      });
      label(); scan.hidden = true; hide.hidden = false; undo.hidden = true;
    }
    scan.addEventListener('click', function () {
      scan.disabled = true; status.textContent = 'Reading the picture on this Mac…';
      setTimeout(function () { scan.disabled = false; found(); }, reduce ? 0 : 700);
    });
    hide.addEventListener('click', function () {
      items.forEach(function (it, i) { if (checks[i].checked) it.el.classList.add('solid'); });
      checks.forEach(function (c) { c.disabled = true; });
      status.textContent = 'Hidden with a solid cover. Undo puts everything back.';
      hide.hidden = true; undo.hidden = false; undo.focus();
    });
    undo.addEventListener('click', function () {
      items.forEach(function (it) { it.el.classList.remove('solid'); });
      checks.forEach(function (c) { c.disabled = false; });
      status.textContent = 'Back as it was. Choose what to hide.';
      undo.hidden = true; hide.hidden = false; hide.focus();
    });
  })();
})();
