"""Reproduce the quarantined v1.0.5 HUD experiment (not installable).

Only the generator is tracked. The client JAR and the resulting pack contain
Mojang assets and must stay local.
"""

import argparse
import hashlib
import io
import json
from pathlib import Path
import struct
import time
from urllib.error import HTTPError, URLError
from urllib.request import urlopen
from zipfile import ZIP_STORED, ZipFile, ZipInfo
import zlib


ROOT = Path(__file__).resolve().parents[2]
CLIENT_JAR = ROOT / ".cache/mc-26.3/client-hud-reference.jar"
CLIENT_SHA1 = "e877b6a07acd633fb3bb475002175cec036e7b87"
CLIENT_URL = f"https://piston-data.mojang.com/v1/objects/{CLIENT_SHA1}/client.jar"
PACK_NAME = "livingworld_bedrock_cooldown.mcpack"
OUTPUT = ROOT / ".cache/bedrock-cooldown-v2" / PACK_NAME
PACK_UUID = "7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47"
MODULE_UUID = "3e9a1c5d-64b8-4f20-9a7e-8c1d4b6f2a93"
PACK_VERSION = [1, 0, 5]
BOSS_PACK_NAME = "livingworld_bedrock_boss_cooldown.mcpack"
BOSS_OUTPUT = ROOT / ".cache/bedrock-cooldown-boss" / BOSS_PACK_NAME
BOSS_PACK_UUID = "8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51"
BOSS_MODULE_UUID = "4a7e9b2c-1f3d-48b6-a5e0-7d9c2b1e8f64"
BOSS_PACK_VERSION = [2, 6, 0]
JAVA_SPRITES = "assets/minecraft/textures/gui/sprites/hud/crosshair_attack_indicator_"
JAVA_HOTBAR_SPRITES = "assets/minecraft/textures/gui/sprites/hud/hotbar_attack_indicator_"
JAVA_SWEEP_PARTICLES = "assets/minecraft/textures/particle/sweep_"
TEXTURE_ROOT = "textures/ui/livingworld_cooldown"
SWEEP_FRAME_SIZE = 32
SWEEP_FRAME_COUNT = 8
SWEEP_TEXTURE_PATH = "textures/particle/livingworld_sweep.png"
SWEEP_PARTICLE_PATH = "particles/livingworld.sweep_attack.particle.json"
SWEEP_PARTICLE_ID = "livingworld:sweep_attack"
WIDTH = 16
BAR_HEIGHT = 4
HOTBAR_SIZE = 18
TOP_OFFSET = 9
READY = WIDTH + 1
CLEAR = "LWCD:off"
TOOL_TIERS = (
    ("wooden", "wood"),
    ("stone", "stone"),
    ("copper", "copper"),
    ("iron", "iron"),
    ("golden", "gold"),
    ("diamond", "diamond"),
    ("netherite", "netherite"),
)
COOLDOWN_TOOL_TEXTURES = {
    **{
        f"{item_tier}_{kind}": f"{tex_tier}_{kind}"
        for kind in ("axe", "sword", "pickaxe", "shovel", "hoe")
        for item_tier, tex_tier in TOOL_TIERS
    },
    "mace": "mace",
}


def marker(step):
    return f"LWCD:{step:02}"


def matches(step):
    return f"(#tip_text = '{marker(step)}')"


def visibility(condition):
    return [
        {"binding_name": "#tip_text", "binding_condition": "always"},
        {
            "binding_type": "view",
            "source_property_name": condition,
            "target_property_name": "#visible",
            "binding_condition": "always",
        },
    ]


def manifest():
    return {
        "format_version": 2,
        "header": {
            "name": "LivingWorld Bedrock - Java Attack Indicator",
            "description": "Java 26.3 crosshair cooldown overlay for LivingWorld.",
            "uuid": PACK_UUID,
            "version": PACK_VERSION,
            "min_engine_version": [1, 26, 65],
        },
        "modules": [
            {"type": "resources", "uuid": MODULE_UUID, "version": PACK_VERSION}
        ],
    }


