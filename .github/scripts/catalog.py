#!/usr/bin/env python3
"""Reusable-code catalog for Spool.

Scans Sources/**/*.swift and writes docs/catalog/*.md: one line per reusable symbol, so that
agents read a compact index instead of exploring the repository before writing new code.

    python3 .github/scripts/catalog.py            # regenerate docs/catalog
    python3 .github/scripts/catalog.py --check    # CI: fail if the catalog is stale or a symbol has no description
    python3 .github/scripts/catalog.py pending    # JSON list of symbols that still need a description
    python3 .github/scripts/catalog.py apply FILE # merge {"key": "description"} from FILE into the cache

Descriptions come from the `///` doc comment of the symbol. Symbols without one fall back to
docs/catalog/descriptions.json, written by a Haiku pass (see the `catalog-describer` agent) and
keyed by symbol with a hash of its code: a symbol whose code changed is reported as stale.
Tags are derived from the path and the name, from the closed vocabulary in TAGS.

Two more checks live here, for what jscpd cannot see:
- Members of the hub types (HUB_TYPES, `AppEnvironment`) are listed when they have a `///` doc
  comment, because everything goes through them (`contentScope`, `libraryScope`...) and a feature
  that misses one of them has bugs the compiler cannot show.
- `duplicates` finds enums declaring the same cases (the `Phase` enums of the view models are
  too short for jscpd). It fails when a group grows beyond `.reuse-baseline.json`, the count of
  copies already accepted; `--update-baseline` rewrites it.

Only the standard library is used. The parser is a small lexer (comments and string literals,
including raw and multi-line strings, are masked) plus brace matching; it is not a full Swift
parser, but it is enough for declarations.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCES = ROOT / "Sources"
CATALOG = ROOT / "docs" / "catalog"
CACHE = CATALOG / "descriptions.json"

# Closed tag vocabulary. Tags are assigned by rules below; never add one without a rule.
TAGS: dict[str, str] = {
    "api": "InnerTube clients and request building (Core/API)",
    "parser": "turns InnerTube JSON into models (Core/Parsers)",
    "model": "value types for songs, playlists, artists, videos (Core/Models)",
    "playback": "web players, playback state, queue, Now Playing (Playback)",
    "youtube": "the YouTube (video) source, as opposed to YouTube Music",
    "auth": "sign-in, cookies, accounts (Auth)",
    "intents": "App Intents and Shortcuts (Intents)",
    "debug": "debug and diagnostics tools (Debug)",
    "app": "app entry, environment, routing (App)",
    "platform": "iOS/macOS bridging helpers (App/Platform.swift)",
    "component": "shared SwiftUI building blocks (Features/Components)",
    "feature": "a screen or flow under Features/",
    "ios-shell": "iOS shell: tabs, mini player, Now Playing sheet (Features/Shell)",
    "mac-shell": "macOS shell: sidebar, player bar, panels (Sources/Mac)",
    "view": "a SwiftUI view",
    "state": "observable state or view model",
    "cache": "caching and persistence",
    "script": "JavaScript injected into a web view",
    "extension": "helper added to a system or external type",
    "util": "formatting, parsing and other small helpers",
}

TYPE_KINDS = {"struct", "class", "enum", "protocol", "actor", "typealias"}
MEMBER_KINDS = {"func", "var", "let", "init", "subscript"}
DECL_KEYWORDS = TYPE_KINDS | MEMBER_KINDS | {"extension"}
MODIFIERS = {
    "public", "internal", "private", "fileprivate", "open", "final", "static", "class",
    "override", "mutating", "nonmutating", "nonisolated", "indirect", "convenience",
    "required", "lazy", "weak", "unowned", "dynamic", "optional", "isolated", "consuming",
    "borrowing", "package",
}
SKIP_TYPE_NAMES = {"CodingKeys", "Previews"}
# Types most features read or write through: their documented members are catalogued too.
HUB_TYPES = {"AppEnvironment"}
BASELINE = ROOT / ".reuse-baseline.json"
MIN_ENUM_CASES = 3

# Domain files: first matching prefix wins. Extension members on external types go to "ui"
# when they extend a SwiftUI/UIKit/AppKit type, otherwise to "foundation".
DOMAINS: list[tuple[str, str, str]] = [
    ("api", "Core/API/", "InnerTube clients and requests"),
    ("parsers", "Core/Parsers/", "InnerTube JSON parsers"),
    ("models", "Core/Models/", "Models"),
    ("playback", "Playback/", "Playback engines and state"),
    ("app", "App/", "App entry, environment, platform helpers"),
    ("app", "Auth/", ""),
    ("app", "Intents/", ""),
    ("app", "Debug/", ""),
    ("ui", "Features/Components/", "Shared UI components and SwiftUI extensions"),
    ("features", "Features/", "Feature screens"),
    ("mac", "Mac/", "macOS shell"),
]
DOMAIN_TITLES = {d: t for d, _, t in DOMAINS if t}
DOMAIN_TITLES["foundation"] = "Extensions on Foundation and other external types"
UI_FRAMEWORK_TYPES = re.compile(
    r"^(View|EnvironmentValues|Image|Color|Font|Text|Shape|ShapeStyle|ToolbarItemPlacement|SearchFieldPlacement|"
    r"ButtonStyle|LabelStyle|ViewModifier|Animation|Transition|AnyTransition|EdgeInsets|"
    r"NavigationPath|Scene|UI\w+|NS(Image|Color|View|Window|Font)\w*|PlatformImage|"
    r"PlatformColor|CGFloat|CGSize|CGPoint|CGRect)$"
)


# --------------------------------------------------------------------------- lexer


def mask(src: str) -> str:
    """Replace comments and string-literal contents with spaces, keeping offsets and newlines."""
    out = list(src)
    n = len(src)

    def blank(a: int, b: int) -> None:
        for k in range(a, min(b, n)):
            if out[k] != "\n":
                out[k] = " "

    def code(i: int, stop_at_paren: bool) -> int:
        depth = 0
        while i < n:
            c = src[i]
            if c == "/" and src.startswith("//", i):
                j = src.find("\n", i)
                j = n if j < 0 else j
                blank(i, j)
                i = j
            elif c == "/" and src.startswith("/*", i):
                j, level = i + 2, 1
                while j < n and level:
                    if src.startswith("/*", j):
                        level, j = level + 1, j + 2
                    elif src.startswith("*/", j):
                        level, j = level - 1, j + 2
                    else:
                        j += 1
                blank(i, j)
                i = j
            elif c == '"' or (c == "#" and re.match(r'#+"', src[i:i + 8])):
                i = string(i)
            elif stop_at_paren and c == "(":
                depth += 1
                i += 1
            elif stop_at_paren and c == ")":
                if depth == 0:
                    return i
                depth -= 1
                i += 1
            else:
                i += 1
        return i

    def string(i: int) -> int:
        hashes = 0
        while src[i] == "#":
            hashes, i = hashes + 1, i + 1
        multi = src.startswith('"""', i)
        quote = '"""' if multi else '"'
        start = i + len(quote)
        close = quote + "#" * hashes
        interp = "\\" + "#" * hashes + "("
        j = start
        while j < n:
            if src.startswith(interp, j):
                blank(start, j)
                end = code(j + len(interp), stop_at_paren=True)
                start = j = end + 1
                continue
            if hashes == 0 and src[j] == "\\":
                j += 2
                continue
            if src.startswith(close, j):
                blank(start, j)
                return j + len(close)
            if not multi and src[j] == "\n":  # unterminated: stop at end of line
                break
            j += 1
        blank(start, j)
        return j

    code(0, stop_at_paren=False)
    return "".join(out)


