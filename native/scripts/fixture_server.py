#!/usr/bin/env python3
"""Loopback-only native HTTP fixtures; no production requests or real credentials.

P0 probe/media and posts 1..4 retain their original behavior. P1 status/accounts
accept anonymous requests or Basic reader:test-key. P2 posts/tags/pools use the
anonymized server corpus, preserve record order, and serve bundled media only.
P2 supports numbered page/limit, post id: filters, tag/pool name matching, and
category filtering. P3/P4 adds isolated in-memory mutation workflows, community
filters and JSON tag preview. Other production search semantics are not emulated.
Run test_fixture*.py for HTTP checks on separate ephemeral ports.
"""
import argparse
import base64
from email.parser import BytesParser
from email.policy import default as email_policy
import fnmatch
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import threading
import time
from urllib.parse import parse_qs, unquote, urlsplit
from fixture_state import FixtureError, FixtureState

MEDIA = Path(__file__).resolve().parents[1] / "contract-fixtures" / "media"
SERVER_FIXTURES = MEDIA.parent / "behavior" / "server"
BASIC_READER = "Basic " + base64.b64encode(b"reader:test-key").decode("ascii")
ACCOUNT = {
    "id": 42,
    "name": "reader",
    "avatar_id": 1,
    "has_cropped_avatar": False,
    "blacklisted_tags": "gore\nyoung -rating:s",
    "per_page": 75,
    "level": 20,
    "level_string": "Member",
}

