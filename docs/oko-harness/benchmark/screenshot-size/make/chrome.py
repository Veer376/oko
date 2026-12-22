"""Headless Chrome over its debugging pipe, with a temporary profile: no window, no network port, no packages.

    page.html ─► open ─► fonts and pictures loaded ─► marks read from the page (points) ─► PNG at the screen's own pixels
"""

import base64
import json
import os
from pathlib import Path
import subprocess
import tempfile

BINARY = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

MARKS = """
(async () => {
  await document.fonts.ready;
  await Promise.all([...document.images].map(i => i.decode().catch(() => {})));
  const urls = new Set([...document.querySelectorAll('.pic')].map(e => getComputedStyle(e).backgroundImage).concat(getComputedStyle(document.body).backgroundImage)
    .map(u => (u.match(/url\\("(.+?)"\\)/) || [])[1]).filter(Boolean));
  await Promise.all([...urls].map(u => { const i = new Image(); i.src = u; return i.decode().catch(() => {}); }));
  const box = e => { const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height].map(v => Math.round(v * 100) / 100); };
  const seen = (e, x, y) => { const top = document.elementFromPoint(x, y); return !!top && (e.contains(top) || top.contains(e)); };
  const out = {};
  for (const e of document.querySelectorAll('[data-q]')) {
    const [x, y, w, h] = box(e), key = e.dataset.q;
    let deep = e; while (deep.children.length === 1 && deep.innerText === deep.children[0].innerText) deep = deep.children[0];
    out[key] = { box: [x, y, w, h], font: parseFloat(getComputedStyle(deep).fontSize), text: (e.innerText || '').trim().slice(0, 120), twice: key in out,
      hidden: [[.5, .5], [.02, .5], [.98, .5], [.5, .1], [.5, .9]].filter(([a, b]) => !seen(e, x + w * a, y + h * b)).length,
      beside: [...document.querySelectorAll(`[data-g="${key}"]`)].filter(o => o !== e).map(box) };
  }
  return out;
})()
"""


class Chrome:
    def __enter__(self):
        self.profile = tempfile.TemporaryDirectory(prefix="oko-screens-", ignore_cleanup_errors=True)
        read_command, self.write_command = os.pipe()
        self.read_reply, write_reply = os.pipe()
        def wire():
            # Chrome reads commands on descriptor 3 and answers on 4. Copy up first so neither overwrites the other.
            a, b = os.dup2(read_command, 60), os.dup2(write_reply, 61)
            os.dup2(a, 3); os.dup2(b, 4)
        self.process = subprocess.Popen([BINARY, "--headless=new", "--remote-debugging-pipe", f"--user-data-dir={self.profile.name}",
            "--no-first-run", "--no-default-browser-check", "--disable-extensions", "--disable-background-networking", "--mute-audio",
            "--hide-scrollbars", "--force-color-profile=srgb", "--allow-file-access-from-files", "about:blank"],
            preexec_fn=wire, close_fds=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        os.close(read_command); os.close(write_reply)
        self.count, self.buffer = 0, b""
        target = self.call("Target.createTarget", {"url": "about:blank"})["targetId"]
        self.session = self.call("Target.attachToTarget", {"targetId": target, "flatten": True})["sessionId"]
        self.call("Page.enable")
        return self

    def __exit__(self, *_):
        try: self.call("Browser.close")
        except Exception: pass
        self.process.wait(timeout=20)
        self.profile.cleanup()

    def receive(self):
        while b"\0" not in self.buffer:
            chunk = os.read(self.read_reply, 1 << 20)
            if not chunk: raise RuntimeError("Chrome closed")
            self.buffer += chunk
        message, self.buffer = self.buffer.split(b"\0", 1)
        return json.loads(message)

    def call(self, method, params=None):
        self.count += 1
        message = {"id": self.count, "method": method, "params": params or {}}
        if getattr(self, "session", None) and not method.startswith(("Target.", "Browser.")): message["sessionId"] = self.session
        os.write(self.write_command, json.dumps(message).encode() + b"\0")
        while True:
            reply = self.receive()
            if reply.get("id") == self.count:
                if "error" in reply: raise RuntimeError(f"{method}: {reply['error']}")
                return reply["result"]

    def render(self, html: Path, png: Path, size, scale):
        """Writes the PNG and returns {mark: {box, font, text, hidden, beside}} in points."""
        self.call("Emulation.setDeviceMetricsOverride", {"width": size[0], "height": size[1], "deviceScaleFactor": scale, "mobile": False})
        self.call("Page.navigate", {"url": html.as_uri()})
        while True:
            state = self.call("Runtime.evaluate", {"expression": "document.readyState + location.href"})["result"]["value"]
            if state == "complete" + html.as_uri(): break
        reply = self.call("Runtime.evaluate", {"expression": MARKS, "awaitPromise": True, "returnByValue": True})
        if "exceptionDetails" in reply: raise RuntimeError(str(reply["exceptionDetails"])[:600])
        shot = self.call("Page.captureScreenshot", {"format": "png", "captureBeyondViewport": False})
        png.write_bytes(base64.b64decode(shot["data"]))
        return reply["result"]["value"]
