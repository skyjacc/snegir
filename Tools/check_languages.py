#!/usr/bin/env python3
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
"""Checks that every Russian text in the code has a translation in every file of Languages, and that no file has texts nobody uses."""
import glob, os, re, sys

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
CYRILLIC = re.compile("[А-Яа-яЁё]")


def literals(s):
    """Every string literal; an interpolated value becomes %@, just as Phrase does it."""
    def string(i):
        q = '"""' if s.startswith('"""', i) else '"'
        i += len(q)
        key, inner = "", []
        while not s.startswith(q, i):
            if s.startswith("\\(", i):
                depth, i = 1, i + 2
                while depth:
                    if s[i] == '"':
                        i, k, more = string(i)
                        inner += [k] + more
                        continue
                    depth += (s[i] == "(") - (s[i] == ")")
                    i += 1
                key += "%@"
            elif s[i] == "\\":
                key += {"n": "\n", "t": "\t"}.get(s[i + 1], s[i + 1])
                i += 2
            else:
                key += s[i]
                i += 1
        return i + len(q), key, inner

    i = 0
    while i < len(s):
        if s.startswith("//", i):
            i = s.find("\n", i)
            if i < 0: return
        elif s[i] == '"':
            i, key, inner = string(i)
            yield from [key] + inner
        else:
            i += 1


used = {}
for f in glob.glob("Sources/Snegir/*.swift"):
    if not f.endswith(("SelfTest.swift", "Promo.swift")):
        # Lines that end in "// not shown" hold words to look for, not texts of our own.
        code = re.sub(r".*// not shown$", "", open(f, encoding="utf-8").read(), flags=re.M)
        for k in literals(code):
            if CYRILLIC.search(k): used[k] = os.path.basename(f)
used.update({k: "values" for k in ("%@ мс", "macOS %@, ядер: %@")})

bad = 0
for f in sorted(glob.glob("Languages/*.strings")):
    text = open(f, encoding="utf-8").read()
    have = {a.replace('\\"', '"').replace("\\\\", "\\") for a in re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=', text, re.M)}
    missing, extra = sorted(set(used) - have), sorted(k for k in have - set(used) if CYRILLIC.search(k))
    print(f"{f}: {len(have)} texts, {len(missing)} missing, {len(extra)} unused")
    for k in missing: print("  missing:", k, f"({used[k]})")
    for k in extra: print("  unused:", k)
    bad += len(missing) + len(extra)
sys.exit(bad > 0)
