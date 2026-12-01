#!/usr/bin/env python3
"""
Procedural Texture & Corporate Logo PNG Generator for Iron Mud Front.
Generates seamless weathered military/industrial textures in assets/textures/
and 512x512 transparent stencil logos in assets/textures/logos/.
"""

import math
import os
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
TEX_DIR = ROOT / "assets" / "textures"
LOGO_DIR = TEX_DIR / "logos"


def ensure_dirs():
    TEX_DIR.mkdir(parents=True, exist_ok=True)
    LOGO_DIR.mkdir(parents=True, exist_ok=True)


# ---------------------------------------------------------------------------
# Tileable (Seamless) Noise Primitives (Vectorized NumPy)
# ---------------------------------------------------------------------------

def tileable_value_noise(size: int, grid: int, rng: np.random.Generator) -> np.ndarray:
    """Generate a seamless [0, 1] 2D value noise array of shape (size, size)."""
    base = rng.random((grid, grid), dtype=np.float32)
    coords = np.linspace(0, grid, size, endpoint=False, dtype=np.float32)
    x0 = np.floor(coords).astype(np.int32) % grid
    x1 = (x0 + 1) % grid
    fx = coords - np.floor(coords)
    # Quintic smoothstep
    u = fx * fx * fx * (fx * (fx * 6.0 - 15.0) + 10.0)

    v00 = base[x0[:, None], x0[None, :]]
    v10 = base[x0[:, None], x1[None, :]]
    v01 = base[x1[:, None], x0[None, :]]
    v11 = base[x1[:, None], x1[None, :]]

    top = v00 * (1.0 - u[None, :]) + v10 * u[None, :]
    bot = v01 * (1.0 - u[None, :]) + v11 * u[None, :]
    return top * (1.0 - u[:, None]) + bot * u[:, None]


def tileable_fbm(size: int, octaves: list[tuple[int, float]], rng: np.random.Generator) -> np.ndarray:
    """Seamless Fractal Brownian Motion normalized to [0, 1]."""
    acc = np.zeros((size, size), dtype=np.float32)
    w_sum = 0.0
    for grid, weight in octaves:
        acc += tileable_value_noise(size, grid, rng) * weight
        w_sum += weight
    acc /= max(w_sum, 1e-6)
    return np.clip(acc, 0.0, 1.0)


def tileable_ridged(size: int, octaves: list[tuple[int, float]], rng: np.random.Generator) -> np.ndarray:
    """Seamless ridged noise (good for cracks, veins, rust edges)."""
    acc = np.zeros((size, size), dtype=np.float32)
    w_sum = 0.0
    for grid, weight in octaves:
        n = tileable_value_noise(size, grid, rng)
        r = 1.0 - np.abs(n * 2.0 - 1.0)
        acc += (r * r) * weight
        w_sum += weight
    return np.clip(acc / max(w_sum, 1e-6), 0.0, 1.0)


def vertical_streaks(size: int, x_grid: int, y_grid: int, rng: np.random.Generator) -> np.ndarray:
    """Anisotropic seamless vertical grime/water streaks."""
    base = rng.random((y_grid, x_grid), dtype=np.float32)
    cy = np.linspace(0, y_grid, size, endpoint=False, dtype=np.float32)
    cx = np.linspace(0, x_grid, size, endpoint=False, dtype=np.float32)
    y0 = np.floor(cy).astype(np.int32) % y_grid
    y1 = (y0 + 1) % y_grid
    x0 = np.floor(cx).astype(np.int32) % x_grid
    x1 = (x0 + 1) % x_grid
    fy = cy - np.floor(cy)
    fx = cx - np.floor(cx)
    uy = fy * fy * (3.0 - 2.0 * fy)
    ux = fx * fx * (3.0 - 2.0 * fx)

    v00 = base[y0[:, None], x0[None, :]]
    v10 = base[y0[:, None], x1[None, :]]
    v01 = base[y1[:, None], x0[None, :]]
    v11 = base[y1[:, None], x1[None, :]]
    top = v00 * (1.0 - ux[None, :]) + v10 * ux[None, :]
    bot = v01 * (1.0 - ux[None, :]) + v11 * ux[None, :]
    return top * (1.0 - uy[:, None]) + bot * uy[:, None]


def blend_rgb(base: np.ndarray, color: tuple[float, float, float], mask: np.ndarray) -> np.ndarray:
    m = np.clip(mask, 0.0, 1.0)[..., None]
    col = np.array(color, dtype=np.float32)[None, None, :]
    return base * (1.0 - m) + col * m


def add_scratches(img: np.ndarray, count: int, color: tuple[float, float, float],
                  alpha: float, rng: np.random.Generator, max_len: int = 90) -> np.ndarray:
    """Overlay thin tile-wrapped metallic scratches."""
    h, w, _ = img.shape
    layer = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(layer)
    for _ in range(count):
        x0 = int(rng.integers(0, w))
        y0 = int(rng.integers(0, h))
        angle = float(rng.uniform(0, 2 * math.pi))
        length = float(rng.uniform(12, max_len))
        x1 = int(x0 + math.cos(angle) * length)
        y1 = int(y0 + math.sin(angle) * length)
        width = int(rng.integers(1, 3))
        val = int(rng.integers(120, 255))
        for ox in (-w, 0, w):
            for oy in (-h, 0, h):
                draw.line((x0 + ox, y0 + oy, x1 + ox, y1 + oy), fill=val, width=width)
    mask = (np.asarray(layer, dtype=np.float32) / 255.0) * alpha
    return blend_rgb(img, color, mask)


