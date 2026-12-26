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
  var os = /Windows/i.test(ua) ? 'windows' : /Android/i.test(ua) ? 'android' : /Linux/i.test(ua) ? 'linux' : null;
  var direct = {
    windows: base + '/releases/latest/download/Ink-windows-x64-setup.exe',
    linux: base + '/releases/latest/download/Ink-linux-x64.tar.gz',
    android: base + '/releases/latest/download/Ink-android-arm64.apk',
  };
  if (os) {
    var card = document.querySelector('.card[data-os="' + os + '"]');
    if (card) card.classList.add('mine');
    var hero = document.getElementById('hero-download');
    hero.textContent = 'Download for ' + { windows: 'Windows', linux: 'Linux', android: 'Android' }[os];
    hero.href = direct[os];
  }

  // Copy buttons on commands. The command line follows the address this page is on.
  var cmd = document.getElementById('linux-cmd');
  if (cmd && host) cmd.textContent = 'curl -fsSL ' + location.origin + '/' + repo + '/install.sh | sh';
  document.querySelectorAll('[data-copy]').forEach(function (b) {
    b.addEventListener('click', function () {
      var text = document.getElementById(b.getAttribute('data-copy')).textContent;
      navigator.clipboard.writeText(text).then(function () {
        b.textContent = 'Copied';
        setTimeout(function () { b.textContent = 'Copy'; }, 1600);
      });
    });
  });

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
        windows: function (n) { return n === 'Ink-windows-x64-setup.exe'; },
        linux: function (n) { return n === 'Ink-linux-x64.tar.gz'; },
        android: function (n) { return n === 'Ink-android-arm64.apk'; },
      };
      (rel.assets || []).forEach(function (a) {
        Object.keys(find).forEach(function (k) {
          if (!find[k](a.name)) return;
          set('[data-size="' + k + '"]', function (e) { e.textContent = size(a.size); });
        });
      });
    })
    .catch(function () {
      // GitHub's lookup is rate-limited; the download links work without it.
      document.getElementById('hero-meta').textContent = 'No account needed';
      set('.download .sub', function (e) { e.innerHTML = 'The latest version. <a href="' + base + '/releases/latest">What’s new</a>'; });
    });
})();
