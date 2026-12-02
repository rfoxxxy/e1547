#!/usr/bin/env python3
"""Exercise native HTTP fixtures on a dedicated ephemeral loopback port."""
from concurrent.futures import ThreadPoolExecutor
from http.server import ThreadingHTTPServer
import json
import threading
import time
import unittest
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen, build_opener, HTTPRedirectHandler

import fixture_server


class FixtureServerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = ThreadingHTTPServer(
            ("127.0.0.1", 0),
            lambda *args, **kwargs: fixture_server.Handler(
                *args, directory=str(fixture_server.MEDIA), **kwargs
            ),
        )
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.origin = f"http://127.0.0.1:{cls.server.server_port}"
        cls.account = {
            "id": 42, "name": "reader", "avatar_id": 1,
            "has_cropped_avatar": False, "blacklisted_tags": "gore\nyoung -rating:s",
            "per_page": 75, "level": 20, "level_string": "Member",
        }
        cls.valid_auth = {"Authorization": "Basic cmVhZGVyOnRlc3Qta2V5"}

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join()

    def request(self, path, method="GET", headers=None):
        request = Request(self.origin + path, method=method, headers=headers or {})
        try:
            response = urlopen(request, timeout=5)
        except HTTPError as error:
            response = error
        with response:
            return response.status, response.headers, response.read()

    def fixture(self, name):
        return json.loads((fixture_server.SERVER_FIXTURES / f"{name}.json").read_text())

    def test_protected_video_ranges_and_no_range_fallback(self):
        data = (fixture_server.MEDIA / "sample.mp4").read_bytes()
        self.assertEqual(self.request("/protected/media/sample.mp4")[0], 401)
        status, headers, body = self.request("/protected/media/sample.mp4", headers={**self.valid_auth, "Range": "bytes=10-31"})
        self.assertEqual(status, 206)
        self.assertEqual(headers["Content-Range"], f"bytes 10-31/{len(data)}")
        self.assertEqual(body, data[10:32])
        status, _, body = self.request("/protected/media/no-range.mp4", headers={**self.valid_auth, "Range": "bytes=10-31"})
        self.assertEqual(status, 200)
        self.assertEqual(body, data)
        self.assertEqual(self.request("/protected/media/sample.mp4", headers={**self.valid_auth, "Range": f"bytes={len(data)}-"})[0], 416)

    def test_cross_origin_video_redirect_and_safe_observations(self):
        class NoRedirect(HTTPRedirectHandler):
            def redirect_request(self, *args, **kwargs):
                return None
        request = Request(self.origin + "/protected/media/redirect.mp4", headers={
            **self.valid_auth, "X-Private-Key": "fixture-secret", "Cookie": "cf_clearance=fixture",
        })
        with self.assertRaises(HTTPError) as error:
            build_opener(NoRedirect()).open(request, timeout=5)
        self.assertEqual(error.exception.code, 307)
        location = error.exception.headers["Location"]
        self.assertEqual(location, f"http://localhost:{self.server.server_port}/media/sample.mp4")
        with urlopen(location, timeout=5) as response:
            self.assertEqual(response.read(), (fixture_server.MEDIA / "sample.mp4").read_bytes())
        observations = json.loads(self.request("/__observations")[2])
        original = next(item for item in reversed(observations) if item["path"] == "/protected/media/redirect.mp4")
        redirected = next(item for item in reversed(observations) if item["host"].startswith("localhost:"))
        self.assertTrue(original["hasAuthorization"] and original["hasCookie"] and original["hasPrivateHeader"])
        self.assertFalse(redirected["hasAuthorization"] or redirected["hasCookie"] or redirected["hasPrivateHeader"])
        self.assertNotIn("fixture-secret", json.dumps(observations))
        self.assertNotIn("cmVhZGVy", json.dumps(observations))

    def test_browser_verification_cookie_allows_status_retry(self):
        scenario = {"X-Fixture-Scenario": "challenge"}
        self.assertEqual(self.request("/posts.json?limit=1", "HEAD", scenario)[0], 403)
        self.assertIn(b"/verify", self.request("/")[2])
        status, headers, _ = self.request("/verify")
        self.assertEqual(status, 200)
        self.assertIn("HttpOnly", headers["Set-Cookie"])
        self.assertEqual(self.request("/posts.json?limit=1", "HEAD", {**scenario, "Cookie": "cf_clearance=fixture"})[0], 200)
        self.assertEqual(self.request("/posts.json?limit=1", "HEAD", {**scenario, "Cookie": "cf_clearance=fixture", "Authorization": "Basic wrong"})[0], 401)

    def test_p0_routes_keep_their_payloads_and_delay(self):
        status, _, body = self.request("/posts/1.json?v2=true&mode=extended")
        self.assertEqual(status, 200)
        post = json.loads(body)
        self.assertEqual(post["id"], 1)
        self.assertIsNone(post["files"]["preview"]["jpg"])
        self.assertEqual(post["files"]["original"]["url"], self.origin + "/media/sample.webm")
        self.assertEqual(post["files"]["video"]["variants"]["mp4"]["codec"], "avc1")
        self.assertEqual(self.request("/posts/2.json")[0], 403)
        self.assertEqual(self.request("/posts/4.json")[2], b"not json")
        start = time.monotonic()
        self.assertEqual(self.request("/posts/3.json")[2], body)
        self.assertGreaterEqual(time.monotonic() - start, 1.9)

    def test_p0_probe_and_bundled_media(self):
        status, _, body = self.request("/probe.html", headers={
            "User-Agent": "native-fixture-test", "Cookie": "test=</script>",
        })
        self.assertEqual(status, 200)
        self.assertIn(b"native-fixture-test", body)
        self.assertIn(b"test=\\u003c/script>", body)
        for asset in fixture_server.MEDIA.glob("sample.*"):
            with self.subTest(asset=asset.name):
                status, _, body = self.request("/media/" + asset.name)
                self.assertEqual(status, 200)
                self.assertEqual(body, asset.read_bytes())
        self.assertEqual(self.request("/media/../fixture_server.py")[0], 404)

    def test_head_status_auth_and_challenge_classification(self):
        scenarios = [
            ({}, 200, False),
            (self.valid_auth, 200, False),
            ({"Authorization": "Basic wrong"}, 401, False),
            ({"X-Fixture-Scenario": "forbidden"}, 403, False),
            ({"X-Fixture-Scenario": "challenge"}, 403, True),
            ({"Authorization": "Basic wrong", "X-Fixture-Scenario": "challenge"}, 401, False),
        ]
        for headers, expected_status, challenge in scenarios:
            with self.subTest(headers=headers):
                status, response_headers, body = self.request("/posts.json?limit=1", "HEAD", headers)
                self.assertEqual(status, expected_status)
                self.assertEqual(body, b"")
                self.assertEqual(response_headers.get("cf-mitigated") == "challenge", challenge)
                self.assertGreater(int(response_headers["Content-Length"]), 0)

    def test_account_auth_and_distinct_forbidden_challenge(self):
        for headers in ({}, self.valid_auth):
            status, _, body = self.request("/users/reader.json", headers=headers)
            self.assertEqual(status, 200)
            self.assertEqual(json.loads(body), self.account)
        self.assertEqual(self.request("/users/reader.json", headers={"Authorization": "Bearer wrong"})[0], 401)
        status, headers, body = self.request("/users/forbidden.json")
        self.assertEqual(status, 403)
        self.assertIsNone(headers.get("cf-mitigated"))
        self.assertEqual(json.loads(body), {"error": "forbidden"})
        status, headers, body = self.request("/users/challenge.json")
        self.assertEqual(status, 403)
        self.assertEqual(headers["cf-mitigated"], "challenge")
        self.assertEqual(headers["Content-Type"], "text/html")
        self.assertIn(b"<html>", body)

    def test_delayed_accounts_allow_another_identity_request(self):
        scenarios = [("/users/delayed.json", self.valid_auth),
                     ("/users/reader.json", {**self.valid_auth, "X-Fixture-Scenario": "delayed"})]
        with ThreadPoolExecutor(max_workers=2) as executor:
            start = time.monotonic()
            delayed = [executor.submit(self.request, path, headers=headers) for path, headers in scenarios]
            status, _, body = self.request("/users/reader.json", headers=self.valid_auth)
            self.assertEqual(status, 200)
            self.assertEqual(json.loads(body), self.account)
            self.assertLess(time.monotonic() - start, 1.9)
            for pending in delayed:
                status, _, body = pending.result(timeout=5)
                self.assertEqual(status, 200)
                self.assertEqual(json.loads(body), self.account)
            self.assertGreaterEqual(time.monotonic() - start, 1.9)

    def test_post_listing_pagination_id_filter_and_local_media(self):
        source = self.fixture("posts")
        ids = [post["id"] for post in source]
        status, _, body = self.request("/posts.json", headers={"Host": "external.invalid"})
        self.assertEqual(status, 200)
        posts = json.loads(body)
        self.assertEqual([post["id"] for post in posts], ids)
        def inspect_media(value):
            if isinstance(value, dict):
                for item in value.values():
                    inspect_media(item)
            elif isinstance(value, list):
                for item in value:
                    inspect_media(item)
            elif isinstance(value, str) and value.startswith(("http", "{{host}}")):
                self.assertTrue(value.startswith(self.origin + "/media/"), value)
                self.assertEqual(self.request(value.removeprefix(self.origin))[0], 200)
        for expected, actual in zip(source, posts):
            inspect_media(actual["files"])
            self.assertEqual(actual["sources"], expected["sources"])
            self.assertEqual(actual["tags"], expected["tags"])
            self.assertEqual(actual["relationships"], expected["relationships"])
            self.assertEqual(json.loads(self.request(f'/posts/{actual["id"]}.json')[2]), actual)
        page = json.loads(self.request("/posts.json?limit=2&page=2")[2])
        self.assertEqual([post["id"] for post in page], ids[2:])
        query = urlencode({"tags": f"id:{ids[-1]},{ids[0]}"})
        filtered = json.loads(self.request("/posts.json?" + query)[2])
        self.assertEqual([post["id"] for post in filtered], [ids[0], ids[-1]])
        self.assertEqual(json.loads(self.request("/posts.json?page=2")[2]), [])
        self.assertEqual(self.request("/posts/999999.json")[0], 404)
        self.assertEqual(self.request("/posts.json", headers={"Authorization": "wrong"})[0], 401)
        self.assertEqual(self.request("/posts.json?page=0")[0], 410)
        self.assertEqual(self.request("/posts.json?page=b1000")[0], 501)

    def test_tags_autocomplete_and_pool_order(self):
        for kind in ("tags", "pools"):
            expected = self.fixture(kind)
            self.assertEqual(json.loads(self.request(f"/{kind}.json")[2]), expected)
            for item in expected:
                self.assertEqual(json.loads(self.request(f'/{kind}/{item["id"]}.json')[2]), item)
        query = urlencode({"search[name_matches]": "tag_", "limit": "2"})
        actual = json.loads(self.request("/tags/autocomplete.json?" + query)[2])
        self.assertEqual(actual, self.fixture("tags")[:2])
        query = urlencode({"search[name_matches]": "tag_*", "search[category]": "5"})
        actual = json.loads(self.request("/tags.json?" + query)[2])
        self.assertEqual(actual, [tag for tag in self.fixture("tags") if tag["category"] == 5])
        query = urlencode({"search[name_matches]": "missing"})
        self.assertEqual(json.loads(self.request("/tags/autocomplete.json?" + query)[2]), [])

    def test_explicit_android_media_origin_ignores_request_host(self):
        self.server.fixture_media_host = "10.0.2.2"
        try:
            expected = f"http://10.0.2.2:{self.server.server_port}/media/"
            posts = json.loads(self.request("/posts.json", headers={"Host": "unrelated.invalid"})[2])
            self.assertTrue(all(post["files"]["original"]["url"].startswith(expected) for post in posts if post["files"]["original"]["url"]))
            probe = json.loads(self.request("/posts/1.json", headers={"Host": "unrelated.invalid"})[2])
            self.assertEqual(probe["files"]["original"]["url"], expected + "sample.webm")
        finally:
            self.server.fixture_media_host = "127.0.0.1"


if __name__ == "__main__":
    unittest.main(verbosity=2)
