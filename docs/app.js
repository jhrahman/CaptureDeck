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

  /* Hero: draw a capture over the real editor. Sizes are read in the picture's own pixels. */
  (function () {
    var stage = $('#stage'), sel = $('#sel'), read = $('#read'), hint = $('#stageHint');
    if (!stage) return;
    var W = 2770, H = 1440;
    var presets = {
      full: { x: 0, y: 0, w: 1, h: 1, label: W + ' × ' + H },
      region: { x: 0.3482, y: 0.5168, w: 0.2543, h: 0.347 },
      window: { x: 0.2547, y: 0.3279, w: 0.4906, h: 0.5691, label: '1360 × 820', cls: 'window' }
    };
    var buttons = $$('.mode');
    var current = 'window';
    function label(r) { return r.label || Math.round(r.w * W) + ' × ' + Math.round(r.h * H); }
    function place(r, cls) {
      sel.style.left = r.x * 100 + '%'; sel.style.top = r.y * 100 + '%';
      sel.style.width = r.w * 100 + '%'; sel.style.height = r.h * 100 + '%';
      sel.classList.toggle('window', cls === 'window');
      read.textContent = label(r);
      read.classList.toggle('in', r.y < 0.07);
    }
    function choose(name) {
      current = name;
      buttons.forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.mode === name)); });
      place(presets[name], presets[name].cls);
      hint.textContent = 'annotate.png, ' + W + ' × ' + H;
    }
    buttons.forEach(function (b) { b.addEventListener('click', function () { choose(b.dataset.mode); }); });

    /* The one authored moment: the selection draws itself once. */
    if (!reduce) {
      var end = presets.window;
      sel.classList.add('live');
      sel.style.opacity = '0';
      place({ x: end.x, y: end.y, w: 0, h: 0, label: '0 × 0' }, 'window');
      setTimeout(function () {
        sel.classList.remove('live');
        sel.style.opacity = '';
        place(end, 'window');
        var t0 = performance.now();
        (function tick(now) {
          var p = Math.min(1, (now - t0) / 700), e = 1 - Math.pow(1 - p, 4);
          read.textContent = Math.round(1360 * e) + ' × ' + Math.round(820 * e);
          if (p < 1) requestAnimationFrame(tick); else read.textContent = end.label;
        })(t0);
      }, 450);
    }

    /* Drag to draw your own region (mouse and pen; touch keeps scrolling the page). */
    var start = null;
    function pt(e) {
      var b = stage.getBoundingClientRect();
      return { x: Math.min(1, Math.max(0, (e.clientX - b.left) / b.width)), y: Math.min(1, Math.max(0, (e.clientY - b.top) / b.height)) };
    }
    stage.addEventListener('pointerdown', function (e) {
      if (e.pointerType === 'touch' || e.button !== 0) return;
      start = pt(e);
      stage.setPointerCapture(e.pointerId);
      sel.classList.add('live');
      buttons.forEach(function (b) { b.setAttribute('aria-pressed', 'false'); });
      place({ x: start.x, y: start.y, w: 0, h: 0 }, '');
      e.preventDefault();
    });
    stage.addEventListener('pointermove', function (e) {
      if (!start) return;
      var p = pt(e);
      place({ x: Math.min(start.x, p.x), y: Math.min(start.y, p.y), w: Math.abs(p.x - start.x), h: Math.abs(p.y - start.y) }, '');
    });
    function end(e) {
      if (!start) return;
      var p = pt(e), tiny = Math.abs(p.x - start.x) < 0.012 || Math.abs(p.y - start.y) < 0.012;
      start = null;
      sel.classList.remove('live');
      if (tiny) choose(current);
      else hint.textContent = 'Your region, ' + read.textContent + '. Esc resets it.';
    }
    stage.addEventListener('pointerup', end);
    stage.addEventListener('pointercancel', end);
    stage.addEventListener('lostpointercapture', end);
    document.addEventListener('keydown', function (e) {
      if (e.key !== 'Escape' || document.getElementById('theater').open) return;
      start = null; sel.classList.remove('live'); choose('window');
    });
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

  /* The film. */
  (function () {
    var dlg = $('#theater'), video = $('#tvc'), open = $('#openTheater');
    if (!dlg || !dlg.showModal) { if (open) open.addEventListener('click', function () { window.location.href = 'tvc/capturedeck-tvc.mp4'; }); return; }
    open.addEventListener('click', function () {
      if (!video.src) video.src = video.dataset.src;
      dlg.showModal();
      video.play().catch(function () {});
    });
    $('#closeTheater').addEventListener('click', function () { dlg.close(); });
    dlg.addEventListener('click', function (e) { if (e.target === dlg) dlg.close(); });
    dlg.addEventListener('close', function () { video.pause(); });
  })();
})();
