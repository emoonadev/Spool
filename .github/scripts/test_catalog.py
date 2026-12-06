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


class EnumTests(unittest.TestCase):
    def cases(self, body):
        return catalog.enum_cases(catalog.mask(body))

    def test_cases_ignore_raw_values_nested_types_and_functions(self):
        body = (
            "    case idle, loading\n    case loaded\n    case failed(String)\n    case big = 3\n"
            "    case multi(\n        Int,\n        String\n    )\n"
            "    struct Inner { case notThis }\n    func f() { let case_ = 1 }\n"
        )
        self.assertEqual(
            self.cases(body),
            ["idle", "loading", "loaded", "failed(String)", "big", "multi(Int,String)"],
        )

    def test_groups_enums_with_the_same_cases_in_any_order(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Sources").mkdir()
            files = []
            for name, source in {
                "A.swift": "final class A { enum Phase: Equatable { case idle, loading, loaded, failed(String) } }",
                "B.swift": "final class B {\n enum Phase {\n  case failed(String)\n  case loaded\n  case loading\n  case idle\n }\n}",
                "C.swift": "enum Other { case loading, loaded, failed(String) }\nenum Tiny { case a, b }\nenum Tiny2 { case a, b }",
            }.items():
                (root / "Sources" / name).write_text(source)
                files.append(root / "Sources" / name)
            old, catalog.ROOT = catalog.ROOT, root
            try:
                groups = catalog.enum_groups(files)
            finally:
                catalog.ROOT = old
        self.assertEqual(list(groups), ["failed(String)|idle|loaded|loading"])
        self.assertEqual(groups["failed(String)|idle|loaded|loading"], ["A.swift: Phase", "B.swift: Phase"])


class HubMemberTests(unittest.TestCase):
    def test_documented_members_of_a_hub_type_are_listed(self):
        symbols = parse(
            "final class AppEnvironment {\n"
            "    /// Who the API answers for.\n    var scope: String { \"\" }\n"
            "    /// Bumped on every switch.\n    private(set) var revision = 0\n"
            "    var undocumented = 1\n"
            "    /// Hidden.\n    private var secret = 2\n"
            "    /// Signs out.\n    func signOut() async { let local = 1 }\n}\n"
            "final class Other {\n    /// Not a hub.\n    var x = 1\n}\n",
            declared={"AppEnvironment", "Other"},
        )
        self.assertEqual(
            sorted(n for n in symbols if n.startswith("AppEnvironment.")),
            ["AppEnvironment.revision", "AppEnvironment.scope", "AppEnvironment.signOut()"],
        )
        self.assertNotIn("Other.x", symbols)


if __name__ == "__main__":
    unittest.main()
