#!/usr/bin/env python3
"""Compare (or with --fix, sync) one harness config with the models its local providers serve.

Usage: models.py <kind> <config-file> [--fix]
Exit:  0 in sync or fixed, 3 drift found, 1 error.

Only loopback endpoints named in the config are queried (GET <base>/models); nothing is started.
An unreachable or empty endpoint leaves its list untouched.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
from urllib.parse import urlparse

CACHE = {}
META = {}  # (base, id) -> extra pi/caveman fields the server reports


def live(base, key=None):
    """Model ids served at base, or None when unknown (not local, down, or empty)."""
    if not base or urlparse(base).hostname not in ("127.0.0.1", "localhost", "::1"):
        return None
    if base not in CACHE:
        cmd = ["curl", "-sf", "--max-time", "5", base.rstrip("/") + "/models"]
        stdin = None
        if key and re.fullmatch(r"[\w.\-]+", key):
            cmd[1:1] = ["-K", "-"]  # keep the key out of the process list
            stdin = f'header = "Authorization: Bearer {key}"\n'
        out = subprocess.run(cmd, input=stdin, capture_output=True, text=True)
        try:
            ids = []
            for m in json.loads(out.stdout)["data"]:
                ids.append(m["id"])
                extra = META[base, m["id"]] = {}
                if context := m.get("context_length") or m.get("max_model_len"):
                    extra["contextWindow"] = context
                if m.get("supports_vision"):
                    extra["input"] = ["text", "image"]
        except (ValueError, KeyError, TypeError):
            ids = []
        CACHE[base] = sorted(i for i in ids if "embed" not in i.lower()) or None
        if CACHE[base] is None:
            print(f"  skip  {base} (not answering)")
    return CACHE[base]


def report(label, have, want):
    added, gone = [i for i in want if i not in have], [i for i in have if i not in want]
    for i in added:
        print(f"  +     {label}: {i}")
    for i in gone:
        print(f"  -     {label}: {i}")
    if not added and not gone:
        print(f"  ok    {label}: {len(want)} models")
    return bool(added or gone)


def dump(data, old):
    indent = re.search(r"\n([ \t]+)\S", old)
    return json.dumps(data, indent=indent.group(1) if indent else 2, ensure_ascii=False) + "\n"


# pi and caveman: {providers: {name: {baseUrl, apiKey, models: [{id}]}}}
def models_json(text):
    data, drift = json.loads(text), False
    for name, p in data.get("providers", {}).items():
        if "models" not in p:
            continue
        want = live(p.get("baseUrl"), p.get("apiKey"))
        if want is None:
            continue
        old = {m["id"]: m for m in p["models"]}
        if report(name, list(old), want):
            p["models"] = [old.get(i) or {"id": i, **META.get((p["baseUrl"], i), {})} for i in want]
            drift = True
    return dump(data, text) if drift else text


# qwen: {modelProviders: {protocol: [{id, name, baseUrl, envKey}]}}
def qwen(text):
    data, drift = json.loads(text), False
    providers = data.get("modelProviders", {})
    for proto, entries in providers.items():
        if not isinstance(entries, list):
            continue
        for base in dict.fromkeys(e.get("baseUrl") for e in entries):
            mine = [e for e in entries if e.get("baseUrl") == base]
            want = live(base)
            if want is None:
                continue
            old = {e["id"]: e for e in mine}
            if not report(f"{proto} {base}", list(old), want):
                continue
            shared = {k: mine[0][k] for k in ("baseUrl", "envKey") if k in mine[0]}
            entries = [e for e in entries if e.get("baseUrl") != base]
            entries += [old.get(i, {"id": i, "name": i, **shared}) for i in want]
            providers[proto], drift = entries, True
    return dump(data, text) if drift else text


# ── opencode: JSONC, edited in place so comments and layout survive ──────────
def blank(text):
    """Comments and trailing commas replaced by spaces; all offsets unchanged."""
    def keep_strings(m):
        return m.group(0) if m.group(0)[0] == '"' else re.sub(r"[^\n]", " ", m.group(0))

    text = re.sub(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/', keep_strings, text, flags=re.S)
    return re.sub(r'"(?:\\.|[^"\\])*"|,(?=\s*[}\]])', keep_strings, text)


def members(clean, start):
    """{key: (value_start, value_end)} of the object opening at clean[start]."""
    decoder, out, i = json.JSONDecoder(), {}, start + 1
    skip = re.compile(r"[\s,:]*")
    while True:
        i = skip.match(clean, i).end()
        if clean[i] == "}":
            return out
        key, i = decoder.raw_decode(clean, i)
        i = skip.match(clean, i).end()
        _, end = decoder.raw_decode(clean, i)
        out[key], i = (i, end), end


def opencode(text):
    clean = blank(text)
    root = members(clean, clean.index("{"))
    if "provider" not in root:
        return text
    edits = []
    for name, (start, _) in members(clean, root["provider"][0]).items():
        p = members(clean, start)
        if "models" not in p or "options" not in p:
            continue
        options = json.loads(clean[slice(*p["options"])])
        want = live(options.get("baseURL"), options.get("apiKey"))
        if want is None:
            continue
        mstart, mend = p["models"]
        have = members(clean, mstart)
        if not report(name, list(have), want):
            continue
        # A kept entry's chunk starts after the previous one, so its comments travel with it.
        chunks, prev = {}, mstart + 1
        for key, (_, end) in have.items():
            chunks[key] = text[prev:end].lstrip(" \t\r\n,")
            prev = end
        pad = re.match(r"[ \t]*", text[text.rfind("\n", 0, mstart) + 1 :]).group(0)
        rows = [chunks.get(i) or f'{json.dumps(i)}: {{ "name": {json.dumps(i)} }}' for i in want]
        body = ",\n".join(f"{pad}  {row}" for row in rows)
        edits.append((mstart, mend, "{\n" + body + "\n" + pad + "}"))
    for start, end, new in reversed(edits):
        text = text[:start] + new + text[end:]
    return text


# ── hermes: YAML block lists, edited by line (hermes owns the rest) ──────────
def hermes(text):
    lines = text.split("\n")
    try:
        top = lines.index("providers:")
    except ValueError:
        return text
    blocks, i = [], top + 1
    while i < len(lines) and (not lines[i] or lines[i][0] in " #"):
        m = re.match(r"  (\S+):\s*$", lines[i])
        if m:
            blocks.append((m.group(1), i))
        i += 1
    ends = [b[1] for b in blocks[1:]] + [i]
    for (name, start), end in reversed(list(zip(blocks, ends))):
        body = lines[start + 1 : end]
        fields = dict(m.groups() for m in (re.match(r"    (\w+):\s*(.*)$", l) for l in body) if m)
        if "models" not in fields:
            continue
        head = next(n for n, l in enumerate(lines[start:end], start) if l.startswith("    models:"))
        last = head + 1
        while last < end and re.match(r"    \s*- ", lines[last]):
            last += 1
        if fields["models"] not in ("", "[]"):
            continue
        base = (fields.get("base_url") or fields.get("api") or "").strip("'\"")
        want = live(base, fields.get("api_key", "").strip("'\""))
        if want is None:
            continue
        have = [l.split("- ", 1)[1].strip().strip("'\"") for l in lines[head + 1 : last]]
        if report(name, have, want):
            quoted = [json.dumps(i) if re.search(r"[:#'\"{}\[\]]", i) else i for i in want]
            dash = "    - " if head + 1 < last and lines[head + 1].startswith("    - ") else "      - "
            lines[head:last] = ["    models:"] + [dash + q for q in quoted]
    return "\n".join(lines)


# ── single-model harnesses: report only, the choice of model is yours ────────
def one_model(base, model):
    want = live(base)
    if want is None:
        return
    if model in want:
        print(f"  ok    model {model} is served")
    else:
        print(f"  !     model {model} is not served by {base} (change it by hand)")


def freehand(text):
    data = json.loads(text)
    one_model(data.get("api_base"), data.get("model"))
    return text


def lumo(text):
    for p in json.loads(text).get("providers", {}).values():
        one_model(p.get("base_url"), p.get("model"))
    return text


def aider(text):
    get = dict(re.findall(r"^([\w-]+):[ \t]*(\S+)", text, re.M))
    one_model(get.get("openai-api-base"), get.get("model", "").removeprefix("openai/"))
    return text


KINDS = {f.__name__: f for f in (models_json, opencode, hermes, qwen, freehand, lumo, aider)}


def main(argv):
    kind, given = argv[0], argv[1]
    path = os.path.realpath(given)  # write through dotfiles symlinks
    with open(path, encoding="utf-8") as f:
        old = f.read()
    new = KINDS[kind](old)
    if new == old:
        return 0
    if "--fix" not in argv:
        return 3
    backup = f"{given}.bak.{time.strftime('%Y%m%d%H%M%S')}"
    shutil.copy2(path, backup)
    with open(path, "w", encoding="utf-8") as f:
        f.write(new)
    print(f"  wrote {path} (backup {backup})")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError, KeyError, IndexError, StopIteration) as error:
        print(f"  error {type(error).__name__}: {error}")
        sys.exit(1)
