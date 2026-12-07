"""Unit tests for Bedrock BossEvent cooldown + sweeping edge .mcpack generator (v2.6.0)."""
import io
import json
from pathlib import Path
import sys
import unittest
from zipfile import ZipFile

CODEGEN_DIR = Path(__file__).resolve().parent
if str(CODEGEN_DIR) not in sys.path:
    sys.path.insert(0, str(CODEGEN_DIR))

import gen_bedrock_cooldown_pack as gen


MOLANG_MAX_BYTES = 4096


def _iter_molang_strings(obj):
    if isinstance(obj, str):
        yield obj
    elif isinstance(obj, list):
        for item in obj:
            yield from _iter_molang_strings(item)
    elif isinstance(obj, dict):
        for value in obj.values():
            yield from _iter_molang_strings(value)


class BedrockBossCooldownPackV260Test(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not gen.CLIENT_JAR.exists():
            raise unittest.SkipTest(f"Missing pinned client JAR: {gen.CLIENT_JAR}")
        cls.archive = gen.archive_bytes(gen.CLIENT_JAR, boss=True)
        with ZipFile(io.BytesIO(cls.archive)) as zf:
            cls.names = zf.namelist()
            cls.entries = {name: zf.read(name) for name in cls.names}

    def test_deterministic_archive_bytes(self):
        second = gen.archive_bytes(gen.CLIENT_JAR, boss=True)
        self.assertEqual(self.archive, second)

    def test_manifest_uuids_version_description_and_subpacks(self):
        manifest = json.loads(self.entries["manifest.json"])
        self.assertEqual(manifest["format_version"], 2)
        header = manifest["header"]
        self.assertEqual(header["uuid"], "8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51")
        self.assertEqual(header["version"], [2, 6, 0])
        self.assertEqual(header["min_engine_version"], [1, 26, 65])
        self.assertEqual(
            header["description"],
            "Java-style attack cooldown HUD, first-person weapon drop/rise recovery "
            "animation, and sweeping edge slash effect for LivingWorld.",
        )
        self.assertEqual(len(manifest["modules"]), 1)
        module = manifest["modules"][0]
        self.assertEqual(module["type"], "resources")
        self.assertEqual(module["uuid"], "4a7e9b2c-1f3d-48b6-a5e0-7d9c2b1e8f64")
        self.assertEqual(module["version"], [2, 6, 0])

        subpacks = {sp["folder_name"]: sp for sp in manifest["subpacks"]}
        self.assertEqual(set(subpacks.keys()), {"crosshair", "hotbar"})
        self.assertEqual(subpacks["crosshair"]["memory_tier"], 1)
        self.assertEqual(subpacks["hotbar"]["memory_tier"], 0)
        self.assertIn("subpacks/crosshair/ui/hud_screen.json", self.entries)
        self.assertIn("subpacks/hotbar/ui/hud_screen.json", self.entries)

    def test_all_json_entries_are_valid_json(self):
        json_names = [n for n in self.names if n.endswith(".json")]
        self.assertGreater(len(json_names), 40)
        for name in json_names:
            with self.subTest(entry=name):
                parsed = json.loads(self.entries[name].decode("utf-8"))
                self.assertIsInstance(parsed, dict)

    def test_no_player_entity_override(self):
        self.assertNotIn("entity/player.entity.json", self.entries)
        for name in self.names:
            self.assertFalse(
                name.endswith("player.entity.json"),
                f"Unexpected player entity override: {name}",
            )

    def test_molang_expressions_strictly_below_4096_bytes(self):
        anim_files = [
            "animations/livingworld.attack_recovery.animation.json",
            "animations/livingworld.cooldown_tool.animation.json",
            "render_controllers/livingworld.cooldown_tool.render_controllers.json",
        ]
        max_len = 0
        for name in anim_files:
            self.assertIn(name, self.entries)
            data = json.loads(self.entries[name])
            for expr in _iter_molang_strings(data):
                byte_len = len(expr.encode("utf-8"))
                max_len = max(max_len, byte_len)
                self.assertLess(
                    byte_len,
                    MOLANG_MAX_BYTES,
                    f"Molang expression in {name} is {byte_len} bytes (>= {MOLANG_MAX_BYTES})",
                )
        self.assertGreater(max_len, 500)

    def test_attack_recovery_animation_distinguishes_sword_and_recovery_curve(self):
        data = json.loads(
            self.entries["animations/livingworld.attack_recovery.animation.json"]
        )
        anims = data["animations"]
        self.assertIn("animation.player.first_person.swap_item", anims)
        self.assertIn("animation.player.first_person.attack_rotation", anims)

        swap_y = anims["animation.player.first_person.swap_item"]["bones"]["rightarm"]["position"][1]
        self.assertIn("math.pow(t.charge, 3.0)", swap_y)
        self.assertIn("12.5 * v.lw_cd_dip * t.dip_ease", swap_y)
        self.assertIn("10.0 * t.vanilla_dip", swap_y)
        self.assertIn("v.lw_cd_sword", swap_y)
        self.assertIn("melee_spear_equipped", swap_y)
        self.assertIn("filled_map", swap_y)
        self.assertIn("!q.blocking", swap_y)

        # Off-hand map and shield remain guarded.
        left_y = anims["animation.player.first_person.swap_item"]["bones"]["leftarm"]["position"][1]
        self.assertIn("filled_map", left_y)
        self.assertIn("shield", left_y)

        # Sword sweep differs from vertical tool swing on rightitem.
        rightitem = anims["animation.player.first_person.attack_rotation"]["bones"]["rightitem"]
        for axis_expr in (*rightitem["position"], *rightitem["rotation"]):
            self.assertIn("t.is_sw ?", axis_expr)

    def test_all_36_attachables_and_supporting_assets_present(self):
        self.assertEqual(len(gen.COOLDOWN_TOOL_TEXTURES), 36)
        self.assertIn("models/entity/livingworld.cooldown_tool.geo.json", self.entries)
        self.assertIn("animations/livingworld.cooldown_tool.animation.json", self.entries)
        self.assertIn("render_controllers/livingworld.cooldown_tool.render_controllers.json", self.entries)

        attachables = [n for n in self.names if n.startswith("attachables/livingworld.") and n.endswith(".json")]
        self.assertEqual(len(attachables), 36)
        for tool_name, tex_name in gen.COOLDOWN_TOOL_TEXTURES.items():
            path = f"attachables/livingworld.{tool_name}.json"
            self.assertIn(path, self.entries)
            doc = json.loads(self.entries[path])
            self.assertEqual(doc["format_version"], "1.20.30")
            desc = doc["minecraft:attachable"]["description"]
            self.assertEqual(desc["identifier"], f"minecraft:{tool_name}")
            self.assertEqual(desc["textures"]["default"], f"textures/items/{tex_name}")
            self.assertEqual(desc["geometry"]["default"], "geometry.livingworld.cooldown_tool")
            self.assertEqual(desc["render_controllers"], ["controller.render.livingworld.cooldown_tool"])
            self.assertEqual(desc["animations"]["wield"], "animation.livingworld.cooldown_tool.wield")

    def test_sweep_particle_texture_32x256_all_8_frames_non_empty_alpha(self):
        raw_png = self.entries["textures/particle/livingworld_sweep.png"]
        self.assertEqual(gen.png_size(raw_png), (32, 256))
        w, h, rgba = gen._decode_png_rgba(raw_png)
        self.assertEqual((w, h), (32, 256))
        frame_bytes = 32 * 32 * 4
        for frame in range(8):
            chunk = rgba[frame * frame_bytes : (frame + 1) * frame_bytes]
            nonzero_alpha = [chunk[i + 3] for i in range(0, len(chunk), 4) if chunk[i + 3] > 0]
            self.assertGreater(len(nonzero_alpha), 0, f"Sweep frame {frame} has empty alpha")
            for i in range(0, len(chunk), 4):
                if chunk[i + 3] > 0:
                    self.assertGreaterEqual(chunk[i], 220)
                    self.assertGreaterEqual(chunk[i + 1], 220)
                    self.assertGreaterEqual(chunk[i + 2], 220)

    def test_sweep_particle_json_definition(self):
        doc = json.loads(self.entries["particles/livingworld.sweep_attack.particle.json"])
        self.assertEqual(doc["format_version"], "1.10.0")
        effect = doc["particle_effect"]
        desc = effect["description"]
        self.assertEqual(desc["identifier"], "livingworld:sweep_attack")
        brp = desc["basic_render_parameters"]
        self.assertEqual(brp["material"], "particles_alpha")
        self.assertEqual(brp["texture"], "textures/particle/livingworld_sweep")

        comps = effect["components"]
        self.assertEqual(comps["minecraft:emitter_rate_instant"]["num_particles"], 1)
        self.assertAlmostEqual(comps["minecraft:emitter_lifetime_once"]["active_time"], 0.35)
        self.assertAlmostEqual(comps["minecraft:particle_lifetime_expression"]["max_lifetime"], 0.32)
        bb = comps["minecraft:particle_appearance_billboard"]
        self.assertEqual(bb["size"], [1.35, 1.35])
        self.assertEqual(bb["facing_camera_mode"], "rotate_xyz")
        uv = bb["uv"]
        self.assertEqual(uv["texture_width"], 32)
        self.assertEqual(uv["texture_height"], 256)
        fb = uv["flipbook"]
        self.assertEqual(fb["base_UV"], [0, 0])
        self.assertEqual(fb["size_UV"], [32, 32])
        self.assertEqual(fb["step_UV"], [0, 32])
        self.assertEqual(fb["max_frame"], 8)
        self.assertTrue(fb["stretch_to_lifetime"])
        self.assertFalse(fb["loop"])
        self.assertIn("minecraft:particle_appearance_tinting", comps)
        self.assertNotIn("minecraft:particle_appearance_lighting", comps)

    def test_hud_lwcd_markers_preserved(self):
        for hud_path, expect_ready in (
            ("ui/hud_screen.json", True),
            ("subpacks/crosshair/ui/hud_screen.json", True),
            ("subpacks/hotbar/ui/hud_screen.json", False),
        ):
            text = self.entries[hud_path].decode("utf-8")
            for step in range(17):
                self.assertIn(f"LWCD:{step:02}", text, f"Missing LWCD:{step:02} in {hud_path}")
            if expect_ready:
                self.assertIn("LWCD:17", text, f"Missing LWCD:17 in {hud_path}")
            self.assertIn("((#bossName - 'LWCD:') = #bossName)", text)


if __name__ == "__main__":
    unittest.main()
