#!/usr/bin/env python3
"""Local server that runs yt-dlp for the File Centipede interface."""
import argparse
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
from queue import Empty, Queue
from urllib.parse import parse_qs, urlparse

HOST, PORT = "127.0.0.1", 8765
DEBUG = False
SHOW_PROGRESS = True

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
PLAYLIST_RE = re.compile(r"^\[download\] Downloading playlist: (.+)$")
ITEM_RE = re.compile(r"^\[download\] Downloading item (\d+) of (\d+)")

jobs = {}
jobs_lock = threading.Lock()
work_q = Queue()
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
    "kind": "video",
    "item": 0,
    "items": 0,
    "playlist_title": "",
}


def parse_youtube_kind(url, allow_watch_playlist=False):
    """Return 'video', 'playlist', or None."""
    p = urlparse(url)
    q = parse_qs(p.query)
    if p.scheme != "https" or p.netloc not in ("www.youtube.com", "youtube.com", "m.youtube.com"):
        return None
    if p.path == "/playlist" and q.get("list"):
        return "playlist"
    if p.path == "/watch" and q.get("v"):
        if allow_watch_playlist and q.get("list"):
            return "playlist"
        return "video"
    if p.path.startswith("/shorts/") and len(p.path) > len("/shorts/"):
        return "video"
    if p.path.startswith("/live/") and len(p.path) > len("/live/"):
        return "video"
    return None


def pulse(tick):
    """Moving block pulse for phases without a known percentage."""
    pos = (tick * 2) % (WIDTH + 6)
    return "".join("█" if pos <= i < pos + 6 else "░" for i in range(WIDTH))


