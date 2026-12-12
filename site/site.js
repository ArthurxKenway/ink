// Fills the download links from the latest GitHub release, and points the
// visitor at the build for their system. Without JavaScript, or if GitHub
// can't be reached, every link still goes to the releases page.
(function () {
  // On GitHub Pages the address says whose site this is: owner.github.io/repo.
  var owner = 'ArthurxKenway', repo = 'ink';
  var host = location.hostname.match(/^([\w-]+)\.github\.io$/);
  if (host) {
    owner = host[1];
    var first = location.pathname.split('/')[1];
    if (first) repo = first;
  }
  var base = 'https://github.com/' + owner + '/' + repo;

  document.querySelectorAll('[data-repo-link]').forEach(function (a) {
    a.href = base + (a.getAttribute('data-path') || '');
  });

  // Which system is this?
  var ua = navigator.userAgent;
  var os = /Windows/i.test(ua) ? 'windows' : (/Linux/i.test(ua) && !/Android/i.test(ua)) ? 'linux' : null;
  if (os) {
    var card = document.querySelector('.card[data-os="' + os + '"]');
    if (card) card.classList.add('mine');
    var hero = document.getElementById('hero-download');
    hero.textContent = 'Download for ' + (os === 'windows' ? 'Windows' : 'Linux');
  }

  function size(bytes) { return bytes ? '· ' + Math.round(bytes / 1048576) + ' MB' : ''; }
  function set(sel, fn) { document.querySelectorAll(sel).forEach(fn); }

  fetch('https://api.github.com/repos/' + owner + '/' + repo + '/releases/latest', { headers: { Accept: 'application/vnd.github+json' } })
    .then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); })
    .then(function (rel) {
      var version = String(rel.tag_name || '').replace(/^v/i, '');
      set('[data-version]', function (e) { e.textContent = version; });
      if (rel.published_at) {
        var d = new Date(rel.published_at);
        set('[data-date]', function (e) { e.textContent = ', released ' + d.toLocaleDateString(undefined, { day: 'numeric', month: 'long', year: 'numeric' }); });
      }
      if (rel.html_url) set('[data-notes]', function (e) { e.href = rel.html_url; });
      var find = {
        windows: function (n) { return /^InkSetup-.*\.exe$/i.test(n); },
        linux: function (n) { return /linux-x64\.tar\.gz$/i.test(n); },
      };
      var urls = {};
      (rel.assets || []).forEach(function (a) {
        Object.keys(find).forEach(function (k) {
          if (!find[k](a.name)) return;
          urls[k] = a.browser_download_url;
          set('[data-asset="' + k + '"]', function (e) { e.href = a.browser_download_url; });
          set('[data-name="' + k + '"]', function (e) { e.textContent = a.name; });
          set('[data-size="' + k + '"]', function (e) { e.textContent = size(a.size); });
        });
      });
      if (os && urls[os]) document.getElementById('hero-download').href = urls[os];
    })
    .catch(function () {
      document.getElementById('hero-meta').textContent = 'No account needed';
      set('.download .sub', function (e) { e.innerHTML = 'The latest version is on <a href="' + base + '/releases/latest">the releases page</a>.'; });
    });
})();