class Handler(SimpleHTTPRequestHandler):
    observation_lock = threading.Lock()
    state_lock = threading.Lock()
    collections = {
        "posts": "posts", "favorites": "posts", "pools": "pools", "tags": "tags",
        "tag_aliases": "tag_aliases", "comments": "comments", "forum_topics": "topics",
        "forum_posts": "replies", "post_flags": "flags", "users": "users", "wiki_pages": "wiki_pages",
    }

    def state(self, reset=False):
        key = (self.headers.get("X-Fixture-Session", "default"), self.headers.get("X-Fixture-Data", "recorded"))
        with self.state_lock:
            if not hasattr(self.server, "fixture_states"):
                self.server.fixture_states = {}
            if reset or key not in self.server.fixture_states:
                self.server.fixture_states[key] = FixtureState(SERVER_FIXTURES, ACCOUNT, workflow=key[1] == "workflow")
            return self.server.fixture_states[key]

    def do_POST(self):
        if urlsplit(self.path).path == "/tags/preview.json":
            return self.preview_tags()
        return self.mutate()

    def preview_tags(self):
        if not self.authorized():
            return self.respond(401, '{"error":"unauthorized"}')
        try:
            payload = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
            tags = payload.get("tags") if isinstance(payload, dict) else None
            if not isinstance(tags, str):
                raise ValueError("Expected tags string")
        except (ValueError, UnicodeError):
            return self.respond(400, '{"error":"expected JSON tags string"}')
        known = {tag["name"]: tag for tag in self.fixture("tags")}
        aliases = {alias["antecedent_name"]: alias["consequent_name"]
                   for alias in self.fixture("tag_aliases") if alias["status"] != "deleted"}
        preview = []
        for name in dict.fromkeys(tags.split()):
            resolved = aliases.get(name, name)
            item = known.get(resolved, {})
            preview.append({"id": item.get("id"), "name": name, "category": item.get("category"),
                            "postCount": item.get("post_count"), "alias": aliases.get(name),
                            "resolved": resolved, "implies": []})
        return self.respond(200, json.dumps(preview))

    def do_PUT(self):
        return self.mutate()

    def do_PATCH(self):
        return self.mutate()

    def do_DELETE(self):
        return self.mutate()

    def mutate(self):
        path = urlsplit(self.path).path
        if self.command == "POST" and path == "/__reset":
            self.state(reset=True)
            return self.respond(200, '{"success":true}')
        if self.headers.get("Authorization") != BASIC_READER:
            return self.respond(401, '{"error":"unauthorized"}')
        scenario = self.headers.get("X-Fixture-Scenario")
        if scenario in {"challenge", "challenge-write"} and "cf_clearance=fixture" not in self.headers.get("Cookie", ""):
            return self.challenge()
        if scenario == "forbidden":
            return self.respond(403, '{"error":"forbidden"}')
        if scenario == "fail-write" or scenario == "fail-vote" and path.endswith("/votes.json"):
            return self.respond(503, '{"error":"fixture write failure"}')
        fields = {key: values[-1] for key, values in parse_qs(urlsplit(self.path).query, keep_blank_values=True).items()}
        try:
            content_type = self.headers.get("Content-Type", "")
            body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
            if body and content_type.startswith("multipart/form-data"):
                message = BytesParser(policy=email_policy).parsebytes(
                    f"Content-Type: {content_type}\r\nMIME-Version: 1.0\r\n\r\n".encode() + body)
                if not message.is_multipart():
                    raise FixtureError(400, "Invalid multipart body")
                for part in message.iter_parts():
                    name = part.get_param("name", header="content-disposition")
                    if name:
                        fields[name] = part.get_payload(decode=True).decode("utf-8")
            elif body and content_type.startswith("application/x-www-form-urlencoded"):
                fields.update({key: values[-1] for key, values in parse_qs(body.decode(), keep_blank_values=True).items()})
            elif body:
                raise FixtureError(415, "Expected form data")
            status, payload, headers = self.state().mutate(self.command, path, fields)
            if scenario == "delayed-write":
                time.sleep(2)  # The operation completed even if the caller cancels its response.
            return self.respond(status, json.dumps(payload) if payload is not None else "", headers=headers)
        except FixtureError as error:
            return self.respond(error.status, json.dumps({"error": str(error)}))
        except (ValueError, UnicodeError):
            return self.respond(400, '{"error":"invalid request body"}')

    def do_HEAD(self):
        if urlsplit(self.path).path.startswith("/protected/media/"):
            return self.protected_media()
        if urlsplit(self.path).path == "/posts.json":
            return self.status()
        return super().do_HEAD()

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/__observations":
            with self.observation_lock:
                observations = list(getattr(self.server, "fixture_observations", []))
            return self.respond(200, json.dumps(observations))
        if path == "/__mutations":
            state = self.state()
            with state.lock:
                return self.respond(200, json.dumps(state.mutations))
        if path == "/":
            return self.respond(200, self.verification_page('<h1>Local verification</h1><a href="/verify">Complete fixture verification</a>'), "text/html")
        if path == "/verify":
            return self.respond(200, self.verification_page("<h1>Verified</h1><p>Return to the app and continue.</p>"), "text/html",
                                {"Set-Cookie": "cf_clearance=fixture; Path=/; HttpOnly; SameSite=Lax"})
        if path.startswith("/protected/media/"):
            return self.protected_media()
        if path in {"/users/reader.json", "/users/forbidden.json", "/users/challenge.json", "/users/delayed.json"}:
            if not self.authorized():
                return self.respond(401, '{"error":"unauthorized"}')
            if path == "/users/forbidden.json":
                return self.respond(403, '{"error":"forbidden"}')
            if path == "/users/challenge.json":
                return self.challenge()
            if path == "/users/delayed.json" or self.headers.get("X-Fixture-Scenario") == "delayed":
                time.sleep(2)
            return self.respond(200, json.dumps(self.state().profile()))
        base = self.media_origin()
        if self.path == "/probe.html":
            # Escaped JSON prevents test request headers from becoming HTML markup.
            headers = json.dumps({"userAgent": self.headers.get("User-Agent", ""),
                                  "cookie": self.headers.get("Cookie", "")}).replace("<", "\\u003c")
            return self.respond(200, f"<html><head><title>ok</title></head><body><script>window.probeHeaders={headers};</script>ok</body></html>", "text/html")
        if path.startswith("/media/"):
            self.observe_request()
            name = path.removeprefix("/media/")
            if name not in {p.name for p in MEDIA.iterdir() if p.is_file()}:
                return self.respond(404, "not found", "text/plain")
            self.path = "/" + name
            return super().do_GET()
        if path in ("/posts/1.json", "/posts/3.json"):
            if path == "/posts/3.json":
                time.sleep(2)
            return self.respond(200, json.dumps({
                "id": 1, "rating": "s", "tags": {"general": ["synthetic_fixture"]},
                "stats": {"score": {"total": 0}, "fav_count": 0},
                "uploader_id": 42, "flags": {"deleted": False}, "pools": [],
                "files": {
                    "meta": {"ext": "webm", "size": 1000, "has_sample": False},
                    "original": {"url": base + "/media/sample.webm", "width": 320, "height": 240},
                    "preview": {"jpg": None},
                    "video": {
                        "has": True,
                        "original": {"url": base + "/media/sample.webm", "codec": "vp9", "width": 320, "height": 240, "fps": 24},
                        "variants": {"mp4": {"url": base + "/media/sample.mp4", "codec": "avc1", "width": 320, "height": 240, "fps": 24}},
                        "samples": {},
                    },
                },
            }))
        if path == "/posts/2.json":
            return self.respond(403, '{"error":"forbidden"}')
        if path == "/posts/4.json":
            return self.respond(200, "not json")
        if path == "/tags/autocomplete.json" or path in {f"/{endpoint}.json" for endpoint in self.collections}:
            if not self.authorized():
                return self.respond(401, '{"error":"unauthorized"}')
            if path == "/favorites.json" and self.headers.get("Authorization") != BASIC_READER and "user_id" not in parse_qs(urlsplit(self.path).query):
                return self.respond(404, '{"error":"user required"}')
            return self.list_fixture(path)
        detail = re.fullmatch(r"/(posts|pools|tags|comments|forum_topics|forum_posts|users|wiki_pages)/([^/]+)\.json", path)
        if detail:
            if not self.authorized():
                return self.respond(401, '{"error":"unauthorized"}')
            kind, lookup = detail.groups()
            item = next((item for item in self.fixture(self.collections[kind])
                         if str(item["id"]) == lookup or item.get("name", item.get("title")) == unquote(lookup)), None)
            if item is not None:
                return self.respond(200, json.dumps(item))
        return self.respond(404, '{"error":"not found"}')

    def fixture(self, kind):
        records = self.state().records(kind)
        if kind == "posts":
            # Fixture media never inherits a caller-controlled Host or an external
            # URL. Keep wire metadata/order while serving only bundled bytes.
            base = self.media_origin()
            def local_media(value):
                if isinstance(value, dict):
                    return {key: local_media(item) for key, item in value.items()}
                if isinstance(value, list):
                    return [local_media(item) for item in value]
                if isinstance(value, str) and value.startswith(("{{host}}/", "http://", "https://")):
                    extension = Path(urlsplit(value).path).suffix
                    asset = "sample" + extension
                    if not (MEDIA / asset).is_file():
                        raise ValueError(f"No bundled fixture media for {extension}")
                    return base + "/media/" + asset
                return value
            for post in records:
                post["files"] = local_media(post["files"])
        return records

    def media_origin(self):
        # The Android emulator reaches the host through 10.0.2.2. This explicit
        # test-only choice never inherits an arbitrary request Host header.
        host = getattr(self.server, "fixture_media_host", "127.0.0.1")
        return f"http://{host}:{self.server.server_port}"

    def list_fixture(self, path):
        query = {key: values[-1] for key, values in parse_qs(urlsplit(self.path).query).items()}
        endpoint = path.split("/")[1].removesuffix(".json")
        kind = self.collections[endpoint]
        records = self.fixture(kind)
        if endpoint == "favorites":
            order = [post["id"] for post in self.state().favorite_records()]
            by_id = {post["id"]: post for post in records}
            records = [by_id[id] for id in order]
        if kind == "posts":
            ids = re.fullmatch(r"id:([\d,]+)", query.get("tags", ""))
            if ids:
                wanted = set(map(int, ids[1].split(",")))
                records = [post for post in records if post["id"] in wanted]
        else:
            pattern = query.get("search[name_matches]")
            if pattern:
                if path == "/tags/autocomplete.json" and "*" not in pattern:
                    pattern += "*"
                records = [item for item in records
                           if fnmatch.fnmatchcase(item.get("name", "").lower(), pattern.lower())]
            category = query.get("search[category]")
            if category is not None:
                records = [item for item in records if str(item["category"]) == category]
        for field in ("post_id", "topic_id", "creator_name", "category_id", "is_locked", "is_sticky"):
            value = query.get(f"search[{field}]")
            if value is not None:
                records = [item for item in records if str(item.get(field, "")).lower() == value.lower()]
        for field in ("title", "body", "antecedent_name"):
            pattern = query.get(f"search[{field}_matches]")
            if pattern:
                records = [item for item in records if fnmatch.fnmatchcase(item.get(field, "").lower(),
                           (pattern if "*" in pattern else "*" + pattern + "*").lower())]
        if kind == "tag_aliases" and "search[antecedent_name]" in query:
            records = [item for item in records if item["antecedent_name"] == query["search[antecedent_name]"]]
        if kind == "flags" and query.get("search[type]") in {"flag", "deletion"}:
            deleted = query["search[type]"] == "deletion"
            records = [item for item in records if item["is_deletion"] == deleted]
        order = query.get("search[order]")
        if order in {"id_desc", "id_asc"}:
            records.sort(key=lambda item: item["id"], reverse=order == "id_desc")
        elif order == "score":
            records.sort(key=lambda item: item["stats"]["score"]["total"] if kind == "posts" else item.get("score", 0), reverse=True)
        # Numbered pagination follows test/_support/fake_e621.dart. This small
        # deterministic corpus is not a complete production search emulator.
        page = query.get("page", "1")
        limit = query.get("limit", "75")
        if re.fullmatch(r"[ab]\d+", page):
            return self.respond(501, '{"error":"sequential pagination is not implemented"}')
        if (not page.isascii() or not page.isdigit() or not 1 <= int(page) <= 750
                or not limit.isascii() or not limit.isdigit() or not 0 <= int(limit) <= 320):
            return self.respond(410, '{"error":"invalid page or limit"}')
        start = (int(page) - 1) * int(limit)
        records = records[start:start + int(limit)]
        return self.respond(200, json.dumps(records))

    def authorized(self):
        authorization = self.headers.get("Authorization", "")
        return not authorization or authorization == BASIC_READER

    def observe_request(self):
        # Record only header presence, never credential values, for redirect tests.
        record = {"path": urlsplit(self.path).path, "method": self.command,
                  "host": self.headers.get("Host", ""), "range": self.headers.get("Range"),
                  "hasAuthorization": bool(self.headers.get("Authorization")),
                  "hasCookie": bool(self.headers.get("Cookie")),
                  "hasPrivateHeader": bool(self.headers.get("X-Private-Key"))}
        with self.observation_lock:
            if not hasattr(self.server, "fixture_observations"):
                self.server.fixture_observations = []
            self.server.fixture_observations.append(record)

    def protected_media(self):
        self.observe_request()
        if self.headers.get("Authorization") != BASIC_READER:
            return self.respond(401, '{"error":"unauthorized"}')
        path = urlsplit(self.path).path
        if path == "/protected/media/redirect.mp4":
            return self.respond(307, "", headers={"Location": f"http://localhost:{self.server.server_port}/media/sample.mp4"})
        if path not in {"/protected/media/sample.mp4", "/protected/media/no-range.mp4", "/protected/media/slow.mp4"}:
            return self.respond(404, '{"error":"not found"}')
        data = (MEDIA / "sample.mp4").read_bytes()
        start, end, status = 0, len(data) - 1, 200
        requested = self.headers.get("Range") if not path.endswith("no-range.mp4") else None
        if requested:
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", requested)
            if not match:
                return self.respond(416, "", headers={"Content-Range": f"bytes */{len(data)}"})
            start = int(match[1])
            end = min(int(match[2]), end) if match[2] else end
            if start > end or start >= len(data):
                return self.respond(416, "", headers={"Content-Range": f"bytes */{len(data)}"})
            status = 206
        self.send_response(status)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.end_headers()
        if self.command == "HEAD":
            return
        try:
            if path.endswith("slow.mp4"):
                for offset in range(start, end + 1, 4096):
                    self.wfile.write(data[offset:min(offset + 4096, end + 1)])
                    self.wfile.flush()
                    time.sleep(0.05)
            else:
                self.wfile.write(data[start:end + 1])
        except (BrokenPipeError, ConnectionResetError):
            pass

    def challenge(self):
        return self.respond(403, "<html><head><title>Challenge</title></head><body>Fixture challenge</body></html>",
                            "text/html", {"cf-mitigated": "challenge"})

    @staticmethod
    def verification_page(body):
        return ('<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">'
                '<title>Local verification</title><style>body{font:18px system-ui;margin:24px}'
                'a{display:inline-block;padding:16px 0}</style></head><body>' + body + '</body></html>')

    def status(self):
        if not self.authorized():
            return self.respond(401, '{"error":"unauthorized"}')
        scenario = self.headers.get("X-Fixture-Scenario")
        if scenario == "challenge" and "cf_clearance=fixture" not in self.headers.get("Cookie", ""):
            return self.challenge()
        if scenario == "forbidden":
            return self.respond(403, '{"error":"forbidden"}')
        return self.respond(200, '{"success":true}')

    def respond(self, status, text, content_type="application/json", headers=None):
        data = text.encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        if self.command == "HEAD":
            return
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass  # Expected when the cancellation probe closes its socket.

    def end_headers(self):
        # This HTTP/1.0 fixture closes every connection. State that explicitly
        # so pooled native clients do not reuse a socket after a write/read.
        self.send_header("Connection", "close")
        super().end_headers()

    def log_message(self, *args):
        pass

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=18087)
    parser.add_argument("--media-host", choices=("127.0.0.1", "10.0.2.2"), default="127.0.0.1")
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), lambda *a, **kw: Handler(*a, directory=str(MEDIA), **kw))
    server.fixture_media_host = args.media_host
    print(f"Fixture server ready at http://127.0.0.1:{args.port}", flush=True)
    server.serve_forever()