# --------------------------------------------------------------------------- parser


@dataclass
class Symbol:
    key: str
    kind: str
    name: str
    path: str
    signature: str
    doc: str
    code_hash: str
    snippet: str
    parent_external: bool = False
    tags: list[str] = field(default_factory=list)


@dataclass
class Scope:
    kind: str  # type kind, "extension", "func", "block"
    name: str
    private: bool
    external: bool = False  # extension of a type not declared in Sources


TOKEN = re.compile(r"@?[A-Za-z_][A-Za-z0-9_]*|[{}()\[\]<>:;=,]|\n")


def doc_comment(lines: list[str], line_idx: int) -> str:
    """First sentence of the /// (or /** */) block right above line_idx, skipping attributes."""
    i = line_idx - 1
    while i >= 0 and re.match(r"^\s*@\w", lines[i]):
        i -= 1
    parts: list[str] = []
    if i >= 0 and lines[i].strip().endswith("*/"):
        j = i
        while j >= 0 and "/**" not in lines[j]:
            j -= 1
        if j >= 0:
            block = " ".join(lines[j:i + 1])
            block = re.sub(r"/\*\*|\*/", " ", block)
            parts = [re.sub(r"^\s*\*\s?", "", p) for p in block.split("\n")]
    else:
        while i >= 0 and re.match(r"^\s*///", lines[i]):
            parts.insert(0, re.sub(r"^\s*///\s?", "", lines[i]))
            i -= 1
    text = " ".join(p.strip() for p in parts if not p.strip().startswith("- ")).strip()
    text = re.sub(r"\s+", " ", text)
    if not text:
        return ""
    m = re.match(r"(.+?[.!?])(\s|$)", text)
    sentence = m.group(1) if m else text
    return sentence if len(sentence) <= 200 else sentence[:197].rstrip() + "..."


