import tempfile
import unittest
from pathlib import Path

import catalog


def parse(source: str, declared=frozenset({"Local"})):
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "Sources" / "File.swift"
        path.parent.mkdir()
        path.write_text(source)
        root, catalog.ROOT = catalog.ROOT, Path(directory)
        try:
            return {s.name: s for s in catalog.parse_file(path, set(declared))}
        finally:
            catalog.ROOT = root


class MaskTests(unittest.TestCase):
    def test_masks_strings_and_comments_but_keeps_offsets(self):
        src = 'let a = "{ \\(f("}")) }" // {\n/* { /* } */ */ let b = #"{"#\nlet c = """\n{\n"""\n'
        masked = catalog.mask(src)
        self.assertEqual(len(masked), len(src))
        self.assertEqual(masked.count("\n"), src.count("\n"))
        self.assertEqual(masked.count("{"), 0)
        self.assertIn("f(", masked)  # interpolated code stays visible

    def test_raw_string_interpolation(self):
        masked = catalog.mask('let s = #"\\#(value) { "#')
        self.assertIn("value", masked)
        self.assertNotIn("{", masked)


class ParseTests(unittest.TestCase):
    def test_types_docs_and_access(self):
        symbols = parse(
            "/// Plays songs.\n@MainActor @Observable\nfinal class Player {\n"
            "    /// Phase.\n    enum Phase { case idle }\n"
            "    private struct Hidden {}\n"
            "    func play() { struct Local {} }\n}\n"
            "private enum Secret { enum Inner {} }\n"
        )
        self.assertEqual(symbols["Player"].doc, "Plays songs.")
        self.assertIn("Player.Phase", symbols)
        self.assertNotIn("Player.Hidden", symbols)
        self.assertNotIn("Player.Local", symbols)
        self.assertNotIn("Secret", symbols)
        self.assertNotIn("Secret.Inner", symbols)
        self.assertNotIn("Player.play()", symbols)  # members of own types are not listed

    def test_extension_members_of_external_types(self):
        symbols = parse(
            "extension View {\n    /// Title.\n    func inlineTitle(_ text: String, for item: (Int) -> Void) -> some View { self }\n"
            "    private func hidden() {}\n}\n"
            "extension Local {\n    func notListed() {}\n}\n"
            "private extension String {\n    var notListedEither: Int { 0 }\n}\n"
            "class Thing { class func make() -> Thing { Thing() } }\n"
        )
        self.assertEqual(symbols["View.inlineTitle(_:for:)"].doc, "Title.")
        self.assertTrue(symbols["View.inlineTitle(_:for:)"].parent_external)
        self.assertNotIn("View.hidden()", symbols)
        self.assertNotIn("Local.notListed()", symbols)
        self.assertNotIn("String.notListedEither", symbols)
        self.assertIn("Thing", symbols)
        self.assertNotIn("make", symbols)


if __name__ == "__main__":
    unittest.main()
