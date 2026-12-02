#!/usr/bin/env python3
"""HTTP workflow checks for the local native fixture server, after implementation."""
import json
from http.server import ThreadingHTTPServer
import threading
import unittest
import uuid
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, build_opener, HTTPRedirectHandler

import fixture_server


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class FixtureMutationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), lambda *args, **kwargs:
            fixture_server.Handler(*args, directory=str(fixture_server.MEDIA), **kwargs))
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.origin = f"http://127.0.0.1:{cls.server.server_port}"

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join()

    def setUp(self):
        self.headers = {"Authorization": fixture_server.BASIC_READER,
            "X-Fixture-Session": str(uuid.uuid4()), "X-Fixture-Data": "workflow"}

    def request(self, path, method="GET", fields=None, headers=None, multipart=False):
        body = None
        merged = self.headers | (headers or {})
        if fields is not None:
            if multipart:
                boundary = "fixture-boundary"
                body = b"".join((f'--{boundary}\r\nContent-Disposition: form-data; name="{key}"\r\n\r\n'
                    + value + "\r\n").encode() for key, value in fields.items()) + f"--{boundary}--\r\n".encode()
                merged["Content-Type"] = f"multipart/form-data; boundary={boundary}"
            else:
                body = urlencode(fields).encode()
                merged["Content-Type"] = "application/x-www-form-urlencoded"
        try:
            response = build_opener(NoRedirect()).open(Request(self.origin + path,
                method=method, data=body, headers=merged), timeout=5)
        except HTTPError as error:
            response = error
        with response:
            data = response.read()
            payload = (json.loads(data) if response.headers.get_content_type() == "application/json" else data.decode()) if data else None
            return response.status, payload, response.headers

    def post(self, id=1000):
        status, body, _ = self.request(f"/posts/{id}.json")
        self.assertEqual(status, 200)
        return body

    def test_favorite_order_dedup_remove_and_session_isolation(self):
        before = self.post()["stats"]["fav_count"]
        for id in (1000, 1000, 1042):
            self.assertEqual(self.request(f"/favorites.json?post_id={id}", "POST")[0], 201)
        self.assertEqual(self.post()["stats"]["fav_count"], before + 1)
        self.assertTrue(self.post()["stats"]["is_favorited"])
        self.assertEqual([p["id"] for p in self.request("/favorites.json")[1]], [1042, 1000])
        other = self.request("/favorites.json", headers={"X-Fixture-Session": "separate"})[1]
        self.assertEqual(other, [])
        for _ in range(2):
            self.assertEqual(self.request("/favorites/1000.json", "DELETE")[0], 204)
        self.assertEqual(self.post()["stats"]["fav_count"], before)
        self.assertFalse(self.post()["stats"]["is_favorited"])

    def test_vote_retraction_replacement_and_optional_failure(self):
        original = self.post()["stats"]["score"]["total"]
        path = "/posts/1000/votes.json"
        self.assertEqual(self.request(path + "?score=1&no_unvote=false", "POST")[1], {"score": original + 1, "our_score": 1})
        self.assertEqual(self.request(path + "?score=1&no_unvote=true", "POST")[1], {"score": original + 1, "our_score": 1})
        self.assertEqual(self.request(path + "?score=1&no_unvote=false", "POST")[1], {"score": original, "our_score": 0})
        self.assertEqual(self.request(path + "?score=-1&no_unvote=false", "POST")[1], {"score": original - 1, "our_score": -1})
        scenario = {"X-Fixture-Scenario": "fail-vote"}
        self.assertEqual(self.request("/favorites.json?post_id=1000", "POST", headers=scenario)[0], 201)
        self.assertEqual(self.request(path + "?score=1&no_unvote=false", "POST", headers=scenario)[0], 503)
        self.assertTrue(self.post()["stats"]["is_favorited"])
        self.assertEqual(self.post()["stats"]["vote"], -1)

    def test_multipart_post_edit_preserves_text_and_parent_clear_vs_omission(self):
        old = self.post()
        body = '[quote]\nUnicode 🦊\r\n"text"\n[/quote]'
        fields = {"post[description]": body, "post[parent_id]": "1042", "post[rating]": "q",
            "post[tag_string_diff]": "-tag_1 added_tag", "post[source_diff]": "-" + old["sources"][0] + "\nhttps://fixture.invalid/source"}
        self.assertEqual(self.request("/posts/1000.json", "PUT", fields, multipart=True)[0], 200)
        edited = self.post()
        self.assertEqual(edited["description"], body)
        self.assertEqual(edited["relationships"]["parent_id"], 1042)
        self.assertNotIn("tag_1", edited["tags"]["general"])
        self.assertIn("added_tag", edited["tags"]["general"])
        self.assertEqual(edited["sources"], old["sources"][1:] + ["https://fixture.invalid/source"])
        self.request("/posts/1000.json", "PUT", {"post[rating]": "s"}, multipart=True)
        self.assertEqual(self.post()["relationships"]["parent_id"], 1042)
        self.request("/posts/1000.json", "PUT", {"post[parent_id]": ""}, multipart=True)
        self.assertIsNone(self.post()["relationships"]["parent_id"])
        self.assertEqual(self.request("/__mutations")[1][-1]["fields"], {"post[parent_id]": ""})

    def test_failed_write_is_atomic_and_draft_payload_is_not_recorded_as_success(self):
        before = self.post()
        fields = {"post[description]": "must not save", "post[rating]": "invalid"}
        self.assertEqual(self.request("/posts/1000.json", "PUT", fields, multipart=True)[0], 422)
        self.assertEqual(self.post(), before)
        self.assertEqual(self.request("/__mutations")[1], [])
        self.assertEqual(self.request("/favorites.json?post_id=1000", "POST", headers={"Authorization": ""})[0], 401)
        self.assertEqual(self.request("/favorites.json?post_id=1000", "POST", headers={"X-Fixture-Scenario": "fail-write"})[0], 503)
        self.assertEqual(self.post(), before)

    def test_write_challenge_allows_login_and_requires_verified_cookie_before_edit(self):
        scenario = {"X-Fixture-Scenario": "challenge-write"}
        self.assertEqual(self.request("/posts.json?limit=1", "HEAD", headers=scenario)[0], 200)
        self.assertEqual(self.request("/users/reader.json", headers=scenario)[0], 200)
        before = self.post()
        fields = {"post[description]": "Draft retained after verification"}
        status, _, headers = self.request("/posts/1000.json", "PUT", fields, headers=scenario, multipart=True)
        self.assertEqual(status, 403)
        self.assertEqual(headers["cf-mitigated"], "challenge")
        self.assertEqual(headers["Connection"], "close")
        self.assertEqual(self.post(), before)
        self.assertEqual(self.request("/__mutations")[1], [])
        cookie = self.request("/verify")[2]["Set-Cookie"].split(";", 1)[0]
        self.assertEqual(self.request("/posts/1000.json", "PUT", fields,
            headers=scenario | {"Cookie": cookie}, multipart=True)[0], 200)
        self.assertEqual(self.post()["description"], fields["post[description]"])
        mutations = self.request("/__mutations")[1]
        self.assertEqual(len(mutations), 1)
        self.assertEqual(mutations[0]["path"], "/posts/1000.json")

    def test_comment_create_edit_vote_and_count_reconciliation(self):
        count = self.post()["stats"]["comment_count"]
        status, created, _ = self.request("/comments.json", "POST", {"comment[post_id]": "1000", "comment[body]": "[b]Comment 🦊[/b]"}, multipart=True)
        self.assertEqual(status, 201)
        self.assertEqual(self.post()["stats"]["comment_count"], count + 1)
        id = created["id"]
        self.assertEqual(self.request(f"/comments/{id}.json", "PATCH", {"comment[body]": "Edited\nbody"}, multipart=True)[0], 200)
        self.assertEqual(self.request(f"/comments/{id}/votes.json?score=1&no_unvote=false", "POST")[1], {"score": 1, "our_score": 1})
        comments = self.request("/comments.json?" + urlencode({"search[post_id]": 1000, "search[order]": "id_desc"}))[1]
        self.assertEqual(comments[0]["body"], "Edited\nbody")
        self.assertTrue(all(item["post_id"] == 1000 for item in comments))
        self.assertEqual(self.request("/comments.json", "POST", {"comment[post_id]": "1000", "comment[body]": " "})[0], 422)

    def test_workflow_owned_author_resolves_to_connected_public_profile(self):
        comment = next(item for item in self.request("/comments.json")[1] if item["creator_id"] == 42)
        status, user, _ = self.request(f'/users/{comment["creator_id"]}.json')
        self.assertEqual(status, 200)
        self.assertEqual((user["id"], user["name"]), (42, "reader"))
        self.assertEqual(user["comment_count"], 1)
        self.assertEqual(user["forum_post_count"], 1)
        self.assertNotIn("blacklisted_tags", user)

    def test_reply_ownership_locked_topic_and_count_reconciliation(self):
        topics = self.request("/forum_topics.json")[1]
        topic = topics[0]
        status, reply, _ = self.request("/forum_posts.json", "POST", {"forum_post[topic_id]": str(topic["id"]), "forum_post[body]": "Reply"}, multipart=True)
        self.assertEqual(status, 201)
        self.assertEqual(self.request(f'/forum_topics/{topic["id"]}.json')[1]["response_count"], topic["response_count"] + 1)
        self.assertEqual(self.request(f'/forum_posts/{reply["id"]}.json', "PATCH", {"forum_post[body]": "Edited"}, multipart=True)[0], 200)
        locked = next(item for item in topics if item["is_locked"])
        self.assertEqual(self.request("/forum_posts.json", "POST", {"forum_post[topic_id]": str(locked["id"]), "forum_post[body]": "Rejected"})[0], 422)
        foreign = next(item for item in self.request("/forum_posts.json")[1] if item["creator_id"] != 42)
        self.assertEqual(self.request(f'/forum_posts/{foreign["id"]}.json', "PATCH", {"forum_post[body]": "Rejected"})[0], 403)

    def test_reports_flags_blacklist_and_reset(self):
        ticket = {"ticket[qtype]": "post", "ticket[disp_id]": 1000, "ticket[reason]": "Fixture report", "ticket[report_reason]": 6}
        status, _, headers = self.request("/tickets?" + urlencode(ticket), "POST")
        self.assertEqual(status, 302)
        self.assertEqual(headers["Location"], "/tickets/1")
        self.assertEqual(self.request("/tickets?" + urlencode(ticket | {"ticket[report_reason]": 7}), "POST")[0], 422)
        flag = {"post_flag[post_id]": 1000, "post_flag[reason_name]": "inferior"}
        self.assertEqual(self.request("/post_flags.json?" + urlencode(flag), "POST")[0], 422)
        self.assertEqual(self.request("/post_flags.json?" + urlencode(flag | {"post_flag[parent_id]": 1042}), "POST")[0], 201)
        value = "gore\nyoung -rating:s\nnew_rule"
        self.assertEqual(self.request("/users/reader.json", "PUT", {"user[blacklisted_tags]": value}, multipart=True)[0], 200)
        self.assertEqual(self.request("/users/reader.json")[1]["blacklisted_tags"], value)
        self.assertEqual(self.request("/__reset", "POST")[0], 200)
        self.assertEqual(self.request("/__mutations")[1], [])
        self.assertEqual(self.request("/users/reader.json")[1]["blacklisted_tags"], fixture_server.ACCOUNT["blacklisted_tags"])

    def test_connected_pool_order_keeps_missing_id_and_community_reads(self):
        pool = self.request("/pools/900001.json")[1]
        self.assertEqual(pool["post_ids"], [1042, 1000, 999999, 1021])
        posts = self.request("/posts.json?tags=id:1042,1000,999999,1021")[1]
        self.assertEqual([post["id"] for post in posts], [1000, 1021, 1042])
        for collection in ("wiki_pages", "users", "tag_aliases", "post_flags"):
            self.assertTrue(self.request(f"/{collection}.json")[1])
        wiki = self.request("/wiki_pages.json")[1][0]
        self.assertEqual(self.request(f'/wiki_pages/{wiki["id"]}.json')[1], wiki)

    def test_tag_preview_json_is_read_only_and_handles_unknown_tags(self):
        request = Request(self.origin + "/tags/preview.json", data=json.dumps({"tags": "tag_1 unknown_tag tag_1"}).encode(),
            headers={"Content-Type": "application/json", "X-Fixture-Session": self.headers["X-Fixture-Session"]})
        with build_opener(NoRedirect()).open(request, timeout=5) as response:
            values = json.load(response)
        self.assertEqual([item["name"] for item in values], ["tag_1", "unknown_tag"])
        self.assertEqual(values[0]["id"], 2855)
        self.assertIsNone(values[1]["id"])
        self.assertEqual(self.request("/__mutations")[1], [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
