#!/usr/bin/env python3
"""One-shot helper for the QNX SDP install in a Codespace (no secrets in this file).

On start it prepares everything that needs no login (Rust nightly + patched hyperfine via
scripts/setup.sh, and the QNX Software Center installer from a private draft release).
It serves a small sign-in form on port 8765. The myQNX password typed or autofilled there is
kept only in memory, passed to scripts/install-sdp.sh on stdin, redacted from every log line,
and dropped when the job ends. GET /status shows the redacted log tail.
"""
import http.server, json, os, subprocess, threading, urllib.parse, urllib.request

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = "/workspaces/.qnx"                      # outside the repo, survives restarts
INSTALLER = f"{CACHE}/qnx-setup.run"
LOG = f"{CACHE}/pwform.log"
os.makedirs(CACHE, exist_ok=True)
state = {"prep": "running", "job": "waiting for sign-in"}
lock = threading.Lock()
secrets = []                                    # values to redact; cleared after the job

def log(line):
    for s in secrets:
        if s:
            line = line.replace(s, "[REDACTED]")
    with lock, open(LOG, "a") as f:
        f.write(line if line.endswith("\n") else line + "\n")

def sh(cmd, env=None, stdin_text=None):
    p = subprocess.Popen(["bash", "-c", cmd], cwd=REPO, env={**os.environ, **(env or {})},
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if stdin_text is not None:
        p.stdin.write(stdin_text)
    p.stdin.close()
    for line in p.stdout:
        log(line)
    rc = p.wait()
    log(f"[exit {rc}] {cmd.split('&&')[-1].strip()[:80]}")
    return rc

def fetch_installer():
    if os.path.exists(INSTALLER) and os.path.getsize(INSTALLER) > 50_000_000:
        log("installer: cached"); return True
    tok = os.environ.get("GITHUB_TOKEN", "")
    repo = os.environ.get("GITHUB_REPOSITORY", "mukilan-rajasekar/hyperfine-qnx")
    h = {"Authorization": f"Bearer {tok}", "Accept": "application/vnd.github+json"}
    rels = json.load(urllib.request.urlopen(urllib.request.Request(f"https://api.github.com/repos/{repo}/releases", headers=h)))
    for r in rels:
        for a in r.get("assets", []):
            if a["name"].startswith("qnx-setup") and a["name"].endswith("linux.run"):
                req = urllib.request.Request(a["url"], headers={**h, "Accept": "application/octet-stream"})
                with urllib.request.urlopen(req) as resp, open(INSTALLER + ".part", "wb") as f:
                    while chunk := resp.read(1 << 20):
                        f.write(chunk)
                os.replace(INSTALLER + ".part", INSTALLER); os.chmod(INSTALLER, 0o755)
                log(f"installer: downloaded {os.path.getsize(INSTALLER)} bytes"); return True
    log("installer: NOT FOUND in releases (upload qnx-setup-*-linux.run to a draft release)"); return False

def prep():
    try:
        ok = fetch_installer()
        rc = sh("scripts/setup.sh > /dev/null 2>&1; tail -3 check.log 2>/dev/null; echo setup done")
        state["prep"] = "done" if ok else "installer missing"
    except Exception as e:
        state["prep"] = f"error: {e}"; log(f"prep error: {e}")

def job(user, pw):
    secrets.append(pw)
    try:
        prep_t.join()
        env = {"QNX_USER": user, "QSC_INSTALLER": INSTALLER, "QSC_DIR": f"{CACHE}/qsc", "SDP_DIR": f"{CACHE}/qnx800"}
        state["job"] = "installing SDP"
        rc = sh("scripts/install-sdp.sh", env=env, stdin_text=pw + "\n")
        if rc != 0:
            state["job"] = f"install failed ({rc})"; return
        state["job"] = "building"
        rc = sh("TARGETS=x86_64-pc-qnx scripts/build-qnx.sh", env={"SDP_DIR": f"{CACHE}/qnx800"})
        state["job"] = "committing"
        sh("git add -f logs/build-*.log dist/ 2>/dev/null; git commit -m 'QNX 8 x86_64 build: qcc link log and binary' && git push")
        state["job"] = f"done (build exit {rc})"
    finally:
        secrets.clear(); pw = None

FORM = b"""<!doctype html><html><head><title>myQNX sign in</title></head><body>
<h3>myQNX sign in (Codespace SDP install)</h3>
<form method="post" action="/go">
<input type="email" name="username" id="username" autocomplete="username" placeholder="email"><br>
<input type="password" name="password" id="password" autocomplete="current-password" placeholder="password"><br>
<button type="submit">Sign in</button></form></body></html>"""

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass                                     # never log requests (form bodies)
    def _send(self, body, ctype="text/plain"):
        self.send_response(200); self.send_header("Content-Type", ctype); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        if self.path.startswith("/status"):
            tail = open(LOG).read()[-6000:] if os.path.exists(LOG) else ""
            self._send(f"prep: {state['prep']}\njob: {state['job']}\n\n{tail}".encode())
        else:
            self._send(FORM, "text/html")
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        d = urllib.parse.parse_qs(self.rfile.read(n).decode())
        user, pw = d.get("username", [""])[0], d.get("password", [""])[0]
        if not (user and pw):
            return self._send(b"MISSING FIELDS")
        if state["job"] != "waiting for sign-in":
            return self._send(f"ALREADY: {state['job']}".encode())
        state["job"] = "starting"
        threading.Thread(target=job, args=(user, pw)).start()
        self._send(b"STARTED. See /status")

prep_t = threading.Thread(target=prep); prep_t.start()
http.server.ThreadingHTTPServer(("0.0.0.0", 8765), H).serve_forever()
