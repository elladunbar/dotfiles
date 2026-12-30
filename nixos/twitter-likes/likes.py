#!/usr/bin/env python3
"""Save your liked posts (text + photos) into one self-contained folder.

  likes.py login                 sign in to X (waits for the browser), then exit
  likes.py finish URL            fallback: paste the address the browser landed on
  likes.py sync                  resume/finish the backfill, then fetch newer likes
  likes.py import-archive ZIP    add likes from an X data export (free)
  likes.py status                what is saved

Needs $LIKES_USER_ID (numeric) and $LIKES_CLIENT_ID (the X app's OAuth 2.0 client ID).
Data folder: --data DIR, else $LIKES_DATA, else ./data beside this script.
  likes.db      SQLite: posts, media, walks (progress)
  media/YYYY/MM/<post id>-<n>.jpg
  raw/<walk>/<page>.json.gz      every API response, exactly as paid for
  token.json    sign-in (private)

Exit codes: 0 done, 1 error, 3 sign-in needed, 75 paused (spend/rate limit; rerun to resume).
"""
import argparse, base64, collections, contextlib, fcntl, gzip, hashlib, http.server, json, os, pathlib
import re, secrets, sqlite3, sys, time, zipfile
import urllib.error, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

CLIENT_ID = os.environ.get("LIKES_CLIENT_ID", "")
USER_ID = os.environ.get("LIKES_USER_ID", "")
REDIRECT = os.environ.get("LIKES_REDIRECT", "http://127.0.0.1:8080/callback")
SCOPES = "like.read tweet.read users.read offline.access"
API = "https://api.x.com/2"
PRICE = 0.001            # per post and per media item, as billed on 2026-12-29
FIRST_PAGE, UPDATE_PAGE = 100, 10
KNOWN_TO_STOP = 3        # an update stops after this many already-saved likes (one could be a re-like)
MAX_TRIES = 5            # per photo, across runs

SCHEMA = """
CREATE TABLE IF NOT EXISTS posts(
  id TEXT PRIMARY KEY, created_at TEXT, text TEXT NOT NULL,
  json TEXT,                      -- full API object; NULL if only known from the data export
  in_export INTEGER NOT NULL DEFAULT 0,
  walk INTEGER, position INTEGER, -- like order: newest = highest walk, then lowest position
  first_saved_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS media(
  key TEXT PRIMARY KEY, post_id TEXT NOT NULL, n INTEGER NOT NULL, type TEXT, url TEXT, alt_text TEXT,
  width INTEGER, height INTEGER, json TEXT NOT NULL,
  file TEXT, bytes INTEGER, sha256 TEXT, tries INTEGER NOT NULL DEFAULT 0, error TEXT);
CREATE TABLE IF NOT EXISTS post_media(post_id TEXT, n INTEGER, key TEXT, PRIMARY KEY(post_id, n));
CREATE TABLE IF NOT EXISTS walks(     -- one pass down the likes list, newest to oldest
  id INTEGER PRIMARY KEY, started_at TEXT NOT NULL, finished_at TEXT, cursor TEXT,
  pages INTEGER NOT NULL DEFAULT 0, items INTEGER NOT NULL DEFAULT 0, billable INTEGER NOT NULL DEFAULT 0);
CREATE INDEX IF NOT EXISTS posts_order ON posts(walk DESC, position);
PRAGMA user_version = 1;
"""

class Paused(Exception): pass
class NeedLogin(Exception): pass
class BadCursor(Exception): pass
class HTTPFail(Exception):
    def __init__(self, code, body, headers):
        super().__init__(f"HTTP {code}: {body[:600]}"); self.code, self.body, self.headers = code, body, headers

now = lambda: datetime.now(timezone.utc).isoformat(timespec="seconds")
log = lambda *a: print(*a, flush=True)

def http_req(url, data=None, headers=None):
    r = urllib.request.Request(url, data=data, headers={"User-Agent": "likes-archiver/1.0", **(headers or {})})
    try:
        with urllib.request.urlopen(r, timeout=60) as resp:
            return resp.read()
    except urllib.error.HTTPError as e:
        raise HTTPFail(e.code, e.read(4000).decode(errors="replace"), e.headers) from None

def write_atomic(path, blob, mode=0o644):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".part")
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode), "wb") as f:
        f.write(blob); f.flush(); os.fsync(f.fileno())
    os.replace(tmp, path)

