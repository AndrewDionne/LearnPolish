"""Dependency-free tests of tokenizer security and exact target identity."""
import pickle
import sys
import types
import unittest
from whistle_tokenizer import recover
from whistle_inference import target_ids
from whistle_release import release_links, HOST, TOKEN_PATH, WEIGHT_PATH


def state():
    units = {"<s>": 0, "<unk>": 1}
    units.update({f"p{i}": i for i in range(2, 37)})
    return {"units": units, "w2pid": {"<s>": (0,), "<unk>": (1,),
            "tak": (8, 2, 4), "nie": (15, 9), "dzień": (10, 12), "dobry": (13, 14)},
            "bos": "<s>", "unk": "<unk>"}


class TokenizerTests(unittest.TestCase):
    def test_preserve_original_non_sorted_token_ids(self):
        result = recover(pickle.dumps(state(), protocol=4))
        self.assertEqual(result["units"]["p15"], 15)
        self.assertEqual(target_ids("Dzień dobry!", result), [10, 12, 13, 14])
        self.assertEqual(target_ids("TAK", result), [8, 2, 4])
        self.assertIsNone(target_ids("tak unknown", result))
        self.assertIsNone(target_ids("???", result))

    def test_multilingual_tokenizer_never_accepted_for_polish_default(self):
        s = state()
        s["units"].update({f"p{i}":i for i in range(37,75)})
        with self.assertRaises(ValueError):
            recover(pickle.dumps(s))
        self.assertEqual(len(recover(pickle.dumps(s), expected_classes=75)["units"]),75)
        with self.assertRaises(ValueError):
            recover(pickle.dumps(s), expected_classes=38)
        with self.assertRaises(ValueError):
            recover(pickle.dumps(state()), expected_classes=75)

    def test_reject_wrong_blank_or_duplicate_classes(self):
        for mode in ("blank", "duplicate", "bad_id"):
            s = state()
            if mode == "blank":
                s["bos"] = "<unk>"
            elif mode == "duplicate":
                s["units"]["p2"] = 1
            else:
                s["w2pid"]["tak"] = [37]
            with self.assertRaises(ValueError):
                recover(pickle.dumps(s))

    def test_reject_arbitrary_pickle_global_and_trailing_bytes(self):
        with self.assertRaises(pickle.UnpicklingError):
            recover(pickle.dumps(len))
        with self.assertRaises(ValueError):
            recover(pickle.dumps(state()) + b"extra")

    def test_release_links_are_exact_public_paths_only(self):
        text = f"[Tokenizer](http://{HOST}{TOKEN_PATH}?public=signature) [Weights](https://{HOST}{WEIGHT_PATH})"
        links = release_links(text)
        self.assertEqual(links[TOKEN_PATH], f"https://{HOST}{TOKEN_PATH}?public=signature")
        self.assertEqual(links[WEIGHT_PATH], f"https://{HOST}{WEIGHT_PATH}")
        with self.assertRaises(ValueError):
            release_links(text.replace(HOST, "unrelated.example"))
        with self.assertRaises(ValueError):
            release_links(text.replace(TOKEN_PATH, "/unrelated.tknz"))

    def test_unknown_and_blank_lexical_entries_never_form_target(self):
        s = state()
        s["w2pid"]["tak"] = [1]
        self.assertIsNone(target_ids("tak", recover(pickle.dumps(s))))
        s["w2pid"]["tak"] = [0]
        self.assertIsNone(target_ids("tak", recover(pickle.dumps(s))))


if __name__ == "__main__":
    unittest.main()