def sprite(texture, width, height, condition, layer):
    # Center the entire 16-wide Java indicator; partial progress is cropped
    # from its left edge, so its left coordinate never moves.
    return {
        "type": "image",
        "texture": f"{TEXTURE_ROOT}/{texture}",
        "size": [width, height],
        "anchor_from": "top_left",
        "anchor_to": "center",
        "offset": [-WIDTH // 2, TOP_OFFSET],
        "layer": layer,
        "bilinear": False,
        "keep_ratio": False,
        "visible": False,
        "bindings": visibility(condition),
    }


def hud():
    recharging = "(" + " or ".join(matches(i) for i in range(WIDTH + 1)) + ")"
    is_marker = f"({recharging} or {matches(READY)} or (#tip_text = '{CLEAR}'))"
    controls = [
        {"lw_background": sprite("background", WIDTH, BAR_HEIGHT, recharging, 30)}
    ]
    for step in range(1, WIDTH + 1):
        progress = sprite("progress", step, BAR_HEIGHT, matches(step), 31)
        progress.update(uv=[0, 0], uv_size=[step, BAR_HEIGHT], base_size=[WIDTH, BAR_HEIGHT])
        controls.append({f"lw_progress_{step:02}": progress})
    controls.append({"lw_ready": sprite("full", WIDTH, WIDTH, matches(READY), 31)})
    return {
        "namespace": "hud",
        # Reuse exactly one vanilla tip factory. Its binding is scoped to the
        # generated control. Normal tips retain the original inherited control.
        # SetTitle, controller hints, fonts and the hotbar are not overridden.
        "root_panel/hud_tip_text_factory": {
            "control_name": "@hud.lw_cooldown_tip_dispatch",
        },
        "lw_cooldown_tip_dispatch": {
            "type": "panel",
            "size": ["100%", "100%"],
            "anchor_from": "center",
            "anchor_to": "center",
            "controls": [
                {"lw_normal_tip@hud.hud_tip_text": {
                    "visible": False,
                    "bindings": visibility(f"(not {is_marker})"),
                }},
                *controls,
            ],
        },
    }


def boss_matches(step):
    return f"(#bossName = '{marker(step)}')"


def boss_visibility(condition):
    return [
        {
            "binding_name": "#bossName",
            "binding_type": "collection",
            "binding_collection_name": "boss_bars",
            "binding_condition": "always",
        },
        {
            "binding_name": "#bar_visible",
            "binding_type": "collection",
            "binding_collection_name": "boss_bars",
            "binding_condition": "always",
        },
        {
            "binding_type": "view",
            "source_property_name": f"(#bar_visible and {condition})",
            "target_property_name": "#visible",
            "binding_condition": "always",
        },
    ]


def boss_manifest():
    return {
        "format_version": 2,
        "header": {
            "name": "LivingWorld Bedrock - Java Attack Indicator (BossEvent)",
            "description": "Java-style attack cooldown HUD, first-person weapon drop/rise recovery animation, and sweeping edge slash effect for LivingWorld.",
            "uuid": BOSS_PACK_UUID,
            "version": BOSS_PACK_VERSION,
            "min_engine_version": [1, 26, 65],
        },
        "modules": [
            {"type": "resources", "uuid": BOSS_MODULE_UUID, "version": BOSS_PACK_VERSION}
        ],
        "subpacks": [
            {"folder_name": "hotbar", "name": "Hotbar (18x18)", "memory_tier": 0},
            {"folder_name": "crosshair", "name": "Crosshair (Java Default)", "memory_tier": 1},
        ],
    }


def boss_sprite(texture, width, height, condition, layer, offset=None, anchor="top_middle"):
    return {
        "type": "image",
        "texture": f"{TEXTURE_ROOT}/{texture}",
        "size": [width, height],
        "anchor_from": anchor,
        "anchor_to": anchor,
        "offset": offset if offset is not None else [0, 0],
        "layer": layer,
        "bilinear": False,
        "keep_ratio": False,
        "visible": False,
        "bindings": boss_visibility(condition),
    }


def boss_hud(hotbar=False):
    recharging = "(" + " or ".join(boss_matches(i) for i in range(WIDTH + 1)) + ")"
    controls = []
    if hotbar:
        # Java 26.3 Hud.extractItemHotbar: 18x18 right of hotbar (guiWidth/2 + 91 + 6, guiHeight - 20)
        controls.append(
            {"lw_background": boss_sprite("hotbar_background", HOTBAR_SIZE, HOTBAR_SIZE, recharging, 30, anchor="top_left")}
        )
        for step in range(1, WIDTH + 1):
            progress = boss_sprite(
                f"hotbar_progress_{step:02}", HOTBAR_SIZE, HOTBAR_SIZE, boss_matches(step), 31, anchor="top_left"
            )
            controls.append({f"lw_progress_{step:02}": progress})
        grid_anchor_from = "bottom_middle"
        grid_anchor_to = "bottom_middle"
        grid_size = [HOTBAR_SIZE, HOTBAR_SIZE]
        grid_offset = [106, -2]
    else:
        controls.append(
            {"lw_background": boss_sprite("background", WIDTH, BAR_HEIGHT, recharging, 30)}
        )
        for step in range(1, WIDTH + 1):
            progress = boss_sprite(f"progress_{step:02}", WIDTH, BAR_HEIGHT, boss_matches(step), 31)
            controls.append({f"lw_progress_{step:02}": progress})
        controls.append({"lw_ready": boss_sprite("full", WIDTH, WIDTH, boss_matches(READY), 31)})
        # Java Hud.extractCrosshair draws the indicator at (center_x - 8, center_y + 9).
        grid_anchor_from = "center"
        grid_anchor_to = "top_middle"
        grid_size = [WIDTH, WIDTH]
        grid_offset = [0, TOP_OFFSET]
    is_normal_boss = "((#bossName - 'LWCD:') = #bossName)"
    return {
        "namespace": "hud",
        # Disable low-frequency HUD throttling so 20 Hz cooldown steps redraw at full framerate.
        "hud_screen": {
            "low_frequency_rendering": False,
        },
        # Wrap vanilla boss_health_panel so LWCD:* BossEvent entries collapse to 0 height
        # while normal boss bars remain unaffected.
        "boss_health_panel": {
            "type": "panel",
            "size": [182, "100%c"],
            "anchor_from": "top_middle",
            "anchor_to": "top_middle",
            "controls": [
                {
                    "lw_vanilla_boss_bar": {
                        "type": "panel",
                        "size": [182, 20],
                        "anchor_from": "top_middle",
                        "anchor_to": "top_middle",
                        "controls": [
                            {"boss_name@hud.boss_name_panel": {"offset": [0, 0]}},
                            {
                                "progress_bar_for_collections@common.progress_bar_for_collections": {
                                    "$progress_bar_collection": "boss_bars",
                                    "offset": [0, 10],
                                }
                            },
                        ],
                        "bindings": boss_visibility(is_normal_boss),
                    }
                },
            ],
        },
        "root_panel": {
            "modifications": [
                {
                    "array_name": "controls",
                    "operation": "insert_back",
                    "value": [{"lw_cooldown_boss_grid@hud.lw_cooldown_boss_grid": {}}],
                }
            ]
        },
        "lw_cooldown_boss_grid": {
            "type": "grid",
            "collection_name": "boss_bars",
            "grid_dimension_binding": "#boss_grid_dimension",
            "grid_item_template": "hud.lw_cooldown_boss_item",
            "grid_fill_direction": "vertical",
            "size": grid_size,
            "clips_children": False,
            "anchor_from": grid_anchor_from,
            "anchor_to": grid_anchor_to,
            "offset": grid_offset,
            "layer": 30,
            "bindings": [
                {
                    "binding_name": "#boss_grid_dimension",
                    "binding_condition": "always",
                },
                {
                    "binding_name": "(not #on_new_death_screen)",
                    "binding_name_override": "#visible",
                    "binding_condition": "always",
                },
            ],
        },
        "lw_cooldown_boss_item": {
            "type": "panel",
            "size": grid_size,
            "clips_children": False,
            "anchor_from": "top_left",
            "anchor_to": "top_left",
            "controls": controls,
        },
    }


def client_digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha1").hexdigest()


def get_client(path, download, max_attempts=3, base_backoff_sec=2.0):
    if not path.exists() and download:
        path.parent.mkdir(parents=True, exist_ok=True)
        temporary = path.with_suffix(".download")
        last_exc = None
        for attempt in range(1, max_attempts + 1):
            try:
                with urlopen(CLIENT_URL, timeout=60) as source, temporary.open("wb") as target:
                    while chunk := source.read(1024 * 1024):
                        target.write(chunk)
                last_exc = None
                break
            except (URLError, HTTPError, TimeoutError, OSError) as exc:
                last_exc = exc
                if temporary.exists():
                    temporary.unlink()
                if attempt < max_attempts:
                    time.sleep(base_backoff_sec * (2 ** (attempt - 1)))
        if last_exc is not None:
            raise RuntimeError(
                f"Failed to download {CLIENT_URL} after {max_attempts} attempts: {last_exc}"
            ) from last_exc
        if client_digest(temporary) != CLIENT_SHA1:
            temporary.unlink()
            raise ValueError("Official client SHA-1 mismatch")
        temporary.replace(path)
    if client_digest(path) != CLIENT_SHA1:
        raise ValueError("Expected the official Java 26.3 client JAR")


def png_size(data):
    if data[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR":
        raise ValueError("Invalid PNG header")
    return struct.unpack(">II", data[16:24])


def _png_chunk(tag, payload):
    return (
        struct.pack(">I", len(payload))
        + tag
        + payload
        + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)
    )


def _encode_png_rgba(w, h, rgba):
    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw.extend(rgba[y * stride : (y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + _png_chunk(b"IEND", b"")
    )


def _paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def _decode_png_rgba(data):
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("Invalid PNG signature")
    pos = 8
    w = h = bit_depth = color_type = 0
    plte = b""
    trns = b""
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack_from(">I", data, pos)[0]
        tag = data[pos + 4 : pos + 8]
        payload = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if tag == b"IHDR":
            w, h, bit_depth, color_type, comp, filt, interlace = struct.unpack(">IIBBBBB", payload)
            if bit_depth != 8 or comp != 0 or filt != 0 or interlace != 0:
                raise ValueError(f"Unsupported PNG format: bd={bit_depth} ct={color_type} il={interlace}")
        elif tag == b"PLTE":
            plte = payload
        elif tag == b"tRNS":
            trns = payload
        elif tag == b"IDAT":
            idat.extend(payload)
        elif tag == b"IEND":
            break
    bpp = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color_type]
    raw = zlib.decompress(bytes(idat))
    stride = w * bpp
    recon = bytearray(h * stride)
    src = 0
    for y in range(h):
        ftype = raw[src]
        src += 1
        row_off = y * stride
        for x in range(stride):
            v = raw[src + x]
            a = recon[row_off + x - bpp] if x >= bpp else 0
            b = recon[row_off - stride + x] if y > 0 else 0
            c = recon[row_off - stride + x - bpp] if (y > 0 and x >= bpp) else 0
            if ftype == 1:
                v = (v + a) & 0xFF
            elif ftype == 2:
                v = (v + b) & 0xFF
            elif ftype == 3:
                v = (v + ((a + b) >> 1)) & 0xFF
            elif ftype == 4:
                v = (v + _paeth(a, b, c)) & 0xFF
            elif ftype != 0:
                raise ValueError(f"Unsupported PNG filter: {ftype}")
            recon[row_off + x] = v
        src += stride
    if color_type == 6:
        return w, h, bytes(recon)
    out = bytearray(w * h * 4)
    for i in range(w * h):
        if color_type == 4:
            g, a = recon[i * 2], recon[i * 2 + 1]
            out[i * 4 : i * 4 + 4] = bytes((g, g, g, a))
        elif color_type == 3:
            idx = recon[i]
            r, g, b = plte[idx * 3 : idx * 3 + 3]
            a = trns[idx] if idx < len(trns) else 255
            out[i * 4 : i * 4 + 4] = bytes((r, g, b, a))
        elif color_type == 2:
            r, g, b = recon[i * 3 : i * 3 + 3]
            out[i * 4 : i * 4 + 4] = bytes((r, g, b, 255))
        elif color_type == 0:
            g = recon[i]
            out[i * 4 : i * 4 + 4] = bytes((g, g, g, 255))
    return w, h, bytes(out)


def _crop_horizontal_rgba(w, h, rgba, keep_cols):
    out = bytearray(w * h * 4)
    for y in range(h):
        row = y * w * 4
        out[row : row + keep_cols * 4] = rgba[row : row + keep_cols * 4]
    return _encode_png_rgba(w, h, bytes(out))


def _crop_bottom_up_rgba(w, h, rgba, keep_rows):
    out = bytearray(w * h * 4)
    start_y = max(0, h - keep_rows)
    for y in range(start_y, h):
        row = y * w * 4
        out[row : row + w * 4] = rgba[row : row + w * 4]
    return _encode_png_rgba(w, h, bytes(out))


def pack_icon_png():
    # Deterministic 64x64 RGBA pack_icon.png (16x16 pixel-art crosshair + sword + cooldown bar scaled 4x).
    art = [
        "................",
        ".##############.",
        ".#............#.",
        ".#....+.......#.",
        ".#...+++....**#.",
        ".#....+....***#.",
        ".#........***=#.",
        ".#.......***==#.",
        ".#......***=..#.",
        ".#..gg.***=...#.",
        ".#...ggg=.....#.",
        ".#..h.gg......#.",
        ".#............#.",
        ".#.bbbbbbbbbb.#.",
        ".#............#.",
        ".##############.",
    ]
    palette = {
        ".": (26, 31, 46, 255),
        "#": (58, 71, 102, 255),
        "+": (235, 242, 255, 255),
        "*": (92, 225, 230, 255),
        "=": (46, 158, 178, 255),
        "g": (212, 168, 83, 255),
        "h": (140, 92, 52, 255),
        "b": (88, 232, 164, 255),
    }
    scale = 4
    w = 16 * scale
    h = 16 * scale
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        row = art[y // scale]
        for x in range(w):
            ch = row[x // scale]
            if ch == "b" and x >= 11 * scale:
                raw.extend((48, 56, 74, 255))
            else:
                raw.extend(palette[ch])
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + _png_chunk(b"IEND", b"")
    )


def _gray(rgb):
    red, green, blue = rgb
    return round(0.2126 * red + 0.7152 * green + 0.0722 * blue)


def _style_java_crosshair_rgba(rgba, is_background=False):
    """Use a translucent gray fill with subtle shading against the charcoal silhouette."""
    out = bytearray(len(rgba))
    for i in range(0, len(rgba), 4):
        if not rgba[i + 3]:
            continue
        if is_background:
            out[i : i + 4] = bytes((42, 42, 42, 165))
            continue
        r, g, b = rgba[i], rgba[i + 1], rgba[i + 2]
        luma = _gray((r, g, b))
        if luma == 0:
            continue
        shade = round(99 + luma * 0.20)
        out[i : i + 4] = bytes((shade, shade, shade, 204))
    return bytes(out)


def attack_recovery_animations():
    # Override animation.player.first_person.swap_item, which vanilla 1.21.130+/1.26.66
    # maps in player.entity.json and runs every first-person frame while not blocking
    # (unlike first_person_breathing_bob, which 1.21.130 removed from player.entity.json).
    tiers = ("wooden", "stone", "copper", "iron", "golden", "diamond", "netherite")
    # Java 26.3 base attack cooldown periods in ticks, matching gameplay/combat/weapons.goose.
    # Spears are intentionally omitted: Java 26.3 piercing attacks use resetOnlyAttackStrengthTicker()
    # and Bedrock 1.26.66 plays its dedicated first_person_melee_spear_attack animation.
    sword_items = tuple(f"{tier}_sword" for tier in tiers)
    periods = (
        (25, ("wooden_axe", "stone_axe", "copper_axe")),
        (20 / 0.9, ("iron_axe",)),
        (20, ("golden_axe", "diamond_axe", "netherite_axe", "wooden_hoe", "golden_hoe")),
        (20, tuple(f"{tier}_shovel" for tier in tiers)),
        (12.5, sword_items),
        (20 / 1.2, tuple(f"{tier}_pickaxe" for tier in tiers)),
        (10, ("stone_hoe", "copper_hoe")),
        (20 / 3, ("iron_hoe",)),
        (5, ("diamond_hoe", "netherite_hoe")),
        (20 / 1.1, ("trident",)),
        (20 / 0.6, ("mace",)),
    )
    motion = ["t.item_name = q.get_equipped_item_name;", "t.period = 0.0;"]
    for ticks, items in periods:
        # Match vanilla 1.21.130+/1.26.66 player_firstperson / player.animation_controllers
        # item checks directly and stay well below the 4 KB Molang expression budget.
        cond = " || ".join(f"t.item_name == '{name}'" for name in items)
        if items is sword_items:
            motion.append(f"t.is_sword = ({cond});")
            motion.append(f"t.period = t.is_sword ? {ticks / 20:.7f} : t.period;")
            motion.append("v.lw_cd_sword = t.is_sword ? 1.0 : 0.0;")
        else:
            motion.append(f"t.period = ({cond}) ? {ticks / 20:.7f} : t.period;")
    motion.extend((
        "t.now = q.life_time;",
        "t.dt = math.clamp(t.now - (v.lw_cd_time ?? t.now), 0.0, 0.1);",
        "v.lw_cd_time = t.now;",
        "t.swing = (variable.attack_time ?? 0.0);",
        "t.last_swing = (v.lw_cd_swing ?? 0.0);",
        "v.lw_cd_swing = t.swing;",
        "t.arm_h = (variable.player_arm_height ?? 1.0);",
        "t.inited = (v.lw_cd_init ?? 0.0);",
        "t.last_arm_h = t.inited ? (v.lw_cd_arm_h ?? t.arm_h) : t.arm_h;",
        "v.lw_cd_arm_h = t.arm_h;",
        "v.lw_cd_init = 1.0;",
        "t.using_map = q.get_equipped_item_name('off_hand') == 'filled_map';",
        "t.using_item = (variable.item_use_normalized ?? 0.0) > 0.0;",
        "t.enabled = t.period > 0.0 && !t.using_item && !q.blocking && !t.using_map && !(variable.is_using_vr ?? 0.0) && !(variable.melee_spear_equipped ?? 0.0);",
        "t.same_tool = t.period == (v.lw_cd_period ?? 0.0);",
        "v.lw_cd_period = t.period;",
        "t.attack_restart = t.swing > 0.0 && (t.last_swing <= 0.0 || t.swing + 0.001 < t.last_swing);",
        "t.swap_restart = t.arm_h + 0.001 < t.last_arm_h || (!t.same_tool && t.inited);",
        "t.restart = t.enabled && (t.attack_restart || t.swap_restart);",
        "t.keep = t.enabled && (v.lw_cd_active ?? 0.0) && t.same_tool;",
        "v.lw_cd_active = t.restart || t.keep;",
        "v.lw_cd_elapsed = t.restart ? 0.0 : (v.lw_cd_active ? ((v.lw_cd_elapsed ?? 0.0) + t.dt) : 99.0);",
        "t.charge = math.clamp((v.lw_cd_elapsed + 0.05) / math.max(0.05, t.period), 0.0, 1.0);",
        "t.target_h = math.pow(t.charge, 3.0);",
        "t.cur_h = t.keep ? (v.lw_cd_height ?? 1.0) : 1.0;",
        "t.cur_h = (t.enabled && t.swap_restart) ? math.min(t.cur_h, t.arm_h) : t.cur_h;",
        "t.down_step = 11.0 * t.dt;",
        "t.up_step = 8.0 * t.dt;",
        "v.lw_cd_height = v.lw_cd_active ? math.clamp(t.cur_h + math.clamp(t.target_h - t.cur_h, -t.down_step, t.up_step), 0.0, 1.0) : 1.0;",
        "v.lw_cd_dip = v.lw_cd_active ? (1.0 - v.lw_cd_height) : 0.0;",
        "v.lw_cd_active = v.lw_cd_active && (t.charge < 1.0 || v.lw_cd_height < 0.999);",
        "t.dip_ease = math.clamp(((v.lw_cd_elapsed ?? 0.0) - 0.05) / 0.10, 0.0, 1.0);",
        "t.vanilla_dip = math.clamp(1.0 - t.arm_h, 0.0, 1.0);",
        "return -math.max(12.5 * v.lw_cd_dip * t.dip_ease, 10.0 * t.vanilla_dip);",
    ))
    arm_init = (
        "t.is_t = (v.lw_cd_period ?? 0.0) > 0.0 && q.get_equipped_item_name != 'trident'; "
        "t.a = math.clamp((variable.attack_time ?? 0.0), 0.0, 1.0); "
        "t.rf = (variable.first_person_item_rotation_factor ?? 1.0); "
    )
    item_init = (
        "t.is_t = (v.lw_cd_period ?? 0.0) > 0.0 && q.get_equipped_item_name != 'trident'; "
        "t.is_sw = (v.lw_cd_sword ?? 0.0) > 0.5; "
        "t.a = math.clamp((variable.attack_time ?? 0.0), 0.0, 1.0); "
        "t.g = math.sin(math.sqrt(t.a) * 180.0); "
        "t.f = math.sin(t.a * t.a * 180.0); "
        "t.s = math.sin(math.sqrt(t.a) * 360.0); "
        "t.h = math.sin(t.a * 180.0); "
    )
    return {
        "format_version": "1.8.0",
        "animations": {
            # For cooldown tool attachables, suppress bare-fist rightarm punch and apply
            # a fixed, snappy 180/360-degree version of Mojang's rightitem swing:
            # swords execute a crisp horizontal right-to-left inward sweep low across the
            # screen (matching Java Sweeping Edge), while axes/pickaxes/shovels/hoes/mace
            # keep Java's snappy vertical chop.
            "animation.player.first_person.attack_rotation": {
                "loop": True,
                "bones": {
                    "rightarm": {
                        "position": [
                            arm_init + "return t.is_t ? 0.0 : (math.clamp(-15.5 * math.sin(t.rf * t.a * 112.0), -7.0, 999.0) * math.sin(t.rf * t.a * 112.0));",
                            arm_init + "t.sa = (variable.short_arm_offset_right ?? 0.0); return t.is_t ? 0.0 : (math.sin(t.rf * (1.0 - t.a) * (1.0 - t.a) * 200.0) * 7.5 - t.rf * t.a * 15.0 + t.sa);",
                            arm_init + "return t.is_t ? 0.0 : (math.sin(t.rf * t.a * 120.0) * 1.75);",
                        ],
                        "rotation": [
                            arm_init + "return t.is_t ? 0.0 : (math.sin(t.rf * (1.0 - t.a) * (1.0 - t.a) * 280.0) * -60.0);",
                            arm_init + "return t.is_t ? 0.0 : (math.sin(t.rf * (1.0 - t.a) * (1.0 - t.a) * 280.0) * 40.0);",
                            arm_init + "return t.is_t ? 0.0 : (math.sin(t.rf * (1.0 - t.a) * (1.0 - t.a) * 280.0) * 20.0);",
                        ],
                    },
                    "rightitem": {
                        "position": [
                            item_init + "return !t.is_t ? 0.0 : (t.is_sw ? (1.22 * t.g + 0.90 * t.s - 2.82 * t.h) : (1.91 * t.g + 2.05 * t.s - 2.26 * t.h));",
                            item_init + "return !t.is_t ? 0.0 : (t.is_sw ? (-1.99 * t.g - 0.84 * t.s - 2.81 * t.h) : (-2.41 * t.g - 1.93 * t.s - 2.25 * t.h));",
                            item_init + "return !t.is_t ? 0.0 : (t.is_sw ? (-8.77 * t.g + 0.67 * t.s + 0.25 * t.h) : (-5.61 * t.g + 1.53 * t.s + 0.20 * t.h));",
                        ],
                        "rotation": [
                            item_init + "return !t.is_t ? 0.0 : (t.is_sw ? (35.1 * t.g) : (51.0 * t.g));",
                            item_init + "return !t.is_t ? 0.0 : (t.is_sw ? (66.9 * t.g - 16.0 * t.f) : (23.0 * t.g - 14.0 * t.f));",
                            item_init + "return !t.is_t ? 0.0 : (t.is_sw ? (-23.2 * t.g) : (-52.0 * t.g));",
                        ],
                    },
                },
            },
            "animation.player.first_person.swap_item": {
                "loop": True,
                "bones": {
                    "leftarm": {
                        "position": [
                            0.0,
                            "(query.get_equipped_item_name('off_hand') == 'filled_map' || query.get_equipped_item_name('off_hand') == 'shield') ? 0.0 : -10.0 * (1.0 - context.player_offhand_arm_height)",
                            0.0,
                        ]
                    },
                    # Apply both vanilla swap dip and Java attack-cooldown recovery
                    # on rightarm's vertical axis.
                    "rightarm": {
                        "position": [0.0, " ".join(motion), 0.0],
                    },
                },
            },
        },
    }


def axe_attachment_files():
    """Bind vanilla cooldown tool textures using Java 26.3 handheld.json display transforms."""
    geometry_name = "geometry.livingworld.cooldown_tool"
    controller_name = "controller.render.livingworld.cooldown_tool"
    wield_animation = "animation.livingworld.cooldown_tool.wield"
    files = {
        "models/entity/livingworld.cooldown_tool.geo.json": {
            "format_version": "1.16.0",
            "minecraft:geometry": [{
                "description": {
                    "identifier": geometry_name,
                    "texture_width": 16,
                    "texture_height": 16,
                    "visible_bounds_width": 4,
                    "visible_bounds_height": 4.5,
                    "visible_bounds_offset": [0, 0.75, 0],
                },
                "bones": [
                    {
                        "name": "lw_tool",
                        "binding": "q.item_slot_to_bone_name(c.item_slot)",
                        "pivot": [0, 8, 0],
                    },
                    {
                        "name": "lw_tool_x",
                        "parent": "lw_tool",
                        "pivot": [0, 8, 0],
                    },
                    {
                        "name": "lw_tool_y",
                        "parent": "lw_tool_x",
                        "pivot": [0, 8, 0],
                    },
                    {
                        "name": "lw_tool_z",
                        "parent": "lw_tool_y",
                        "pivot": [0, 8, 0],
                        "texture_meshes": [{
                            "texture": "default",
                            "position": [0, 8, 0],
                            "rotation": [90, 0, -180],
                            "local_pivot": [8, 0.5, 8],
                            "use_pixel_depth": True,
                        }],
                    },
                ],
            }],
        },
        # Exact Java 26.3 FirstPersonHandsAndItemsRenderer (swingArm + applyItemArmAttackTransform)
        # fitted as ZYX Euler angles on lw_tool_x inside the proven 4-bone chain:
        #   swingArm:  translate(+4.27*g, +2.13*sin(sqrt(a)*360), +2.13*sin(a*180)) in lw_tool space
        #   attack:    R_y(+45 - 20*f) * R_z(+20*g) * R_x(+80*g) * R_y(-45)
        #              ~= ZYX Euler [62*g + 12*f, 36*g - 25*f, -28.5*g - 4*f]
        "animations/livingworld.cooldown_tool.animation.json": {
            "format_version": "1.10.0",
            "animations": {
                wield_animation: {
                    "loop": True,
                    "bones": {
                        "lw_tool": {
                            "rotation": [
                                90.0,
                                "c.is_first_person ? 60.0 : 0.0",
                                "c.is_first_person ? -40.0 : 0.0",
                            ],
                            "position": [
                                "c.is_first_person ? 4.0 : 0.0",
                                "c.is_first_person ? 10.0 : 13.0",
                                "c.is_first_person ? 4.0 : -3.0",
                            ],
                            "scale": [
                                "c.is_first_person ? 1.5 : 1.0",
                                "c.is_first_person ? 1.5 : 1.0",
                                "c.is_first_person ? 1.5 : 1.0",
                            ],
                        },
                        "lw_tool_x": {
                            "position": [
                                "c.is_first_person ? -3.4 : 0.0",
                                "c.is_first_person ? 0.4 : 4.0",
                                "c.is_first_person ? -1.6 : 0.5",
                            ],
                            "scale": [
                                "c.is_first_person ? 1.15 : 0.85",
                                "c.is_first_person ? 1.15 : 0.85",
                                "c.is_first_person ? 1.15 : 0.85",
                            ],
                        },
                        "lw_tool_y": {
                            "rotation": [
                                0.0,
                                "c.is_first_person ? 76.0 : 90.0",
                                0.0,
                            ],
                        },
                        "lw_tool_z": {
                            "rotation": [
                                0.0,
                                0.0,
                                "c.is_first_person ? 26.0 : 55.0",
                            ],
                        },
                    },
                },
            },
        },
        "render_controllers/livingworld.cooldown_tool.render_controllers.json": {
            "format_version": "1.8.0",
            "render_controllers": {
                controller_name: {
                    "geometry": "Geometry.default",
                    "materials": [{"*": "v.is_enchanted ? Material.enchanted : Material.default"}],
                    "textures": ["Texture.default", "Texture.enchanted"],
                }
            },
        },
    }
    for name, texture in COOLDOWN_TOOL_TEXTURES.items():
        item = f"minecraft:{name}"
        files[f"attachables/livingworld.{name}.json"] = {
            "format_version": "1.20.30",
            "minecraft:attachable": {"description": {
                "identifier": item,
                "item": {item: "q.is_owner_identifier_any('minecraft:player')"},
                "geometry": {"default": geometry_name},
                "materials": {"default": "entity_alphatest", "enchanted": "entity_alphatest_glint"},
                "textures": {
                    "default": f"textures/items/{texture}",
                    "enchanted": "textures/misc/enchanted_item_glint",
                },
                "animations": {"wield": wield_animation},
                "scripts": {"animate": ["wield"]},
                "render_controllers": [controller_name],
            }},
        }
    return {name: json.dumps(data, separators=(",", ":")).encode() for name, data in files.items()}


def sweep_attack_particle():
    """Bedrock 1.10.0 flipbook particle matching Java AttackSweepParticle (8 frames, 32x256)."""
    return {
        "format_version": "1.10.0",
        "particle_effect": {
            "description": {
                "identifier": SWEEP_PARTICLE_ID,
                "basic_render_parameters": {
                    "material": "particles_alpha",
                    "texture": "textures/particle/livingworld_sweep",
                },
            },
            "components": {
                "minecraft:emitter_rate_instant": {
                    "num_particles": 1,
                },
                "minecraft:emitter_lifetime_once": {
                    "active_time": 0.35,
                },
                "minecraft:emitter_shape_point": {},
                "minecraft:particle_lifetime_expression": {
                    "max_lifetime": 0.32,
                },
                "minecraft:particle_initial_speed": 0.0,
                "minecraft:particle_appearance_billboard": {
                    "size": [1.35, 1.35],
                    "facing_camera_mode": "rotate_xyz",
                    "uv": {
                        "texture_width": SWEEP_FRAME_SIZE,
                        "texture_height": SWEEP_FRAME_SIZE * SWEEP_FRAME_COUNT,
                        "flipbook": {
                            "base_UV": [0, 0],
                            "size_UV": [SWEEP_FRAME_SIZE, SWEEP_FRAME_SIZE],
                            "step_UV": [0, SWEEP_FRAME_SIZE],
                            "max_frame": SWEEP_FRAME_COUNT,
                            "stretch_to_lifetime": True,
                            "loop": False,
                        },
                    },
                },
                "minecraft:particle_appearance_tinting": {
                    "color": [1.0, 1.0, 1.0, 1.0],
                },
            },
        },
    }


def _stitch_sweep_strip_png(jar):
    """Extract Java sweep_0..7.png (32x32 each) and stitch vertically into a 32x256 RGBA PNG."""
    stitched = bytearray()
    for frame in range(SWEEP_FRAME_COUNT):
        entry = f"{JAVA_SWEEP_PARTICLES}{frame}.png"
        image = jar.read(entry)
        if png_size(image) != (SWEEP_FRAME_SIZE, SWEEP_FRAME_SIZE):
            raise ValueError(f"Unexpected Java sweep particle dimensions: {entry}")
        w, h, rgba = _decode_png_rgba(image)
        if (w, h) != (SWEEP_FRAME_SIZE, SWEEP_FRAME_SIZE):
            raise ValueError(f"Unexpected decoded sweep frame size: {entry}")
        # Preserve original crescent alpha shape and crisp white/near-white shading;
        # zero RGB of fully transparent pixels for clean deterministic encoding.
        cleaned = bytearray(len(rgba))
        has_alpha = False
        for i in range(0, len(rgba), 4):
            a = rgba[i + 3]
            if a:
                has_alpha = True
                cleaned[i : i + 4] = rgba[i : i + 4]
        if not has_alpha:
            raise ValueError(f"Empty alpha channel in Java sweep frame: {entry}")
        stitched.extend(cleaned)
    return _encode_png_rgba(SWEEP_FRAME_SIZE, SWEEP_FRAME_SIZE * SWEEP_FRAME_COUNT, bytes(stitched))


def archive_bytes(client, boss=False):
    pack_manifest = boss_manifest() if boss else manifest()
    pack_hud = boss_hud(hotbar=False) if boss else hud()
    files = {
        "manifest.json": json.dumps(pack_manifest, indent=2).encode(),
        "pack_icon.png": pack_icon_png(),
        "ui/hud_screen.json": json.dumps(pack_hud, ensure_ascii=False, indent=2).encode(),
    }
    if boss:
        # Crosshair/Hotbar BossEvent cooldown HUD + first-person weapon drop/rise recovery
        # animation & attachables (without overriding entity/player.entity.json so vanilla
        # skins, capes, armor, trims, and spears remain untouched) + Sweeping Edge slash particle.
        files["subpacks/crosshair/ui/hud_screen.json"] = json.dumps(
            boss_hud(hotbar=False), ensure_ascii=False, indent=2
        ).encode()
        files["subpacks/hotbar/ui/hud_screen.json"] = json.dumps(
            boss_hud(hotbar=True), ensure_ascii=False, indent=2
        ).encode()
        files["animations/livingworld.attack_recovery.animation.json"] = json.dumps(
            attack_recovery_animations(), separators=(",", ":")
        ).encode()
        files.update(axe_attachment_files())
        files[SWEEP_PARTICLE_PATH] = json.dumps(
            sweep_attack_particle(), indent=2
        ).encode()
    with ZipFile(client) as jar:
        crosshair_dimensions = {
            "background": (WIDTH, BAR_HEIGHT),
            "progress": (WIDTH, BAR_HEIGHT),
            "full": (WIDTH, WIDTH),
        }
        crosshair_sprites = {}
        for name, dimensions in crosshair_dimensions.items():
            image = jar.read(f"{JAVA_SPRITES}{name}.png")
            if png_size(image) != dimensions:
                raise ValueError(f"Unexpected Java sprite dimensions: {name}")
            crosshair_sprites[name] = image
        if boss:
            bw, bh, brgba = _decode_png_rgba(crosshair_sprites["background"])
            files[f"{TEXTURE_ROOT}/background.png"] = _encode_png_rgba(
                bw, bh, _style_java_crosshair_rgba(brgba, is_background=True)
            )
            pw, ph, prgba = _decode_png_rgba(crosshair_sprites["progress"])
            styled = _style_java_crosshair_rgba(prgba)
            for step in range(1, WIDTH + 1):
                files[f"{TEXTURE_ROOT}/progress_{step:02}.png"] = _crop_horizontal_rgba(pw, ph, styled, step)
            fw, fh, frgba = _decode_png_rgba(crosshair_sprites["full"])
            files[f"{TEXTURE_ROOT}/full.png"] = _encode_png_rgba(fw, fh, _style_java_crosshair_rgba(frgba))
            for name in ("background", "progress"):
                image = jar.read(f"{JAVA_HOTBAR_SPRITES}{name}.png")
                if png_size(image) != (HOTBAR_SIZE, HOTBAR_SIZE):
                    raise ValueError(f"Unexpected Java hotbar sprite dimensions: {name}")
                hw, hh, hrgba = _decode_png_rgba(image)
                if name == "background":
                    files[f"{TEXTURE_ROOT}/hotbar_background.png"] = _encode_png_rgba(hw, hh, hrgba)
                else:
                    for step in range(1, WIDTH + 1):
                        keep_rows = max(1, (step * HOTBAR_SIZE + WIDTH // 2) // WIDTH)
                        files[f"{TEXTURE_ROOT}/hotbar_progress_{step:02}.png"] = _crop_bottom_up_rgba(
                            hw, hh, hrgba, keep_rows
                        )
            files[SWEEP_TEXTURE_PATH] = _stitch_sweep_strip_png(jar)
        else:
            for name, image in crosshair_sprites.items():
                files[f"{TEXTURE_ROOT}/{name}.png"] = image
    output = io.BytesIO()
    with ZipFile(output, "w") as pack:
        for name, data in sorted(files.items()):
            info = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            info.compress_type = ZIP_STORED
            info.create_system = 0
            info.external_attr = 0o600 << 16
            pack.writestr(info, data)
    return output.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client-jar", type=Path, default=CLIENT_JAR)
    parser.add_argument("--download", action="store_true", help="fetch the pinned client if absent")
    parser.add_argument("--check", action="store_true", help="verify the existing local pack")
    parser.add_argument("--boss", action="store_true", help="generate/verify the BossEvent pack")
    parser.add_argument("--out", type=Path, default=None, help="override output .mcpack path")
    args = parser.parse_args()
    get_client(args.client_jar, args.download)
    data = archive_bytes(args.client_jar, boss=args.boss)
    output = args.out if args.out is not None else (BOSS_OUTPUT if args.boss else OUTPUT)
    if args.check:
        if output.read_bytes() != data:
            raise SystemExit("Local cooldown archive differs from the generated reference")
    else:
        output.parent.mkdir(parents=True, exist_ok=True)
        temporary = output.with_suffix(".tmp")
        temporary.write_bytes(data)
        temporary.replace(output)
    print(f"{output}: {len(data)} bytes, SHA-256 {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
