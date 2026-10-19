"""Image identity must be independent of AX text and receipt transcription."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from PIL import Image, ImageDraw

spec = importlib.util.spec_from_file_location('artifacts', Path(__file__).resolve().parents[1]/'scripts/observation_artifacts.py')
artifacts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(artifacts)


class ArtifactTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bits = [[1,0,1,1,0,0,1,0], [0,1,0,0,1,1,0,1]]
        self.oracle = {'windows': [{'frame': {'width': 480, 'height': 292}, 'visualMarker': {
            'frame': {'x': 24, 'y': 236, 'width': 128, 'height': 12}, 'bits': bits}} for bits in self.bits]}

    def image(self, selected, format):
        image = Image.new('RGB', (960, 584), 'white')
        draw = ImageDraw.Draw(image)
        for i, bit in enumerate(self.bits[selected]):
            draw.rectangle((48+i*32, 88, 79+i*32, 111), fill=(255,26,38) if bit else (26,51,255))
        path = self.root/('image.'+format.lower())
        image.save(path, format=format)
        return path

    def test_both_window_markers_survive_png_and_jpeg(self):
        for selected in [0, 1]:
            for format in ['PNG', 'JPEG']:
                result = artifacts.image_identity(self.image(selected, format), self.oracle)
                self.assertEqual(result['window'], ['A', 'B'][selected])

    def test_same_dimensions_do_not_hide_wrong_window(self):
        result = artifacts.image_identity(self.image(1, 'JPEG'), self.oracle)
        self.assertEqual((result['width'], result['height']), (960, 584))
        self.assertNotEqual(result['window'], 'A')

    def test_blank_and_corrupt_captures_cannot_claim_identity(self):
        path = self.root/'blank.png'; Image.new('RGB', (960,584), 'white').save(path)
        self.assertIsNone(artifacts.image_identity(path, self.oracle)['window'])
        path.write_bytes(b'not an image')
        with self.assertRaises(OSError): artifacts.image_identity(path, self.oracle)

    def test_export_binds_original_call_and_excludes_unrelated_records(self):
        call = {'type':'function_call','namespace':'mcp__cua_repl','name':'js',
                'arguments':json.dumps({'code':'await fixture.observe();'}),'call_id':'owned'}
        output = {'type':'function_call_output','call_id':'owned','output':[{'type':'input_text','text':'original'}]}
        rows = [{'type':'response_item','payload':p} for p in [call, {'call_id':'other','text':'unrelated'}, output]]
        path = self.root/'rollout.jsonl'; path.write_text(''.join(json.dumps(r)+'\n' for r in rows))
        result = artifacts.export_reference(path, 'owned', 'await fixture.observe();', self.root)
        self.assertEqual(result['content'][0]['text'], 'original')
        self.assertNotIn('unrelated', (self.root/'original-tool-records.jsonl').read_text())
        with self.assertRaisesRegex(ValueError, 'differs'):
            artifacts.export_reference(path, 'owned', 'await fixture.mutate();', self.root)


if __name__ == '__main__': unittest.main()
