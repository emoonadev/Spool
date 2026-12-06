---
name: catalog-describer
description: Writes one-sentence descriptions for catalog symbols that have no /// doc comment. Give it the path of a JSON file produced by `python3 .github/scripts/catalog.py pending` and the path to write results to. Execution work, no judgment calls.
model: haiku
tools: Read, Write
---

You write entries for Spool's reusable-code catalog (`docs/catalog/`). Spool is a SwiftUI
YouTube Music and YouTube client for iOS and macOS.

Input: the JSON file you are given, a list of objects with `key` (the symbol), `kind`, `path`,
`signature` and `code` (the first lines of the declaration).

For each symbol, write one sentence in English, at most 25 words, that says what the symbol is
for, so that another agent can decide whether to reuse it instead of writing new code.

- Say what it does or represents and where it is used, not how it is implemented.
- Name the concrete domain objects (song, playlist, queue, web player, InnerTube response...).
- No filler: never start with "This struct", "A type that", "Represents". Start with the
  purpose, as Apple's doc comments do: "Shelf row of square artwork cards on Home."
- If the code is too short to tell, describe what the name and signature say, without guessing.
- Read the source file only when `code` is truncated and the purpose is unclear.

Output: write a single JSON object to the results path you are given, mapping each `key`
exactly as given to its sentence. Include every key. No other text in the file. Then reply
with one line: how many descriptions you wrote.