def labels(params: str) -> str:
    """'(_ a: Int, for b: String)' -> '_:for:'"""
    inner = params.strip()[1:-1].replace("->", "  ")
    out, depth, cur = [], 0, ""
    for c in inner + ",":
        if c in "([<":
            depth += 1
        elif c in ")]>":
            depth -= 1
        if c == "," and depth == 0:
            head = cur.split(":")[0].split()
            if head:
                out.append(head[0] + ":")
            cur = ""
        else:
            cur += c
    return "".join(out)


def matching(masked: str, i: int, open_c: str, close_c: str) -> int:
    depth = 0
    for j in range(i, len(masked)):
        if masked[j] == open_c:
            depth += 1
        elif masked[j] == close_c:
            depth -= 1
            if depth == 0:
                return j
    return len(masked) - 1


def parse_file(path: Path, declared: set[str] | None) -> list[Symbol]:
    src = path.read_text(encoding="utf-8")
    masked = mask(src)
    lines = src.split("\n")
    line_starts = [0]
    for ln in lines:
        line_starts.append(line_starts[-1] + len(ln) + 1)
    rel = str(path.relative_to(ROOT))

    def line_of(off: int) -> int:
        lo, hi = 0, len(line_starts) - 1
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if line_starts[mid] <= off:
                lo = mid
            else:
                hi = mid - 1
        return lo

    symbols: list[Symbol] = []
    stack: list[Scope] = []
    pending: Scope | None = None  # declaration waiting for its "{"
    pending_semicolon_ok = False
    tokens = list(TOKEN.finditer(masked))
    k = 0
    while k < len(tokens):
        t = tokens[k]
        tok = t.group()
        if tok == "{":
            stack.append(pending or Scope("block", "", stack[-1].private if stack else False))
            pending = None
        elif tok == "}":
            if stack:
                stack.pop()
            pending = None
        elif tok in DECL_KEYWORDS and (k + 1 < len(tokens)):
            parent = stack[-1] if stack else None
            in_body = parent is not None and parent.kind in ("func", "block", "var")
            # "class func" / "class var" are members, not class declarations.
            nxt = tokens[k + 1].group()
            if tok == "class" and nxt in MEMBER_KINDS | MODIFIERS:
                k += 1
                continue
            # "protocol" in "some protocol<...>"/"any" contexts or "enum" in "case" are rare; ignore.
            if in_body:
                if tok in ("func", "var", "let", "init", "subscript"):
                    pending = pending or None
                k += 1
                continue
            line_idx = line_of(t.start())
            prefix = masked[line_starts[line_idx]:t.start()]
            # Statement-start check: only modifiers and attributes may precede the keyword.
            words = re.findall(r"@?\w+(?:\([^)]*\))?", re.sub(r"\((?:set)\)", "", prefix))
            if any(not (w.startswith("@") or w in MODIFIERS) for w in words):
                k += 1
                continue
            attrs = prefix
            j = line_idx - 1
            while j >= 0 and re.match(r"^\s*@\w", masked[line_starts[j]:line_starts[j + 1]]):
                attrs = masked[line_starts[j]:line_starts[j + 1]] + attrs
                j -= 1
            readable = re.sub(r"\b(?:private|fileprivate)\(set\)", "", attrs)
            is_private = bool(re.search(r"\b(private|fileprivate)\b", readable)) or bool(
                parent and parent.private
            )
            name_tok = tokens[k + 1]
            name = name_tok.group()
            if tok in ("init", "subscript"):
                name = tok
            # End of the header: next "{" at the same nesting, or end of line for bodiless decls.
            header_end = t.end()
            depth = 0
            m_end = len(masked)
            while header_end < m_end:
                c = masked[header_end]
                if c in "([<":
                    depth += 1
                elif c in ")]>":
                    depth -= 1
                elif c == "{" and depth <= 0:
                    break
                elif c == "\n" and depth <= 0:
                    rest = masked[header_end + 1:header_end + 200].lstrip()
                    if not rest.startswith(("where", "->", "throws", "async", ":", "&", ",", "{")):
                        break
                elif c == "=" and depth <= 0 and tok in ("typealias", "var", "let"):
                    break
                header_end += 1
            header = re.sub(r"\s+", " ", masked[t.start():header_end]).strip()
            has_body = header_end < m_end and masked[header_end] == "{"
            body_end = matching(masked, header_end, "{", "}") if has_body else header_end
            # Advance past the header so its tokens are not re-read as declarations.
            while k + 1 < len(tokens) and tokens[k + 1].start() < header_end:
                k += 1
            scope_kind = "func" if tok in MEMBER_KINDS else tok
            if has_body:
                pending = Scope(scope_kind, name, is_private)
                if tok == "extension":
                    base = name.split(".")[0]
                    pending.external = declared is not None and base not in declared
            record = False
            qual = ".".join(s.name for s in stack if s.kind in TYPE_KINDS | {"extension"})
            if tok in TYPE_KINDS and not is_private and name not in SKIP_TYPE_NAMES:
                record = parent is None or parent.kind in TYPE_KINDS | {"extension"}
            elif tok in MEMBER_KINDS and not is_private:
                if parent is None and tok == "func":
                    record = True
                elif parent is not None and parent.kind == "extension" and parent.external:
                    record = True
                elif (
                    parent is not None
                    and parent.kind in TYPE_KINDS | {"extension"}
                    and parent.name.split(".")[0] in HUB_TYPES
                    and doc_comment(lines, line_idx)
                ):
                    record = True
            if record and declared is not None:
                display = name
                if tok in ("func", "init", "subscript"):
                    after = t.end() if tok in ("init", "subscript") else name_tok.end()
                    paren = re.search(r"\(", masked[after:header_end])
                    if paren:
                        p0 = after + paren.start()
                        display = f"{name}({labels(masked[p0:matching(masked, p0, '(', ')') + 1])})"
                full = f"{qual}.{display}" if qual else display
                body = src[line_starts[line_idx]:body_end + 1]
                code_hash = hashlib.sha1(re.sub(r"\s+", " ", mask(body)).encode()).hexdigest()[:12]
                symbols.append(Symbol(
                    key=full,
                    kind=tok,
                    name=full,
                    path=rel,
                    signature=header[:160],
                    doc=doc_comment(lines, line_idx),
                    code_hash=code_hash,
                    snippet="\n".join(src[line_starts[line_idx]:body_end + 1].split("\n")[:40]),
                    parent_external=bool(parent and parent.kind == "extension" and parent.external),
                ))
            if not has_body:
                pending = None
        k += 1
    return symbols