def render_progress(pct=None, speed="--", eta="--", phase=None, tick=0, item=0, items=0, kind="video"):
    if phase in ("extracting", "merging"):
        if phase == "extracting":
            label = "Fetching playlist info" if kind == "playlist" else "Fetching video info"
        else:
            label = "Merging audio + video"
            if items > 1 and item:
                label = f"Merging item {item}/{items}"
        return (f"{CLEAR}{CYAN}{label}{RESET} "
                f"{GREEN}[{pulse(tick)}]{RESET} {DIM}...{RESET}")
    pct = 100.0 if pct is None else max(0.0, min(100.0, pct))
    filled = int(WIDTH * pct / 100 + 0.5)
    bar = "█" * filled + "░" * (WIDTH - filled)
    label = f"Downloading {item}/{items}" if items > 1 and item else "Downloading"
    return (f"{CLEAR}{CYAN}{label}{RESET} "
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
                line = render_progress(pct, state["speed"], state["eta"], phase,
                                       state["tick"], state["item"], state["items"],
                                       state["kind"])
                print(line, end="", flush=True)
        time.sleep(FRAME)


def build_cmd(url, kind):
    cmd = ["yt-dlp", "--newline", "--progress",
           "-f", "bv*[height<=1080]+ba/b[height<=1080]",
           "--merge-output-format", "mp4",
           "-P", str(Path.home() / "Downloads")]
    if kind == "playlist":
        cmd += ["--yes-playlist",
                "-o", "%(playlist_title|Playlist)s/%(playlist_index)02d - %(title)s.%(ext)s",
                "--ignore-errors"]
    else:
        cmd += ["--no-playlist"]
    cmd += ["--", url]
    return cmd


def set_job(url, **fields):
    with jobs_lock:
        jobs.setdefault(url, {})
        jobs[url].update(fields)


def run_download(url, kind="video"):
    cmd = build_cmd(url, kind)
    last_error = ""
    last_speed = "--"
    items_done = 0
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
                        pm = PLAYLIST_RE.match(line)
                        if pm:
                            state["kind"] = "playlist"
                            state["playlist_title"] = pm.group(1)

                        im = ITEM_RE.match(line)
                        if im:
                            state["kind"] = "playlist"
                            state["item"] = int(im.group(1))
                            state["items"] = int(im.group(2))
                            state["pct"] = 0.0
                            state["speed"] = "--"
                            state["eta"] = "--"
                            state["formats"] = 1
                            state["stream"] = 0
                            state["merging"] = False
                            state["dl_start"] = 0.0
                            state["filename"] = ""
                            set_job(url, message=f"Downloading item {im.group(1)} of {im.group(2)}")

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
                                items_done += 1
                        dm = DEST_RE.match(line)
                        if dm:
                            state["filename"] = Path(dm.group(1)).name
                        am = ALREADY_RE.match(line)
                        if am:
                            state["filename"] = Path(am.group(1)).name
                            items_done += 1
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
                            if state["items"] > 1 and state["item"]:
                                set_job(url, message=f"Downloading {state['item']}/{state['items']}: {raw_pct}% at {speed}, ETA {eta}")
                            else:
                                set_job(url, message=f"Downloading {raw_pct}% at {speed}, ETA {eta}")
            finally:
                with procs_lock:
                    procs.discard(proc)

        if stopping.is_set():
            with out_lock:
                state["active"] = False
            return

        if proc.returncode == 0:
            with out_lock:
                title = state["playlist_title"]
                total = state["items"]
                done_kind = state["kind"]
                filename = state["filename"]
            if done_kind == "playlist":
                n = total or items_done
                label = f"Saved playlist ({n} items)" + (f": {title}" if title else "")
            else:
                label = filename or "Saved to Downloads"
            set_job(url, status="done", message=label)
            with out_lock:
                deadline = state["dl_start"] + MIN_FILL
                eta_wait = deadline - time.monotonic()
            if SHOW_PROGRESS and not DEBUG and eta_wait > 0 and not stopping.is_set():
                time.sleep(min(eta_wait, MIN_FILL))
            with out_lock:
                state["active"] = False
                if SHOW_PROGRESS and not DEBUG and not stopping.is_set():
                    print(f"{CLEAR}{GREEN}✓ {label}{RESET}", flush=True)
        else:
            msg = last_error or "yt-dlp failed"
            # For playlists with --ignore-errors, yt-dlp may still exit 0.
            # Non-zero here means the run itself failed.
            set_job(url, status="failed", message=msg)
            with out_lock:
                state["active"] = False
                if not DEBUG:
                    print(f"{CLEAR}{RED}✗ {msg}{RESET}", flush=True)
    except OSError as e:
        set_job(url, status="failed", message=str(e))
        with out_lock:
            state["active"] = False
            if not DEBUG:
                print(f"{CLEAR}{RED}✗ {e}{RESET}", flush=True)


def download_video(url):
    run_download(url, kind="video")


def download_playlist(url):
    run_download(url, kind="playlist")


def enqueue(url, kind):
    with jobs_lock:
        existing = jobs.get(url, {})
        status = existing.get("status")
        if status in ("queued", "running"):
            return jobs[url]
        jobs[url] = {"status": "queued", "message": "Queued", "kind": kind}
        work_q.put((url, kind))
        return jobs[url]


def worker():
    while not stopping.is_set():
        try:
            url, kind = work_q.get(timeout=0.2)
        except Empty:
            continue
        if stopping.is_set():
            work_q.task_done()
            break
        with jobs_lock:
            jobs.setdefault(url, {})
            jobs[url].update({"status": "running", "message": "Starting", "kind": kind})
        with out_lock:
            state.update(active=True, phase="extracting", pct=0.0, speed="--", eta="--",
                         formats=1, stream=0, dl_start=0.0, merging=False, filename="",
                         tick=0, kind=kind, item=0, items=0, playlist_title="")
            if SHOW_PROGRESS and not DEBUG:
                print(render_progress(0, "--", "--", "extracting", 0, 0, 0, kind),
                      end="", flush=True)
        try:
            if kind == "playlist":
                download_playlist(url)
            else:
                download_video(url)
        finally:
            work_q.task_done()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        parts = urlparse(self.path)
        url = parse_qs(parts.query).get("url", [""])[0]
        kind = parse_youtube_kind(url)
        if parts.path not in ("/run", "/status") or not kind:
            return self.send_error(400, "Not a supported YouTube link", repr(url))

        if parts.path == "/run":
            enqueue(url, kind)

        with jobs_lock:
            body = json.dumps(jobs.get(url, {"status": "failed", "message": "No such download"})).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass  # keep the terminal quiet


def str2bool(value):
    if isinstance(value, bool):
        return value
    v = str(value).strip().lower()
    if v in ("1", "true", "yes", "y", "on"):
        return True
    if v in ("0", "false", "no", "n", "off"):
        return False
    raise argparse.ArgumentTypeError(f"expected a boolean value, got: {value!r}")


def run_cli_playlist(url):
    # Accept playlist URLs explicitly; also allow watch+list in this explicit mode.
    kind = parse_youtube_kind(url, allow_watch_playlist=True)
    if kind != "playlist":
        print(f"{RED}Not a YouTube playlist URL:{RESET} {url}", file=sys.stderr)
        sys.exit(2)

    with jobs_lock:
        jobs[url] = {"status": "running", "message": "Starting", "kind": "playlist"}
    with out_lock:
        state.update(active=True, phase="extracting", pct=0.0, speed="--", eta="--",
                     formats=1, stream=0, dl_start=0.0, merging=False, filename="",
                     tick=0, kind="playlist", item=0, items=0, playlist_title="")
        if SHOW_PROGRESS and not DEBUG:
            print(render_progress(0, "--", "--", "extracting", 0, 0, 0, "playlist"),
                  end="", flush=True)

    def stop_one(*_):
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

    signal.signal(signal.SIGINT, stop_one)
    signal.signal(signal.SIGTERM, stop_one)
    threading.Thread(target=ticker, daemon=True).start()
    download_playlist(url)
    with jobs_lock:
        ok = jobs.get(url, {}).get("status") == "done"
    sys.exit(0 if ok else 1)


def main():
    parser = argparse.ArgumentParser(description="Local yt-dlp server / playlist downloader")
    parser.add_argument("--verbose", action="store_true", help="Show raw yt-dlp output")
    parser.add_argument("--quiet", action="store_true", help="Hide progress output")
    parser.add_argument("--playlist", nargs="?", const=True, default=False, type=str2bool,
                        metavar="BOOL", help="Playlist mode (1/0). When enabled, prompts for playlist URL")
    args = parser.parse_args()

    global DEBUG, SHOW_PROGRESS
    DEBUG = args.verbose
    SHOW_PROGRESS = not args.quiet

    if args.playlist:
        try:
            url = input("Playlist URL: ").strip()
        except EOFError:
            url = ""
        if not url:
            print(f"{RED}No playlist URL provided.{RESET}", file=sys.stderr)
            sys.exit(2)
        run_cli_playlist(url)
        return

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
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGINT, stop)
    signal.signal(signal.SIGTERM, stop)
    threading.Thread(target=ticker, daemon=True).start()
    threading.Thread(target=worker, daemon=True).start()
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