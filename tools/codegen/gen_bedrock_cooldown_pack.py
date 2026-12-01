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
BOSS_PACK_VERSION = [2, 3, 0]
JAVA_SPRITES = "assets/minecraft/textures/gui/sprites/hud/crosshair_attack_indicator_"
JAVA_HOTBAR_SPRITES = "assets/minecraft/textures/gui/sprites/hud/hotbar_attack_indicator_"
TEXTURE_ROOT = "textures/ui/livingworld_cooldown"
WIDTH = 16
BAR_HEIGHT = 4
HOTBAR_SIZE = 18
TOP_OFFSET = 9
READY = WIDTH + 1
CLEAR = "LWCD:off"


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
            "min_engine_version": [1, 26, 66],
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
            "description": "Java 26.3 crosshair & hotbar cooldown overlay via isolated BossEvent transport.",
            "uuid": BOSS_PACK_UUID,
            "version": BOSS_PACK_VERSION,
            "min_engine_version": [1, 26, 65],
        },
        "modules": [
            {"type": "resources", "uuid": BOSS_MODULE_UUID, "version": BOSS_PACK_VERSION}
        ],
        "subpacks": [
            {"folder_name": "crosshair", "name": "Crosshair (Java Default)", "memory_tier": 0},
            {"folder_name": "hotbar", "name": "Hotbar (18x18)", "memory_tier": 0},
        ],
    }


def boss_sprite(texture, width, height, condition, layer, offset=None, anchor="top_middle", alpha=1.0):
    ctrl = {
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
    if alpha < 1.0:
        ctrl["alpha"] = alpha
    return ctrl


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
            {"lw_background": boss_sprite("background", WIDTH, BAR_HEIGHT, recharging, 30, alpha=0.45)}
        )
        for step in range(1, WIDTH + 1):
            progress = boss_sprite(f"progress_{step:02}", WIDTH, BAR_HEIGHT, boss_matches(step), 31, alpha=0.90)
            controls.append({f"lw_progress_{step:02}": progress})
        controls.append({"lw_ready": boss_sprite("full", WIDTH, WIDTH, boss_matches(READY), 31, alpha=0.90)})
        # Java 26.3 Gui.renderCrosshair: centered 16x4 sword 2px below the + crosshair.
        grid_anchor_from = "center"
        grid_anchor_to = "top_middle"
        grid_size = [WIDTH, WIDTH]
        grid_offset = [0, TOP_OFFSET + 1]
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


def get_client(path, download):
    if not path.exists() and download:
        path.parent.mkdir(parents=True, exist_ok=True)
        temporary = path.with_suffix(".download")
        with urlopen(CLIENT_URL, timeout=60) as source, temporary.open("wb") as target:
            while chunk := source.read(1024 * 1024):
                target.write(chunk)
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


def _style_java_crosshair_rgba(rgba, is_bg=False):
    """Approximate Java's inverse-blend crosshair sword palette for Bedrock alpha-blended JSON UI."""
    out = bytearray(len(rgba))
    for i in range(0, len(rgba), 4):
        r, g, b, a = rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]
        if a == 0:
            continue
        if is_bg:
            # Soft translucent silhouette matching Java's unfilled crosshair sword
            out[i : i + 4] = bytes((124, 130, 142, 110))
        elif r > 180 and g > 180 and b > 180:
            # Blade pixels: crisp light silver-grey instead of glaring opaque white
            out[i : i + 4] = bytes((196, 202, 212, 230))
        else:
            # Handle / crossguard pixels: warm Java sword brown-grey
            out[i : i + 4] = bytes((min(255, r + 18), min(255, g + 14), max(0, b - 4), 235))
    return bytes(out)


def archive_bytes(client, boss=False):
    pack_manifest = boss_manifest() if boss else manifest()
    pack_hud = boss_hud(hotbar=False) if boss else hud()
    files = {
        "manifest.json": json.dumps(pack_manifest, indent=2).encode(),
        "pack_icon.png": pack_icon_png(),
        "ui/hud_screen.json": json.dumps(pack_hud, ensure_ascii=False, indent=2).encode(),
    }
    if boss:
        files["subpacks/crosshair/ui/hud_screen.json"] = json.dumps(
            boss_hud(hotbar=False), ensure_ascii=False, indent=2
        ).encode()
        files["subpacks/hotbar/ui/hud_screen.json"] = json.dumps(
            boss_hud(hotbar=True), ensure_ascii=False, indent=2
        ).encode()
    with ZipFile(client) as jar:
        for name, dimensions in {
            "background": (WIDTH, BAR_HEIGHT),
            "progress": (WIDTH, BAR_HEIGHT),
            "full": (WIDTH, WIDTH),
        }.items():
            image = jar.read(f"{JAVA_SPRITES}{name}.png")
            if png_size(image) != dimensions:
                raise ValueError(f"Unexpected Java sprite dimensions: {name}")
            if boss and name == "background":
                bw, bh, brgba = _decode_png_rgba(image)
                files[f"{TEXTURE_ROOT}/{name}.png"] = _encode_png_rgba(
                    bw, bh, _style_java_crosshair_rgba(brgba, is_bg=True)
                )
            elif boss and name == "progress":
                pw, ph, prgba = _decode_png_rgba(image)
                styled = _style_java_crosshair_rgba(prgba, is_bg=False)
                for step in range(1, WIDTH + 1):
                    files[f"{TEXTURE_ROOT}/progress_{step:02}.png"] = _crop_horizontal_rgba(
                        pw, ph, styled, step
                    )
            elif boss and name == "full":
                fw, fh, frgba = _decode_png_rgba(image)
                files[f"{TEXTURE_ROOT}/{name}.png"] = _encode_png_rgba(
                    fw, fh, _style_java_crosshair_rgba(frgba, is_bg=False)
                )
            else:
                files[f"{TEXTURE_ROOT}/{name}.png"] = image
        if boss:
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
    parser.add_argument("--boss", action="store_true", help="generate/verify the v2.0.1 BossEvent pack")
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