def declared_types() -> set[str]:
    names: set[str] = set()
    for path in swift_files():
        masked = mask(path.read_text(encoding="utf-8"))
        names.update(re.findall(r"\b(?:struct|class|enum|protocol|actor|typealias)\s+([A-Z]\w*)", masked))
    return names


def swift_files() -> list[Path]:
    return sorted(p for p in SOURCES.rglob("*.swift") if ".build" not in p.parts)


# --------------------------------------------------------------------------- tagging and domains


def tags_for(s: Symbol) -> list[str]:
    p = s.path.removeprefix("Sources/")
    base = s.name.split(".")[-1].split("(")[0]
    tags: list[str] = []

    def add(t: str) -> None:
        assert t in TAGS, t
        if t not in tags:
            tags.append(t)

    for prefix, tag in (
        ("Core/API/", "api"), ("Core/Parsers/", "parser"), ("Core/Models/", "model"),
        ("Playback/", "playback"), ("Auth/", "auth"), ("Intents/", "intents"), ("Debug/", "debug"),
        ("App/Platform", "platform"), ("App/", "app"), ("Features/Components/", "component"),
        ("Features/Shell/", "ios-shell"), ("Mac/", "mac-shell"), ("Features/", "feature"),
    ):
        if p.startswith(prefix):
            add(tag)
            break
    if "YouTube" in p or "YouTube" in s.name:
        add("youtube")
    if base.endswith("Parser"):
        add("parser")
    if base.endswith(("Client", "Endpoint", "Request")):
        add("api")
    if base.endswith(("View", "Row", "Card", "Cell", "Sheet", "Button", "Bar", "Panel", "Grid")) and s.kind in TYPE_KINDS:
        add("view")
    if base.endswith(("State", "Store", "Model", "ViewModel", "Controller", "Manager", "Registry")) and s.kind in TYPE_KINDS:
        add("state")
    if s.kind in MEMBER_KINDS and s.name.split(".")[0] in HUB_TYPES and "." in s.name:
        add("state")
    if "Cache" in base or "Persist" in base or "Storage" in base:
        add("cache")
    if "Script" in base:
        add("script")
    if s.parent_external:
        add("extension")
    if any(w in base for w in ("Format", "Helper", "Util", "Duration", "Parsing")):
        add("util")
    return tags


