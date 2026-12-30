"""Read-only gallery for the likes saved by ../likes.py.

$LIKES_DATA   folder with likes.db and media/ (never written to)
$THUMB_CACHE  folder for thumbnails; safe to delete at any time
$LISTEN       host:port, default 127.0.0.1:8485
$ALLOWED_HOSTS  space-separated Host names to answer to
"""
import html, http.server, json, os, pathlib, re, sqlite3, sys, threading, time, urllib.parse
from PIL import Image, ImageOps

DATA = pathlib.Path(os.environ["LIKES_DATA"])
CACHE = pathlib.Path(os.environ["THUMB_CACHE"])
HOST, PORT = os.environ.get("LISTEN", "127.0.0.1:8485").rsplit(":", 1)
ALLOWED = set(os.environ.get("ALLOWED_HOSTS", "").split()) | {"127.0.0.1", "localhost"}
HERE = pathlib.Path(__file__).resolve().parent
WIDTH, QUALITY = 600, 50
PAGE = 60
STATIC = {"/": ("index.html", "text/html; charset=utf-8"), "/app.js": ("app.js", "text/javascript; charset=utf-8"),
          "/style.css": ("style.css", "text/css; charset=utf-8")}
TYPES = {".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png", ".webp": "image/webp", ".gif": "image/gif"}


def clean(text, obj):
    """Undo X's HTML escaping, expand t.co links, and drop links to the post's own media."""
    note = (obj or {}).get("note_post") or {}
    for u in (note.get("entities") or (obj or {}).get("entities") or {}).get("urls", []):
        text = text.replace(u["url"], "" if u.get("media_key") else u.get("expanded_url") or u["url"])
    return html.unescape(text).strip()


class Index:
    """The whole collection in memory (a few MB), rebuilt when likes.db changes."""

    def __init__(self):
        self.lock, self.stamp, self.checked = threading.Lock(), None, 0
        self.refresh()

    def refresh(self):
        with self.lock:
            if time.monotonic() - self.checked < 2:
                return
            st = (DATA / "likes.db").stat(); stamp = (st.st_mtime_ns, st.st_size)
            if stamp != self.stamp:
                self.load(); self.stamp = stamp
            self.checked = time.monotonic()

    def load(self):
        db = sqlite3.connect(f"file:{urllib.parse.quote(str(DATA / 'likes.db'))}?mode=ro", uri=True, timeout=20)
        db.row_factory = sqlite3.Row
        with db:
            db.execute("BEGIN")
            media = {}
            for r in db.execute("""SELECT q.post_id, m.key, m.type, m.width, m.height, m.alt_text, m.file
                                   FROM post_media q JOIN media m ON m.key=q.key ORDER BY q.post_id, q.n"""):
                media.setdefault(r["post_id"], []).append(r)
            rows = db.execute("SELECT rowid,* FROM posts").fetchall()
        db.close()
        # liked order: X's list, with each post X didn't return placed after its neighbour in the export
        after, prev = {}, None
        for r in sorted((r for r in rows if r["in_export"]), key=lambda r: r["rowid"]):
            if r["walk"] is None: after.setdefault(prev, []).append(r)
            else: prev = r["id"]
        order = after.get(None, []) if prev is None else []
        for r in sorted((r for r in rows if r["walk"] is not None), key=lambda r: (-r["walk"], r["position"])):
            order.append(r); order += after.get(r["id"], [])
        if prev is not None: order += after.get(None, [])
        posts, files = [], {}
        fts = sqlite3.connect(":memory:", check_same_thread=False)
        fts.execute("CREATE VIRTUAL TABLE t USING fts5(text, alt, tokenize=\"unicode61 remove_diacritics 2\")")
        for i, r in enumerate(order):
            ms = media.get(r["id"], []); photos = [m for m in ms if m["type"] == "photo" and m["file"]]
            text = clean(r["text"], json.loads(r["json"]) if r["json"] else None)
            posts.append({"id": r["id"], "date": r["created_at"], "text": text, "gone": r["json"] is None,
                          "video": any(m["type"] != "photo" for m in ms),
                          "photos": [{"key": m["key"], "w": m["width"], "h": m["height"], "alt": m["alt_text"] or ""} for m in photos]})
            files.update((m["key"], m["file"]) for m in photos)
            fts.execute("INSERT INTO t(rowid,text,alt) VALUES(?,?,?)", (i, text, " ".join(m["alt_text"] or "" for m in photos)))
        self.posts, self.files, self.fts = posts, files, fts
        self.years = sorted({p["date"][:4] for p in posts if p["date"]}, reverse=True)

    def find(self, post_id):
        self.refresh()
        with self.lock:
            return next((p for p in self.posts if p["id"] == post_id), None)

    def query(self, q, kind, year, sort, offset):
        self.refresh()
        with self.lock:
            posts, hits = self.posts, range(len(self.posts))
            words = re.findall(r"\w+", q)
            if words:
                match = " ".join(f'"{w}"*' for w in words)
                hits = [r[0] for r in self.fts.execute("SELECT rowid FROM t WHERE t MATCH ? ORDER BY rowid", (match,))]
            elif q.strip():  # emoji or punctuation only
                hits = [i for i in hits if q.strip() in posts[i]["text"]]
            test = {"photos": lambda p: p["photos"], "text": lambda p: not p["photos"] and not p["video"],
                    "video": lambda p: p["video"], "gone": lambda p: p["gone"]}.get(kind, lambda p: True)
            found = [posts[i] for i in hits if test(posts[i]) and (not year or (posts[i]["date"] or "").startswith(year))]
            if sort in ("newest", "oldest"):
                found.sort(key=lambda p: int(p["id"]), reverse=sort == "newest")
            return {"total": len(found), "years": self.years, "items": found[offset:offset + PAGE],
                    "next": offset + PAGE if offset + PAGE < len(found) else None}


