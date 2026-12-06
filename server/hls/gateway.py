"""Loopback-only HLS gateway. Apache terminates TLS and restricts the allowed TVH profile."""
import hashlib
import http.client
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlsplit

PROFILE = os.environ["TVH_PROFILE_ID"]
if not re.fullmatch(r"[a-f0-9]{32}", PROFILE):
    raise ValueError("Invalid TVH_PROFILE_ID")

# All three variants share frame cadence, keyframes, audio format and segment boundaries.
LADDER = [(240, 320), (360, 750), (576, 1550)]
IDLE_SECONDS = 40
MAX_SESSIONS = 3
sessions = {}
lock = threading.Lock()


def encoder():
    command = ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-i", "pipe:0"]
    for i, (height, rate) in enumerate(LADDER):
        command += ["-map", "0:v:0", "-map", "0:a:0",
                    f"-filter:v:{i}", f"fps=25,scale=trunc(oh*dar/2)*2:{height},setsar=1",
                    f"-b:v:{i}", f"{rate}k", f"-maxrate:v:{i}", f"{rate}k",
                    f"-bufsize:v:{i}", f"{rate}k"]
    return command + ["-c:v", "h264_nvenc", "-profile:v", "main", "-rc", "cbr",
                      "-g", "50", "-bf", "0", "-forced-idr", "1",
                      "-force_key_frames", "expr:gte(t,n_forced*2)",
                      "-c:a", "aac", "-b:a", "80k", "-ac", "2", "-ar", "48000",
                      "-af", "aresample=async=1:first_pts=0",
                      "-f", "hls", "-hls_time", "2", "-hls_list_size", "15",
                      "-hls_flags", "delete_segments+independent_segments+temp_file",
                      "-hls_delete_threshold", "6", "-master_pl_name", "master.m3u8",
                      "-var_stream_map", " ".join(f"v:{i},a:{i}" for i in range(len(LADDER))),
                      "-hls_segment_filename", "q%v-%09d.ts", "q%v.m3u8"]


class Stream:
    def __init__(self, channel, ticket):
        # TVH checks the ticket against the channel and account before an encoder starts.
        self.origin = http.client.HTTPConnection("127.0.0.1", 9981, timeout=8,
                                                 source_address=("127.0.0.2", 0))
        try:
            self.origin.request("GET", f"/stream/channel/{channel}?" +
                                urlencode(dict(ticket=ticket, profile=PROFILE, weight=1)))
            self.response = self.origin.getresponse()
            if self.response.status != 200:
                status = self.response.status
                self.response.close()
                raise PermissionError(status)
        except BaseException:
            self.origin.close()
            raise
        self.directory = Path(tempfile.mkdtemp())
        self.token = secrets.token_hex(32)
        self.last = time.monotonic()
        try:
            self.proc = subprocess.Popen(encoder(), cwd=self.directory, stdin=subprocess.PIPE)
        except OSError:
            self.response.close()
            self.origin.close()
            shutil.rmtree(self.directory)
            raise
        self.pump = threading.Thread(target=self.feed, daemon=True)
        self.pump.start()

    def feed(self):
        try:
            while chunk := self.response.read1(65536):
                self.proc.stdin.write(chunk)
        except (OSError, ValueError, http.client.HTTPException):
            pass
        finally:
            try:
                self.proc.stdin.close()
            except OSError:
                pass
            self.response.close()
            self.origin.close()

    def close(self):
        self.proc.terminate()
        try:
            self.proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        if self.origin.sock:
            try:
                self.origin.sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        self.pump.join(timeout=1)
        shutil.rmtree(self.directory, ignore_errors=True)


def expire():
    while True:
        time.sleep(2)
        with lock:
            stale = [k for k, s in sessions.items()
                     if time.monotonic() - s.last > IDLE_SECONDS or s.proc.poll() is not None]
            for k in stale:
                sessions.pop(k).close()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass  # Query parameters are bearer credentials.

    def reply(self, status, body=b"", mime="text/plain"):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "private, no-store")
        self.end_headers()
        if body:
            try:
                self.wfile.write(body)
            except OSError:
                pass

    def serve(self, stop=False):
        url = urlsplit(self.path)
        args = parse_qs(url.query)
        start = re.fullmatch(r"/hls/([a-f0-9]{32})/master\.m3u8", url.path)
        part = re.fullmatch(r"/hls/(q[0-2](?:\.m3u8|-[0-9]{9}\.ts))", url.path)
        if start:
            ticket = args.get("ticket", [""])[0]
            if args.get("profile") != [PROFILE] or not re.fullmatch(r"[A-Za-z0-9_-]{16,128}", ticket):
                return self.reply(403)
            key = hashlib.sha256((start[1] + ticket).encode()).digest()
            with lock:
                if stop:
                    stream = sessions.pop(key, None)
                    if stream:
                        stream.close()
                    return self.reply(204)
                stream = sessions.get(key)
                if stream is None:
                    if len(sessions) >= MAX_SESSIONS:
                        return self.reply(503)
                    try:
                        stream = Stream(start[1], ticket)
                    except PermissionError as error:
                        return self.reply(403 if error.args[0] in (401, 403) else 503)
                    except (OSError, http.client.HTTPException):
                        return self.reply(502)
                    sessions[key] = stream
                stream.last = time.monotonic()
            name = "master.m3u8"
        elif part and not stop:
            token = args.get("s", [""])[0]
            if not re.fullmatch(r"[0-9a-f]{64}", token):
                return self.reply(403)
            with lock:
                stream = next((s for s in sessions.values() if secrets.compare_digest(s.token, token)), None)
                if stream is None:
                    return self.reply(403)
                stream.last = time.monotonic()
            name = part[1]
        else:
            return self.reply(404)
        path = stream.directory / name
        if start:
            deadline = time.monotonic() + 16
            while not path.exists() and time.monotonic() < deadline and stream.proc.poll() is None:
                time.sleep(0.08)
        try:
            data = path.read_bytes()
        except FileNotFoundError:
            if not start:
                return self.reply(404)
            # Radio channels have no video ladder. Release our upstream connection
            # before handing the already-authorized direct stream to the player.
            with lock:
                if sessions.get(key) is stream:
                    sessions.pop(key).close()
            self.send_response(307)
            direct = "../../stream/channel/" + start[1] + "?" + urlencode(
                dict(ticket=ticket, profile=PROFILE, weight=1))
            self.send_header("Location", direct)
            self.send_header("Cache-Control", "private, no-store")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if name.endswith(".ts"):
            return self.reply(200, data, "video/mp2t")
        lines = data.decode().splitlines()
        # Keep credentials in query strings, including on nested playlists and segments.
        prefix = "../" if start else ""
        lines = [(prefix + line + "?s=" + stream.token) if line and not line.startswith("#") else line
                 for line in lines]
        self.reply(200, ("\n".join(lines) + "\n").encode(), "application/vnd.apple.mpegurl")

    def do_GET(self):
        self.serve()

    def do_DELETE(self):
        self.serve(stop=True)


if __name__ == "__main__":
    threading.Thread(target=expire, daemon=True).start()
    ThreadingHTTPServer(("127.0.0.1", 18781), Handler).serve_forever()