# ---------------------------------------------------------------- sign-in
class Auth:
    def __init__(self, root):
        self.path, self.pending = root / "token.json", root / "login-pending.json"

    def link(self):
        p = {"verifier": secrets.token_urlsafe(64), "state": secrets.token_urlsafe(24), "redirect": REDIRECT}
        write_atomic(self.pending, json.dumps(p).encode(), 0o600)
        ch = base64.urlsafe_b64encode(hashlib.sha256(p["verifier"].encode()).digest()).rstrip(b"=").decode()
        return p, "https://x.com/i/oauth2/authorize?" + urllib.parse.urlencode({
            "response_type": "code", "client_id": CLIENT_ID, "redirect_uri": REDIRECT, "scope": SCOPES,
            "state": p["state"], "code_challenge": ch, "code_challenge_method": "S256"}, quote_via=urllib.parse.quote)

    def wait(self, p, minutes=30):
        got, start = {}, time.time()
        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a): pass
            def do_GET(self):
                u = urllib.parse.urlsplit(self.path); q = dict(urllib.parse.parse_qsl(u.query))
                ok = u.path == "/callback" and q.get("state") == p["state"]
                if ok: got.update(q)
                self.send_response(200 if ok else 404)
                self.send_header("Content-Type", "text/plain"); self.end_headers()
                self.wfile.write(b"Signed in. You can close this tab." if ok else b"Not found")
        u = urllib.parse.urlsplit(p["redirect"])
        with http.server.HTTPServer((u.hostname, u.port), H) as s:
            s.timeout = 2
            while not got and time.time() < start + minutes * 60:
                s.handle_request()
                if self.path.exists() and self.path.stat().st_mtime > start: return None  # `finish` was used
        if not got: raise NeedLogin("nobody signed in before the time limit")
        return got

    def redeem(self, q):
        p = json.loads(self.pending.read_text())
        if q.get("state") != p["state"]: raise NeedLogin("that address is from an older sign-in link")
        if "code" not in q: raise NeedLogin(f"X did not authorize: {q.get('error')}")
        self._grant({"grant_type": "authorization_code", "code": q["code"],
                     "redirect_uri": p["redirect"], "code_verifier": p["verifier"]})
        self.pending.unlink()

    def _grant(self, form):
        t = json.loads(http_req(f"{API}/oauth2/token", urllib.parse.urlencode({**form, "client_id": CLIENT_ID}).encode(),
                                {"Content-Type": "application/x-www-form-urlencoded"}))
        t["expires_at"] = time.time() + t.get("expires_in", 7200)
        write_atomic(self.path, json.dumps(t).encode(), 0o600)  # refresh tokens are single-use: save at once
        return t

    def token(self, force=False):
        if not self.path.exists(): raise NeedLogin("not signed in")
        t = json.loads(self.path.read_text())
        if force or t["expires_at"] < time.time() + 120:
            if "refresh_token" not in t: raise NeedLogin("sign-in expired")
            try: t = self._grant({"grant_type": "refresh_token", "refresh_token": t["refresh_token"]})
            except HTTPFail as e:
                if e.code in (400, 401): raise NeedLogin(f"X rejected the saved sign-in ({e})") from None
                raise
        return t["access_token"]

# ---------------------------------------------------------------- X API
BILLING = re.compile(r"credit|spend|billing|usage.?cap|usagecap", re.I)

def get_page(auth, cursor, size):
    q = {"max_results": size, "expansions": "attachments.media_keys",
         "post.fields": "created_at,note_post,attachments,entities,lang,public_metrics,conversation_id,possibly_sensitive,article_title",
         "media.fields": "url,type,alt_text,width,height,preview_image_url,duration_ms,variants"}
    if cursor: q["pagination_token"] = cursor
    url = f"{API}/users/{USER_ID}/liked_tweets?" + urllib.parse.urlencode(q)
    refreshed = False; waits = 0; errors = 0
    while True:
        try:
            return http_req(url, headers={"Authorization": "Bearer " + auth.token()})
        except HTTPFail as e:
            if e.code == 402 or (e.code in (403, 429) and BILLING.search(e.body)):
                raise Paused(f"X says the spending limit or credits are used up ({e})") from None
            if e.code == 401 and not refreshed:
                auth.token(force=True); refreshed = True; continue
            if e.code == 401: raise NeedLogin(str(e)) from None
            if e.code == 429:
                reset = e.headers.get("x-rate-limit-reset") if e.headers else None
                wait = max(5, float(reset) - time.time() + 3) if reset else 900
                waits += 1
                if waits > 2 or wait > 1000: raise Paused(f"rate limited ({e})") from None
                log(f"rate limited; waiting {wait:.0f}s"); time.sleep(wait); continue
            if e.code == 400 and cursor and "pagination_token" in e.body: raise BadCursor(str(e)) from None
            if e.code < 500: raise
            err = e
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            err = e
        errors += 1
        if errors > 3: raise Paused(f"X is not responding ({err})") from None
        time.sleep(5 * 3 ** (errors - 1))

