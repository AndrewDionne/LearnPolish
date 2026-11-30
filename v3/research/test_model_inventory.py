"""Research-only model screening and original-audio selection tests."""
from pathlib import Path
import tempfile
import unittest

from dictionary_coverage import dictionary
from model_inventory import compare
from reference_smoke import select, variants


class InventoryTests(unittest.TestCase):
    def test_missing_polish_contrasts_not_silently_substituted(self):
        manifest = {"schemaVersion": 1, "lessons": [{"items": [
            {"id": "s", "polish": "sz", "english": "sound"},
            {"id": "i", "polish": "i", "english": "and"},
            {"id": "d", "polish": "dzi", "english": "sound"},
        ]}]}
        lex = dictionary("sz\tʂ\ni\ti\ndzi\tdʑ i")
        report = compare(manifest, lex, {"s": 1, "i": 2, "d": 3, "ʑ": 4})
        self.assertEqual(report["dictionary_items"], 3)
        self.assertEqual(report["exact_token_candidate_items"], 1)
        self.assertIn("ʂ", report["missing_core_contrasts"])
        self.assertIn("dʑ", report["missing_exact_affricates"])
        self.assertIsNone(report["learner_grade"])

    def test_variant_tokens_are_exact_and_never_blank(self):
        lex = dictionary("tak\tt a k\ntak\tt̪ a k\nnie\tɲ ɛ")
        self.assertEqual(variants("tak", lex, {"t": 1, "a": 2, "k": 3}, 0), [[1, 2, 3]])
        self.assertEqual(variants("nie", lex, {"n": 4, "ɛ": 5}, 0), [])
        self.assertEqual(variants("tak", lex, {"t": 0, "a": 2, "k": 3}, 0), [])

    def test_reference_selection_excludes_unreviewed_block_and_path_escape(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "generated"
            audio = root / "audio"
            audio.mkdir(parents=True)
            for name in ("tak", "nie", "blocked"):
                (audio / (name + ".mp3")).write_bytes(b"fixture")
            (Path(tmp) / "escape.mp3").write_bytes(b"fixture")
            manifest = {"lessons": [{"items": [
                {"polish": "Tak", "audio": "generated/audio/tak.mp3"},
                {"polish": "Nie", "audio": "generated/audio/nie.mp3"},
                {"polish": "Proszę", "audio": "generated/audio/blocked.mp3",
                 "referenceReview": "practice_only"},
                {"polish": "Dziękuję", "audio": "generated/../escape.mp3"},
            ]}]}
            self.assertEqual(set(select(manifest, root)), {"tak", "nie"})


if __name__ == "__main__":
    unittest.main()
