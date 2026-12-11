"""Fails when a String Catalog lacks a German, French or Croatian translation, or when any translation
drops or adds a placeholder or carries an HTML entity, which the app would show as typed. Languages
contributed by users (Japanese) may lag behind: a string they lack shows in English, and is only listed."""

import json
import re
import sys

REQUIRED = ("de", "fr", "hr")
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|@|lf|f)|%%|\$\{[a-zA-Z]+\}")
ENTITY = re.compile(r"&(?:[a-zA-Z]+|#\d+);")

problems = []
lagging = {}
for path in sys.argv[1:]:
    catalog = json.load(open(path, encoding="utf-8"))
    languages = {
        language
        for entry in catalog["strings"].values()
        for language in entry.get("localizations", {})
        if language != catalog["sourceLanguage"]
    }
    for key, entry in catalog["strings"].items():
        if entry.get("shouldTranslate") is False:
            continue
        localizations = entry.get("localizations", {})
        source = localizations.get("en", {}).get("stringUnit", {}).get("value", key)
        for language in sorted(languages | set(REQUIRED)):
            unit = localizations.get(language, {}).get("stringUnit")
            if not unit or unit.get("state") != "translated":
                if language in REQUIRED:
                    problems.append(f"{path}: no {language} for {key!r}")
                else:
                    lagging[language] = lagging.get(language, 0) + 1
            elif sorted(PLACEHOLDER.findall(unit["value"])) != sorted(PLACEHOLDER.findall(source)):
                problems.append(f"{path}: {language} placeholders differ for {key!r}")
            elif ENTITY.search(unit["value"]):
                problems.append(f"{path}: {language} has an HTML entity in {key!r}")

for language, count in sorted(lagging.items()):
    print(f"{language}: {count} strings not translated yet, shown in English")
if problems:
    print("\n".join(problems))
    sys.exit(1)
