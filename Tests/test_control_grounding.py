import importlib.util
import json
import struct
import tempfile
import unittest
import zlib
from pathlib import Path

module_path = Path(__file__).resolve().parents[1] / "scripts/evaluate-control-grounding.py"
spec = importlib.util.spec_from_file_location("grounding", module_path)
grounding = importlib.util.module_from_spec(spec)
spec.loader.exec_module(grounding)


def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


class GroundingEvaluationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        image = (b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", struct.pack(">IIBBBBB", 100, 60, 8, 2, 0, 0, 0))
                 + png_chunk(b"IDAT", zlib.compress((b"\x00" + b"\xff" * 300) * 60)) + png_chunk(b"IEND", b""))
        (self.root / "image.png").write_bytes(image)
        self.manifest = {"model": "fixture-model", "cases": [{"id": "a", "image": "image.png", "targetBounds": [20, 10, 30, 20]}]}
        self.points = {"model": "fixture-model", "cases": [{"id": "a", "x": 30, "y": 20}]}

    def tearDown(self):
        self.temp.cleanup()

    def evaluate(self):
        manifest, points = self.root / "manifest.json", self.root / "points.json"
        manifest.write_text(json.dumps(self.manifest)); points.write_text(json.dumps(self.points))
        return grounding.evaluate(manifest, points)

    def test_hit_miss_and_input_hashes(self):
        report = self.evaluate()
        self.assertTrue(report["allPassed"])
        self.assertEqual(len(report["cases"][0]["imageSHA256"]), 64)
        self.points["cases"][0]["x"] = 50
        miss = self.evaluate()
        self.assertFalse(miss["allPassed"])
        self.assertNotEqual(report["predictionsSHA256"], miss["predictionsSHA256"])

    def test_missing_duplicate_and_nonfinite_predictions_are_rejected(self):
        self.points["cases"] = []
        with self.assertRaises(ValueError): self.evaluate()
        self.points["cases"] = [{"id": "a", "x": 30, "y": 20}] * 2
        with self.assertRaises(ValueError): self.evaluate()
        self.points["cases"] = [{"id": "a", "x": float("nan"), "y": 20}]
        with self.assertRaises(ValueError): self.evaluate()

    def test_wrong_model_or_target_outside_real_image_is_rejected(self):
        self.points["model"] = "other-model"
        with self.assertRaises(ValueError): self.evaluate()
        self.points["model"] = "fixture-model"
        self.manifest["cases"][0]["targetBounds"] = [99, 0, 30, 20]
        with self.assertRaises(ValueError): self.evaluate()


if __name__ == "__main__":
    unittest.main()
