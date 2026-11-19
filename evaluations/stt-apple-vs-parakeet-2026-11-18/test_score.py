import unittest

from score import edit_distance, term_hit, words


class WordsTests(unittest.TestCase):
    def test_case_punctuation_and_apostrophes_are_not_errors(self):
        self.assertEqual(words("What’s on my Calendar?"), ["what's", "on", "my", "calendar"])

    def test_digits_and_clock_times_become_spoken_words(self):
        self.assertEqual(words("call Mom at 6:30"), ["call", "mom", "at", "six", "thirty"])
        self.assertEqual(words("at 6.30"), ["at", "six", "thirty"])
        self.assertEqual(words("at 7:00"), ["at", "seven"])
        self.assertEqual(words("v2 is 115"), ["v2", "is", "one", "hundred", "fifteen"])

    def test_fillers_are_dropped(self):
        self.assertEqual(words("Um, open uh Xcode"), ["open", "xcode"])


class ScoringTests(unittest.TestCase):
    def test_edit_distance_counts_substitutions_insertions_deletions(self):
        self.assertEqual(edit_distance(["open", "xcode"], ["open", "x", "code"]), 2)
        self.assertEqual(edit_distance(["a", "b", "c"], ["a", "c"]), 1)
        self.assertEqual(edit_distance([], ["a"]), 1)
        self.assertEqual(edit_distance(["a"], ["a"]), 0)

    def test_terms_match_across_split_tokens_but_not_inside_other_words(self):
        self.assertTrue(term_hit("Xcode", words("open X code now")))
        self.assertTrue(term_hit("pull request", words("open a pull request")))
        self.assertTrue(term_hit("PNG", words("as P N G")))
        self.assertFalse(term_hit("Oko", words("open okay settings")))
        self.assertFalse(term_hit("Oko", words("brokoli")))


if __name__ == "__main__":
    unittest.main()
