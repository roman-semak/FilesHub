#!/usr/bin/env bash
# Fails when a string catalog is incomplete: every key needs a `uk` translation in state
# "translated" (keys with "shouldTranslate": false are exempt), plural variations need all four
# Ukrainian categories, stale keys are not allowed, and the format specifiers of a plain
# translation must match the key (a mismatch crashes or garbles the string at runtime).
#
# Usage: scripts/check-localizations.sh [repo-root]   (CI should run this on every push)
set -euo pipefail

root="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

python3 - "$root" <<'PY'
import json
import os
import re
import sys

ROOT = sys.argv[1]
SKIP_DIRS = {".build", ".git", ".claude", "DerivedData", "node_modules", ".swiftpm"}
UK_PLURALS = {"one", "few", "many", "other"}
SPEC = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|u|lu|@|f|\.\d+f|s)")

errors = []


def catalogs():
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in filenames:
            if name.endswith(".xcstrings"):
                yield os.path.join(dirpath, name)


def specs(text):
    return sorted(re.sub(r"\d+\$", "", s) for s in SPEC.findall(text))


def unit_problem(unit):
    if unit.get("state") != "translated":
        return f'state is "{unit.get("state")}", expected "translated"'
    if not unit.get("value", "").strip():
        return "value is empty"
    return None


def check_plural(where, variations):
    forms = variations.get("plural", {})
    missing = UK_PLURALS - set(forms)
    if missing:
        errors.append(f"{where}: uk plural lacks {sorted(missing)}")
    for form, body in forms.items():
        problem = unit_problem(body.get("stringUnit", {}))
        if problem:
            errors.append(f"{where}: uk plural '{form}' {problem}")


def check_key(path, key, entry):
    where = f"{os.path.relpath(path, ROOT)}: \"{key}\""
    if entry.get("extractionState") == "stale":
        errors.append(f"{where}: stale key, remove it")
    if entry.get("shouldTranslate") is False:
        return
    uk = entry.get("localizations", {}).get("uk")
    if not uk:
        errors.append(f"{where}: no uk translation")
        return
    if "variations" in uk:
        check_plural(where, uk["variations"])
    elif "stringUnit" in uk:
        problem = unit_problem(uk["stringUnit"])
        if problem:
            errors.append(f"{where}: uk {problem}")
        elif "substitutions" not in uk and specs(key) != specs(uk["stringUnit"]["value"]):
            errors.append(f"{where}: uk format specifiers differ from the key")
    else:
        errors.append(f"{where}: uk has neither a value nor variations")
    for name, sub in uk.get("substitutions", {}).items():
        check_plural(f"{where} (substitution {name})", sub.get("variations", {}))


count = 0
for path in sorted(catalogs()):
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
    for key, entry in data.get("strings", {}).items():
        count += 1
        check_key(path, key, entry)

if errors:
    print("\n".join(errors))
    print(f"\n{len(errors)} localization problem(s) in {count} keys.")
    sys.exit(1)
print(f"Localizations OK: {count} keys, all have a complete uk translation.")
PY