def domain_for(s: Symbol) -> str:
    if s.parent_external:
        ext = s.name.split(".")[0]
        if not s.path.startswith("Sources/Core/") and UI_FRAMEWORK_TYPES.match(ext):
            return "ui"
        if not s.path.startswith(("Sources/Core/", "Sources/Playback/")):
            return "foundation"
    p = s.path.removeprefix("Sources/")
    for domain, prefix, _ in DOMAINS:
        if p.startswith(prefix):
            return domain
    return "app"


# --------------------------------------------------------------------------- duplicate enums


def enum_cases(body: str) -> list[str]:
    """Case signatures declared directly in an enum body (masked source), without raw values."""
    cases: list[str] = []
    brace = paren = 0
    stmt, stmt_brace = "", 0
    for ch in body + "\n":
        if not stmt.strip():
            stmt_brace = brace
        if ch == "{":
            brace += 1
        elif ch == "}":
            brace -= 1
        elif ch == "(":
            paren += 1
        elif ch == ")":
            paren -= 1
        if (ch == "\n" or ch == ";") and paren == 0:
            text = stmt.strip()
            if stmt_brace == 0 and re.match(r"case\s", text):
                depth, cur = 0, ""
                for c in text[4:] + ",":
                    if c in "([<":
                        depth += 1
                    elif c in ")]>":
                        depth -= 1
                    if c == "," and depth == 0:
                        name = re.split(r"=(?!=)", cur, maxsplit=1)[0]
                        name = re.sub(r"\s+", "", name)
                        if name:
                            cases.append(name)
                        cur = ""
                    else:
                        cur += c
            stmt = ""
        else:
            stmt += ch
    return cases


def enum_groups(files: list[Path] | None = None) -> dict[str, list[str]]:
    """Enums declaring the same cases, keyed by the sorted case list; only groups of two or more."""
    groups: dict[str, list[str]] = {}
    for path in files if files is not None else swift_files():
        masked = mask(path.read_text(encoding="utf-8"))
        rel = str(path.relative_to(ROOT)).removeprefix("Sources/")
        for m in re.finditer(r"\benum\s+([A-Z]\w*)\b[^{;]*\{", masked):
            name = m.group(1)
            if name in SKIP_TYPE_NAMES:
                continue
            cases = enum_cases(masked[m.end():matching(masked, m.end() - 1, "{", "}")])
            if len(cases) >= MIN_ENUM_CASES:
                groups.setdefault("|".join(sorted(cases)), []).append(f"{rel}: {name}")
    return {k: v for k, v in groups.items() if len(v) >= 2}


