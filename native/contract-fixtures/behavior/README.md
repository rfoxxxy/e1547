# Native behavior fixtures

Language-neutral reference inputs and expected results for the independent Android and iOS implementations. Source snapshot: `c382cace81a5d41f10e5c51e2f1ad6590c9cb3b4`. These files export the existing Flutter contracts; exporting or validating JSON does not establish that a native implementation passes them.

| File | Cases / records | Provenance |
| --- | ---: | --- |
| `blacklist.json` | 87 | Every assertion in `test/post/data/denylist_test.dart` |
| `links.json` | 33 | Every distinct URL in `test/app/data/link_test.dart`; complete results from `lib/app/data/link.dart` |
| `post-edit.json` | 14 | Three existing `applyTo` test inputs and eleven explicitly marked `toForm` vectors derived from `lib/post/data/editing.dart` |
| `dtext/blocks.json` | 44 | Unmodified canonical input/AST fixtures |
| `dtext/divergences.json` | 6 | Unmodified canonical input/AST fixtures |
| `dtext/edge.json` | 25 | Unmodified canonical input/AST fixtures |
| `dtext/inline.json` | 28 | Unmodified canonical input/AST fixtures |
| `dtext/links.json` | 43 | Unmodified canonical input/AST fixtures |
| `dtext/paragraph.json` | 16 | Unmodified canonical input/AST fixtures |
| `server/*.json` | 33 records in 11 files | Unmodified, already anonymized `test/_fixtures/*.json` |

The DText total is 162, with no skipped cases or missing expected ASTs. `manifest.json` records source SHA-256 hashes and individual copied-file counts. DText and server files are byte-for-byte copies.

## Behavior schema

The three behavior files have an object root with `schemaVersion: 1` and `cases`. Each case has a stable `id`, a `source` file/line/basis, an `input`, and an `expected` value. An optional `label` describes the original test or source-derived vector. Source-derived expectations are identified explicitly; they are not claimed to be pre-existing test assertions.

- **Blacklist:** `operation` is `isDeniedBy` or `getDeniers`. `input.post` includes every field used by matching, in the reference domain model's camelCase spelling; all defaults from `test/_support/posts.dart` are expanded. `input.rules` is an ordered array of complete blacklist lines. `expected` is a Boolean for `isDeniedBy`, or an ordered string array for `getDeniers`. Ratings use `s`, `q`, or `e`, file size is bytes, and `pools: null` is intentional.
- **Links:** `input.url` is the exact original string. `expected: null` means no parsed link. Otherwise the complete result is `{type, id, query}`. `type` is `post`, `pool`, `user`, `wiki`, `topic`, or `reply`; `id` is an integer, a string, or null; `query` is a string-to-string object or null. Distinguish numeric IDs from names and an absent query from an empty object.
- **Post editing:** `operation` is `applyTo` or `toForm`. `input.post` is the editable projection `{tags, rating, description, sources, parentId}`; `tags` maps categories to ordered arrays. `input.edit` is a complete draft with flattened ordered `tags`, the other editable fields, and `editReason`. For `applyTo`, compare the complete editable projection in `expected`, including empty categories. For `toForm`, `expected` is the unencoded string-to-nullable-string form map; null means no request. Encoding and the eventual request are separate responsibilities.

JSON object key order is insignificant. Array order, string whitespace, nulls, and numeric-versus-string IDs are significant. Blacklist `post` is a domain-model projection, not an e621 wire response. Server payload decoding uses the separate `server/` corpus.

## DText schema

Each DText file remains a top-level array with the original `{label, input, expected, skip?}` schema. `expected` is the canonical AST rooted at `type: "document"`. Compare recursively: object keys may be sorted, arrays retain their order, scalar values and node fields remain unchanged. The reference canonicalizer is `test/markup/conformance/_support/canonical.dart`, and the original loader is `_support/fixtures.dart` in the same directory. That loader documents the frozen ASTs' dmark-oracle provenance. Keep the `divergences` category: its six entries have expected trees and no skip flags.

Parser conformance does not establish rendering, link activation, selection, spoiler expansion, accessibility, or editor behavior; those require native interaction checks.

## Contract details

- Lines combine with OR; terms within a line use required terms plus optional `~` alternatives, with `-` inversion. Prefixes may be combined. Matching ignores rule case, handles wildcards and numeric ranges, and recognizes a comment only at the start or after a literal space before `#`.
- `getDeniers` returns trimmed, lower-case matching lines with trailing comments removed. `FavoritePostFilter.filter` supplies the favorites bypass; `isDeniedBy` itself does not bypass favorited posts. Temporary post/rule allowances belong to the page filter, not the raw matcher.
- The link corpus pins route parsing. The reference parser examines paths without an origin allowlist; external-link policy belongs to the caller. It also treats wiki `show_or_new` and `search` as collection routes before the generic title route. Source behavior preserves query values on those collection routes; generic wiki detail and forum-reply detail discard queries.
- Edit diffs place removals before additions. Tag diffs use spaces; source diffs use newlines. Reordering existing tags/sources makes no diff. Added tags enter `general`; surviving tags retain their original categories. Clearing a parent is a present `post[parent_id]` key with a null value. An edit reason alone makes no request; with another change, a nonblank reason is trimmed.

## Server fixtures

All eleven files are arrays, including `user.json` (one detailed user). Counts are: `comments` 3, `flags` 3, `pools` 3, `posts` 3, `replies` 3, `tag_aliases` 3, `tags` 5, `topics` 3, `user` 1, `users` 3, and `wiki_pages` 3.

The inspected source files already use synthetic names/tags/IDs and placeholder text; no credential, cookie, token, email, or private capture fields were found. No substitutions were needed. Replace the literal `{{host}}` only with a deterministic local fixture-server origin. Other source URLs are existing anonymized metadata, not requests to make. This directory contains JSON only and requires no production or external media access. Do not assume all relational IDs resolve inside these small fixture arrays; the first pool intentionally has 170 post IDs while the post corpus has three records.
