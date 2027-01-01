#!/usr/bin/env python3
"""Local server that runs yt-dlp for the File Centipede interface."""
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

HOST, PORT = "127.0.0.1", 8765
DEBUG = "--verbose" in sys.argv[1:]
SHOW_PROGRESS = "--quiet" not in sys.argv[1:]

CYAN = "\033[1;36m"
GREEN = "\033[1;32m"
YELLOW = "\033[33m"
RED = "\033[1;31m"
DIM = "\033[2;37m"
RESET = "\033[0m"
CLEAR = "\r\033[K"

WIDTH = 24
FRAME = 0.10          # redraw interval for animated bar
MIN_FILL = 1.2        # seconds minimum to animate a download from 0 to 100

DOWNLOAD_RE = re.compile(r"^\[download\]\s+([\d.]+)%")
FORMATS_RE = re.compile(r"Downloading\s+\d+\s+format\(s\):\s*(\S+)")
SPEED_RE = re.compile(r"\bat\s+(.+?)(?:\s+ETA\b|\s+in\s+\d|\s*$)")
ETA_RE = re.compile(r"\bETA\s+(.+)$")
MERGER_RE = re.compile(r'^\[Merger\] Merging formats into "(.+)"$')
DEST_RE = re.compile(r"^\[download\] Destination: (.+)$")
ALREADY_RE = re.compile(r"^\[download\] (.+) has already been downloaded$")

jobs = {}
procs = set()
procs_lock = threading.Lock()
stopping = threading.Event()
out_lock = threading.Lock()
state = {
    "active": False,
    "phase": "extracting",
    "pct": 0.0,
    "speed": "--",
    "eta": "--",
    "formats": 1,
    "stream": 0,
    "dl_start": 0.0,
    "merging": False,
    "filename": "",
    "tick": 0,
}


def pulse(tick):
    """Moving block pulse for phases without a known percentage."""
    pos = (tick * 2) % (WIDTH + 6)
    return "".join("█" if pos <= i < pos + 6 else "░" for i in range(WIDTH))


def render_progress(pct=None, speed="--", eta="--", phase=None, tick=0):
    if phase in ("extracting", "merging"):
        label = "Fetching video info" if phase == "extracting" else "Merging audio + video"
        return (f"{CLEAR}{CYAN}{label}{RESET} "
                f"{GREEN}[{pulse(tick)}]{RESET} {DIM}...{RESET}")
    pct = 100.0 if pct is None else max(0.0, min(100.0, pct))
    filled = int(WIDTH * pct / 100 + 0.5)
    bar = "█" * filled + "░" * (WIDTH - filled)
    return (f"{CLEAR}{CYAN}Downloading{RESET} "
            f"{GREEN}[{bar}]{RESET} "
            f"{GREEN}{pct:5.1f}%{RESET} "
            f"{YELLOW}at {speed.strip()}{RESET} "
            f"{DIM}ETA {eta.strip()}{RESET}")


def displayed_pct():
    """Actual progress combined across streams, capped by elapsed time for smooth fills.

    Caller must hold out_lock.
    """
    overall = (state["stream"] + state["pct"] / 100.0) / max(1, state["formats"]) * 100.0
    elapsed = time.monotonic() - state["dl_start"]
    cap = 100.0 * elapsed / MIN_FILL
    return min(overall, cap, 100.0)


def ticker():
    """Redraw the animated bar while a download is active."""
    while not stopping.is_set():
        with out_lock:
            if state["active"] and SHOW_PROGRESS and not DEBUG:
                phase = state["phase"]
                if (phase == "downloading" and state["merging"]
                        and time.monotonic() - state["dl_start"] >= MIN_FILL):
                    phase = "merging"
                state["tick"] += 1
                pct = displayed_pct() if phase == "downloading" else None
                line = render_progress(pct, state["speed"], state["eta"],
                                       phase, state["tick"])
                print(line, end="", flush=True)
        time.sleep(FRAME)


