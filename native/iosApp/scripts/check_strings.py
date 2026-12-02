#!/usr/bin/env python3
"""Check semantic SwiftUI keys and actual English values in app catalogs."""
from pathlib import Path
import json
import re
import sys

app = Path(__file__).resolve().parents[1] / "E1547"
entries = {}
errors = []

def has_english_value(value):
    if "stringUnit" in value:
        unit = value["stringUnit"]
        return bool(unit.get("value")) and unit.get("state") == "translated"
    children = [child for child in value.values() if isinstance(child, dict)]
    return bool(children) and all(has_english_value(child) for child in children)

for catalog in (app / "Resources").glob("*.xcstrings"):
    content = json.loads(catalog.read_text())
    for key, value in content["strings"].items():
        if not key:
            continue
        english = value.get("localizations", {}).get("en", {})
        if not has_english_value(english):
            errors.append(f"{catalog.name}: {key}: missing translated English value")
        if "." in key and english.get("stringUnit", {}).get("value") == key:
            errors.append(f"{catalog.name}: {key}: English value is the resource key")
        entries[key] = english

constructors = r"Text|Label|Button|Toggle|Picker|Section|LabeledContent|ContentUnavailableView|ProgressView|TextField|SecureField|NavigationLink|Link|navigationTitle|accessibilityLabel|alert|help"
patterns = [re.compile(rf'(?:{constructors})\(\s*"([^"\n]+)"'), re.compile(r'String\(localized:\s*"([^"\n]+)"')]
for source in app.rglob("*.swift"):
    text = source.read_text()
    for pattern in patterns:
        for match in pattern.finditer(text):
            key = match.group(1)
            if not re.match(r"^[a-z][a-zA-Z0-9]*\.[a-zA-Z]", key):
                continue
            prefix = key.split(r"\(", 1)[0].rstrip()
            found = key in entries if r"\(" not in key else any(entry.startswith(prefix + " ") for entry in entries)
            if not found:
                line = text[:match.start()].count("\n") + 1
                errors.append(f"{source.relative_to(app)}:{line}: missing catalog key {prefix}")

if errors:
    print("\n".join(sorted(set(errors))))
    sys.exit(1)
print(f"English catalog coverage passed ({len(entries)} keys).")