# ---------------------------------------------------------------- storage
class Archive:
    def __init__(self, root):
        self.root = root; root.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.db = sqlite3.connect(root / "likes.db"); self.db.row_factory = sqlite3.Row
        self.db.executescript(SCHEMA)

    def one(self, sql, *a): return self.db.execute(sql, a).fetchone()[0]

    @contextlib.contextmanager
    def lock(self):
        with open(self.root / ".lock", "w") as f:
            try: fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError: raise SystemExit("another likes.py is already running") from None
            yield

    def save_page(self, walk, raw):
        """Raw file first, then posts + media + progress in one transaction. Returns (posts, known, next cursor)."""
        d = json.loads(raw); posts = d.get("data", []); nxt = d.get("meta", {}).get("next_token")
        media = {m["media_key"]: m for m in d.get("includes", {}).get("media", [])}
        w = self.db.execute("SELECT * FROM walks WHERE id=?", (walk,)).fetchone()
        write_atomic(self.root / "raw" / f"{walk:05d}" / f"{w['pages']:05d}.json.gz", gzip.compress(raw))
        known = 0
        with self.db:
            for i, p in enumerate(posts):
                old = self.db.execute("SELECT walk FROM posts WHERE id=?", (p["id"],)).fetchone()
                known += bool(old and old["walk"] is not None and old["walk"] < walk)
                text = (p.get("note_post") or {}).get("text") or p.get("text", "")
                self.db.execute("""INSERT INTO posts(id,created_at,text,json,walk,position,first_saved_at)
                    VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET created_at=excluded.created_at,
                    text=excluded.text, json=excluded.json, walk=coalesce(walk,excluded.walk),
                    position=coalesce(position,excluded.position)""",
                    (p["id"], p.get("created_at"), text, json.dumps(p, ensure_ascii=False), walk, w["items"] + i, now()))
                for n, k in enumerate(p.get("attachments", {}).get("media_keys", []), 1):
                    self.db.execute("INSERT OR IGNORE INTO post_media VALUES(?,?,?)", (p["id"], n, k))
                    m = media.get(k)
                    if m: self.db.execute("""INSERT OR IGNORE INTO media(key,post_id,n,type,url,alt_text,width,height,json)
                        VALUES(?,?,?,?,?,?,?,?,?)""", (k, p["id"], n, m.get("type"), m.get("url"), m.get("alt_text"),
                        m.get("width"), m.get("height"), json.dumps(m, ensure_ascii=False)))
            self.db.execute("UPDATE walks SET cursor=?, pages=pages+1, items=items+?, billable=billable+? WHERE id=?",
                            (nxt, len(posts), len(posts) + len(media), walk))
        return len(posts), known, nxt

    def download_photos(self):
        rows = self.db.execute("""SELECT m.key,m.url,m.post_id,m.n,p.created_at FROM media m JOIN posts p ON p.id=m.post_id
            WHERE m.type='photo' AND m.file IS NULL AND m.tries<? ORDER BY m.rowid""", (MAX_TRIES,)).fetchall()
        def get(r):
            try:
                u = urllib.parse.urlsplit(r["url"] or "")
                if u.scheme != "https" or u.netloc != "pbs.twimg.com": raise ValueError("unexpected photo address")
                ext = pathlib.PurePosixPath(u.path).suffix.lower()
                if ext not in (".jpg", ".jpeg", ".png", ".webp", ".gif"): ext = ".jpg"
                blob = http_req(f"https://pbs.twimg.com{u.path}?name=orig")
                if not blob: raise ValueError("empty photo")
                y, m = (r["created_at"] or "0000-00")[:7].split("-")
                rel = f"media/{y}/{m}/{r['post_id']}-{r['n']}{ext}"
                write_atomic(self.root / rel, blob)
                return r["key"], rel, len(blob), hashlib.sha256(blob).hexdigest(), None
            except (HTTPFail, ValueError, urllib.error.URLError, TimeoutError, ConnectionError) as e:
                return r["key"], None, None, None, str(e)[:200]
        ok = 0
        with ThreadPoolExecutor(4) as ex:
            for key, rel, size, sha, err in ex.map(get, rows):
                with self.db: self.db.execute("UPDATE media SET file=?,bytes=?,sha256=?,error=?,tries=tries+1 WHERE key=?",
                                              (rel, size, sha, err, key))
                ok += err is None
        return ok, len(rows) - ok

    def import_export(self, zpath):
        with zipfile.ZipFile(zpath) as z: s = z.read("data/like.js").decode()
        likes = [x["like"] for x in json.loads(s[s.index("=") + 1:])]
        with self.db:
            for l in likes:
                i = int(l["tweetId"])
                made = datetime.fromtimestamp(((i >> 22) + 1288834974657) / 1000, timezone.utc).strftime(
                    "%Y-%m-%dT%H:%M:%S.000Z") if i > 3e10 else None
                self.db.execute("""INSERT INTO posts(id,created_at,text,in_export,first_saved_at) VALUES(?,?,?,1,?)
                    ON CONFLICT(id) DO UPDATE SET in_export=1""", (l["tweetId"], made, l.get("fullText", ""), now()))
        log(f"imported {len(likes)} likes from the export")

    def sync(self, auth):
        self.download_photos()  # retry earlier failures; free
        w = self.db.execute("SELECT * FROM walks WHERE finished_at IS NULL ORDER BY id LIMIT 1").fetchone()
        if w:
            log(f"resuming pass {w['id']} at page {w['pages'] + 1}"); self.walk(auth, w["id"])
            if self.one("SELECT max(julianday('now')-julianday(started_at)) FROM walks WHERE id=?", w["id"]) < 1 / 24: return
        with self.db: wid = self.db.execute("INSERT INTO walks(started_at) VALUES(?)", (now(),)).lastrowid
        self.walk(auth, wid)

    def walk(self, auth, wid):
        first = not self.one("SELECT count(*) FROM walks WHERE finished_at IS NOT NULL")
        restarted = False; known_total = 0
        while True:
            w = self.db.execute("SELECT * FROM walks WHERE id=?", (wid,)).fetchone()
            try: raw = get_page(auth, w["cursor"], FIRST_PAGE if first else UPDATE_PAGE)
            except BadCursor as e:
                if restarted: raise
                log(f"saved position expired; restarting this pass from the top ({e})"); restarted = True
                with self.db: self.db.execute("UPDATE walks SET cursor=NULL WHERE id=?", (wid,))
                continue
            n, known, nxt = self.save_page(wid, raw); known_total += known
            ok, bad = self.download_photos()
            w2 = self.db.execute("SELECT * FROM walks WHERE id=?", (wid,)).fetchone()
            log(f"pass {wid} page {w2['pages']}: {n} posts, {ok} photos" + (f", {bad} photo failures" if bad else "")
                + f" | total {w2['items']} posts, about ${w2['billable'] * PRICE:.2f}")
            if not nxt or nxt == w["cursor"] or (not first and known_total >= KNOWN_TO_STOP):
                with self.db: self.db.execute("UPDATE walks SET finished_at=?, cursor=NULL WHERE id=?", (now(), wid))
                return

    def status(self):
        o = self.one
        log(f"posts: {o('SELECT count(*) FROM posts')} ({o('SELECT count(*) FROM posts WHERE json IS NOT NULL')} from the API, "
            f"{o('SELECT count(*) FROM posts WHERE json IS NULL')} only in the export)")
        log(f"photos: {o('SELECT count(*) FROM media WHERE file IS NOT NULL')} saved, "
            f"{o('SELECT coalesce(sum(bytes),0) FROM media') / 1e9:.2f} GB; "
            f"{o('''SELECT count(*) FROM media WHERE type='photo' AND file IS NULL''')} missing")
        log("media types:", dict(self.db.execute("SELECT type,count(*) FROM media GROUP BY type").fetchall()))
        log(f"oldest post from API: {o('SELECT min(created_at) FROM posts WHERE json IS NOT NULL')}")
        log(f"billable items: {o('SELECT coalesce(sum(billable),0) FROM walks')} (about ${o('SELECT coalesce(sum(billable),0) FROM walks') * PRICE:.2f})")
        log("unfinished passes:", o("SELECT count(*) FROM walks WHERE finished_at IS NULL"))

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--data", default=os.environ.get("LIKES_DATA") or pathlib.Path(__file__).resolve().parent / "data")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for c in ("login", "sync", "status"): sub.add_parser(c)
    sub.add_parser("finish").add_argument("url")
    sub.add_parser("import-archive").add_argument("zip")
    a = ap.parse_args()
    if a.cmd in ("login", "finish", "sync") and not (CLIENT_ID and USER_ID.isdigit()):
        log("ERROR: set LIKES_USER_ID and LIKES_CLIENT_ID"); return 1
    ar = Archive(pathlib.Path(a.data)); auth = Auth(ar.root)
    try:
        if a.cmd == "status": ar.status()
        elif a.cmd == "import-archive":
            with ar.lock(): ar.import_export(a.zip)
        elif a.cmd == "login":
            p, url = auth.link(); log("OPEN THIS LINK:\n" + url)
            q = auth.wait(p)
            if q: auth.redeem(q)
            log("signed in")
        elif a.cmd == "finish":
            auth.redeem(dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(a.url.strip()).query))); log("signed in")
        else:
            with ar.lock():
                try: ar.sync(auth)
                finally: ar.status()
    except Paused as e: log(f"PAUSED: {e}\nEverything fetched so far is saved. Run sync again to continue."); return 75
    except NeedLogin as e: log(f"SIGN-IN NEEDED: {e}\nRun: likes.py login"); return 3
    except HTTPFail as e: log(f"ERROR: {e}"); return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
