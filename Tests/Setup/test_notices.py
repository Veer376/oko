"""THIRD_PARTY_NOTICES.md and Resources/Licenses name what the build really uses."""
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
TEXTS = ROOT / 'Resources/Licenses'
PAGE = (ROOT / 'THIRD_PARTY_NOTICES.md').read_text()


def pinned():
    """(name of the licence text, version or commit) for everything that the build fetches."""
    written = {'swift-markdown-ui': 'MarkdownUI', 'networkimage': 'NetworkImage', 'swiftmath': 'SwiftMath',
               'fluidaudio': 'FluidAudio', 'katex': 'KaTeX'}
    for path in ('Oko.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved', 'Workers/Speech/Package.resolved'):
        for pin in json.loads((ROOT / path).read_text())['pins']:
            name, state = pin['identity'], pin['state']
            yield written.get(name, name), state.get('version') or state['revision'][:8]
    libraries = (ROOT / 'Design/present/canvas/bundle.mjs').read_text()
    for name, version in re.findall(r'\$\{CDN\}([\w-]+)@([\d.]+)/', libraries):
        yield written.get(name, name), version
    driver = json.loads((ROOT / 'ComputerUse/sources.lock.json').read_text())['sources']['native_driver']
    yield 'cua-driver', driver['version']
    yield 'cua-driver', driver['commit']


class NoticesTests(unittest.TestCase):
    def test_page_and_texts_name_every_pinned_version(self):
        for name, version in dict.fromkeys(pinned()):
            with self.subTest(name, version=version):
                text = TEXTS / f'{name}.txt'
                self.assertTrue(text.is_file(), 'run node scripts/collect-licenses.mjs')
                self.assertIn(version, ''.join(text.read_text().splitlines()[:2]))
                rows = [line for line in PAGE.splitlines() if f'({text.relative_to(ROOT)})' in line]
                self.assertTrue(any(version in row for row in rows), rows)

    def test_page_links_every_text_and_nothing_that_is_gone(self):
        links = {link.split('#')[0] for link in re.findall(r'\]\((?!https?:|#)([^)]+)\)', PAGE)}
        self.assertEqual([], [link for link in sorted(links) if not (ROOT / link).exists()])
        self.assertEqual({f'Resources/Licenses/{text.name}' for text in TEXTS.iterdir()},
                         {link for link in links if link.startswith('Resources/Licenses/')})


if __name__ == '__main__':
    unittest.main()
