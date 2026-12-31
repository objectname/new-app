'''#!/usr/bin/env python3
"""YouPlay downloader server: wraps yt-dlp and spotDL for the iPhone app.

Run:   python ytdlp_server.py            (or: python ytdlp_server.py --port 8765)
Needs: pip install yt-dlp spotdl    and ffmpeg on PATH (for MP3 / merging)
Optional env vars: YP_TOKEN (shared secret), YTDLP_COOKIE_FILE (cookies.txt path)
"""
import argparse
import json
import math
import os
import re
import shutil
import socket
import subprocess
import tempfile
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlparse

import yt_dlp

SCRIPT_DIR = Path(__file__).resolve().parent
TOKEN = os.environ.get("YP_TOKEN", "")
IMAGE_EXT = {".jpg", ".jpeg", ".png", ".webp", ".part", ".ytdl", ".json"}


# ---------- helpers copied/adapted from ytdlp.py ----------
def ffmpeg_available():
    return shutil.which("ffmpeg") is not None


def cookie_options():
    cookie_file = os.environ.get("YTDLP_COOKIE_FILE", str(SCRIPT_DIR / "cookies.txt"))
    if os.path.isfile(cookie_file):
        return {"cookiefile": cookie_file}
    return {}


def audio_opts(outdir):
    has_ffmpeg = ffmpeg_available()
    post = []
    if has_ffmpeg:
        post = [
            {"key": "FFmpegExtractAudio", "preferredcodec": "mp3", "preferredquality": "320"},
            {"key": "FFmpegMetadata", "add_metadata": True},
            {"key": "EmbedThumbnail", "already_have_thumbnail": False},
        ]
    return {
        "extractor_args": {"youtube": {"player_client": ["android", "web"]}},
        **cookie_options(),
        "outtmpl": os.path.join(outdir, "%(title)s.%(ext)s"),
        "format": "bestaudio/best",
        "writethumbnail": has_ffmpeg,
        "postprocessors": post,
        "noplaylist": True,
        "quiet": True,
    }


def video_opts(outdir):
    has_ffmpeg = ffmpeg_available()
    opts = {
        "outtmpl": os.path.join(outdir, "%(title)s.%(ext)s"),
        "format": (
            "bestvideo[height<=2160][vcodec^=avc1]+bestaudio[ext=m4a]/best[height<=2160]"
            if has_ffmpeg
            else "best[height<=720][ext=mp4]/best[height<=720]/best"
        ),
        **cookie_options(),
        "writethumbnail": has_ffmpeg,
        "postprocessors": (
            [
                {"key": "FFmpegMetadata", "add_metadata": True},
                {"key": "EmbedThumbnail", "already_have_thumbnail": False},
            ]
            if has_ffmpeg
            else []
        ),
        "noplaylist": True,
        "quiet": True,
    }
    if has_ffmpeg:
        opts["merge_output_format"] = "mp4"
    return opts


# ---------- improved search ranking ----------
BAD_WORDS = [
    "live", "cover", "reaction", "8d", "slowed", "sped up", "nightcore",
    "karaoke", "tutorial", "shorts", "teaser", "trailer", "review",
    "reverb", "bass boosted", "loop", "1 hour", "10 hours",
]


def tokens(text):
    return re.findall(r"[a-z0-9]+", (text or "").lower())


def score_entry(entry, query):
    title = entry.get("title") or ""
    channel = entry.get("channel") or entry.get("uploader") or ""
    title_l, channel_l, query_l = title.lower(), channel.lower(), query.lower()
    q_tokens = set(tokens(query))
    t_tokens = set(tokens(title))
    score = 0.0

    if q_tokens:
        score += 10.0 * len(q_tokens & t_tokens) / len(q_tokens)
        if q_tokens & set(tokens(channel)):
            score += 3.0
    if channel_l.endswith("- topic"):
        score += 6.0
    if "official audio" in title_l:
        score += 4.0
    elif "official" in title_l:
        score += 1.5
    for word in BAD_WORDS:
        if word in title_l and word not in query_l:
            score -= 5.0

    duration = entry.get("duration")
    long_ok = any(w in query_l for w in ("mix", "hour", "full", "album", "podcast", "set"))
    if duration:
        if duration < 45:
            score -= 20.0
        elif 90 <= duration <= 600:
            score += 2.0
        elif duration > 1200 and not long_ok:
            score -= 6.0
    if entry.get("live_status") in ("is_live", "is_upcoming"):
        score -= 30.0

    views = entry.get("view_count") or 0
    score += min(math.log10(views + 1), 9) * 0.4
    return score


def search_youtube(query, limit=8):
    opts = {"quiet": True, "extract_flat": True, "skip_download": True, **cookie_options()}
    with yt_dlp.YoutubeDL(opts) as ydl:
        info = ydl.extract_info("ytsearch20:" + query, download=False)
    entries = [e for e in (info.get("entries") or []) if e and e.get("id")]
    entries.sort(key=lambda e: score_entry(e, query), reverse=True)
    results = []
    for e in entries[:limit]:
        thumbs = e.get("thumbnails") or []
        results.append({
            "id": e["id"],
            "title": e.get("title") or "Untitled",
            "channel": e.get("channel") or e.get("uploader") or "",
            "duration": int(e["duration"]) if e.get("duration") else None,
            "url": "https://www.youtube.com/watch?v=" + e["id"],
            "thumbnail": thumbs[-1].get("url") if thumbs else None,
        })
    return results


# ---------- downloads ----------
def collect_files(outdir):
    files = [p for p in Path(outdir).rglob("*") if p.is_file() and p.suffix.lower() not in IMAGE_EXT]
    return sorted(files, key=lambda p: p.stat().st_mtime)


def run_ytdlp(url, kind, outdir):
    opts = audio_opts(outdir) if kind == "audio" else video_opts(outdir)
    with yt_dlp.YoutubeDL(opts) as ydl:
        ydl.download([url])


def run_spotdl(query, outdir):
    spotdl_path = shutil.which("spotdl")
    if not spotdl_path:
        raise RuntimeError("spotdl is not installed on the server (pip install spotdl).")
    command = [
        spotdl_path, "download", query,
        "--format", "m4a",
        "--output", os.path.join(outdir, "{artists} - {title}.{output-ext}"),
    ]
    cookie = SCRIPT_DIR / "cookies.txt"
    if cookie.is_file():
        command.extend(["--cookie-file", str(cookie)])
    proc = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if proc.returncode != 0:
        raise RuntimeError("spotDL failed: " + (proc.stdout + proc.stderr)[-300:])


def package(outdir):
    """Return (path, filename). Several files are zipped."""
    files = collect_files(outdir)
    if not files:
        raise RuntimeError("No file was produced.")
    if len(files) == 1:
        return files[0], files[0].name
    zip_path = Path(outdir) / "download.zip"
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_STORED) as z:
        for f in files:
            z.write(f, f.name)
    return zip_path, "download.zip"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        print("[server]", fmt % args)

    def send_text(self, code, text, ctype="text/plain; charset=utf-8"):
        body = text.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def send_file(self, path, name):
        size = path.stat().st_size
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(size))
        self.send_header("X-Filename", quote(name))
        self.end_headers()
        with open(path, "rb") as f:
            shutil.copyfileobj(f, self.wfile, 1024 * 256)

    def do_GET(self):
        if TOKEN and self.headers.get("X-Token", "") != TOKEN:
            return self.send_text(401, "Unauthorized")
        parsed = urlparse(self.path)
        params = {k: v[0] for k, v in parse_qs(parsed.query).items()}
        try:
            if parsed.path == "/ping":
                return self.send_text(200, "ok")
            if parsed.path == "/search":
                q = params.get("q", "").strip()
                if not q:
                    return self.send_text(400, "Missing q")
                return self.send_text(200, json.dumps(search_youtube(q)), "application/json")
            if parsed.path in ("/download", "/spotify"):
                target = params.get("url", "").strip()
                if not target:
                    return self.send_text(400, "Missing url")
                outdir = tempfile.mkdtemp(prefix="yp_")
                try:
                    if parsed.path == "/spotify":
                        run_spotdl(target, outdir)
                    else:
                        run_ytdlp(target, params.get("kind", "audio"), outdir)
                    path, name = package(outdir)
                    return self.send_file(path, name)
                finally:
                    shutil.rmtree(outdir, ignore_errors=True)
            return self.send_text(404, "Not found")
        except Exception as error:
            print("[server] error:", error)
            try:
                self.send_text(500, str(error)[:300])
            except Exception:
                pass


def lan_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("8.8.8.8", 80))
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    print("Server address for the app: http://%s:%d" % (lan_ip(), args.port))
    print("Token required." if TOKEN else "No token set (anyone on your network can use this).")
    ThreadingHTTPServer((args.host, args.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
'''