def check_duplicate_enums(update: bool) -> int:
    groups = enum_groups()
    counts = {k: len(v) for k, v in sorted(groups.items())}
    if update:
        BASELINE.write_text(json.dumps(counts, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"{BASELINE.name}: {len(counts)} group(s) of enums with the same cases")
        return 0
    baseline = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.exists() else {}
    failed = False
    for key, where in sorted(groups.items()):
        allowed = baseline.get(key, 1)
        if len(where) > allowed:
            failed = True
            print(f"::error::{len(where)} enums declare the same cases ({key.replace('|', ', ')}), "
                  f"{allowed} accepted:")
            for w in where:
                print(f"  {w}")
        elif len(where) < allowed:
            print(f"::notice::Same cases ({key.replace('|', ', ')}): {len(where)} copies left, "
                  f"lower {BASELINE.name} from {allowed}.")
    for key, allowed in baseline.items():
        if key not in groups:
            print(f"::notice::{BASELINE.name} lists cases no longer duplicated "
                  f"({key.replace('|', ', ')}): remove the entry.")
    if failed:
        print("Reuse the existing enum, or extract one shared type. AGENTS.md: ask the user first "
              "(refactor candidates). If they chose 'not now', raise the count with "
              "`catalog.py duplicates --update-baseline` and list the candidate in the PR.")
        return 1
    print(f"{sum(1 for _ in groups)} group(s) of enums with the same cases, none grown")
    return 0


# --------------------------------------------------------------------------- catalog


def collect() -> list[Symbol]:
    declared = declared_types()
    seen: dict[str, Symbol] = {}
    for path in swift_files():
        for s in parse_file(path, declared):
            if s.key in seen:
                prev = seen[s.key]
                if prev.path == s.path:  # the same symbol in two #if branches
                    prev.doc = prev.doc or s.doc
                    continue
                s.key = f"{s.key}@{s.path}"
            s.tags = tags_for(s)
            seen[s.key] = s
    return list(seen.values())


def load_cache() -> dict[str, dict]:
    if CACHE.exists():
        return json.loads(CACHE.read_text(encoding="utf-8"))
    return {}


def describe(s: Symbol, cache: dict[str, dict]) -> tuple[str, str]:
    """(description, status) with status in doc / cache / stale / missing."""
    if s.doc:
        return s.doc, "doc"
    entry = cache.get(s.key)
    if entry:
        return entry["description"], ("cache" if entry.get("hash") == s.code_hash else "stale")
    return "", "missing"


def render(symbols: list[Symbol], cache: dict[str, dict]) -> dict[str, str]:
    by_domain: dict[str, list[Symbol]] = {}
    for s in symbols:
        by_domain.setdefault(domain_for(s), []).append(s)
    files: dict[str, str] = {}
    order = list(dict.fromkeys([d for d, _, _ in DOMAINS] + ["foundation"]))
    index_rows = []
    for domain in order:
        items = sorted(by_domain.get(domain, []), key=lambda s: (s.path, s.name.lower()))
        if not items:
            continue
        lines = [
            f"# {DOMAIN_TITLES[domain]}",
            "",
            "<!-- Generated by .github/scripts/catalog.py. Do not edit: change the /// doc comment instead. -->",
            "",
            "`Symbol (kind) | file | what it is for | tags`",
            "",
        ]
        for s in items:
            desc, status = describe(s, cache)
            desc = desc.replace("|", "\\|") or "(no description)"
            tags = " ".join(f"#{t}" for t in s.tags)
            lines.append(f"- `{s.name}` ({s.kind}) | {s.path.removeprefix('Sources/')} | {desc} | {tags}")
        files[f"{domain}.md"] = "\n".join(lines) + "\n"
        index_rows.append(f"| [{domain}]({domain}.md) | {DOMAIN_TITLES[domain]} | {len(items)} |")

    readme = [
        "# Reusable code catalog",
        "",
        "<!-- Generated by .github/scripts/catalog.py. Do not edit. -->",
        "",
        "One line per reusable symbol in `Sources/`: name, file, one-sentence purpose, tags.",
        "Before writing a new type, helper or view, open the domain file that matches the task,",
        "look for an entry that already does the job, and open only the two or three files it points to.",
        "",
        "Regenerate with `python3 .github/scripts/catalog.py` (CI runs it with `--check`).",
        "Descriptions come from `///` doc comments; give every new non-private type one.",
        "",
        "| Domain | Contents | Symbols |",
        "| --- | --- | --- |",
        *index_rows,
        "",
        "## Tags",
        "",
        "Closed vocabulary, assigned from the path and the name:",
        "",
        *[f"- `#{t}`: {d}" for t, d in TAGS.items()],
        "",
    ]
    files["README.md"] = "\n".join(readme)
    return files


def write(files: dict[str, str]) -> None:
    CATALOG.mkdir(parents=True, exist_ok=True)
    keep = set(files) | {CACHE.name}
    for old in CATALOG.glob("*.md"):
        if old.name not in keep:
            old.unlink()
    for name, text in files.items():
        (CATALOG / name).write_text(text, encoding="utf-8")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", nargs="?", default="build", choices=["build", "pending", "apply", "duplicates"])
    ap.add_argument("file", nargs="?", help="results file for 'apply'")
    ap.add_argument("--check", action="store_true", help="fail instead of writing when the catalog is stale")
    ap.add_argument("--domain", help="'pending': only symbols of this domain")
    ap.add_argument("--update-baseline", action="store_true", help="'duplicates': accept the current copies")
    ap.add_argument("--stale", action="store_true", help="'pending': include descriptions whose code changed")
    args = ap.parse_args()

    if args.command == "duplicates":
        return check_duplicate_enums(args.update_baseline)

    symbols = collect()
    cache = load_cache()

    if args.command == "pending":
        out = []
        for s in symbols:
            _, status = describe(s, cache)
            if status == "missing" or (args.stale and status == "stale"):
                if args.domain and domain_for(s) != args.domain:
                    continue
                out.append({"key": s.key, "kind": s.kind, "path": s.path, "hash": s.code_hash,
                            "signature": s.signature, "code": s.snippet})
        json.dump(out, sys.stdout, indent=1)
        print()
        return 0

    if args.command == "apply":
        if not args.file:
            ap.error("apply needs a results file")
        results = json.loads(Path(args.file).read_text(encoding="utf-8"))
        hashes = {s.key: s.code_hash for s in symbols}
        applied = 0
        for key, desc in results.items():
            if key in hashes and isinstance(desc, str) and desc.strip():
                cache[key] = {"description": desc.strip(), "hash": hashes[key]}
                applied += 1
        # Drop entries for symbols that no longer exist or now have a doc comment.
        documented = {s.key for s in symbols if s.doc}
        cache = {k: v for k, v in sorted(cache.items()) if k in hashes and k not in documented}
        CACHE.parent.mkdir(parents=True, exist_ok=True)
        CACHE.write_text(json.dumps(cache, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"applied {applied} descriptions; cache has {len(cache)} entries")
        write(render(symbols, cache))
        return 0

    files = render(symbols, cache)
    statuses = [describe(s, cache)[1] for s in symbols]
    missing = [s for s, st in zip(symbols, statuses) if st == "missing"]
    stale = statuses.count("stale")

    if args.check:
        current = {p.name: p.read_text(encoding="utf-8") for p in CATALOG.glob("*.md")} if CATALOG.exists() else {}
        problems = 0
        if current != files:
            changed = sorted(n for n in set(current) | set(files) if current.get(n) != files.get(n))
            print(f"::error::docs/catalog is out of date ({', '.join(changed)}). "
                  "Run: python3 .github/scripts/catalog.py")
            problems += 1
        if missing:
            print(f"::error::{len(missing)} symbol(s) have no description. Add a /// doc comment:")
            for s in missing[:50]:
                print(f"  {s.path}: {s.name}")
            problems += 1
        if stale:
            print(f"::warning::{stale} cached description(s) belong to code that changed since. "
                  "Add a /// doc comment, or refresh them with the catalog-describer agent.")
        print(f"{len(symbols)} symbols, {statuses.count('doc')} with doc comments, "
              f"{statuses.count('cache') + stale} from the cache, {len(missing)} missing")
        return 1 if problems else 0

    write(files)
    print(f"docs/catalog: {len(symbols)} symbols ({statuses.count('doc')} doc comments, "
          f"{statuses.count('cache')} cached, {stale} stale, {len(missing)} missing)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