def save_rgb(arr: np.ndarray, path: Path):
    arr8 = np.clip(arr * 255.0, 0, 255).astype(np.uint8)
    Image.fromarray(arr8, mode="RGB").save(path, format="PNG", optimize=True)


# ---------------------------------------------------------------------------
# Environment Textures
# ---------------------------------------------------------------------------

def gen_env_concrete_wall(size: int = 1024):
    rng = np.random.default_rng(101)
    n_macro = tileable_fbm(size, [(4, 0.5), (8, 0.3), (16, 0.2)], rng)
    n_mid = tileable_fbm(size, [(16, 0.45), (32, 0.35), (64, 0.2)], rng)
    n_fine = tileable_fbm(size, [(64, 0.5), (128, 0.35), (256, 0.15)], rng)
    streaks = vertical_streaks(size, 64, 6, rng) * vertical_streaks(size, 128, 10, rng)

    # Base concrete gray-beige
    base_val = 0.46 + (n_macro - 0.5) * 0.14 + (n_mid - 0.5) * 0.10 + (n_fine - 0.5) * 0.08
    img = np.stack([base_val * 0.98, base_val * 0.97, base_val * 0.93], axis=-1)

    # Formwork concrete panel seams (2x4 panels)
    yy, xx = np.mgrid[0:size, 0:size]
    seam_h = (yy % (size // 4) < 3) | (yy % (size // 4) >= (size // 4) - 2)
    seam_v = (xx % (size // 2) < 3) | (xx % (size // 2) >= (size // 2) - 2)
    seam = (seam_h | seam_v).astype(np.float32)
    img = blend_rgb(img, (0.20, 0.20, 0.19), seam * 0.75)

    # Highlight just below horizontal seam
    hl_h = ((yy % (size // 4)) >= 3) & ((yy % (size // 4)) <= 6)
    img = blend_rgb(img, (0.64, 0.63, 0.60), hl_h.astype(np.float32) * 0.22)

    # Tie-rod formwork holes
    hole_mask = np.zeros((size, size), dtype=np.float32)
    for py in range(size // 8, size, size // 4):
        for px in range(size // 8, size, size // 4):
            dist = np.sqrt((xx - px) ** 2 + (yy - py) ** 2)
            hole_mask = np.maximum(hole_mask, np.clip(1.0 - dist / 9.0, 0.0, 1.0))
            # Rust/water drip below hole
            drip = (np.abs(xx - px) < 7) & (yy > py) & (yy < py + 120)
            drip_f = drip.astype(np.float32) * np.clip(1.0 - (yy - py) / 120.0, 0.0, 1.0) * 0.38
            img = blend_rgb(img, (0.24, 0.21, 0.17), drip_f)
    img = blend_rgb(img, (0.14, 0.14, 0.13), hole_mask * 0.85)

    # Water stains & dark grime streaks
    grime = np.clip((streaks - 0.16) * 2.2, 0.0, 1.0) * (0.45 + 0.55 * n_macro)
    img = blend_rgb(img, (0.23, 0.22, 0.18), grime * 0.55)

    # Sharp weathering cracks
    cracks = tileable_ridged(size, [(8, 0.45), (16, 0.35), (32, 0.2)], rng)
    crack_mask = np.clip((cracks - 0.88) / 0.12, 0.0, 1.0)
    img = blend_rgb(img, (0.14, 0.13, 0.12), crack_mask * 0.8)

    # Subtle damp moss / algae near panel joints
    moss = np.clip((n_mid - 0.58) * 3.0, 0.0, 1.0) * np.clip(streaks * 1.6, 0.0, 1.0)
    img = blend_rgb(img, (0.26, 0.29, 0.20), moss * 0.25)

    save_rgb(img, TEX_DIR / "env_concrete_wall.png")


def gen_env_mud_asphalt(size: int = 1024):
    rng = np.random.default_rng(102)
    n_macro = tileable_fbm(size, [(4, 0.5), (8, 0.3), (16, 0.2)], rng)
    n_mid = tileable_fbm(size, [(16, 0.45), (32, 0.35), (64, 0.2)], rng)
    n_grain = tileable_fbm(size, [(128, 0.5), (256, 0.5)], rng)

    # Dark aggregate asphalt
    asphalt_v = 0.22 + (n_macro - 0.5) * 0.08 + (n_mid - 0.5) * 0.06 + (n_grain - 0.5) * 0.09
    img = np.stack([asphalt_v * 0.98, asphalt_v * 0.99, asphalt_v * 1.03], axis=-1)

    # Pale gravel speckles in asphalt
    speck = np.clip((n_grain - 0.72) * 4.0, 0.0, 1.0)
    img = blend_rgb(img, (0.45, 0.44, 0.42), speck * 0.45)

    # Deep asphalt cracks
    cracks = tileable_ridged(size, [(6, 0.45), (12, 0.35), (24, 0.2)], rng)
    crack_m = np.clip((cracks - 0.86) / 0.14, 0.0, 1.0)
    img = blend_rgb(img, (0.07, 0.07, 0.07), crack_m * 0.9)

    # Mud patches (dry ochre mud + wet dark mud core)
    mud_field = tileable_fbm(size, [(3, 0.5), (6, 0.3), (16, 0.2)], rng)
    mud_edge = np.clip((mud_field - 0.46) / 0.18, 0.0, 1.0)
    mud_core = np.clip((mud_field - 0.58) / 0.16, 0.0, 1.0)
    mud_tex = 0.82 + (n_mid - 0.5) * 0.28 + (n_grain - 0.5) * 0.14

    dry_mud = np.stack([0.38 * mud_tex, 0.31 * mud_tex, 0.22 * mud_tex], axis=-1)
    wet_mud = np.stack([0.21 * mud_tex, 0.16 * mud_tex, 0.11 * mud_tex], axis=-1)

    img = img * (1.0 - mud_edge[..., None] * 0.85) + dry_mud * (mud_edge[..., None] * 0.85)
    img = img * (1.0 - mud_core[..., None] * 0.78) + wet_mud * (mud_core[..., None] * 0.78)

    # Roller / tread skid grime tracks (vertical seamless bands)
    tracks = vertical_streaks(size, 24, 4, rng)
    track_m = np.clip((tracks - 0.62) * 2.5, 0.0, 1.0) * 0.32
    img = blend_rgb(img, (0.14, 0.12, 0.10), track_m)

    save_rgb(img, TEX_DIR / "env_mud_asphalt.png")


def gen_env_rusted_container(size: int = 1024):
    rng = np.random.default_rng(103)
    yy, xx = np.mgrid[0:size, 0:size]

    # Corrugated vertical ribs (16 ribs across)
    phase = (xx / size) * 16.0 * 2.0 * math.pi
    rib_height = np.clip(np.sin(phase) * 1.45, -1.0, 1.0)
    rib_slope = np.cos(phase)

    # Base faded military industrial teal-slate paint
    n_macro = tileable_fbm(size, [(4, 0.5), (8, 0.3), (16, 0.2)], rng)
    n_rust = tileable_fbm(size, [(8, 0.4), (16, 0.35), (32, 0.25)], rng)
    n_fine = tileable_fbm(size, [(64, 0.6), (128, 0.4)], rng)
    streaks = vertical_streaks(size, 64, 6, rng)

    shade = 0.82 + rib_height * 0.16 + rib_slope * 0.12
    paint = np.stack([
        (0.24 + (n_macro - 0.5) * 0.07) * shade,
        (0.32 + (n_macro - 0.5) * 0.08) * shade,
        (0.34 + (n_macro - 0.5) * 0.08) * shade,
    ], axis=-1)

    # Horizontal top/bottom structural frame rails
    rail = (yy < 44) | (yy > size - 44)
    paint = blend_rgb(paint, (0.20, 0.25, 0.27), rail.astype(np.float32) * 0.85)

    # Heavy rust blooms (concentrated near rails, rib edges, and noise patches)
    edge_bias = np.clip(np.abs(rib_slope) * 0.25, 0.0, 0.25)
    rail_bias = np.clip(1.0 - np.minimum(yy, size - yy) / 140.0, 0.0, 1.0) * 0.30
    rust_field = n_rust + edge_bias + rail_bias + (streaks - 0.5) * 0.22

    rust_outer = np.clip((rust_field - 0.60) / 0.18, 0.0, 1.0)
    rust_deep = np.clip((rust_field - 0.74) / 0.15, 0.0, 1.0)

    r_tex = 0.80 + (n_fine - 0.5) * 0.35
    orange_rust = np.stack([0.48 * r_tex, 0.21 * r_tex, 0.10 * r_tex], axis=-1) * shade[..., None]
    dark_rust = np.stack([0.24 * r_tex, 0.11 * r_tex, 0.07 * r_tex], axis=-1) * shade[..., None]

    img = paint * (1.0 - rust_outer[..., None]) + orange_rust * rust_outer[..., None]
    img = img * (1.0 - rust_deep[..., None] * 0.85) + dark_rust * (rust_deep[..., None] * 0.85)

    # Scratches & dents exposing bare steel
    img = add_scratches(img, 90, (0.55, 0.56, 0.58), 0.5, rng, max_len=75)
    save_rgb(img, TEX_DIR / "env_rusted_container.png")


def gen_env_steel_girder(size: int = 512):
    rng = np.random.default_rng(104)
    yy, xx = np.mgrid[0:size, 0:size]
    n_mid = tileable_fbm(size, [(8, 0.45), (16, 0.35), (32, 0.2)], rng)
    n_fine = tileable_fbm(size, [(64, 0.5), (128, 0.5)], rng)
    streaks = vertical_streaks(size, 48, 6, rng)

    # Dark industrial structural steel
    base_v = 0.27 + (n_mid - 0.5) * 0.08 + (n_fine - 0.5) * 0.06
    img = np.stack([base_v * 0.94, base_v * 0.99, base_v * 1.06], axis=-1)

    # Horizontal girder flanges & recessed web
    flange = (yy < 64) | (yy >= size - 64) | ((yy >= size // 2 - 20) & (yy < size // 2 + 20))
    img = blend_rgb(img, (0.33, 0.35, 0.38), flange.astype(np.float32) * 0.55)

    # Seam shadows along flanges
    for sy in (64, size - 64, size // 2 - 20, size // 2 + 20):
        band = np.abs(yy - sy) < 3
        img = blend_rgb(img, (0.10, 0.11, 0.12), band.astype(np.float32) * 0.85)

    # Raised 3D-shaded rivet rows
    for ry in (32, size - 32, size // 2):
        for rx in range(24, size, 48):
            dx = xx - rx
            dy = yy - ry
            dist = np.sqrt(dx * dx + dy * dy)
            rivet = np.clip(1.0 - dist / 8.5, 0.0, 1.0)
            hl = np.clip(1.0 - np.sqrt((dx + 2.5) ** 2 + (dy + 2.5) ** 2) / 6.0, 0.0, 1.0)
            sh = np.clip(1.0 - np.sqrt((dx - 2.5) ** 2 + (dy - 2.5) ** 2) / 7.5, 0.0, 1.0) * (dist > 4.0)
            img = blend_rgb(img, (0.10, 0.10, 0.11), sh * 0.7)
            img = blend_rgb(img, (0.38, 0.40, 0.43), (rivet > 0.1).astype(np.float32) * 0.9)
            img = blend_rgb(img, (0.62, 0.64, 0.66), hl * 0.6)
            # Rust halo & drip
            drip = (np.abs(dx) < 5) & (dy > 6) & (dy < 60)
            drip_f = drip.astype(np.float32) * np.clip(1.0 - dy / 60.0, 0.0, 1.0) * 0.55
            img = blend_rgb(img, (0.38, 0.18, 0.09), drip_f)

    # General rust grime
    rust_m = np.clip((n_mid + streaks * 0.5 - 0.82) * 2.6, 0.0, 1.0)
    img = blend_rgb(img, (0.38, 0.18, 0.10), rust_m * 0.72)
    img = add_scratches(img, 70, (0.58, 0.60, 0.63), 0.55, rng, max_len=65)
    save_rgb(img, TEX_DIR / "env_steel_girder.png")


def gen_env_sandbag(size: int = 512):
    rng = np.random.default_rng(105)
    yy, xx = np.mgrid[0:size, 0:size]

    # Stacked staggered sandbags (4 rows, 2 bags per row)
    rows = 4
    cols = 2
    row_h = size // rows
    col_w = size // cols
    row_idx = yy // row_h
    x_shifted = (xx + (row_idx % 2) * (col_w // 2)) % size
    local_y = (yy % row_h) / float(row_h)  # [0, 1]
    local_x = (x_shifted % col_w) / float(col_w)  # [0, 1]

    # Pillow profile for each bag
    py = np.sin(local_y * math.pi)
    px = np.sin(local_x * math.pi)
    pillow = np.power(np.clip(py * px, 0.0, 1.0), 0.42)

    # Woven burlap / hessian weave pattern
    warp = 0.5 + 0.5 * np.sin((xx / 3.2) * 2.0 * math.pi)
    weft = 0.5 + 0.5 * np.sin((yy / 3.2) * 2.0 * math.pi)
    weave = (warp * 0.5 + weft * 0.5) * 0.16

    n_macro = tileable_fbm(size, [(4, 0.5), (8, 0.3), (16, 0.2)], rng)
    n_fine = tileable_fbm(size, [(64, 0.5), (128, 0.5)], rng)

    # Warm dusty khaki burlap
    shade = 0.30 + pillow * 0.70 + weave - 0.08 + (n_fine - 0.5) * 0.10
    img = np.stack([
        (0.62 + (n_macro - 0.5) * 0.12) * shade,
        (0.54 + (n_macro - 0.5) * 0.10) * shade,
        (0.39 + (n_macro - 0.5) * 0.08) * shade,
    ], axis=-1)

    # Deep dark crevices between bags
    crevice = np.clip((0.26 - pillow) / 0.26, 0.0, 1.0)
    img = blend_rgb(img, (0.12, 0.10, 0.07), crevice * 0.85)

    # Mud & dust splatter
    mud = np.clip((n_macro - 0.55) * 2.4, 0.0, 1.0) * (0.4 + 0.6 * n_fine)
    img = blend_rgb(img, (0.28, 0.22, 0.15), mud * 0.48)

    save_rgb(img, TEX_DIR / "env_sandbag.png")


def gen_env_hazard_stripe(size: int = 512):
    rng = np.random.default_rng(106)
    yy, xx = np.mgrid[0:size, 0:size]

    # Seamless 45-degree diagonal stripes (4 full cycles)
    stripe_phase = ((xx + yy) / (size / 4.0)) % 1.0
    is_yellow = (stripe_phase < 0.5).astype(np.float32)

    n_macro = tileable_fbm(size, [(4, 0.5), (8, 0.3), (16, 0.2)], rng)
    n_mid = tileable_fbm(size, [(16, 0.45), (32, 0.35), (64, 0.2)], rng)
    n_fine = tileable_fbm(size, [(64, 0.5), (128, 0.5)], rng)
    streaks = vertical_streaks(size, 48, 6, rng)

    yel = np.stack([
        0.78 + (n_macro - 0.5) * 0.10,
        0.58 + (n_macro - 0.5) * 0.08,
        0.10 + (n_macro - 0.5) * 0.04,
    ], axis=-1)
    blk = np.stack([
        0.13 + (n_macro - 0.5) * 0.04,
        0.14 + (n_macro - 0.5) * 0.04,
        0.15 + (n_macro - 0.5) * 0.04,
    ], axis=-1)

    img = yel * is_yellow[..., None] + blk * (1.0 - is_yellow[..., None])

    # Paint chipping revealing bare metal / primer
    chip = np.clip((n_mid * 0.7 + n_fine * 0.3 - 0.68) * 4.5, 0.0, 1.0)
    img = blend_rgb(img, (0.42, 0.43, 0.45), chip * 0.8)

    # Oil grime & rust dirt
    grime = np.clip((streaks * 0.6 + n_macro * 0.4 - 0.42) * 2.0, 0.0, 1.0)
    img = blend_rgb(img, (0.18, 0.14, 0.10), grime * 0.58)

    img = add_scratches(img, 85, (0.55, 0.55, 0.56), 0.55, rng, max_len=70)
    save_rgb(img, TEX_DIR / "env_hazard_stripe.png")


# ---------------------------------------------------------------------------
# AT Armor Textures
# ---------------------------------------------------------------------------

def build_armor_plate(size: int, base_rgb: tuple[float, float, float],
                      seed: int, accent_band: tuple[float, float, float] | None = None,
                      cast_pitting: float = 0.04, grime_strength: float = 0.45) -> np.ndarray:
    rng = np.random.default_rng(seed)
    yy, xx = np.mgrid[0:size, 0:size]

    n_macro = tileable_fbm(size, [(4, 0.5), (8, 0.3), (16, 0.2)], rng)
    n_mid = tileable_fbm(size, [(16, 0.45), (32, 0.35), (64, 0.2)], rng)
    n_fine = tileable_fbm(size, [(64, 0.5), (128, 0.35), (256, 0.15)], rng)
    streaks = vertical_streaks(size, 64, 8, rng)

    mod = 1.0 + (n_macro - 0.5) * 0.16 + (n_mid - 0.5) * 0.10 + (n_fine - 0.5) * cast_pitting
    img = np.stack([base_rgb[0] * mod, base_rgb[1] * mod, base_rgb[2] * mod], axis=-1)

    # Optional industrial accent stripe (e.g., support sand yellow trim)
    if accent_band is not None:
        band = (yy >= int(size * 0.72)) & (yy < int(size * 0.82))
        band_m = band.astype(np.float32) * (0.85 + 0.15 * n_mid)
        img = blend_rgb(img, accent_band, band_m * 0.92)
        # Thin dark pin-stripes bordering accent
        pin = ((yy >= int(size * 0.72) - 4) & (yy < int(size * 0.72))) | \
              ((yy >= int(size * 0.82)) & (yy < int(size * 0.82) + 4))
        img = blend_rgb(img, (0.14, 0.15, 0.15), pin.astype(np.float32) * 0.8)

    # Recessed armor panel lines (asymmetric military grid, tileable)
    h_seams = [0, size // 3, (size * 2) // 3]
    v_seams = [0, size // 2]
    seam_mask = np.zeros((size, size), dtype=np.float32)
    edge_wear = np.zeros((size, size), dtype=np.float32)

    for sy in h_seams:
        d = np.minimum(np.abs(yy - sy), size - np.abs(yy - sy))
        seam_mask = np.maximum(seam_mask, (d < 3).astype(np.float32))
        edge_wear = np.maximum(edge_wear, ((d >= 3) & (d < 14)).astype(np.float32))
    for sx in v_seams:
        d = np.minimum(np.abs(xx - sx), size - np.abs(xx - sx))
        seam_mask = np.maximum(seam_mask, (d < 3).astype(np.float32))
        edge_wear = np.maximum(edge_wear, ((d >= 3) & (d < 14)).astype(np.float32))

    # Sub-panel inspection hatch
    hatch = ((xx >= size // 8) & (xx < (size * 3) // 8) & (yy >= size // 12) & (yy < size // 4))
    hatch_border = hatch ^ (
        (xx >= size // 8 + 3) & (xx < (size * 3) // 8 - 3) &
        (yy >= size // 12 + 3) & (yy < size // 4 - 3)
    )
    seam_mask = np.maximum(seam_mask, hatch_border.astype(np.float32))

    # Apply dark panel recesses
    img = blend_rgb(img, (0.09, 0.09, 0.09), seam_mask * 0.88)

    # Edge chipping (bare gunmetal steel exposed along panel edges)
    chip_mask = edge_wear * np.clip((n_mid * 0.65 + n_fine * 0.35 - 0.56) * 4.5, 0.0, 1.0)
    img = blend_rgb(img, (0.56, 0.58, 0.60), chip_mask * 0.78)

    # Rivets / hex bolts near panel intersections
    rivet_pts = []
    for sy in h_seams:
        for sx in range(28, size, size // 8):
            rivet_pts.append((sx, (sy + 18) % size))
            rivet_pts.append((sx, (sy - 18) % size))
    for rx, ry in rivet_pts:
        dx = xx - rx
        dy = yy - ry
        dist = np.sqrt(dx * dx + dy * dy)
        riv = (dist < 6.5).astype(np.float32)
        hl = np.clip(1.0 - np.sqrt((dx + 1.8) ** 2 + (dy + 1.8) ** 2) / 4.5, 0.0, 1.0)
        sh = ((dist >= 5.0) & (dist < 8.0)).astype(np.float32)
        img = blend_rgb(img, (0.10, 0.10, 0.10), sh * 0.55)
        img = blend_rgb(img, (base_rgb[0] * 0.85, base_rgb[1] * 0.85, base_rgb[2] * 0.85), riv * 0.8)
        img = blend_rgb(img, (0.62, 0.63, 0.62), hl * 0.45)

    # Oil leaks & soot streaks dripping from seams
    oil = np.clip((streaks - 0.46) * 2.4, 0.0, 1.0) * (0.4 + 0.6 * n_macro)
    img = blend_rgb(img, (0.12, 0.11, 0.09), oil * grime_strength)

    # Fine combat scratches
    img = add_scratches(img, 110, (0.58, 0.60, 0.62), 0.52, rng, max_len=85)
    return img


def gen_at_armor_olive(size: int = 1024):
    img = build_armor_plate(size, (0.29, 0.33, 0.22), seed=201, accent_band=None,
                            cast_pitting=0.06, grime_strength=0.46)
    save_rgb(img, TEX_DIR / "at_armor_olive.png")


def gen_at_armor_gunmetal(size: int = 512):
    rng = np.random.default_rng(202)
    yy, xx = np.mgrid[0:size, 0:size]
    # Brushed metal anisotropic grain
    brushed = vertical_streaks(size, 6, 128, rng)
    n_mid = tileable_fbm(size, [(12, 0.5), (24, 0.3), (48, 0.2)], rng)
    n_fine = tileable_fbm(size, [(64, 0.5), (128, 0.5)], rng)

    val = 0.25 + (brushed - 0.5) * 0.09 + (n_mid - 0.5) * 0.08 + (n_fine - 0.5) * 0.05
    img = np.stack([val * 0.94, val * 0.98, val * 1.05], axis=-1)

    # Machined actuator grooves
    for gy in range(64, size, 128):
        groove = (yy >= gy) & (yy < gy + 10)
        hl = (yy >= gy + 10) & (yy < gy + 13)
        img = blend_rgb(img, (0.11, 0.12, 0.13), groove.astype(np.float32) * 0.85)
        img = blend_rgb(img, (0.50, 0.53, 0.57), hl.astype(np.float32) * 0.55)

    # Dark hydraulic grease & bright scuff scratches
    grease = np.clip((n_mid - 0.58) * 2.5, 0.0, 1.0)
    img = blend_rgb(img, (0.10, 0.09, 0.08), grease * 0.55)
    img = add_scratches(img, 140, (0.66, 0.69, 0.73), 0.60, rng, max_len=70)
    save_rgb(img, TEX_DIR / "at_armor_gunmetal.png")


def gen_at_armor_sand(size: int = 1024):
    img = build_armor_plate(size, (0.58, 0.51, 0.37), seed=203,
                            accent_band=(0.82, 0.61, 0.14),
                            cast_pitting=0.05, grime_strength=0.40)
    save_rgb(img, TEX_DIR / "at_armor_sand.png")


def gen_at_armor_darksteel(size: int = 1024):
    img = build_armor_plate(size, (0.20, 0.22, 0.25), seed=204,
                            accent_band=(0.48, 0.16, 0.12),
                            cast_pitting=0.11, grime_strength=0.52)
    save_rgb(img, TEX_DIR / "at_armor_darksteel.png")


def gen_at_muscle_striation_normal(size: int = 512):
    """
    Generate a seamless vertical organic bio-muscle fiber striation tangent-space
    normal map (OpenGL +Y convention for Godot) so glossy black clearcoat catches
    taut, interwoven carbon-nanotube muscle fiber highlights.
    """
    rng = np.random.default_rng(205)
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    u = xx / float(size)  # [0, 1) horizontal (across fiber bundles)
    v = yy / float(size)  # [0, 1) vertical (along muscle fiber direction)

    # Seamless organic horizontal warp so vertical bundles curve & interweave gently
    warp_noise = tileable_fbm(size, [(4, 0.55), (8, 0.30), (16, 0.15)], rng)
    u_warp = (
        u
        + 0.028 * np.sin(2.0 * math.pi * v * 2.0 + 0.7)
        + 0.014 * np.sin(2.0 * math.pi * v * 4.0 + 2.0 * math.pi * u * 2.0)
        + (warp_noise - 0.5) * 0.045
    )

    # 1) Macro taut muscle bundles (8 rounded bundles across width)
    macro_phase = u_warp * 8.0 * 2.0 * math.pi
    macro_bundles = np.power(0.5 + 0.5 * np.sin(macro_phase), 0.65)
    # Subtle longitudinal tension modulation along v
    bundle_mod = 0.82 + 0.18 * np.sin(2.0 * math.pi * v * 2.0 + u_warp * 8.0 * math.pi)
    macro_h = macro_bundles * bundle_mod

    # 2) Medium fascicle sub-bundles (32 fibers across width)
    med_phase = u_warp * 32.0 * 2.0 * math.pi + 0.4 * np.sin(2.0 * math.pi * v * 3.0)
    med_h = np.power(0.5 + 0.5 * np.sin(med_phase), 0.75)

    # 3) Fine taut myofibril striations (anisotropic vertical streaks)
    fine_streaks = vertical_streaks(size, x_grid=128, y_grid=8, rng=rng)
    micro_streaks = vertical_streaks(size, x_grid=256, y_grid=16, rng=rng)

    # 4) Very subtle transverse sarcomere cross-ripples (biological sheen)
    cross_ripple = 0.5 + 0.5 * np.sin(2.0 * math.pi * v * 48.0 + (warp_noise - 0.5) * 3.5)

    height = (
        macro_h * 0.48
        + med_h * 0.24
        + fine_streaks * 0.16
        + micro_streaks * 0.08
        + cross_ripple * 0.04
    )

    # Periodic central differences for 100% seamless tangent-space normals
    dh_dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5
    dh_dy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5

    strength_x = 18.0
    strength_y = 10.0
    nx = -dh_dx * strength_x
    ny = -dh_dy * strength_y
    nz = np.ones_like(height, dtype=np.float32)

    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len

    normal_rgb = np.stack([nx * 0.5 + 0.5, ny * 0.5 + 0.5, nz * 0.5 + 0.5], axis=-1)
    save_rgb(normal_rgb, TEX_DIR / "at_muscle_striation_normal.png")


# ---------------------------------------------------------------------------
# Corporate Stencil Logos (512x512 RGBA Transparent PNG, 2x Supersampled)
# ---------------------------------------------------------------------------

def load_font(candidates: list[str], size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    win_fonts = Path("C:/Windows/Fonts")
    for name in candidates:
        p = win_fonts / name
        if p.exists():
            return ImageFont.truetype(str(p), size=size)
    return ImageFont.load_default()


def apply_stencil_weathering(img: Image.Image, seed: int) -> Image.Image:
    """Add subtle military stencil paint chipping to alpha channel."""
    rng = np.random.default_rng(seed)
    arr = np.asarray(img, dtype=np.float32).copy()
    h, w, _ = arr.shape
    noise = tileable_fbm(w, [(16, 0.4), (48, 0.35), (128, 0.25)], rng)
    # Subtle micro-chipping where paint exists
    erode = np.clip((noise - 0.66) * 2.8, 0.0, 0.45)
    arr[..., 3] = arr[..., 3] * (1.0 - erode)
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), mode="RGBA")


def draw_centered_text(draw: ImageDraw.ImageDraw, cx: int, cy: int, text: str,
                       font, fill: tuple[int, int, int, int]):
    bbox = draw.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    draw.text((cx - tw / 2, cy - th / 2 - bbox[1]), text, font=font, fill=fill)


def gen_logo_kurogane():
    S = 1024
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    bg = (30, 34, 29, 185)
    chalk = (230, 226, 214, 255)
    amber = (184, 132, 40, 255)

    # Octagonal armor plate backing
    d.polygon([(308, 76), (716, 76), (912, 272), (912, 680),
               (716, 876), (308, 876), (112, 680), (112, 272)], fill=bg)

    # Stencil broken border
    segs = [
        ((328, 96), (696, 96)),
        ((744, 116), (888, 260)),
        ((892, 308), (892, 644)),
        ((872, 692), (728, 836)),
        ((696, 856), (328, 856)),
        ((280, 836), (136, 692)),
        ((132, 644), (132, 308)),
        ((152, 260), (296, 116)),
    ]
    for p0, p1 in segs:
        d.line([p0, p1], fill=chalk, width=28)

    # Corner hex bolts
    for bx, by in [(328, 168), (696, 168), (328, 784), (696, 784)]:
        d.ellipse((bx - 18, by - 18, bx + 18, by + 18), fill=amber)

    f_code = load_font(["ariblk.ttf", "impact.ttf", "arialbd.ttf"], 42)
    f_main = load_font(["ariblk.ttf", "impact.ttf", "arialbd.ttf"], 72)
    f_sub = load_font(["consolab.ttf", "courbd.ttf", "arialbd.ttf"], 40)

    draw_centered_text(d, 512, 168, "K H I - 0 1", f_code, amber)

    # Heavy industrial "K" + anvil bars
    d.polygon([(296, 248), (408, 248), (408, 632), (296, 632)], fill=chalk)
    d.polygon([(436, 416), (624, 248), (748, 248), (536, 436)], fill=chalk)
    d.polygon([(436, 448), (548, 448), (748, 632), (612, 632), (488, 512), (436, 512)], fill=chalk)
    d.rectangle((232, 408, 280, 472), fill=amber)
    d.rectangle((744, 408, 792, 472), fill=amber)
    d.rectangle((256, 672, 768, 684), fill=amber)

    draw_centered_text(d, 512, 742, "KUROGANE", f_main, chalk)
    draw_centered_text(d, 512, 956, "HEAVY INDUSTRIES", f_sub, chalk)

    out = img.resize((512, 512), Image.Resampling.LANCZOS)
    out = apply_stencil_weathering(out, 301)
    out.save(LOGO_DIR / "logo_kurogane.png", format="PNG", optimize=True)


def gen_logo_valkyria():
    S = 1024
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    bg = (28, 32, 36, 185)
    chalk = (232, 228, 218, 255)
    red = (201, 74, 41, 255)

    cx, cy, r = 512, 472, 392
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=bg)

    # Broken reticle arcs
    for a0, a1 in [(215, 260), (280, 325), (35, 80), (100, 145)]:
        d.arc((cx - r, cy - r, cx + r, cy + r), start=a0, end=a1, fill=chalk, width=28)

    # Cardinal reticle ticks
    d.line([(120, cy), (192, cy)], fill=red, width=28)
    d.line([(832, cy), (904, cy)], fill=red, width=28)
    d.line([(cx, 80), (cx, 148)], fill=red, width=28)
    d.line([(cx, 796), (cx, 864)], fill=red, width=28)

    # Inner dashed ring
    r2 = 300
    for deg in range(0, 360, 20):
        d.arc((cx - r2, cy - r2, cx + r2, cy + r2), start=deg, end=deg + 10, fill=(232, 228, 218, 140), width=8)

    # Armored twin-wing slats
    d.polygon([(176, 308), (404, 308), (452, 368), (224, 368)], fill=chalk)
    d.polygon([(216, 392), (436, 392), (472, 444), (264, 444)], fill=chalk)
    d.polygon([(268, 468), (452, 468), (484, 516), (316, 516)], fill=red)

    d.polygon([(848, 308), (620, 308), (572, 368), (800, 368)], fill=chalk)
    d.polygon([(808, 392), (588, 392), (552, 444), (760, 444)], fill=chalk)
    d.polygon([(756, 468), (572, 468), (540, 516), (708, 516)], fill=red)

    # Central heavy cannon & V-core
    d.polygon([(484, 204), (540, 204), (552, 564), (512, 672), (472, 564)], fill=chalk)
    d.rectangle((468, 244, 556, 272), fill=red)
    d.polygon([(388, 548), (468, 548), (512, 664), (556, 548), (636, 548), (512, 748)], fill=red)

    f_main = load_font(["ariblk.ttf", "impact.ttf", "arialbd.ttf"], 76)
    f_sub = load_font(["consolab.ttf", "courbd.ttf", "arialbd.ttf"], 38)
    draw_centered_text(d, 512, 926, "VALKYRIA", f_main, chalk)
    draw_centered_text(d, 512, 988, "ORDNANCE WORKS", f_sub, red)

    out = img.resize((512, 512), Image.Resampling.LANCZOS)
    out = apply_stencil_weathering(out, 302)
    out.save(LOGO_DIR / "logo_valkyria.png", format="PNG", optimize=True)


def gen_logo_strider():
    S = 1024
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    bg = (29, 34, 39, 185)
    chalk = (234, 230, 220, 255)
    yellow = (229, 169, 36, 255)

    # Diamond backing
    d.polygon([(512, 64), (912, 440), (512, 816), (112, 440)], fill=bg)

    # Stencil diamond brackets
    d.line([(488, 88), (136, 416)], fill=chalk, width=24)
    d.line([(536, 88), (888, 416)], fill=chalk, width=24)
    d.line([(136, 464), (488, 792)], fill=yellow, width=24)
    d.line([(888, 464), (536, 792)], fill=yellow, width=24)

    # Radar arc & sensor dot
    for deg in range(210, 330, 22):
        d.arc((256, 170, 768, 682), start=deg, end=deg + 14, fill=yellow, width=12)
    d.ellipse((492, 204, 532, 244), fill=yellow)

    # Reverse-joint stride silhouette
    d.polygon([(392, 288), (668, 288), (632, 356), (464, 356), (384, 452), (292, 452)], fill=chalk)
    d.polygon([(368, 436), (456, 436), (676, 572), (584, 572)], fill=yellow)
    d.ellipse((320, 420, 384, 484), fill=yellow)
    d.ellipse((340, 440, 364, 464), fill=bg)
    d.polygon([(564, 572), (680, 572), (532, 696), (328, 696), (368, 644), (504, 644)], fill=chalk)

    # Velocity chevron
    d.polygon([(696, 392), (764, 440), (696, 488), (664, 488), (728, 440), (664, 392)], fill=yellow)

    f_main = load_font(["ariblk.ttf", "impact.ttf", "arialbd.ttf"], 80)
    f_sub = load_font(["consolab.ttf", "courbd.ttf", "arialbd.ttf"], 42)
    draw_centered_text(d, 512, 898, "STRIDER", f_main, chalk)
    draw_centered_text(d, 512, 972, "DYNAMICS", f_sub, yellow)

    out = img.resize((512, 512), Image.Resampling.LANCZOS)
    out = apply_stencil_weathering(out, 303)
    out.save(LOGO_DIR / "logo_strider.png", format="PNG", optimize=True)


def gen_logo_ironclad():
    S = 1024
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    bg = (27, 29, 32, 195)
    chalk = (228, 224, 213, 255)
    rust = (184, 67, 42, 255)

    # Shield crest backing
    d.polygon([(192, 104), (832, 104), (872, 496), (512, 832), (152, 496)], fill=bg)

    # Broken shield border
    d.line([(220, 124), (804, 124)], fill=chalk, width=28)
    d.line([(832, 156), (856, 484)], fill=chalk, width=28)
    d.line([(836, 524), (536, 804)], fill=chalk, width=28)
    d.line([(488, 804), (188, 524)], fill=chalk, width=28)
    d.line([(168, 484), (192, 156)], fill=chalk, width=28)

    # Crossed ballistic shells (drawn on temp rotated layers)
    for angle in (38, -38):
        shell = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        sd = ImageDraw.Draw(shell)
        sd.rectangle((476, 196, 548, 588), fill=rust)
        sd.polygon([(476, 196), (512, 112), (548, 196)], fill=chalk)
        sd.rectangle((468, 572, 556, 600), fill=chalk)
        rot = shell.rotate(angle, center=(512, 436), resample=Image.Resampling.BICUBIC)
        img.alpha_composite(rot)

    d = ImageDraw.Draw(img)

    # Central Turn-Pick Metal Spike
    d.rectangle((416, 176, 608, 248), fill=chalk)
    d.rectangle((440, 264, 584, 312), fill=bg, outline=chalk, width=12)
    d.polygon([(456, 328), (568, 328), (568, 568), (512, 748), (456, 568)], fill=chalk)
    d.polygon([(500, 356), (524, 356), (524, 572), (512, 652), (500, 572)], fill=bg)

    # Ground impact shock bars
    d.polygon([(308, 648), (436, 648), (448, 676), (296, 676)], fill=rust)
    d.polygon([(588, 648), (716, 648), (728, 676), (576, 676)], fill=rust)

    f_main = load_font(["ariblk.ttf", "impact.ttf", "arialbd.ttf"], 76)
    f_sub = load_font(["consolab.ttf", "courbd.ttf", "arialbd.ttf"], 42)
    draw_centered_text(d, 512, 908, "IRONCLAD", f_main, chalk)
    draw_centered_text(d, 512, 978, "ARSENAL", f_sub, rust)

    out = img.resize((512, 512), Image.Resampling.LANCZOS)
    out = apply_stencil_weathering(out, 304)
    out.save(LOGO_DIR / "logo_ironclad.png", format="PNG", optimize=True)


def main():
    ensure_dirs()
    tasks = [
        ("env_concrete_wall.png", gen_env_concrete_wall),
        ("env_mud_asphalt.png", gen_env_mud_asphalt),
        ("env_rusted_container.png", gen_env_rusted_container),
        ("env_steel_girder.png", gen_env_steel_girder),
        ("env_sandbag.png", gen_env_sandbag),
        ("env_hazard_stripe.png", gen_env_hazard_stripe),
        ("at_armor_olive.png", gen_at_armor_olive),
        ("at_armor_gunmetal.png", gen_at_armor_gunmetal),
        ("at_armor_sand.png", gen_at_armor_sand),
        ("at_armor_darksteel.png", gen_at_armor_darksteel),
        ("at_muscle_striation_normal.png", gen_at_muscle_striation_normal),
        ("logos/logo_kurogane.png", gen_logo_kurogane),
        ("logos/logo_valkyria.png", gen_logo_valkyria),
        ("logos/logo_strider.png", gen_logo_strider),
        ("logos/logo_ironclad.png", gen_logo_ironclad),
    ]
    for name, fn in tasks:
        fn()
        print(f"[OK] generated assets/textures/{name}")


if __name__ == "__main__":
    main()
