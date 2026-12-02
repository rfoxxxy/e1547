"""In-memory writes for native integration tests; never contacts the real service.

The recorded corpus stays immutable. Each X-Fixture-Session gets its own copy;
tests may reset that session with POST /__reset. Optional X-Fixture-Data: workflow
adds connected synthetic records for pool order, ownership, and locked replies.
"""
from copy import deepcopy
from datetime import datetime, timezone
import json
import re
import threading


class FixtureError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


class FixtureState:
    def __init__(self, directory, account, workflow=False):
        self.lock = threading.RLock()
        self.data = {path.stem: json.loads(path.read_text()) for path in directory.glob("*.json")}
        self.account = deepcopy(account)
        self.favorites = [post["id"] for post in self.data["posts"] if post["stats"].get("is_favorited")]
        self.mutations = []
        self.next_id = 900_100
        if workflow:
            self.data["pools"].insert(0, dict(self.data["pools"][0], id=900_001,
                name="fixture_reading_order", post_ids=[1042, 1000, 999999, 1021], post_count=4))
            self.data["comments"][0].update(post_id=1000, creator_id=42, creator_name="reader")
            self.data["replies"][0].update(creator_id=42, creator_name="reader")
            self.data["topics"][1]["is_locked"] = True
            reader = dict(self.data["user"][0])
            reader.update({key: account[key] for key in
                ("id", "name", "avatar_id", "has_cropped_avatar", "level", "level_string")})
            reader.update(comment_count=1, forum_post_count=1)
            self.data["users"].insert(0, reader)

    def records(self, kind):
        with self.lock:
            return deepcopy(self.data[kind])

    def profile(self):
        with self.lock:
            return deepcopy(self.account)

    def favorite_records(self):
        with self.lock:
            posts = {post["id"]: post for post in self.data["posts"]}
            return deepcopy([posts[id] for id in self.favorites])

    def find(self, kind, id):
        item = next((item for item in self.data[kind] if item["id"] == id), None)
        if item is None:
            raise FixtureError(404, "Not found")
        return item

    @staticmethod
    def integer(fields, name):
        try:
            return int(fields[name])
        except (KeyError, ValueError):
            raise FixtureError(422, f"{name} must be an integer") from None

    @staticmethod
    def present(fields, name):
        value = fields.get(name, "")
        if not value.strip():
            raise FixtureError(422, f"{name} cannot be blank")
        return value

    def mutate(self, method, path, fields):
        with self.lock:
            response = self._mutate(method, path, fields)
            self.mutations.append({"method": method, "path": path, "fields": dict(fields)})
            return deepcopy(response)

    def _mutate(self, method, path, fields):
        if method == "POST" and path == "/favorites.json":
            post = self.find("posts", self.integer(fields, "post_id"))
            if post["id"] not in self.favorites:
                self.favorites.insert(0, post["id"])
                post["stats"]["fav_count"] += 1
            post["stats"]["is_favorited"] = True
            return 201, {"success": True}, {}
        favorite = re.fullmatch(r"/favorites/(\d+)\.json", path)
        if method == "DELETE" and favorite:
            post = self.find("posts", int(favorite[1]))
            if post["id"] in self.favorites:
                self.favorites.remove(post["id"])
                post["stats"]["fav_count"] -= 1
            post["stats"]["is_favorited"] = False
            return 204, None, {}
        vote = re.fullmatch(r"/(posts|comments)/(\d+)/votes\.json", path)
        if method == "POST" and vote:
            score = self.integer(fields, "score")
            if score not in (-1, 1) or fields.get("no_unvote") not in ("true", "false"):
                raise FixtureError(422, "Invalid vote")
            item = self.find(vote[1], int(vote[2]))
            holder = item["stats"] if vote[1] == "posts" else item
            previous = holder.get("vote") or 0
            current = 0 if previous == score and fields["no_unvote"] == "false" else score
            if vote[1] == "posts":
                holder["score"]["total"] += current - previous
                holder["score"]["up"] += int(current == 1) - int(previous == 1)
                holder["score"]["down"] -= int(current == -1) - int(previous == -1)
                total = holder["score"]["total"]
            else:
                item["score"] += current - previous
                total = item["score"]
            holder["vote"] = current
            return 200, {"score": total, "our_score": current}, {}
        edit = re.fullmatch(r"/posts/(\d+)\.json", path)
        if method == "PUT" and edit:
            post = self.find("posts", int(edit[1]))
            allowed = {f"post[{key}]" for key in ("tag_string_diff", "source_diff", "parent_id", "description", "rating", "edit_reason")}
            if set(fields) - allowed:
                raise FixtureError(400, "Unexpected post edit field")
            if "post[rating]" in fields and fields["post[rating]"] not in ("s", "q", "e"):
                raise FixtureError(422, "Invalid rating")
            parent = post["relationships"]["parent_id"]
            if "post[parent_id]" in fields:
                parent = self.integer(fields, "post[parent_id]") if fields["post[parent_id]"] else None
                if parent is not None:
                    if parent == post["id"]:
                        raise FixtureError(422, "A post cannot be its own parent")
                    self.find("posts", parent)
            for token in fields.get("post[tag_string_diff]", "").split():
                if token.startswith("-"):
                    for tags in post["tags"].values():
                        tags[:] = [tag for tag in tags if tag != token[1:]]
                elif not any(token in tags for tags in post["tags"].values()):
                    post["tags"].setdefault("general", []).append(token)
            for source in fields.get("post[source_diff]", "").splitlines():
                if source.startswith("-"):
                    post["sources"] = [old for old in post["sources"] if old != source[1:]]
                elif source and source not in post["sources"]:
                    post["sources"].append(source)
            for key in ("rating", "description"):
                if f"post[{key}]" in fields:
                    post[key] = fields[f"post[{key}]"]
            post["relationships"]["parent_id"] = parent
            return 200, {"post": post}, {}
        if method == "PUT" and path == "/users/reader.json":
            if set(fields) != {"user[blacklisted_tags]"}:
                raise FixtureError(400, "Expected blacklist field")
            self.account["blacklisted_tags"] = fields["user[blacklisted_tags]"]
            return 200, self.account, {}
        community = re.fullmatch(r"/(comments|forum_posts)(?:/(\d+))?\.json", path)
        if community and method in ("POST", "PATCH"):
            kind = "comments" if community[1] == "comments" else "replies"
            prefix = "comment" if kind == "comments" else "forum_post"
            body = self.present(fields, f"{prefix}[body]")
            if method == "PATCH" and community[2]:
                item = self.find(kind, int(community[2]))
                if item["creator_id"] != 42:
                    raise FixtureError(403, "Only the author may edit this fixture")
                if kind == "replies" and self.find("topics", item["topic_id"])["is_locked"]:
                    raise FixtureError(422, "Topic does not allow replies")
                item.update(body=body, updated_at=datetime.now(timezone.utc).isoformat())
                return 200, item, {}
            if method == "POST" and community[2] is None:
                relation = "post_id" if kind == "comments" else "topic_id"
                parent_id = self.integer(fields, f"{prefix}[{relation}]")
                parent = self.find("posts" if kind == "comments" else "topics", parent_id)
                if kind == "replies" and parent["is_locked"]:
                    raise FixtureError(422, "Topic does not allow replies")
                stamp = datetime.now(timezone.utc).isoformat()
                item = {"id": self.next_id, relation: parent_id, "body": body,
                    "creator_id": 42, "creator_name": "reader", "updater_id": 42, "updater_name": "reader",
                    "created_at": stamp, "updated_at": stamp, "is_hidden": False, "warning_type": None}
                if kind == "comments":
                    item.update(score=0, vote=0)
                self.next_id += 1
                self.data[kind].append(item)
                counter, count = (parent["stats"], "comment_count") if kind == "comments" else (parent, "response_count")
                counter[count] = counter.get(count, 0) + 1
                return 201, item, {}
        if method == "POST" and path == "/post_flags.json":
            post_id = self.integer(fields, "post_flag[post_id]")
            self.find("posts", post_id)
            reason = self.present(fields, "post_flag[reason_name]")
            if reason not in {"uploading_guidelines", "young_human", "dnp_artist", "pay_content", "trace", "previously_deleted", "real_porn", "corrupt", "inferior"}:
                raise FixtureError(422, "Invalid flag reason")
            if reason == "inferior":
                parent = self.integer(fields, "post_flag[parent_id]")
                self.find("posts", parent)
                if parent == post_id:
                    raise FixtureError(422, "A post cannot be its own parent")
            elif "post_flag[parent_id]" in fields:
                raise FixtureError(422, "Parent is only valid for inferior flags")
            item = {"id": self.next_id, "post_id": post_id, "reason": reason, "reason_name": reason,
                "creator_id": 42, "created_at": datetime.now(timezone.utc).isoformat(),
                "is_resolved": False, "is_deletion": False, "type": "flag"}
            self.next_id += 1
            self.data["flags"].append(item)
            return 201, item, {}
        if method == "POST" and path == "/tickets":
            if fields.get("ticket[qtype]") not in {"user", "dmail", "comment", "forum", "blip", "wiki", "pool", "set", "post"}:
                raise FixtureError(422, "Invalid ticket type")
            self.integer(fields, "ticket[disp_id]")
            self.present(fields, "ticket[reason]")
            if "ticket[report_reason]" in fields and self.integer(fields, "ticket[report_reason]") not in {1, 2, 3, 4, 5, 6}:
                raise FixtureError(422, "Invalid report reason")
            return 302, None, {"Location": "/tickets/1"}
        raise FixtureError(404, "Unknown fixture mutation")
