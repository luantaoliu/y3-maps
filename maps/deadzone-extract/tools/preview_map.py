"""从生成的场景包绘制地形与动线，依赖 Pillow。"""

import argparse
import json
import math
from pathlib import Path

from generate_map import CELL, EXITS
from reward_regions import TIER_COLORS
from PIL import Image, ImageDraw, ImageFont

COLORS = {
    1: "#49443f",
    186: "#d7ad78",
    229: "#978870",
    231: "#b2a484",
    211: "#789caa",
    226: "#658151",
    227: "#587853",
    145: "#83905c",
}


def preview(pack, output):
    cfg, data = pack["settings"], pack["layout"]
    n, elevations = pack["grid"], pack["heights"]
    width, height = cfg["width"], cfg["height"]
    scale = 1100 / max(width, height)
    field = Image.new("RGB", (n, n))
    for idx, cell in enumerate(pack["ground"]):
        x, z = divmod(idx, n)
        dx = elevations[min(n - 1, x + 1) * n + z] - elevations[max(0, x - 1) * n + z]
        dz = elevations[x * n + min(n - 1, z + 1)] - elevations[x * n + max(0, z - 1)]
        light = (
            0.91
            + 0.16 * elevations[idx] / max(1, 100 * cfg["mountain_height"])
            + 0.32 * math.tanh((dx + dz) / 500)
        )
        rgb = bytes.fromhex(COLORS[cell["texture_type"]][1:])
        field.putpixel((x, z), tuple(round(c * light) for c in rgb))
    w, h = round(width * scale), round(height * scale)
    bounds = (n / 2 - width / 4, n / 2 - height / 4, n / 2 + width / 4, n / 2 + height / 4)
    terrain = field.resize((w, h), Image.Resampling.BILINEAR, box=bounds)
    draw = ImageDraw.Draw(terrain)
    for item in pack["items"]:
        x, _, z = item["pos_m"]
        x, z = w / 2 + x * scale, h / 2 + z * scale
        kind = item["name"].split("_")[-1].rstrip("0123456789")
        if kind in ("林木", "灌丛", "山岩"):
            r = scale * (1.55 if kind == "林木" else 0.82)
            draw.ellipse(
                (x - r, z - r, x + r, z + r),
                {"林木": "#234d39", "灌丛": "#436447", "山岩": "#615f53"}[kind],
            )
        elif kind == "林舍":
            r = scale * 2
            draw.rectangle((x - r, z - r, x + r, z + r), "#be6d43", "#f1d3a1")
        elif kind == "旧中线":
            angle = math.radians(item["yaw_deg"])
            dx, dz = math.cos(angle) * scale, -math.sin(angle) * scale
            draw.line((x - dx, z - dz, x + dx, z + dz), "#ebddb1", max(1, round(scale * 0.18)))
    for line in data["gates"]:
        for index in line:
            j, i = divmod(index - 1, len(data["rows"]))
            x, z = (v / 2 + (u + 0.5 - len(data["rows"]) / 2) * CELL * scale for v, u in [(w, i), (h, j)])
            draw.rectangle((x - 2, z - 2, x + 2, z + 2), "#f16345")
    font = ImageFont.load_default(size=16)
    caches = data.get("caches", [])
    for (i, j), tier in zip(caches, data.get("cache_tiers", [2] * len(caches))):
        x, z = (v / 2 + (u + 0.5 - len(data["rows"]) / 2) * CELL * scale for v, u in [(w, i), (h, j)])
        color = TIER_COLORS[tier]
        draw.rounded_rectangle(
            (x - 16, z - 12, x + 16, z + 12), radius=5, fill=color, outline="#162c29", width=2
        )
        draw.text((x, z), "T" + str(tier), "white" if tier == 4 else "#152c2a", font=font, anchor="mm")
    dynamic = "exit_candidates" in data
    for kind,i,j in data.get("exit_candidates", []):
        x, z = (v / 2 + (u + 0.5 - len(data["rows"]) / 2) * CELL * scale for v, u in [(w, i), (h, j)])
        label = {"alley":"A", "road":"R", "bank":"B", "village":"V"}[kind]
        draw.ellipse((x-14,z-14,x+14,z+14), "#ffbd56" if kind=="alley" else "#ffe99a", "#1a2928", 2)
        draw.text((x,z),label,"#142a26",font=font,anchor="mm")
    for key, i, j in data["sites"]:
        if dynamic and key in EXITS:
            continue
        if key in EXITS[-cfg["extraction_count"] :]:
            label, color = str(EXITS.index(key) + 1), "#ffc95d"
        elif key == "squad_spawn":
            label, color = "S", "#bafbe3"
        elif key.startswith("safehouse"):
            label, color = "+", "#f1f5ed"
        else:
            continue
        x, z = (v / 2 + (u + 0.5 - len(data["rows"]) / 2) * CELL * scale for v, u in [(w, i), (h, j)])
        draw.ellipse((x - 13, z - 13, x + 13, z + 13), color, "#152c2a", 2)
        draw.text((x, z), label, "#142a26", font=font, anchor="mm")
    canvas = Image.new("RGB", (w, h + 58), "#162c29")
    canvas.paste(terrain, (0, 0))
    title = f"{width} x {height} m    /    {cfg['seed']}"
    ImageDraw.Draw(canvas).text((16, h + 28), title, "#f8e9cb", font=font, anchor="lm")
    if dynamic and w > 650:
        draw = ImageDraw.Draw(canvas)
        draw.text((w-16,h+18), f"Exit candidates   A  Alley    R  Road    V  Village    B  Bank    /    {cfg['extraction_count']} drawn per round",
                  "#ffe99a", font=font, anchor="rm")
        draw.text((w-16,h+40), "S  Spawn    +  Shelter    Red  Gate    T1-T4  Cache tiers",
                  "#f8e9cb", font=font, anchor="rm")
    elif w > 650:
        ImageDraw.Draw(canvas).text(
            (w - 16, h + 28),
            "S  Spawn    +  Shelter    1-4  Extraction    Red  Gate    T1-T4  Cache tiers",
            "#f8e9cb",
            font=font,
            anchor="rm",
        )
    canvas.save(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scene", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    preview(json.loads(args.scene.read_text(encoding="utf8")), args.output)
