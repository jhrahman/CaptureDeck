(function () {
  var root = document.documentElement;
  var toggle = document.getElementById('themeToggle');
  function setTheme(t) {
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
    redact: ['Redact', 'Hide emails, keys and faces before anything leaves your Mac.', ['Auto-redact', 'Hide Text', 'Redact brush', 'Blur', 'Pixelate', 'Erase']],
    image: ['Image', 'Shape the capture to fit where it is going.', ['Crop', 'Rotate and flip', 'Resize', 'Canvas size', 'Adjust', 'Remove background', 'Extract Text', 'Pick Color']],
    beautify: ['Beautify', 'Turn a plain capture into something worth sharing.', ['One-click looks', 'Backgrounds', 'Padding', 'Rounded corners', 'Shadow', 'Window frames', 'Social, square and slide sizes']]
  };
  var tabBtns = document.querySelectorAll('.tab');
  function showTab(id) {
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
    tabBtns.forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.tab === id)); });
  }
  tabBtns.forEach(function (b) { b.addEventListener('click', function () { showTab(b.dataset.tab); }); });
  showTab('annotate');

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
})();
