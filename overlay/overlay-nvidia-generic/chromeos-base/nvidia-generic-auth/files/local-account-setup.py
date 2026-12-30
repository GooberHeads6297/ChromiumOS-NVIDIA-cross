#!/usr/bin/env python3
# Copyright 2026 The ChromiumOS-NVIDIA-cross Authors
# First-boot HTTP UI on 127.0.0.1:17891.
# Installed disk: localuser@localhost password (AuthFactor local-password).
# Disk install is host-side only (compile on one disk, write another).
# Do not use Chrome "Create local account" → Next.

from __future__ import annotations

import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

HOST = "127.0.0.1"
PORT = 17891
HELPER = "/usr/sbin/create-local-account.sh"
GAIA_HELPER = "/usr/sbin/disable-gaia-after-local-account"
MARKER = "/var/lib/nvidia-generic-auth/local-account-setup.done"
LOG = "/mnt/stateful_partition/unencrypted/local-account-setup.log"
FIXED_USER = "localuser@localhost"
KEY_LABEL = "local-password"

PAGE = r"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1"/>
<title>nvidia-generic setup</title>
<style>
  :root { --bg:#0f1419; --card:#1a2332; --text:#e7ecf3; --muted:#9aa7b8;
          --accent:#3d9cf0; --accent2:#2a6fad; --err:#f07178; --ok:#7fd99a; --warn:#e0b45c; }
  * { box-sizing: border-box; }
  body { margin:0; min-height:100vh; font-family: "Segoe UI", system-ui, sans-serif;
         background: radial-gradient(1200px 600px at 20% -10%, #1c3a5a 0%, transparent 55%),
                     var(--bg); color: var(--text);
         display:flex; align-items:flex-start; justify-content:center; padding:24px; }
  main { width:min(640px, 100%); background: color-mix(in srgb, var(--card) 92%, black);
         border:1px solid #2c3a4f; border-radius:16px; padding:28px;
         box-shadow: 0 24px 60px rgba(0,0,0,.45); }
  h1 { margin:0 0 6px; font-size:1.45rem; }
  p.lead { margin:0 0 18px; color:var(--muted); font-size:.95rem; line-height:1.45; }
  section { margin-top:22px; padding-top:18px; border-top:1px solid #2c3a4f; }
  label { display:block; font-size:.8rem; color:var(--muted); margin:12px 0 6px; }
  input { width:100%; padding:12px 14px; border-radius:10px; border:1px solid #334155;
          background:#0c121a; color:var(--text); font-size:1rem; }
  button { margin-top:14px; width:100%; padding:12px 16px; border:0; border-radius:10px;
           background: linear-gradient(180deg, var(--accent), var(--accent2));
           color:white; font-weight:600; font-size:1rem; cursor:pointer; }
  button:disabled { opacity:.55; cursor:wait; }
  .msg { margin-top:14px; font-size:.9rem; min-height:1.2em; white-space:pre-wrap; }
  .msg.err { color:var(--err); } .msg.ok { color:var(--ok); }
  .foot { margin-top:16px; font-size:.75rem; color:var(--muted); line-height:1.4; }
</style>
</head>
<body>
<main>
  <h1>nvidia-generic setup</h1>
  <p class="lead">No Google account. Set the password for
  <em>localuser@localhost</em>. Disk install is done from the host.
  Never use Chrome “Create local account” → Next.</p>

  <section id="acct-sec">
    <h2>Local password</h2>
    <p class="lead">Creates cryptohome for localuser@localhost (factor
    <code>local-password</code>). If a Guest session is open, this page
    signs it out, creates the vault, and returns to the login screen.</p>
    <label for="password">Password</label>
    <input id="password" type="password" autocomplete="new-password"/>
    <label for="password2">Confirm password</label>
    <input id="password2" type="password" autocomplete="new-password"/>
    <button type="button" id="go">Create localuser@localhost</button>
  </section>
  <div class="msg" id="msg"></div>
  <p class="foot">http://127.0.0.1:17891/ — Gaia stays disabled.</p>
</main>
<script>
const msg = document.getElementById('msg');
function setMsg(ok, t) { msg.className = 'msg ' + (ok ? 'ok' : 'err'); msg.textContent = t; }
async function load() {
  const r = await fetch('/api/status');
  const j = await r.json();
  if (j.done) setMsg(true, 'Account marker present: ' + (j.user || 'ok'));
}
async function post(url, body) {
  const r = await fetch(url, {method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify(body)});
  const j = await r.json();
  if (!r.ok) throw new Error(j.error || 'request failed');
  return j;
}
document.getElementById('go').onclick = async () => {
  const password = document.getElementById('password').value;
  const password2 = document.getElementById('password2').value;
  if (password !== password2) { setMsg(false, 'Passwords do not match.'); return; }
  document.getElementById('go').disabled = true;
  try {
    const j = await post('/api/create', {password});
    setMsg(true, j.message);
  } catch (e) { setMsg(false, e.message); }
  finally { document.getElementById('go').disabled = false; }
};
load().catch(e => setMsg(false, String(e)));
</script>
</body>
</html>
"""


def _log(msg: str) -> None:
    line = f"{datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')} {msg}"
    print(f"[local-account-setup] {msg}", flush=True)
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        with open(LOG, "a", encoding="utf-8") as fh:
            fh.write(line + "\n")
            fh.flush()
            os.fsync(fh.fileno())
    except OSError:
        pass


def _run(cmd: list[str], timeout: int = 30) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        check=False,
        timeout=timeout,
        stdin=subprocess.DEVNULL,
    )


def vault_mounted() -> bool:
    proc = _run(["cryptohome", "--action=is_mounted"])
    text = (proc.stdout or "").strip().lower()
    return text == "true" or text.endswith("\ntrue") or text.splitlines()[-1:] == ["true"]


def ui_running() -> bool:
    proc = _run(["status", "ui"], timeout=10)
    return "start/running" in ((proc.stdout or "") + (proc.stderr or ""))


def restore_ui() -> None:
    if ui_running():
        return
    _log("starting ui")
    _run(["start", "ui"], timeout=30)


def release_guest_session() -> None:
    if not vault_mounted():
        _log("no mounted vault; leaving ui running")
        return
    _log("mounted vault present; stopping ui so Guest can unmount")
    _run(["stop", "ui"], timeout=20)
    _run(["cryptohome", "--action=unmount"], timeout=20)


def create_account(password: str) -> str:
    if not os.path.isfile(HELPER):
        raise RuntimeError(f"missing {HELPER}")
    if not password:
        raise ValueError("password required")
    _log("create requested for " + FIXED_USER)
    try:
        release_guest_session()
        proc = subprocess.run(
            [
                HELPER,
                "--force-remove",
                "--user",
                FIXED_USER,
                "--password",
                password,
                "--key-label",
                KEY_LABEL,
            ],
            capture_output=True,
            text=True,
            check=False,
            timeout=180,
            stdin=subprocess.DEVNULL,
        )
        detail = ((proc.stdout or "") + (proc.stderr or "")).strip()
        if proc.returncode != 0:
            _log("create failed: " + (detail or f"helper exit {proc.returncode}"))
            raise RuntimeError(detail or f"helper exit {proc.returncode}")
        try:
            os.makedirs(os.path.dirname(MARKER), exist_ok=True)
            with open(MARKER, "w", encoding="utf-8") as fh:
                fh.write(FIXED_USER + "\n")
        except OSError as exc:
            _log(f"marker write failed: {exc}")
        gaia_note = ""
        gaia = GAIA_HELPER
        if not os.path.isfile(gaia):
            gaia = "/usr/sbin/scripts/disable-gaia-after-local-account.sh"
        if os.path.isfile(gaia):
            gproc = subprocess.run(
                [gaia, FIXED_USER],
                capture_output=True,
                text=True,
                check=False,
                timeout=120,
                stdin=subprocess.DEVNULL,
            )
            if gproc.returncode != 0:
                gaia_note = " (WARN: disable-gaia helper failed — run disable-gaia-after-local-account)"
                _log("disable-gaia failed: " + ((gproc.stdout or "") + (gproc.stderr or "")).strip())
            else:
                gaia_note = " Gaia disabled; login UI restarted."
        _log("create succeeded for " + FIXED_USER)
        return (
            f"Created {FIXED_USER} (label {KEY_LABEL}).{gaia_note} "
            "Sign in on that pod. Do not click Create local account → Next."
        )
    finally:
        restore_ui()
        try:
            os.sync()
        except AttributeError:
            pass


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        sys.stderr.write("[local-account-setup] " + (fmt % args) + "\n")

    def _send(self, code: int, body: bytes, content_type: str) -> None:
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _json_ok(self, obj: dict, code: int = 200) -> None:
        self._send(code, json.dumps(obj).encode(), "application/json")

    def do_GET(self) -> None:  # noqa: N802
        if self.path in ("/", "/index.html", "/setup"):
            self._send(200, PAGE.encode(), "text/html; charset=utf-8")
            return
        if self.path == "/api/status":
            user = ""
            if os.path.isfile(MARKER):
                with open(MARKER, encoding="utf-8") as fh:
                    user = fh.read().strip()
            self._json_ok({
                "helper": os.path.isfile(HELPER),
                "done": os.path.isfile(MARKER),
                "user": user,
                "mounted": vault_mounted(),
            })
            return
        self._send(404, b"not found\n", "text/plain; charset=utf-8")

    def do_POST(self) -> None:  # noqa: N802
        length = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(length) if length else b""
        try:
            if self.headers.get("Content-Type", "").startswith("application/json"):
                obj = json.loads(raw.decode() or "{}")
            else:
                qs = parse_qs(raw.decode())
                obj = {k: (v[0] if v else "") for k, v in qs.items()}
            path = self.path.split("?", 1)[0]
            if path == "/api/create":
                message = create_account(str(obj.get("password", "")))
                self._json_ok({"ok": True, "message": message, "user": FIXED_USER})
                return
            if path in ("/api/install", "/api/install-dry-run"):
                raise RuntimeError("install-to-disk is disabled; write the image from the host")
            raise ValueError("unknown endpoint")
        except Exception as exc:  # pylint: disable=broad-except
            self._json_ok({"ok": False, "error": str(exc)}, code=400)


def main() -> int:
    print(f"[local-account-setup] http://{HOST}:{PORT}/", flush=True)
    print("[local-account-setup] local password UI; host-side disk install only.", flush=True)
    httpd = ThreadingHTTPServer((HOST, PORT), Handler)
    httpd.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
