(function () {
  var root = document.documentElement;
  var toggle = document.getElementById('themeToggle');
  function setTheme(t) {
    if (root.hasAttribute('data-theme')) { root.classList.add('theming'); setTimeout(function () { root.classList.remove('theming'); }, 400); }
    root.setAttribute('data-theme', t);
    toggle.setAttribute('aria-label', t === 'light' ? 'Switch to dark mode' : 'Switch to light mode');
    try { localStorage.setItem('cd-theme', t); } catch (e) {}
  }
  var saved = null;
  try { saved = localStorage.getItem('cd-theme'); } catch (e) {}
  setTheme(saved || (window.matchMedia && matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark'));
  toggle.addEventListener('click', function () { setTheme(root.getAttribute('data-theme') === 'light' ? 'dark' : 'light'); });

  var TABS = {
    annotate: ['Annotate', 'Point at what matters and say what it is.', ['Rectangle', 'Ellipse', 'Line', 'Arrow', 'Curved arrow', 'Pencil', 'Highlighter', 'Text', 'Speech bubble', 'Step numbers', 'Spotlight', 'Magnifier', 'Stamp', 'Measure']],
    redact: ['Redact', 'Hide emails, keys, passwords and faces before anything leaves your Mac.', ['Auto-redact', 'Hide Text', 'Redact brush', 'Blur', 'Pixelate', 'Erase']],
    image: ['Image', 'Shape the capture to fit where it is going.', ['Crop', 'Rotate and flip', 'Resize', 'Canvas size', 'Adjust', 'Remove background', 'Extract Text', 'Pick Color']],
    beautify: ['Beautify', 'Turn a plain capture into something worth sharing.', ['One-click looks', 'Backgrounds', 'Padding', 'Rounded corners', 'Shadow', 'Window frames', 'Social, square and slide sizes']]
  };
  var tabBtns = document.querySelectorAll('.tab');
  var swapTimer;
  function fillTab(id) {
    var t = TABS[id];
    document.getElementById('tabTitle').textContent = t[0];
    document.getElementById('tabDesc').textContent = t[1];
    var box = document.getElementById('tabTools');
    box.innerHTML = '';
    t[2].forEach(function (name) {
      var s = document.createElement('span');
      s.textContent = name;
      s.style.cssText = 'border:1px solid var(--border);background:var(--surface2);border-radius:10px;padding:10px 16px;font-size:15px;font-weight:500';
      box.appendChild(s);
    });
  }
  function showTab(id, instant) {
    tabBtns.forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.tab === id)); });
    clearTimeout(swapTimer);
    if (instant) { fillTab(id); return; }
    document.body.classList.add('tab-swap');
    swapTimer = setTimeout(function () { fillTab(id); document.body.classList.remove('tab-swap'); }, 160);
  }
  tabBtns.forEach(function (b) { b.addEventListener('click', function () { showTab(b.dataset.tab); }); });
  showTab('annotate', true);

  var theater = document.getElementById('theater');
  var video = document.getElementById('tvc');
  var opener = document.getElementById('openTheater');
  function openTheater() {
    video.src = video.dataset.src;
    theater.hidden = false;
    video.play().catch(function () {});
    theater.querySelector('[data-close].ghost').focus();
  }
  function closeTheater() {
    video.pause();
    theater.hidden = true;
    opener.focus();
  }
  opener.addEventListener('click', openTheater);
  theater.querySelectorAll('[data-close]').forEach(function (b) { b.addEventListener('click', closeTheater); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !theater.hidden) closeTheater(); });

  // Show the real latest version on the button; the link itself always points at releases/latest.
  var sub = document.getElementById('dlSub');
  if (sub && window.fetch) {
    fetch('https://api.github.com/repos/jhrahman/CaptureDeck/releases/latest')
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (j) { if (j && j.tag_name) sub.textContent = 'Version ' + j.tag_name.replace(/^v/, '') + ' · macOS 13 or later'; })
      .catch(function () {});
  }

  // Sticky bar: border and shadow appear once the page scrolls.
  var bar = document.getElementById('topbar');
  function onScroll() { bar.classList.toggle('scrolled', window.scrollY > 8); }
  window.addEventListener('scroll', onScroll, { passive: true });
  onScroll();

  // "#top" scrolls to the very top and keeps the URL tidy.
  document.querySelectorAll('a[href="#top"]').forEach(function (a) {
    a.addEventListener('click', function (e) { e.preventDefault(); window.scrollTo({ top: 0, behavior: 'smooth' }); history.replaceState(null, '', location.pathname); });
  });

  // Reveal sections as they enter the viewport.
  var reduce = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
  var targets = document.querySelectorAll('#features > *, #features > div:last-child > div, #editor > *, section:not(#top):not(#features):not(#editor) > *, #open > div > div, #film');
  targets.forEach(function (el, i) { el.classList.add('rv'); });
  document.querySelectorAll('#features > div:last-child > div, #open > div > div').forEach(function (el, i) { el.style.setProperty('--d', (i % 3) * 0.1 + 's'); });
  if (!('IntersectionObserver' in window) || reduce) {
    targets.forEach(function (el) { el.classList.add('in'); });
  } else {
    var revealIO = new IntersectionObserver(function (es) {
      es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('in'); revealIO.unobserve(e.target); (function (el) { setTimeout(function () { el.classList.remove('rv', 'in'); el.style.removeProperty('--d'); }, 1000); })(e.target); } });
    }, { threshold: 0.12, rootMargin: '0px 0px -40px 0px' });
    targets.forEach(function (el) { revealIO.observe(el); });
  }

  // Highlight the nav link of the section in view.
  var links = {};
  var allLinks = [];
  document.querySelectorAll('.nav a[href^="#"], .menu a[href^="#"]').forEach(function (l) { var id = l.getAttribute('href').slice(1); (links[id] = links[id] || []).push(l); });
  var ids = Object.keys(links).filter(function (id) { return id !== 'top' && document.getElementById(id); });
  function spy() {
    var y = window.scrollY + 140, cur = null;
    ids.forEach(function (id) { if (document.getElementById(id).getBoundingClientRect().top + window.scrollY <= y) cur = id; });
    Object.keys(links).forEach(function (id) { links[id].forEach(function (l) { if (id === cur) l.setAttribute('aria-current', 'true'); else l.removeAttribute('aria-current'); }); });
  }
  window.addEventListener('scroll', spy, { passive: true });
  spy();

  // Mobile menu: left button, animated panel, dimmed backdrop.
  var mb = document.getElementById('menuBtn'), mp = document.getElementById('menuPanel'), scrim = document.getElementById('scrim');
  var ICON_OPEN = 'M6 6l12 12M18 6L6 18', ICON_CLOSED = 'M4 7h16M4 12h16M4 17h16';
  function setMenu(open) {
    mp.classList.toggle('open', open);
    scrim.classList.toggle('show', open);
    mp.setAttribute('aria-hidden', String(!open));
    mb.setAttribute('aria-expanded', String(open));
    mb.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
    mb.querySelector('path').setAttribute('d', open ? ICON_OPEN : ICON_CLOSED);
  }
  var isOpen = function () { return mp.classList.contains('open'); };
  mb.addEventListener('click', function (e) { e.stopPropagation(); setMenu(!isOpen()); });
  scrim.addEventListener('click', function () { setMenu(false); });
  mp.querySelectorAll('a').forEach(function (l) { l.addEventListener('click', function () { setMenu(false); }); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && isOpen()) { setMenu(false); mb.focus(); } });
  window.addEventListener('resize', function () { if (window.innerWidth > 700 && isOpen()) setMenu(false); });
  window.addEventListener('scroll', function () { if (isOpen() && Math.abs(window.scrollY - lastY) > 60) setMenu(false); }, { passive: true });
  var lastY = 0;
  mb.addEventListener('click', function () { lastY = window.scrollY; });
})();