class Thumbs:
    def __init__(self, index):
        self.index, self.slots = index, threading.Semaphore(2)
        CACHE.mkdir(parents=True, exist_ok=True)

    def get(self, key):
        out = CACHE / f"{key}-{WIDTH}q{QUALITY}.avif"
        if out.exists(): return out
        with self.slots:
            if out.exists(): return out
            with Image.open(DATA / self.index.files[key]) as im:
                im.draft(None, (WIDTH * 2, WIDTH * 4))  # decode big jpegs at reduced size, to save memory
                icc = im.info.get("icc_profile")
                im = ImageOps.exif_transpose(im)
                if im.mode not in ("RGB", "RGBA"):
                    icc = icc if im.mode in ("P", "RGBX") else None
                    im = im.convert("RGBA" if im.mode in ("P", "LA", "PA") else "RGB")
                im.thumbnail((WIDTH, WIDTH * 2), Image.Resampling.LANCZOS)
                tmp = out.with_name(f"{out.name}.{threading.get_ident()}.part")
                extra = {"icc_profile": icc} if icc else {}
                im.save(tmp, "AVIF", quality=QUALITY, speed=6, subsampling="4:2:0", max_threads=1, **extra)
            os.replace(tmp, out)
        return out

    def warm(self):
        """Fill the cache in the background, at startup and as new likes arrive."""
        failed = set()
        while True:
            try:
                self.index.refresh(); made = 0
                for key in list(self.index.files):
                    if key in failed or (CACHE / f"{key}-{WIDTH}q{QUALITY}.avif").exists(): continue
                    try: self.get(key); made += 1
                    except Exception as e: failed.add(key); print(f"thumbnail {key}: {e}", flush=True)
                if made: print(f"made {made} thumbnails", flush=True)
            except Exception as e: print(f"warm: {e}", flush=True)
            time.sleep(600)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version, timeout = "HTTP/1.1", 60
    def log_message(self, *a): pass

    def reply(self, code, body, ctype="text/plain; charset=utf-8", cache="no-store"):
        self.send_response(code)
        for k, v in {"Content-Type": ctype, "Content-Length": str(len(body)), "Cache-Control": cache,
                     "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer",
                     "Cross-Origin-Resource-Policy": "same-origin",
                     "Content-Security-Policy": "default-src 'none'; img-src 'self'; script-src 'self'; style-src 'self'; "
                         "connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"}.items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(body)

    def do_GET(self):
        # other websites must not be able to reach this by pointing their own name at it
        if (self.headers.get("Host") or "").rsplit(":", 1)[0] not in ALLOWED:
            return self.reply(403, b"unknown host")
        u = urllib.parse.urlsplit(self.path)
        try:
            if u.path in STATIC:
                name, ctype = STATIC[u.path]
                return self.reply(200, (HERE / name).read_bytes(), ctype, "no-cache")
            m = re.fullmatch(r"/api/likes/(\d+)", u.path)
            if m and (p := INDEX.find(m[1])):
                return self.reply(200, json.dumps(p, ensure_ascii=False).encode(), "application/json")
            if u.path == "/api/likes":
                q = dict(urllib.parse.parse_qsl(u.query)); off = q.get("offset", "0")
                d = INDEX.query(q.get("q", "")[:300], q.get("kind", ""), q.get("year", "")[:4], q.get("sort", ""),
                                int(off) if off.isdecimal() else 0)
                return self.reply(200, json.dumps(d, ensure_ascii=False).encode(), "application/json")
            m = re.fullmatch(r"/(thumb|photo)/(\d+_\d+)", u.path)
            if m and m[2] in INDEX.files:
                p = THUMBS.get(m[2]) if m[1] == "thumb" else DATA / INDEX.files[m[2]]
                return self.reply(200, p.read_bytes(), TYPES.get(p.suffix, "image/avif"), "private, max-age=31536000, immutable")
            self.reply(404, b"not found")
        except (BrokenPipeError, ConnectionResetError): self.close_connection = True
        except Exception as e:
            print(f"{u.path}: {e!r}", flush=True); self.reply(500, b"something went wrong; see the journal")
    do_HEAD = do_GET


if __name__ == "__main__":
    INDEX = Index(); THUMBS = Thumbs(INDEX)
    threading.Thread(target=THUMBS.warm, daemon=True).start()
    http.server.ThreadingHTTPServer.daemon_threads = True
    print(f"{len(INDEX.posts)} likes, {len(INDEX.files)} photos on {HOST}:{PORT}", flush=True)
    http.server.ThreadingHTTPServer((HOST, int(PORT)), Handler).serve_forever()
