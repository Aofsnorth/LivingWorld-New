"""Unit tests for dynamic manifest version resolution in bedrock_cooldown_fixture."""
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from zipfile import ZipFile

_DIFFTEST_DIR = str(Path(__file__).resolve().parent)
if _DIFFTEST_DIR not in sys.path:
    sys.path.insert(0, _DIFFTEST_DIR)

import bedrock_cooldown_fixture as fixture


def _make_mcpack(manifest, member_name='manifest.json'):
    buf = io.BytesIO()
    with ZipFile(buf, 'w') as zf:
        zf.writestr(member_name, json.dumps(manifest))
    return buf.getvalue()


class ManifestVersionResolutionTest(unittest.TestCase):
    def test_read_manifest_version_from_bytes_list(self):
        for ver_list, expected in (
            ([2, 3, 0], '2.3.0'),
            ([2, 4, 4], '2.4.4'),
            ([2, 5, 0], '2.5.0'),
            ([2, 6, 0], '2.6.0'),
            ([1, 0, 5], '1.0.5'),
        ):
            archive = _make_mcpack({'format_version': 2, 'header': {'version': ver_list}})
            self.assertEqual(fixture.read_manifest_version(archive), expected)

    def test_read_manifest_version_from_string_and_nested_member(self):
        archive = _make_mcpack(
            {'format_version': 2, 'header': {'version': '2.6.1'}},
            member_name='pack_root/manifest.json',
        )
        self.assertEqual(fixture.read_manifest_version(archive), '2.6.1')

    def test_read_manifest_version_from_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            mcpack = root / 'test.mcpack'
            mcpack.write_bytes(_make_mcpack({'header': {'version': [2, 5, 0]}}))
            self.assertEqual(fixture.read_manifest_version(mcpack), '2.5.0')

            manifest_path = root / 'manifest.json'
            manifest_path.write_text(json.dumps({'header': {'version': [2, 4, 4]}}), encoding='utf-8')
            self.assertEqual(fixture.read_manifest_version(manifest_path), '2.4.4')

    def test_read_manifest_version_rejects_invalid_manifests(self):
        buf = io.BytesIO()
        with ZipFile(buf, 'w') as zf:
            zf.writestr('pack_icon.png', b'not-a-manifest')
        with self.assertRaises(ValueError):
            fixture.read_manifest_version(buf.getvalue())

        for bad in (
            {'header': {}},
            {'header': {'version': []}},
            {'header': {'version': [True, 0, 0]}},
            {'header': {'version': ''}},
            {'header': {'version': 250}},
        ):
            with self.assertRaises(ValueError):
                fixture.read_manifest_version(_make_mcpack(bad))

    def test_resolve_pack_version_precedence_and_generator_fallback(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # Empty search root falls back to gen_bedrock_cooldown_pack.py source of truth.
            gen_boss = fixture._read_generator_version('BOSS_PACK_VERSION')
            gen_legacy = fixture._read_generator_version('PACK_VERSION')
            self.assertEqual(fixture.resolve_pack_version(boss=True, search_roots=[root]), gen_boss)
            self.assertEqual(fixture.resolve_pack_version(boss=False, search_roots=[root]), gen_legacy)

            # Local pack in search root overrides generator fallback.
            local_pack = root / '.cache' / 'bedrock-cooldown-boss' / fixture.BOSS_PACK_NAME
            local_pack.parent.mkdir(parents=True, exist_ok=True)
            local_pack.write_bytes(_make_mcpack({'header': {'version': [2, 5, 0]}}))
            self.assertEqual(fixture.resolve_pack_version(boss=True, search_roots=[root]), '2.5.0')

            # Explicit archive bytes override local pack on disk.
            explicit_bytes = _make_mcpack({'header': {'version': [2, 9, 1]}})
            self.assertEqual(
                fixture.resolve_pack_version(explicit_bytes, boss=True, search_roots=[root]),
                '2.9.1',
            )

    def test_no_hardcoded_boss_pack_version_literal(self):
        source = Path(fixture.__file__).read_text(encoding='utf-8')
        self.assertNotIn("BOSS_PACK_VERSION = '2.3.0'", source)
        self.assertNotIn('BOSS_PACK_VERSION = "2.3.0"', source)
        self.assertRegex(fixture.BOSS_PACK_VERSION, r'^\d+\.\d+\.\d+$')


if __name__ == '__main__':
    unittest.main()
