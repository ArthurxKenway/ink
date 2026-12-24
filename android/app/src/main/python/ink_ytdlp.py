"""Runs yt-dlp's release file (a zip of its Python code) inside Ink, one call per run.

Several runs can be going at once, so nothing is printed to the real stdout: each run's
YoutubeDL is made while sys.stdout points at its own writer, which yt-dlp then keeps.
"""
import importlib
import sys
import threading

_lock = threading.RLock()
_loaded = None


class _Stopped(BaseException):
    """Ink no longer wants this run's answer. Not an Exception, so yt-dlp doesn't retry."""


class _Writer:
    encoding = 'utf-8'
    errors = 'replace'
    mode = 'w'

    def __init__(self, send, killed):
        self._send, self._killed, self._part = send, killed, ''

    def write(self, text):
        if self._killed():
            raise _Stopped()
        self._part += text
        *lines, self._part = self._part.split('\n')
        for line in lines:
            self._send(line.rstrip('\r'))
        return len(text)

    def finish(self):
        if self._part and not self._killed():
            self._send(self._part)
        self._part = ''

    def flush(self):
        pass

    def isatty(self):
        return False


def _load(path):
    """Imports yt-dlp from `path`, replacing one loaded from an older file."""
    global _loaded
    if _loaded != path:
        # yt-dlp patches urllib3 as it loads, and a second copy trips over the first one's patches.
        old = ('yt_dlp', 'yt_dlp_ejs', 'requests', 'urllib3')
        for name in [n for n in sys.modules if n.split('.')[0] in old]:
            del sys.modules[name]
        if _loaded in sys.path:
            sys.path.remove(_loaded)
        sys.path.insert(0, path)
        importlib.invalidate_caches()
        _loaded = path
    return importlib.import_module('yt_dlp')


def run(path, args, sink):
    out = _Writer(sink.out, sink.killed)
    err = _Writer(sink.err, sink.killed)
    code = 1
    try:
        with _lock:
            saved = sys.stdout, sys.stderr
            sys.stdout, sys.stderr = out, err
            try:
                yt_dlp = _load(path)
                parsed = yt_dlp.parse_options([str(a) for a in args])
                options = dict(parsed.ydl_opts)

                def check(_):
                    if sink.killed():
                        raise _Stopped()

                options['progress_hooks'] = [check]
                ydl = yt_dlp.YoutubeDL(options)
            finally:
                sys.stdout, sys.stderr = saved
        with ydl:
            code = ydl.download(list(parsed.urls))
        out.finish()
    except _Stopped:
        return 130
    except SystemExit as e:
        code = e.code if isinstance(e.code, int) else 1
        out.finish()
    except Exception as e:  # yt-dlp reports its own errors; this is anything else
        if not sink.killed():
            sink.err('ERROR: %s' % e)
    try:
        err.finish()
    except _Stopped:
        pass
    return int(code or 0)