def download(url):
    cmd = ["yt-dlp", "--no-playlist", "--newline", "--progress",
           "-f", "bv*[height<=1080]+ba/b[height<=1080]",
           "--merge-output-format", "mp4",
           "-P", str(Path.home() / "Downloads"),
           "--", url]
    last_error = ""
    last_speed = "--"
    try:
        with subprocess.Popen(cmd, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True,
                              env={**os.environ, "PYTHONUNBUFFERED": "1"},
                              start_new_session=True) as proc:
            with procs_lock:
                procs.add(proc)
            try:
                for line in proc.stdout:
                    line = line.strip()
                    if DEBUG:
                        print(line, flush=True)
                    elif line.startswith("ERROR"):
                        last_error = line
                    if stopping.is_set():
                        continue
                    with out_lock:
                        fm = FORMATS_RE.search(line)
                        if fm:
                            state["formats"] = max(1, fm.group(1).count("+") + 1)
                        if line.startswith("[download] Destination:"):
                            if state["phase"] == "downloading":
                                state["stream"] += 1
                            state["phase"] = "downloading"
                            state["pct"] = 0.0
                            state["dl_start"] = time.monotonic()
                        if line.startswith("[Merger]"):
                            state["merging"] = True
                            mm = MERGER_RE.match(line)
                            if mm:
                                state["filename"] = Path(mm.group(1)).name
                        dm = DEST_RE.match(line)
                        if dm:
                            state["filename"] = Path(dm.group(1)).name
                        am = ALREADY_RE.match(line)
                        if am:
                            state["filename"] = Path(am.group(1)).name
                        m = DOWNLOAD_RE.match(line)
                        if m:
                            raw_pct = m.group(1)
                            sm = SPEED_RE.search(line)
                            em = ETA_RE.search(line)
                            speed = sm.group(1).strip() if sm else last_speed
                            eta = em.group(1).strip() if em else "00:00"
                            last_speed = speed
                            state["phase"] = "downloading"
                            state["pct"] = float(raw_pct)
                            state["speed"] = speed
                            state["eta"] = eta
                            if not state["dl_start"]:
                                state["dl_start"] = time.monotonic()
                            jobs[url]["message"] = (
                                f"Downloading {raw_pct}% at {speed}, ETA {eta}")
            finally:
                with procs_lock:
                    procs.discard(proc)
        if proc.returncode == 0:
            jobs[url] = {"status": "done", "message": "Saved to Downloads"}
            # Let the bar reach 100% smoothly even for tiny/fast downloads.
            with out_lock:
                deadline = state["dl_start"] + MIN_FILL
                eta_wait = deadline - time.monotonic()
            if SHOW_PROGRESS and not DEBUG and eta_wait > 0 and not stopping.is_set():
                time.sleep(min(eta_wait, MIN_FILL))
            with out_lock:
                state["active"] = False
                if SHOW_PROGRESS and not DEBUG and not stopping.is_set():
                    label = state["filename"] or "Saved to Downloads"
                    print(f"{CLEAR}{GREEN}✓ {label}{RESET}", flush=True)
        elif not stopping.is_set():
            jobs[url] = {"status": "failed", "message": last_error or "yt-dlp failed"}
            with out_lock:
                state["active"] = False
                if not DEBUG:
                    print(f"{CLEAR}{RED}✗ {jobs[url]['message']}{RESET}", flush=True)
        else:
            with out_lock:
                state["active"] = False
    except OSError as e:
        jobs[url] = {"status": "failed", "message": str(e)}
        with out_lock:
            state["active"] = False
            if not DEBUG:
                print(f"{CLEAR}{RED}✗ {e}{RESET}", flush=True)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        parts = urlparse(self.path)
        url = parse_qs(parts.query).get("url", [""])[0]
        parsed = urlparse(url)
        q = parse_qs(parsed.query)
        valid = (
            parsed.scheme == "https" and parsed.netloc == "www.youtube.com"
            and ((parsed.path == "/watch" and bool(q.get("v")))
                 or (parsed.path.startswith("/shorts/") and len(parsed.path) > len("/shorts/"))
                 or (parsed.path.startswith("/live/") and len(parsed.path) > len("/live/")))
        )
        if parts.path not in ("/run", "/status") or not valid:
            return self.send_error(400, "Not a YouTube video link", repr(url))
        running = url in jobs and jobs[url]["status"] == "running"
        if parts.path == "/run" and not running:
            jobs[url] = {"status": "running", "message": "Starting"}
            if SHOW_PROGRESS and not DEBUG and not stopping.is_set():
                with out_lock:
                    state.update(active=True, phase="extracting", pct=0.0,
                                 speed="--", eta="--", formats=1, stream=0,
                                 dl_start=0.0, merging=False, filename="", tick=0)
                    print(render_progress(0, "--", "--", "extracting", 0),
                          end="", flush=True)
            threading.Thread(target=download, args=(url,), daemon=True).start()
        body = json.dumps(jobs.get(url, {"status": "failed", "message": "No such download"})).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass  # keep the terminal quiet


def main():
    server = ThreadingHTTPServer((HOST, PORT), Handler)

    def stop(*_):
        if stopping.is_set():
            return
        stopping.set()
        with out_lock:
            state["active"] = False
        with procs_lock:
            active = list(procs)
        for proc in active:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        # serve_forever runs on the main thread, so shut it down from another thread.
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGINT, stop)
    signal.signal(signal.SIGTERM, stop)
    threading.Thread(target=ticker, daemon=True).start()
    print(f"{CYAN}yt-dlp{RESET}  http://{HOST}:{PORT}  {DIM}(Ctrl+C to stop){RESET}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        with out_lock:
            print(f"{CLEAR}{DIM}Stopped.{RESET}", flush=True)


if __name__ == "__main__":
    main()
