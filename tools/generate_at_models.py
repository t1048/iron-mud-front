#!/usr/bin/env python3
"""
Procedural 3D AT (Armored Trooper) Model Generator for Iron Mud Front.

Generates 16 industrial low-to-mid poly glTF 2.0 binary (.glb) part models
under assets/models/at/ with strict glTF 2.0 compliance, outward CCW normals,
box/cylindrical UVs, 0.01m offset LogoDecal plates (UV 0..1), and exact joint
hierarchies compatible with LegSuspensionAnimator and TurnPickComponent.
"""

from __future__ import annotations

import json
import math
import struct
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

Vec2 = Tuple[float, float]
Vec3 = Tuple[float, float, float]
Quat = Tuple[float, float, float, float]  # (x, y, z, w)


# ---------------------------------------------------------------------------
# Vector / Quaternion / Matrix Math Helpers
# ---------------------------------------------------------------------------

def v_add(a: Vec3, b: Vec3) -> Vec3:
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def v_sub(a: Vec3, b: Vec3) -> Vec3:
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def v_mul(a: Vec3, s: float) -> Vec3:
    return (a[0] * s, a[1] * s, a[2] * s)


def v_dot(a: Vec3, b: Vec3) -> float:
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def v_cross(a: Vec3, b: Vec3) -> Vec3:
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def v_len(a: Vec3) -> float:
    return math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2])


def v_norm(a: Vec3) -> Vec3:
    length = v_len(a)
    if length < 1e-9:
        return (0.0, 1.0, 0.0)
    return (a[0] / length, a[1] / length, a[2] / length)


def v_lerp(a: Vec3, b: Vec3, t: float) -> Vec3:
    return (
        a[0] + (b[0] - a[0]) * t,
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
    )


def quat_from_axis_angle(axis: Vec3, angle_rad: float) -> Quat:
    ax = v_norm(axis)
    half = angle_rad * 0.5
    s = math.sin(half)
    return (ax[0] * s, ax[1] * s, ax[2] * s, math.cos(half))


def quat_from_euler_xyz(rx_deg: float = 0.0, ry_deg: float = 0.0, rz_deg: float = 0.0) -> Quat:
    qx = quat_from_axis_angle((1.0, 0.0, 0.0), math.radians(rx_deg))
    qy = quat_from_axis_angle((0.0, 1.0, 0.0), math.radians(ry_deg))
    qz = quat_from_axis_angle((0.0, 0.0, 1.0), math.radians(rz_deg))
    # Match Godot YXZ or standard intrinsic composition when single-axis is used;
    # for general composition apply Z then X then Y (Godot default Euler order YXZ: R = Ry * Rx * Rz)
    return quat_mul(qy, quat_mul(qx, qz))


def quat_mul(a: Quat, b: Quat) -> Quat:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    x = aw * bx + ax * bw + ay * bz - az * by
    y = aw * by - ax * bz + ay * bw + az * bx
    z = aw * bz + ax * by - ay * bx + az * bw
    w = aw * bw - ax * bx - ay * by - az * bz
    n = math.sqrt(x * x + y * y + z * z + w * w)
    if n < 1e-9:
        return (0.0, 0.0, 0.0, 1.0)
    return (x / n, y / n, z / n, w / n)


def quat_rotate_vec(q: Quat, v: Vec3) -> Vec3:
    qx, qy, qz, qw = q
    uv = v_cross((qx, qy, qz), v)
    uuv = v_cross((qx, qy, qz), uv)
    return v_add(v, v_add(v_mul(uv, 2.0 * qw), v_mul(uuv, 2.0)))


def quantize_f32_vec3(v: Vec3) -> Vec3:
    return struct.unpack("<fff", struct.pack("<fff", v[0], v[1], v[2]))


def quantize_unit_normal(n: Vec3) -> Vec3:
    qn = quantize_f32_vec3(v_norm(n))
    return quantize_f32_vec3(v_norm(qn))


# ---------------------------------------------------------------------------
# 2D Polygon Ear-Clipping Triangulator (for Arbitrary Mecha Silhouette Extrusions)
# ---------------------------------------------------------------------------

def _poly2d_signed_area(pts: Sequence[Vec2]) -> float:
    area = 0.0
    n = len(pts)
    for i in range(n):
        x0, y0 = pts[i]
        x1, y1 = pts[(i + 1) % n]
        area += x0 * y1 - x1 * y0
    return 0.5 * area


def _pt_in_tri2d(p: Vec2, a: Vec2, b: Vec2, c: Vec2) -> bool:
    def sign(p1: Vec2, p2: Vec2, p3: Vec2) -> float:
        return (p1[0] - p3[0]) * (p2[1] - p3[1]) - (p2[0] - p3[0]) * (p1[1] - p3[1])

    d1 = sign(p, a, b)
    d2 = sign(p, b, c)
    d3 = sign(p, c, a)
    has_neg = (d1 < -1e-7) or (d2 < -1e-7) or (d3 < -1e-7)
    has_pos = (d1 > 1e-7) or (d2 > 1e-7) or (d3 > 1e-7)
    return not (has_neg and has_pos)


def triangulate_polygon_2d(pts: Sequence[Vec2]) -> List[Tuple[int, int, int]]:
    """Returns index triples (i0, i1, i2) into `pts` with CCW 2D orientation."""
    n = len(pts)
    if n < 3:
        return []
    indices = list(range(n))
    if _poly2d_signed_area(pts) < 0.0:
        indices.reverse()

    tris: List[Tuple[int, int, int]] = []
    guard = 0
    while len(indices) > 3 and guard < n * n + 16:
        guard += 1
        ear_found = False
        m = len(indices)
        for idx in range(m):
            i_prev = indices[(idx - 1) % m]
            i_curr = indices[idx]
            i_next = indices[(idx + 1) % m]
            a, b, c = pts[i_prev], pts[i_curr], pts[i_next]
            cross = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
            if cross <= 1e-8:
                continue
            contains_other = False
            for j in indices:
                if j in (i_prev, i_curr, i_next):
                    continue
                if _pt_in_tri2d(pts[j], a, b, c):
                    contains_other = True
                    break
            if not contains_other:
                tris.append((i_prev, i_curr, i_next))
                indices.pop(idx)
                ear_found = True
                break
        if not ear_found:
            break

    if len(indices) == 3:
        tris.append((indices[0], indices[1], indices[2]))
    return tris


# ---------------------------------------------------------------------------
# Material Catalog (Exact Names Required by Spec)
# ---------------------------------------------------------------------------

MATERIAL_SPECS: Dict[str, dict] = {
    "ArmorMain": {
        "name": "ArmorMain",
        "pbrMetallicRoughness": {
            "baseColorFactor": [0.31, 0.35, 0.25, 1.0],
            "metallicFactor": 0.24,
            "roughnessFactor": 0.78,
        },
    },
    "ArmorFrame": {
        "name": "ArmorFrame",
        "pbrMetallicRoughness": {
            "baseColorFactor": [0.18, 0.20, 0.22, 1.0],
            "metallicFactor": 0.64,
            "roughnessFactor": 0.54,
        },
    },
    "SensorGlass": {
        "name": "SensorGlass",
        "pbrMetallicRoughness": {
            "baseColorFactor": [0.95, 0.46, 0.12, 1.0],
            "metallicFactor": 0.12,
            "roughnessFactor": 0.16,
        },
        "emissiveFactor": [0.92, 0.40, 0.08],
    },
    "TurnPickSteel": {
        "name": "TurnPickSteel",
        "pbrMetallicRoughness": {
            "baseColorFactor": [0.54, 0.57, 0.60, 1.0],
            "metallicFactor": 0.88,
            "roughnessFactor": 0.30,
        },
    },
    "MuscleFiber": {
        "name": "MuscleFiber",
        "pbrMetallicRoughness": {
            "baseColorFactor": [0.035, 0.038, 0.044, 1.0],
            "metallicFactor": 0.08,
            "roughnessFactor": 0.16,
        },
    },
    "MuscleTendon": {
        "name": "MuscleTendon",
        "pbrMetallicRoughness": {
            "baseColorFactor": [0.56, 0.54, 0.48, 1.0],
            "metallicFactor": 0.08,
            "roughnessFactor": 0.42,
        },
    },
    "AccentOrange": {
        "name": "AccentOrange",
        "pbrMetallicRoughness": {
            "baseColorFactor": [0.82, 0.36, 0.10, 1.0],
            "metallicFactor": 0.10,
            "roughnessFactor": 0.68,
        },
    },
    "LogoDecal": {
        "name": "LogoDecal",
        "pbrMetallicRoughness": {
            "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
            "metallicFactor": 0.08,
            "roughnessFactor": 0.62,
        },
        "alphaMode": "BLEND",
    },
}

MATERIAL_ORDER: List[str] = [
    "ArmorMain",
    "ArmorFrame",
    "SensorGlass",
    "TurnPickSteel",
    "MuscleFiber",
    "MuscleTendon",
    "AccentOrange",
    "LogoDecal",
]


# ---------------------------------------------------------------------------
# MeshBuilder: Multi-Material CAD-like Industrial Geometry Builder
# ---------------------------------------------------------------------------

@dataclass
class PrimitiveBucket:
    positions: List[Vec3] = field(default_factory=list)
    normals: List[Vec3] = field(default_factory=list)
    uvs: List[Vec2] = field(default_factory=list)
    indices: List[int] = field(default_factory=list)


def planar_uv_for_point(p: Vec3, n: Vec3, uv_scale: float = 0.85) -> Vec2:
    ax, ay, az = abs(n[0]), abs(n[1]), abs(n[2])
    if ax >= ay and ax >= az:
        u = -p[2] if n[0] > 0 else p[2]
        v = -p[1]
    elif ay >= ax and ay >= az:
        u = p[0]
        v = p[2] if n[1] > 0 else -p[2]
    else:
        u = -p[0] if n[2] < 0 else p[0]
        v = -p[1]
    return (u * uv_scale + 0.5, v * uv_scale + 0.5)


class MeshBuilder:
    def __init__(self) -> None:
        self.buckets: Dict[str, PrimitiveBucket] = {}

    def _bucket(self, material: str) -> PrimitiveBucket:
        if material not in MATERIAL_SPECS:
            raise ValueError(f"Unknown material '{material}'")
        if material not in self.buckets:
            self.buckets[material] = PrimitiveBucket()
        return self.buckets[material]

    def is_empty(self) -> bool:
        return not any(len(b.indices) > 0 for b in self.buckets.values())

    def add_raw_tri(
        self,
        material: str,
        p0: Vec3,
        p1: Vec3,
        p2: Vec3,
        n0: Vec3,
        n1: Vec3,
        n2: Vec3,
        uv0: Vec2,
        uv1: Vec2,
        uv2: Vec2,
    ) -> None:
        # Check non-degenerate and enforce outward CCW relative to average normal
        fn = v_cross(v_sub(p1, p0), v_sub(p2, p0))
        if v_len(fn) < 1e-9:
            return
        avg_n = v_add(n0, v_add(n1, n2))
        if v_dot(fn, avg_n) < 0.0:
            p1, p2 = p2, p1
            n1, n2 = n2, n1
            uv1, uv2 = uv2, uv1

        b = self._bucket(material)
        base = len(b.positions)
        b.positions.extend([quantize_f32_vec3(p0), quantize_f32_vec3(p1), quantize_f32_vec3(p2)])
        b.normals.extend([quantize_unit_normal(n0), quantize_unit_normal(n1), quantize_unit_normal(n2)])
        b.uvs.extend([uv0, uv1, uv2])
        b.indices.extend([base, base + 1, base + 2])

    def emit_convex_poly(
        self,
        material: str,
        verts: Sequence[Vec3],
        outward_hint: Vec3,
        uvs: Optional[Sequence[Vec2]] = None,
        uv_scale: float = 0.85,
    ) -> None:
        if len(verts) < 3:
            return
        pts = list(verts)
        uv_list = list(uvs) if uvs is not None else None

        # Find valid geometric normal
        raw_n = (0.0, 0.0, 0.0)
        for i in range(1, len(pts) - 1):
            cand = v_cross(v_sub(pts[i], pts[0]), v_sub(pts[i + 1], pts[0]))
            if v_len(cand) > 1e-9:
                raw_n = cand
                break
        if v_len(raw_n) < 1e-9:
            return

        if v_dot(raw_n, outward_hint) < 0.0:
            pts.reverse()
            if uv_list is not None:
                uv_list.reverse()
            raw_n = v_mul(raw_n, -1.0)

        n = quantize_unit_normal(raw_n)
        if uv_list is None:
            uv_list = [planar_uv_for_point(p, n, uv_scale) for p in pts]

        b = self._bucket(material)
        base = len(b.positions)
        for p, uv in zip(pts, uv_list):
            b.positions.append(quantize_f32_vec3(p))
            b.normals.append(n)
            b.uvs.append(uv)
        for i in range(1, len(pts) - 1):
            fn = v_cross(v_sub(pts[i], pts[0]), v_sub(pts[i + 1], pts[0]))
            if v_len(fn) < 1e-9:
                continue
            b.indices.extend([base, base + i, base + i + 1])

    def add_transformed_builder(
        self,
        other: "MeshBuilder",
        offset: Vec3 = (0.0, 0.0, 0.0),
        rot_euler_deg: Vec3 = (0.0, 0.0, 0.0),
        scale: Vec3 = (1.0, 1.0, 1.0),
    ) -> None:
        q = quat_from_euler_xyz(*rot_euler_deg)
        flip = (scale[0] * scale[1] * scale[2]) < 0.0
        inv_scale = (
            1.0 / scale[0] if abs(scale[0]) > 1e-8 else 1.0,
            1.0 / scale[1] if abs(scale[1]) > 1e-8 else 1.0,
            1.0 / scale[2] if abs(scale[2]) > 1e-8 else 1.0,
        )

        def xform_p(p: Vec3) -> Vec3:
            sp = (p[0] * scale[0], p[1] * scale[1], p[2] * scale[2])
            return v_add(quat_rotate_vec(q, sp), offset)

        def xform_n(n: Vec3) -> Vec3:
            sn = (n[0] * inv_scale[0], n[1] * inv_scale[1], n[2] * inv_scale[2])
            return quantize_unit_normal(quat_rotate_vec(q, sn))

        for mat, src in other.buckets.items():
            dst = self._bucket(mat)
            base = len(dst.positions)
            for p, n, uv in zip(src.positions, src.normals, src.uvs):
                dst.positions.append(quantize_f32_vec3(xform_p(p)))
                dst.normals.append(xform_n(n))
                dst.uvs.append(uv)
            for t in range(0, len(src.indices), 3):
                i0, i1, i2 = src.indices[t], src.indices[t + 1], src.indices[t + 2]
                if flip:
                    dst.indices.extend([base + i0, base + i2, base + i1])
                else:
                    dst.indices.extend([base + i0, base + i1, base + i2])

    # -- High-level Industrial Primitives --

    def add_chamfer_box(
        self,
        material: str,
        size: Vec3,
        center: Vec3 = (0.0, 0.0, 0.0),
        bevel: float = 0.025,
        rot_deg: Vec3 = (0.0, 0.0, 0.0),
    ) -> None:
        """Watertight 26-face chamfered armor block with crisp metallic edge bevels."""
        sx, sy, sz = size
        hx, hy, hz = sx * 0.5, sy * 0.5, sz * 0.5
        b = min(bevel, hx * 0.42, hy * 0.42, hz * 0.42)
        q = quat_from_euler_xyz(*rot_deg)

        def xf(p: Vec3) -> Vec3:
            return v_add(quat_rotate_vec(q, p), center)

        def xn(n: Vec3) -> Vec3:
            return quat_rotate_vec(q, n)

        if b < 1e-4:
            self.add_tapered_box(material, sx, sz, sx, sz, sy, center=center, rot_deg=rot_deg)
            return

        def vx(ix: int, iy: int, iz: int) -> Vec3:
            return xf((ix * hx, iy * (hy - b), iz * (hz - b)))

        def vy(ix: int, iy: int, iz: int) -> Vec3:
            return xf((ix * (hx - b), iy * hy, iz * (hz - b)))

        def vz(ix: int, iy: int, iz: int) -> Vec3:
            return xf((ix * (hx - b), iy * (hy - b), iz * hz))

        # 6 main axial faces
        for ix in (-1, 1):
            self.emit_convex_poly(
                material,
                [vx(ix, -1, -1), vx(ix, 1, -1), vx(ix, 1, 1), vx(ix, -1, 1)],
                xn((float(ix), 0.0, 0.0)),
            )
        for iy in (-1, 1):
            self.emit_convex_poly(
                material,
                [vy(-1, iy, -1), vy(1, iy, -1), vy(1, iy, 1), vy(-1, iy, 1)],
                xn((0.0, float(iy), 0.0)),
            )
        for iz in (-1, 1):
            self.emit_convex_poly(
                material,
                [vz(-1, -1, iz), vz(1, -1, iz), vz(1, 1, iz), vz(-1, 1, iz)],
                xn((0.0, 0.0, float(iz))),
            )

        # 12 edge bevel quads
        for ix in (-1, 1):
            for iy in (-1, 1):
                self.emit_convex_poly(
                    material,
                    [vx(ix, iy, -1), vx(ix, iy, 1), vy(ix, iy, 1), vy(ix, iy, -1)],
                    xn((float(ix), float(iy), 0.0)),
                )
        for iy in (-1, 1):
            for iz in (-1, 1):
                self.emit_convex_poly(
                    material,
                    [vy(-1, iy, iz), vy(1, iy, iz), vz(1, iy, iz), vz(-1, iy, iz)],
                    xn((0.0, float(iy), float(iz))),
                )
        for ix in (-1, 1):
            for iz in (-1, 1):
                self.emit_convex_poly(
                    material,
                    [vz(ix, -1, iz), vz(ix, 1, iz), vx(ix, 1, iz), vx(ix, -1, iz)],
                    xn((float(ix), 0.0, float(iz))),
                )

        # 8 corner bevel triangles
        for ix in (-1, 1):
            for iy in (-1, 1):
                for iz in (-1, 1):
                    self.emit_convex_poly(
                        material,
                        [vx(ix, iy, iz), vy(ix, iy, iz), vz(ix, iy, iz)],
                        xn((float(ix), float(iy), float(iz))),
                    )

    def add_tapered_box(
        self,
        material: str,
        bot_x: float,
        bot_z: float,
        top_x: float,
        top_z: float,
        height: float,
        center: Vec3 = (0.0, 0.0, 0.0),
        top_shift_x: float = 0.0,
        top_shift_z: float = 0.0,
        rot_deg: Vec3 = (0.0, 0.0, 0.0),
    ) -> None:
        """Sloped / tapered trapezoid armor block (glacis, flared shin, sloped turret)."""
        q = quat_from_euler_xyz(*rot_deg)
        hy = height * 0.5
        bx, bz = bot_x * 0.5, bot_z * 0.5
        tx, tz = top_x * 0.5, top_z * 0.5

        local_pts = [
            (-bx, -hy, -bz),  # 0 bot FL
            (bx, -hy, -bz),   # 1 bot FR
            (bx, -hy, bz),    # 2 bot RR
            (-bx, -hy, bz),   # 3 bot RL
            (-tx + top_shift_x, hy, -tz + top_shift_z),  # 4 top FL
            (tx + top_shift_x, hy, -tz + top_shift_z),   # 5 top FR
            (tx + top_shift_x, hy, tz + top_shift_z),    # 6 top RR
            (-tx + top_shift_x, hy, tz + top_shift_z),   # 7 top RL
        ]
        pts = [v_add(quat_rotate_vec(q, p), center) for p in local_pts]
        cx = sum(p[0] for p in pts) / 8.0
        cy = sum(p[1] for p in pts) / 8.0
        cz = sum(p[2] for p in pts) / 8.0
        centroid = (cx, cy, cz)

        faces = [
            (0, 1, 2, 3),  # bottom
            (4, 5, 6, 7),  # top
            (0, 1, 5, 4),  # front (-Z)
            (2, 3, 7, 6),  # back (+Z)
            (1, 2, 6, 5),  # right (+X)
            (3, 0, 4, 7),  # left (-X)
        ]
        for f in faces:
            f_pts = [pts[i] for i in f]
            fc = (
                sum(p[0] for p in f_pts) * 0.25,
                sum(p[1] for p in f_pts) * 0.25,
                sum(p[2] for p in f_pts) * 0.25,
            )
            self.emit_convex_poly(material, f_pts, v_sub(fc, centroid))

    def add_extruded_x(
        self,
        material: str,
        profile_zy: Sequence[Vec2],
        width_x: float,
        center: Vec3 = (0.0, 0.0, 0.0),
        rot_deg: Vec3 = (0.0, 0.0, 0.0),
    ) -> None:
        """Extrudes a 2D (z, y) side-silhouette polygon symmetrically along X."""
        if len(profile_zy) < 3:
            return
        pts2 = list(profile_zy)
        if _poly2d_signed_area(pts2) < 0.0:
            pts2.reverse()
        tris = triangulate_polygon_2d(pts2)
        hx = width_x * 0.5
        q = quat_from_euler_xyz(*rot_deg)

        def xf(p: Vec3) -> Vec3:
            return v_add(quat_rotate_vec(q, p), center)

        def xn(n: Vec3) -> Vec3:
            return quat_rotate_vec(q, n)

        # +X cap and -X cap
        n_pos_x = xn((1.0, 0.0, 0.0))
        n_neg_x = xn((-1.0, 0.0, 0.0))
        for i0, i1, i2 in tris:
            for sign_x, cap_n in ((1.0, n_pos_x), (-1.0, n_neg_x)):
                p0 = xf((sign_x * hx, pts2[i0][1], pts2[i0][0]))
                p1 = xf((sign_x * hx, pts2[i1][1], pts2[i1][0]))
                p2 = xf((sign_x * hx, pts2[i2][1], pts2[i2][0]))
                self.add_raw_tri(
                    material,
                    p0, p1, p2,
                    cap_n, cap_n, cap_n,
                    planar_uv_for_point(p0, cap_n),
                    planar_uv_for_point(p1, cap_n),
                    planar_uv_for_point(p2, cap_n),
                )

        # Perimeter quads
        m = len(pts2)
        for i in range(m):
            z0, y0 = pts2[i]
            z1, y1 = pts2[(i + 1) % m]
            dz, dy = z1 - z0, y1 - y0
            # For CCW in (z, y), outward 2D normal is (+dy, -dz) -> in 3D (0, -dz, +dy)
            out_n = xn((0.0, -dz, dy))
            quad = [
                xf((-hx, y0, z0)),
                xf((hx, y0, z0)),
                xf((hx, y1, z1)),
                xf((-hx, y1, z1)),
            ]
            self.emit_convex_poly(material, quad, out_n)

    def add_cylinder(
        self,
        material: str,
        r_bottom: float,
        r_top: float,
        length: float,
        center: Vec3 = (0.0, 0.0, 0.0),
        axis: str = "y",
        segments: int = 12,
        capped: bool = True,
        smooth: bool = True,
        rot_deg: Vec3 = (0.0, 0.0, 0.0),
    ) -> None:
        """Cylinder / cone / hex bolt along 'x', 'y', or 'z' with optional smooth shading."""
        segs = max(3, segments)
        hl = length * 0.5
        q = quat_from_euler_xyz(*rot_deg)

        def map_axis(u: float, v: float, w: float) -> Vec3:
            # w is along cylinder axis (-hl -> +hl)
            if axis == "x":
                local = (w, v, u)
            elif axis == "z":
                local = (u, v, w)
            else:
                local = (u, w, v)
            return quat_rotate_vec(q, local)

        slope_y = (r_bottom - r_top) / max(length, 1e-6)
        ring_bot: List[Vec3] = []
        ring_top: List[Vec3] = []
        radial_n: List[Vec3] = []

        for i in range(segs):
            ang = (2.0 * math.pi * i) / segs
            ca, sa = math.cos(ang), math.sin(ang)
            ring_bot.append(v_add(map_axis(ca * r_bottom, sa * r_bottom, -hl), center))
            ring_top.append(v_add(map_axis(ca * r_top, sa * r_top, hl), center))
            radial_n.append(v_norm(map_axis(ca, sa, slope_y)))

        for i in range(segs):
            j = (i + 1) % segs
            u0, u1 = i / segs, (i + 1) / segs
            p00, p10 = ring_bot[i], ring_bot[j]
            p01, p11 = ring_top[i], ring_top[j]
            if smooth:
                ni, nj = radial_n[i], radial_n[j]
                if r_bottom > 1e-6:
                    self.add_raw_tri(material, p00, p10, p11, ni, nj, nj, (u0, 1.0), (u1, 1.0), (u1, 0.0))
                if r_top > 1e-6:
                    self.add_raw_tri(material, p00, p11, p01, ni, nj, ni, (u0, 1.0), (u1, 0.0), (u0, 0.0))
            else:
                mid_ang = (2.0 * math.pi * (i + 0.5)) / segs
                fn = v_norm(map_axis(math.cos(mid_ang), math.sin(mid_ang), slope_y))
                if r_bottom > 1e-6 and r_top > 1e-6:
                    self.emit_convex_poly(material, [p00, p10, p11, p01], fn)
                elif r_bottom > 1e-6:
                    self.emit_convex_poly(material, [p00, p10, p11], fn)
                elif r_top > 1e-6:
                    self.emit_convex_poly(material, [p00, p11, p01], fn)

        if capped:
            if r_bottom > 1e-6:
                n_bot = v_norm(map_axis(0.0, 0.0, -1.0))
                self.emit_convex_poly(material, ring_bot, n_bot)
            if r_top > 1e-6:
                n_top = v_norm(map_axis(0.0, 0.0, 1.0))
                self.emit_convex_poly(material, ring_top, n_top)

    def add_hollow_tube(
        self,
        material: str,
        r_outer: float,
        r_inner: float,
        length: float,
        center: Vec3 = (0.0, 0.0, 0.0),
        axis: str = "z",
        segments: int = 14,
        smooth: bool = True,
        rot_deg: Vec3 = (0.0, 0.0, 0.0),
    ) -> None:
        """Hollow barrel / exhaust nozzle / wheel rim with real inner bore."""
        segs = max(4, segments)
        hl = length * 0.5
        ri = min(r_inner, r_outer * 0.9)
        q = quat_from_euler_xyz(*rot_deg)

        def map_axis(u: float, v: float, w: float) -> Vec3:
            if axis == "x":
                local = (w, v, u)
            elif axis == "z":
                local = (u, v, w)
            else:
                local = (u, w, v)
            return quat_rotate_vec(q, local)

        # Outer wall
        self.add_cylinder(
            material, r_outer, r_outer, length,
            center=center, axis=axis, segments=segs, capped=False, smooth=smooth, rot_deg=rot_deg
        )

        # Inner bore wall (normals pointing inward toward bore center) + annular end rings
        out_bot, out_top = [], []
        in_bot, in_top = [], []
        in_norms = []
        for i in range(segs):
            ang = (2.0 * math.pi * i) / segs
            ca, sa = math.cos(ang), math.sin(ang)
            out_bot.append(v_add(map_axis(ca * r_outer, sa * r_outer, -hl), center))
            out_top.append(v_add(map_axis(ca * r_outer, sa * r_outer, hl), center))
            in_bot.append(v_add(map_axis(ca * ri, sa * ri, -hl), center))
            in_top.append(v_add(map_axis(ca * ri, sa * ri, hl), center))
            in_norms.append(v_norm(map_axis(-ca, -sa, 0.0)))

        n_end_neg = v_norm(map_axis(0.0, 0.0, -1.0))
        n_end_pos = v_norm(map_axis(0.0, 0.0, 1.0))

        for i in range(segs):
            j = (i + 1) % segs
            u0, u1 = i / segs, (i + 1) / segs
            ni, nj = in_norms[i], in_norms[j]
            self.add_raw_tri(material, in_bot[i], in_top[j], in_bot[j], ni, nj, nj, (u0, 0.0), (u1, 1.0), (u1, 0.0))
            self.add_raw_tri(material, in_bot[i], in_top[i], in_top[j], ni, ni, nj, (u0, 0.0), (u0, 1.0), (u1, 1.0))
            # Annular caps
            self.emit_convex_poly(material, [out_bot[i], out_bot[j], in_bot[j], in_bot[i]], n_end_neg)
            self.emit_convex_poly(material, [out_top[i], out_top[j], in_top[j], in_top[i]], n_end_pos)

    def add_piston(
        self,
        p0: Vec3,
        p1: Vec3,
        r_housing: float = 0.045,
        r_rod: float = 0.024,
        mat_housing: str = "ArmorFrame",
        mat_rod: str = "TurnPickSteel",
    ) -> None:
        """Two-stage hydraulic actuator cylinder + polished steel rod between p0 and p1."""
        diff = v_sub(p1, p0)
        total_len = v_len(diff)
        if total_len < 1e-4:
            return
        d = v_norm(diff)
        # Build along +Y in temporary builder and orient to d
        up = (0.0, 1.0, 0.0)
        dot_ud = max(-1.0, min(1.0, v_dot(up, d)))
        if dot_ud > 0.9999:
            q = (0.0, 0.0, 0.0, 1.0)
        elif dot_ud < -0.9999:
            q = (1.0, 0.0, 0.0, 0.0)
        else:
            ax = v_norm(v_cross(up, d))
            q = quat_from_axis_angle(ax, math.acos(dot_ud))

        tmp = MeshBuilder()
        h_len = total_len * 0.56
        r_len = total_len * 0.54
        # Clevis caps
        tmp.add_cylinder(mat_housing, r_housing * 1.15, r_housing * 1.15, total_len * 0.08, (0.0, total_len * 0.04, 0.0), "y", 8, True, False)
        tmp.add_cylinder(mat_housing, r_housing, r_housing, h_len, (0.0, h_len * 0.5, 0.0), "y", 10, True, True)
        tmp.add_cylinder(mat_housing, r_housing * 1.12, r_housing * 1.12, total_len * 0.06, (0.0, h_len, 0.0), "y", 10, True, False)
        tmp.add_cylinder(mat_rod, r_rod, r_rod, r_len, (0.0, total_len - r_len * 0.5, 0.0), "y", 10, True, True)
        tmp.add_cylinder(mat_housing, r_rod * 1.45, r_rod * 1.45, total_len * 0.07, (0.0, total_len * 0.965, 0.0), "y", 8, True, False)

        for mat, src in tmp.buckets.items():
            dst = self._bucket(mat)
            base = len(dst.positions)
            for p, n, uv in zip(src.positions, src.normals, src.uvs):
                dst.positions.append(quantize_f32_vec3(v_add(quat_rotate_vec(q, p), p0)))
                dst.normals.append(quantize_unit_normal(quat_rotate_vec(q, n)))
                dst.uvs.append(uv)
            for idx in src.indices:
                dst.indices.append(base + idx)

    def add_hex_bolts(
        self,
        points: Sequence[Vec3],
        axis: str = "z",
        radius: float = 0.018,
        height: float = 0.016,
        material: str = "ArmorFrame",
    ) -> None:
        for pt in points:
            self.add_cylinder(material, radius, radius * 0.9, height, center=pt, axis=axis, segments=6, capped=True, smooth=False)

    def add_louvers(
        self,
        center: Vec3,
        width: float,
        height: float,
        slat_count: int = 5,
        depth: float = 0.03,
        facing: str = "+z",
        material: str = "ArmorFrame",
    ) -> None:
        """Industrial cooling louver grille slats."""
        # Frame border
        if facing in ("+z", "-z"):
            sz = 1.0 if facing == "+z" else -1.0
            self.add_chamfer_box(material, (width, height, depth * 0.6), center=center, bevel=0.008)
            for i in range(slat_count):
                t = (i + 0.5) / slat_count - 0.5
                sy_pos = center[1] + t * (height * 0.82)
                self.add_chamfer_box(
                    material,
                    (width * 0.88, (height / slat_count) * 0.48, depth),
                    center=(center[0], sy_pos, center[2] + sz * depth * 0.35),
                    bevel=0.004,
                    rot_deg=(sz * 24.0, 0.0, 0.0),
                )
        else:
            sx = 1.0 if facing == "+x" else -1.0
            self.add_chamfer_box(material, (depth * 0.6, height, width), center=center, bevel=0.008)
            for i in range(slat_count):
                t = (i + 0.5) / slat_count - 0.5
                sy_pos = center[1] + t * (height * 0.82)
                self.add_chamfer_box(
                    material,
                    (depth, (height / slat_count) * 0.48, width * 0.88),
                    center=(center[0] + sx * depth * 0.35, sy_pos, center[2]),
                    bevel=0.004,
                    rot_deg=(0.0, 0.0, -sx * 24.0),
                )

    def add_sensor_lens(
        self,
        center: Vec3,
        radius: float,
        depth: float = 0.05,
        axis: str = "z",
        forward_sign: float = -1.0,
        bezel_mat: str = "ArmorFrame",
        glass_mat: str = "SensorGlass",
    ) -> None:
        """Armored turret lens barrel + recessed glowing SensorGlass optic."""
        shift = depth * 0.32 * forward_sign
        if axis == "z":
            glass_c = (center[0], center[1], center[2] + shift)
        elif axis == "x":
            glass_c = (center[0] + shift, center[1], center[2])
        else:
            glass_c = (center[0], center[1] + shift, center[2])

        self.add_hollow_tube(bezel_mat, radius, radius * 0.74, depth, center=center, axis=axis, segments=14, smooth=True)
        self.add_cylinder(glass_mat, radius * 0.75, radius * 0.75, depth * 0.38, center=glass_c, axis=axis, segments=14, capped=True, smooth=True)

    def add_decal_plate(
        self,
        surface_point: Vec3,
        normal: Vec3,
        width: float,
        height: float,
        up_hint: Vec3 = (0.0, 1.0, 0.0),
        offset: float = 0.01,
    ) -> None:
        """
        Places a LogoDecal quad offset by 0.01m along `normal` from the armor surface,
        with UV strictly in [0, 1] reading upright & left-to-right when viewed from outside.
        """
        n = v_norm(normal)
        u_proj = v_sub(up_hint, v_mul(n, v_dot(up_hint, n)))
        if v_len(u_proj) < 1e-5:
            u_proj = (0.0, 0.0, -1.0)
        t_up = v_norm(u_proj)
        # Viewer looks along -n with up = t_up -> screen right = (-n) x t_up = t_up x n
        r_screen = v_norm(v_cross(t_up, n))

        c = v_add(surface_point, v_mul(n, offset))
        hw, hh = width * 0.5, height * 0.5

        tl = v_add(c, v_add(v_mul(r_screen, -hw), v_mul(t_up, hh)))
        bl = v_add(c, v_add(v_mul(r_screen, -hw), v_mul(t_up, -hh)))
        br = v_add(c, v_add(v_mul(r_screen, hw), v_mul(t_up, -hh)))
        tr = v_add(c, v_add(v_mul(r_screen, hw), v_mul(t_up, hh)))

        qn = quantize_unit_normal(n)
        self.add_raw_tri("LogoDecal", tl, bl, br, qn, qn, qn, (0.0, 0.0), (0.0, 1.0), (1.0, 1.0))
        self.add_raw_tri("LogoDecal", tl, br, tr, qn, qn, qn, (0.0, 0.0), (1.0, 1.0), (1.0, 0.0))

    def add_lofted_tube(
        self,
        material: str,
        rings: Sequence[Tuple[Vec3, float, float]],
        segments: int = 16,
        cap_start: bool = True,
        cap_end: bool = True,
        flute_amp: float = 0.0,
        flute_count: int = 0,
        uv_u_scale: float = 1.0,
        uv_v_scale: float = 1.0,
        dome_cap: float = 0.0,
    ) -> None:
        """
        Smooth multi-ring lofted organic tube / muscle-belly mesh builder.
        Each ring is (center: Vec3, radius_x: float, radius_z: float).
        Produces continuous smooth vertex normals and fiber-aligned UVs (V along spine).
        """
        n_rings = len(rings)
        if n_rings < 2:
            return
        segs = max(6, segments)

        # Spine tangents and cumulative arc-length V coordinates
        tangents: List[Vec3] = []
        v_coords: List[float] = [0.0]
        for k in range(n_rings):
            if k == 0:
                t = v_sub(rings[1][0], rings[0][0])
            elif k == n_rings - 1:
                t = v_sub(rings[-1][0], rings[-2][0])
            else:
                t = v_sub(rings[k + 1][0], rings[k - 1][0])
            tangents.append(v_norm(t))
            if k > 0:
                v_coords.append(v_coords[-1] + v_len(v_sub(rings[k][0], rings[k - 1][0])))
        total_arc = max(v_coords[-1], 1e-6)
        v_normed = [(vc / total_arc) * uv_v_scale for vc in v_coords]

        # Build ring vertices
        ring_verts: List[List[Vec3]] = []
        for k, (center, rx, rz) in enumerate(rings):
            tk = tangents[k]
            ref = (1.0, 0.0, 0.0) if abs(tk[0]) < 0.9 else (0.0, 0.0, 1.0)
            ax_x = v_norm(v_sub(ref, v_mul(tk, v_dot(ref, tk))))
            ax_z = v_norm(v_cross(ax_x, tk))

            t_frac = k / float(n_rings - 1)
            flute_env = math.sin(math.pi * t_frac) if flute_amp > 0.0 and flute_count > 0 else 0.0

            verts_k: List[Vec3] = []
            for i in range(segs):
                ang = (2.0 * math.pi * i) / segs
                flute = 1.0 + flute_amp * flute_env * math.cos(flute_count * ang)
                px = math.cos(ang) * rx * flute
                pz = math.sin(ang) * rz * flute
                pt = v_add(center, v_add(v_mul(ax_x, px), v_mul(ax_z, pz)))
                verts_k.append(pt)
            ring_verts.append(verts_k)

        # Accumulate smooth outward normals from adjacent quads
        n_acc: List[List[Vec3]] = [[(0.0, 0.0, 0.0) for _ in range(segs)] for _ in range(n_rings)]
        for k in range(n_rings - 1):
            mid_c = v_lerp(rings[k][0], rings[k + 1][0], 0.5)
            for i in range(segs):
                j = (i + 1) % segs
                p00 = ring_verts[k][i]
                p10 = ring_verts[k][j]
                p11 = ring_verts[k + 1][j]
                p01 = ring_verts[k + 1][i]
                q_center = (
                    (p00[0] + p10[0] + p11[0] + p01[0]) * 0.25,
                    (p00[1] + p10[1] + p11[1] + p01[1]) * 0.25,
                    (p00[2] + p10[2] + p11[2] + p01[2]) * 0.25,
                )
                hint = v_sub(q_center, mid_c)
                fn = v_cross(v_sub(p10, p00), v_sub(p11, p00))
                if v_len(fn) < 1e-9:
                    fn = v_cross(v_sub(p11, p00), v_sub(p01, p00))
                if v_len(fn) < 1e-9:
                    continue
                if v_dot(fn, hint) < 0.0:
                    fn = v_mul(fn, -1.0)
                fn_u = v_norm(fn)
                n_acc[k][i] = v_add(n_acc[k][i], fn_u)
                n_acc[k][j] = v_add(n_acc[k][j], fn_u)
                n_acc[k + 1][j] = v_add(n_acc[k + 1][j], fn_u)
                n_acc[k + 1][i] = v_add(n_acc[k + 1][i], fn_u)

        ring_norms: List[List[Vec3]] = []
        for k in range(n_rings):
            norms_k: List[Vec3] = []
            for i in range(segs):
                nv = n_acc[k][i]
                if v_len(nv) < 1e-6:
                    nv = v_sub(ring_verts[k][i], rings[k][0])
                norms_k.append(v_norm(nv))
            ring_norms.append(norms_k)

        # Emit smooth lofted side triangles
        for k in range(n_rings - 1):
            v0, v1 = v_normed[k], v_normed[k + 1]
            for i in range(segs):
                j = (i + 1) % segs
                u0 = (i / float(segs)) * uv_u_scale
                u1 = ((i + 1) / float(segs)) * uv_u_scale
                p00, p10 = ring_verts[k][i], ring_verts[k][j]
                p11, p01 = ring_verts[k + 1][j], ring_verts[k + 1][i]
                n00, n10 = ring_norms[k][i], ring_norms[k][j]
                n11, n01 = ring_norms[k + 1][j], ring_norms[k + 1][i]
                self.add_raw_tri(material, p00, p10, p11, n00, n10, n11, (u0, v0), (u1, v0), (u1, v1))
                self.add_raw_tri(material, p00, p11, p01, n00, n11, n01, (u0, v0), (u1, v1), (u0, v1))

        # Start & end caps
        if cap_start and rings[0][1] > 1e-4 and rings[0][2] > 1e-4:
            n_start = v_mul(tangents[0], -1.0)
            if dome_cap > 1e-4:
                pole = v_add(rings[0][0], v_mul(n_start, dome_cap))
                for i in range(segs):
                    j = (i + 1) % segs
                    u0 = (i / float(segs)) * uv_u_scale
                    u1 = ((i + 1) / float(segs)) * uv_u_scale
                    self.add_raw_tri(
                        material, pole, ring_verts[0][j], ring_verts[0][i],
                        n_start, ring_norms[0][j], ring_norms[0][i],
                        (0.5 * (u0 + u1), 0.0), (u1, v_normed[0]), (u0, v_normed[0]),
                    )
            else:
                self.emit_convex_poly(material, ring_verts[0], n_start)

        if cap_end and rings[-1][1] > 1e-4 and rings[-1][2] > 1e-4:
            n_end = tangents[-1]
            if dome_cap > 1e-4:
                pole = v_add(rings[-1][0], v_mul(n_end, dome_cap))
                for i in range(segs):
                    j = (i + 1) % segs
                    u0 = (i / float(segs)) * uv_u_scale
                    u1 = ((i + 1) / float(segs)) * uv_u_scale
                    self.add_raw_tri(
                        material, pole, ring_verts[-1][i], ring_verts[-1][j],
                        n_end, ring_norms[-1][i], ring_norms[-1][j],
                        (0.5 * (u0 + u1), v_normed[-1]), (u0, v_normed[-1]), (u1, v_normed[-1]),
                    )
            else:
                self.emit_convex_poly(material, ring_verts[-1], n_end)


# ---------------------------------------------------------------------------
# glTF 2.0 Scene Hierarchy & Binary GLB Exporter + Validator
# ---------------------------------------------------------------------------

@dataclass
class GltfNodeDef:
    name: str
    mesh: Optional[MeshBuilder] = None
    translation: Vec3 = (0.0, 0.0, 0.0)
    rotation: Quat = (0.0, 0.0, 0.0, 1.0)
    children: List[int] = field(default_factory=list)


class GltfSceneBuilder:
    def __init__(self, asset_name: str) -> None:
        self.asset_name = asset_name
        self.nodes: List[GltfNodeDef] = []
        self.root_nodes: List[int] = []

    def add_node(
        self,
        name: str,
        mesh: Optional[MeshBuilder] = None,
        translation: Vec3 = (0.0, 0.0, 0.0),
        rot_deg: Vec3 = (0.0, 0.0, 0.0),
        parent: Optional[int] = None,
    ) -> int:
        q = quat_from_euler_xyz(*rot_deg)
        idx = len(self.nodes)
        self.nodes.append(GltfNodeDef(name=name, mesh=mesh, translation=translation, rotation=q))
        if parent is None:
            self.root_nodes.append(idx)
        else:
            self.nodes[parent].children.append(idx)
        return idx

    def export_glb(self, out_path: Path) -> dict:
        used_mats: List[str] = []
        for nd in self.nodes:
            if nd.mesh is not None:
                for m in MATERIAL_ORDER:
                    if m in nd.mesh.buckets and len(nd.mesh.buckets[m].indices) > 0:
                        if m not in used_mats:
                            used_mats.append(m)
        if not used_mats:
            used_mats = ["ArmorMain"]
        mat_to_idx = {m: i for i, m in enumerate(used_mats)}

        bin_blob = bytearray()
        buffer_views: List[dict] = []
        accessors: List[dict] = []
        meshes_json: List[dict] = []

        def align4() -> None:
            rem = len(bin_blob) % 4
            if rem != 0:
                bin_blob.extend(b"\x00" * (4 - rem))

        def push_accessor(raw_bytes: bytes, target: int, comp_type: int, count: int, acc_type: str, min_v=None, max_v=None) -> int:
            align4()
            bv_offset = len(bin_blob)
            bin_blob.extend(raw_bytes)
            bv_idx = len(buffer_views)
            buffer_views.append({
                "buffer": 0,
                "byteOffset": bv_offset,
                "byteLength": len(raw_bytes),
                "target": target,
            })
            acc_idx = len(accessors)
            acc = {
                "bufferView": bv_idx,
                "byteOffset": 0,
                "componentType": comp_type,
                "count": count,
                "type": acc_type,
            }
            if min_v is not None:
                acc["min"] = min_v
            if max_v is not None:
                acc["max"] = max_v
            accessors.append(acc)
            return acc_idx

        node_to_mesh_idx: Dict[int, int] = {}
        for node_idx, nd in enumerate(self.nodes):
            if nd.mesh is None or nd.mesh.is_empty():
                continue
            prims_json: List[dict] = []
            for mat_name in MATERIAL_ORDER:
                if mat_name not in nd.mesh.buckets:
                    continue
                b = nd.mesh.buckets[mat_name]
                if not b.indices:
                    continue
                v_count = len(b.positions)
                pos_bytes = bytearray()
                nrm_bytes = bytearray()
                uv_bytes = bytearray()
                min_xyz = [float("inf"), float("inf"), float("inf")]
                max_xyz = [float("-inf"), float("-inf"), float("-inf")]

                for p, n, uv in zip(b.positions, b.normals, b.uvs):
                    pk_p = struct.pack("<fff", p[0], p[1], p[2])
                    up_p = struct.unpack("<fff", pk_p)
                    for k in range(3):
                        if up_p[k] < min_xyz[k]:
                            min_xyz[k] = up_p[k]
                        if up_p[k] > max_xyz[k]:
                            max_xyz[k] = up_p[k]
                    pos_bytes.extend(pk_p)
                    nrm_bytes.extend(struct.pack("<fff", n[0], n[1], n[2]))
                    uv_bytes.extend(struct.pack("<ff", uv[0], uv[1]))

                pos_acc = push_accessor(bytes(pos_bytes), 34962, 5126, v_count, "VEC3", min_xyz, max_xyz)
                nrm_acc = push_accessor(bytes(nrm_bytes), 34962, 5126, v_count, "VEC3")
                uv_acc = push_accessor(bytes(uv_bytes), 34962, 5126, v_count, "VEC2")

                if v_count <= 65535:
                    idx_bytes = struct.pack(f"<{len(b.indices)}H", *b.indices)
                    idx_comp = 5123  # UNSIGNED_SHORT
                else:
                    idx_bytes = struct.pack(f"<{len(b.indices)}I", *b.indices)
                    idx_comp = 5125  # UNSIGNED_INT
                idx_acc = push_accessor(idx_bytes, 34963, idx_comp, len(b.indices), "SCALAR")

                prims_json.append({
                    "attributes": {
                        "POSITION": pos_acc,
                        "NORMAL": nrm_acc,
                        "TEXCOORD_0": uv_acc,
                    },
                    "indices": idx_acc,
                    "material": mat_to_idx[mat_name],
                    "mode": 4,
                })

            if prims_json:
                mesh_idx = len(meshes_json)
                meshes_json.append({
                    "name": f"{nd.name}_Mesh",
                    "primitives": prims_json,
                })
                node_to_mesh_idx[node_idx] = mesh_idx

        nodes_json: List[dict] = []
        for idx, nd in enumerate(self.nodes):
            entry: dict = {"name": nd.name}
            if idx in node_to_mesh_idx:
                entry["mesh"] = node_to_mesh_idx[idx]
            if v_len(nd.translation) > 1e-7:
                entry["translation"] = [round(nd.translation[0], 6), round(nd.translation[1], 6), round(nd.translation[2], 6)]
            qx, qy, qz, qw = nd.rotation
            if abs(qx) > 1e-7 or abs(qy) > 1e-7 or abs(qz) > 1e-7 or abs(qw - 1.0) > 1e-7:
                entry["rotation"] = [round(qx, 7), round(qy, 7), round(qz, 7), round(qw, 7)]
            if nd.children:
                entry["children"] = list(nd.children)
            nodes_json.append(entry)

        align4()
        gltf_dict = {
            "asset": {
                "version": "2.0",
                "generator": "IronMudFront Procedural AT Modeler 1.0",
            },
            "scene": 0,
            "scenes": [
                {
                    "name": self.asset_name,
                    "nodes": list(self.root_nodes),
                }
            ],
            "nodes": nodes_json,
            "meshes": meshes_json,
            "materials": [MATERIAL_SPECS[m] for m in used_mats],
            "accessors": accessors,
            "bufferViews": buffer_views,
            "buffers": [
                {
                    "byteLength": len(bin_blob),
                }
            ],
        }

        json_raw = json.dumps(gltf_dict, separators=(",", ":")).encode("utf-8")
        json_pad = (4 - (len(json_raw) % 4)) % 4
        json_chunk = json_raw + (b" " * json_pad)

        bin_pad = (4 - (len(bin_blob) % 4)) % 4
        bin_chunk = bytes(bin_blob) + (b"\x00" * bin_pad)

        total_length = 12 + 8 + len(json_chunk) + 8 + len(bin_chunk)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        with out_path.open("wb") as f:
            f.write(struct.pack("<III", 0x46546C67, 2, total_length))
            f.write(struct.pack("<II", len(json_chunk), 0x4E4F534A))
            f.write(json_chunk)
            f.write(struct.pack("<II", len(bin_chunk), 0x004E4942))
            f.write(bin_chunk)

        return validate_glb_file(out_path)


def validate_glb_file(glb_path: Path) -> dict:
    """
    Strictly parses the binary .glb from disk, validates glTF 2.0 chunks,
    buffer bounds, index ranges, unit normals, UV ranges, CCW winding, LogoDecal
    presence, world-space bounding box, and named socket coordinates.
    """
    data = glb_path.read_bytes()
    if len(data) < 28:
        raise AssertionError(f"{glb_path.name}: file too small")
    magic, version, total_len = struct.unpack_from("<III", data, 0)
    assert magic == 0x46546C67, f"{glb_path.name}: bad magic"
    assert version == 2, f"{glb_path.name}: bad version {version}"
    assert total_len == len(data), f"{glb_path.name}: length mismatch ({total_len} != {len(data)})"

    j_len, j_type = struct.unpack_from("<II", data, 12)
    assert j_type == 0x4E4F534A and j_len % 4 == 0
    gltf = json.loads(data[20 : 20 + j_len].decode("utf-8"))

    b_off = 20 + j_len
    b_len, b_type = struct.unpack_from("<II", data, b_off)
    assert b_type == 0x004E4942 and b_len % 4 == 0
    bin_buf = data[b_off + 8 : b_off + 8 + b_len]
    assert b_off + 8 + b_len == total_len

    mat_names = [m["name"] for m in gltf.get("materials", [])]
    assert "LogoDecal" in mat_names, f"{glb_path.name}: missing LogoDecal material!"
    assert "ArmorMain" in mat_names, f"{glb_path.name}: missing ArmorMain material!"

    bvs = gltf["bufferViews"]
    accs = gltf["accessors"]

    def read_acc(acc_idx: int):
        acc = accs[acc_idx]
        bv = bvs[acc["bufferView"]]
        start = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
        count = acc["count"]
        ctype = acc["componentType"]
        atype = acc["type"]
        assert start % 4 == 0
        if ctype == 5126 and atype == "VEC3":
            end = start + count * 12
            assert end <= len(bin_buf)
            return [struct.unpack_from("<fff", bin_buf, start + i * 12) for i in range(count)]
        if ctype == 5126 and atype == "VEC2":
            end = start + count * 8
            assert end <= len(bin_buf)
            return [struct.unpack_from("<ff", bin_buf, start + i * 8) for i in range(count)]
        if ctype == 5123 and atype == "SCALAR":
            end = start + count * 2
            assert end <= len(bin_buf)
            return list(struct.unpack_from(f"<{count}H", bin_buf, start))
        if ctype == 5125 and atype == "SCALAR":
            end = start + count * 4
            assert end <= len(bin_buf)
            return list(struct.unpack_from(f"<{count}I", bin_buf, start))
        raise AssertionError(f"Unsupported accessor {ctype}/{atype}")

    # Traverse scene tree to compute exact world-space AABB and sockets
    world_min = [float("inf"), float("inf"), float("inf")]
    world_max = [float("-inf"), float("-inf"), float("-inf")]
    total_verts = 0
    total_tris = 0
    decal_tris = 0
    sockets: Dict[str, Vec3] = {}
    node_names: List[str] = []

    nodes = gltf["nodes"]
    meshes = gltf["meshes"]

    def visit(n_idx: int, parent_pos: Vec3, parent_q: Quat) -> None:
        nonlocal total_verts, total_tris, decal_tris
        nd = nodes[n_idx]
        name = nd.get("name", f"node_{n_idx}")
        node_names.append(name)
        loc_t: Vec3 = tuple(nd.get("translation", [0.0, 0.0, 0.0]))  # type: ignore
        loc_q: Quat = tuple(nd.get("rotation", [0.0, 0.0, 0.0, 1.0]))  # type: ignore

        w_pos = v_add(parent_pos, quat_rotate_vec(parent_q, loc_t))
        w_q = quat_mul(parent_q, loc_q)

        if name.startswith("Socket_") or name == "TurnPickSpike":
            if name not in sockets:
                key = name
            else:
                dup_i = 2
                while f"{name}#{dup_i}" in sockets:
                    dup_i += 1
                key = f"{name}#{dup_i}"
            sockets[key] = (round(w_pos[0], 4), round(w_pos[1], 4), round(w_pos[2], 4))

        if "mesh" in nd:
            m_def = meshes[nd["mesh"]]
            for prim in m_def["primitives"]:
                attrs = prim["attributes"]
                pos_list = read_acc(attrs["POSITION"])
                nrm_list = read_acc(attrs["NORMAL"])
                uv_list = read_acc(attrs["TEXCOORD_0"])
                idx_list = read_acc(prim["indices"])
                mat_name = mat_names[prim["material"]]

                assert len(pos_list) == len(nrm_list) == len(uv_list)
                assert len(idx_list) > 0 and len(idx_list) % 3 == 0
                assert max(idx_list) < len(pos_list) and min(idx_list) >= 0

                # Validate POSITION min/max
                p_acc = accs[attrs["POSITION"]]
                for axis_i in range(3):
                    vals = [p[axis_i] for p in pos_list]
                    assert abs(min(vals) - p_acc["min"][axis_i]) < 1e-5
                    assert abs(max(vals) - p_acc["max"][axis_i]) < 1e-5

                # Validate unit normals & finite UVs
                for n, uv in zip(nrm_list, uv_list):
                    n_len = math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2])
                    assert abs(n_len - 1.0) < 2e-3, f"{glb_path.name}: unnormalized normal {n_len}"
                    assert math.isfinite(uv[0]) and math.isfinite(uv[1])
                    if mat_name == "LogoDecal":
                        assert -1e-4 <= uv[0] <= 1.0001 and -1e-4 <= uv[1] <= 1.0001

                # Validate CCW winding vs vertex normals
                for t in range(0, len(idx_list), 3):
                    i0, i1, i2 = idx_list[t], idx_list[t + 1], idx_list[t + 2]
                    p0, p1, p2 = pos_list[i0], pos_list[i1], pos_list[i2]
                    fn = v_cross(v_sub(p1, p0), v_sub(p2, p0))
                    assert v_len(fn) > 1e-10, f"{glb_path.name}: degenerate triangle"
                    avg_n = v_add(nrm_list[i0], v_add(nrm_list[i1], nrm_list[i2]))
                    assert v_dot(fn, avg_n) > 0.0, f"{glb_path.name}: inverted triangle winding!"

                # Transform to world for AABB
                for p in pos_list:
                    wp = v_add(w_pos, quat_rotate_vec(w_q, p))
                    for k in range(3):
                        world_min[k] = min(world_min[k], wp[k])
                        world_max[k] = max(world_max[k], wp[k])

                total_verts += len(pos_list)
                tri_cnt = len(idx_list) // 3
                total_tris += tri_cnt
                if mat_name == "LogoDecal":
                    decal_tris += tri_cnt

        for c_idx in nd.get("children", []):
            visit(c_idx, w_pos, w_q)

    for r_idx in gltf["scenes"][0]["nodes"]:
        visit(r_idx, (0.0, 0.0, 0.0), (0.0, 0.0, 0.0, 1.0))

    assert decal_tris >= 2, f"{glb_path.name}: no LogoDecal triangles!"
    size = [round(world_max[k] - world_min[k], 4) for k in range(3)]
    return {
        "file": glb_path.name,
        "bytes": total_len,
        "verts": total_verts,
        "tris": total_tris,
        "decal_tris": decal_tris,
        "materials": mat_names,
        "nodes": node_names,
        "bbox_min": [round(x, 4) for x in world_min],
        "bbox_max": [round(x, 4) for x in world_max],
        "size": size,
        "sockets": sockets,
    }


# ---------------------------------------------------------------------------
# Section 2: Torsos (3), Heads (3), Arms (3)
# ---------------------------------------------------------------------------

def build_torso_assault(out_dir: Path) -> dict:
    """黒鉄重工: 角張った主力AT胴体・コックピットハッチ・排気ダクト"""
    scene = GltfSceneBuilder("torso_assault")
    m = MeshBuilder()

    # Waist turret ring & armored lower belly block (origin = waist joint y=0)
    m.add_cylinder("ArmorFrame", 0.48, 0.50, 0.12, center=(0.0, 0.04, 0.0), axis="y", segments=16, smooth=False)
    m.add_chamfer_box("ArmorFrame", (0.98, 0.24, 0.86), center=(0.0, 0.18, 0.0), bevel=0.03)

    # Main angular Kurogane hull core
    hull_profile_zy = [
        (-0.48, 0.24),
        (0.48, 0.24),
        (0.52, 0.96),
        (0.14, 1.04),
        (-0.36, 1.00),
        (-0.62, 0.64),
        (-0.58, 0.34),
    ]
    m.add_extruded_x("ArmorMain", hull_profile_zy, width_x=1.28, center=(0.0, 0.0, 0.0))

    # Shoulder mount side sponsons & collar rings
    for sx in (-1.0, 1.0):
        m.add_chamfer_box("ArmorMain", (0.20, 0.54, 0.74), center=(sx * 0.68, 0.72, -0.02), bevel=0.03)
        m.add_cylinder("ArmorFrame", 0.19, 0.19, 0.12, center=(sx * 0.78, 0.80, 0.0), axis="x", segments=12)
        m.add_louvers((sx * 0.65, 0.42, 0.18), width=0.34, height=0.18, slat_count=4, facing="+x" if sx > 0 else "-x")

    # Sloped Cockpit Hatch (center-front) with hinges, grab handles & armored vision slit
    m.add_chamfer_box(
        "ArmorMain", (0.74, 0.46, 0.16),
        center=(0.0, 0.66, -0.56), bevel=0.025, rot_deg=(-28.0, 0.0, 0.0)
    )
    # Cockpit armored visor hood & glowing slit
    m.add_chamfer_box("ArmorFrame", (0.52, 0.11, 0.12), center=(0.0, 0.76, -0.60), bevel=0.015, rot_deg=(-12.0, 0.0, 0.0))
    m.add_chamfer_box("SensorGlass", (0.42, 0.045, 0.04), center=(0.0, 0.75, -0.65), bevel=0.005, rot_deg=(-12.0, 0.0, 0.0))
    # Hatch hinges & grab bar
    for sx in (-0.24, 0.24):
        m.add_chamfer_box("ArmorFrame", (0.07, 0.08, 0.10), center=(sx, 0.89, -0.44), bevel=0.01)
    m.add_cylinder("TurnPickSteel", 0.014, 0.014, 0.34, center=(0.0, 0.50, -0.66), axis="x", segments=8)

    # Bolted lower-front reactive chest armor blocks (left & right)
    for sx in (-1.0, 1.0):
        m.add_chamfer_box("ArmorMain", (0.34, 0.32, 0.14), center=(sx * 0.44, 0.50, -0.56), bevel=0.02)
        m.add_hex_bolts(
            [
                (sx * 0.33, 0.60, -0.63),
                (sx * 0.55, 0.60, -0.63),
                (sx * 0.33, 0.40, -0.63),
                (sx * 0.55, 0.40, -0.63),
            ],
            axis="z",
        )

    # Neck turret collar ring
    m.add_cylinder("ArmorFrame", 0.26, 0.24, 0.08, center=(0.0, 1.02, -0.04), axis="y", segments=14)

    # Heavy Diesel Backpack + Twin Angled Exhaust Ducts + Fuel Canisters
    m.add_chamfer_box("ArmorFrame", (0.98, 0.72, 0.44), center=(0.0, 0.62, 0.66), bevel=0.035)
    m.add_chamfer_box("ArmorMain", (0.88, 0.56, 0.16), center=(0.0, 0.64, 0.88), bevel=0.025)
    m.add_louvers((0.0, 0.42, 0.96), width=0.56, height=0.20, slat_count=5, facing="+z")
    for sx in (-0.32, 0.32):
        # Angled exhaust shroud & hollow exhaust stack
        m.add_chamfer_box("ArmorFrame", (0.18, 0.24, 0.20), center=(sx, 0.96, 0.72), bevel=0.02, rot_deg=(18.0, 0.0, 0.0))
        m.add_hollow_tube("TurnPickSteel", 0.068, 0.048, 0.28, center=(sx, 1.12, 0.78), axis="y", segments=12, rot_deg=(20.0, 0.0, 0.0))
        # Lower cylindrical oil/fuel reserve drum
        m.add_cylinder("ArmorFrame", 0.11, 0.11, 0.36, center=(sx * 1.15, 0.26, 0.74), axis="x", segments=12)

    # Corporate LogoDecal plates (0.01m offset, UV 0..1)
    # 1) Front-left chest reactive plate (viewer's right, prominent 3/4 view)
    m.add_decal_plate((-0.44, 0.50, -0.63), normal=(0.0, 0.0, -1.0), width=0.24, height=0.24)
    # 2) Rear backpack center plate
    m.add_decal_plate((0.0, 0.74, 0.96), normal=(0.0, 0.0, 1.0), width=0.26, height=0.26)

    root = scene.add_node("TorsoAssault", mesh=m)
    scene.add_node("Socket_Neck", translation=(0.0, 1.02, -0.04), parent=root)
    scene.add_node("Socket_Shoulder_R", translation=(0.82, 0.80, 0.0), parent=root)
    scene.add_node("Socket_Shoulder_L", translation=(-0.82, 0.80, 0.0), parent=root)
    return scene.export_glb(out_dir / "torso_assault.glb")


def build_torso_heavy(out_dir: Path) -> dict:
    """ヴァルキリア重機: 重装甲砲塔型胴体・増加装甲・大型ラジエーター"""
    scene = GltfSceneBuilder("torso_heavy")
    m = MeshBuilder()

    # Massive armored turret ring gear & lower cradle
    m.add_cylinder("ArmorFrame", 0.68, 0.72, 0.14, center=(0.0, 0.05, 0.0), axis="y", segments=18, smooth=False)
    m.add_chamfer_box("ArmorFrame", (1.36, 0.22, 1.32), center=(0.0, 0.18, 0.06), bevel=0.03)

    # Low-slung sloped composite tank-turret core
    turret_zy = [
        (-0.78, 0.22),
        (0.86, 0.22),
        (0.96, 0.80),
        (0.18, 0.88),
        (-0.48, 0.84),
        (-0.92, 0.52),
    ]
    m.add_extruded_x("ArmorMain", turret_zy, width_x=1.56, center=(0.0, 0.0, 0.0))

    # Wedge-angled front composite cheek blocks + 3-tube smoke dischargers
    for sx in (-1.0, 1.0):
        m.add_chamfer_box(
            "ArmorMain", (0.48, 0.44, 0.36),
            center=(sx * 0.54, 0.54, -0.74), bevel=0.03, rot_deg=(-14.0, sx * -16.0, 0.0)
        )
        # 3 smoke grenade launcher tubes
        for idx, ( dy, dz, ang ) in enumerate([(0.06, -0.04, -22.0), (0.14, 0.02, -32.0), (0.06, 0.08, -18.0)]):
            m.add_hollow_tube(
                "ArmorFrame", 0.038, 0.026, 0.18,
                center=(sx * (0.76 + idx * 0.03), 0.66 + dy, -0.58 + dz),
                axis="z", segments=10, rot_deg=(ang, sx * -20.0, 0.0)
            )

    # Center armored driver/gunner direct-vision block
    m.add_chamfer_box("ArmorFrame", (0.50, 0.22, 0.22), center=(0.0, 0.56, -0.84), bevel=0.02)
    m.add_chamfer_box("SensorGlass", (0.36, 0.065, 0.05), center=(0.0, 0.58, -0.94), bevel=0.006)

    # Spaced Applique Side Armor Skirts (増加装甲) + standoff brackets & hex bolts + Shoulder trunnions
    for sx in (-1.0, 1.0):
        # Standoff struts
        for sz in (-0.36, 0.28):
            m.add_chamfer_box("ArmorFrame", (0.14, 0.12, 0.12), center=(sx * 0.80, 0.54, sz), bevel=0.01)
        # Heavy spaced armor plate
        m.add_chamfer_box("ArmorMain", (0.10, 0.54, 1.24), center=(sx * 0.88, 0.56, -0.02), bevel=0.022)
        m.add_hex_bolts(
            [
                (sx * 0.935, 0.74, -0.46),
                (sx * 0.935, 0.74, 0.42),
                (sx * 0.935, 0.38, -0.46),
                (sx * 0.935, 0.38, 0.42),
            ],
            axis="x",
        )
        # Heavy shoulder mount collar outside applique armor
        m.add_cylinder("ArmorFrame", 0.22, 0.22, 0.12, center=(sx * 0.96, 0.66, -0.06), axis="x", segments=14)

    # Rear Turret Bustle + Oversized Dual Industrial Radiators (大型ラジエーター) + Coolant Pipes
    m.add_chamfer_box("ArmorMain", (1.42, 0.58, 0.56), center=(0.0, 0.58, 1.12), bevel=0.035)
    for sx in (-0.42, 0.42):
        # Radiator housing & finned louvers
        m.add_chamfer_box("ArmorFrame", (0.52, 0.44, 0.22), center=(sx, 0.58, 1.44), bevel=0.02)
        m.add_louvers((sx, 0.58, 1.55), width=0.44, height=0.36, slat_count=6, facing="+z")
        # Top armored coolant pipe loop
        m.add_cylinder("TurnPickSteel", 0.036, 0.036, 0.42, center=(sx, 0.86, 1.16), axis="z", segments=10)
        m.add_cylinder("ArmorFrame", 0.05, 0.05, 0.08, center=(sx, 0.86, 0.96), axis="z", segments=10)

    # Top sensor turret ring
    m.add_cylinder("ArmorFrame", 0.28, 0.26, 0.07, center=(0.0, 0.88, -0.12), axis="y", segments=14)

    # LogoDecal plates on left/right spaced applique armor & front-left glacis
    m.add_decal_plate((0.93, 0.56, -0.02), normal=(1.0, 0.0, 0.0), width=0.34, height=0.34)
    m.add_decal_plate((-0.93, 0.56, -0.02), normal=(-1.0, 0.0, 0.0), width=0.34, height=0.34)

    root = scene.add_node("TorsoHeavy", mesh=m)
    scene.add_node("Socket_Neck", translation=(0.0, 0.88, -0.12), parent=root)
    scene.add_node("Socket_Shoulder_R", translation=(0.98, 0.66, -0.06), parent=root)
    scene.add_node("Socket_Shoulder_L", translation=(-0.98, 0.66, -0.06), parent=root)
    return scene.export_glb(out_dir / "torso_heavy.glb")


def build_torso_support(out_dir: Path) -> dict:
    """ストライダー技研: 軽量胴体・大型通信バックパック・修理用タンク"""
    scene = GltfSceneBuilder("torso_support")
    m = MeshBuilder()

    # Lightweight servo waist actuator & frame core
    m.add_cylinder("ArmorFrame", 0.40, 0.42, 0.14, center=(0.0, 0.05, 0.0), axis="y", segments=14)
    m.add_chamfer_box("ArmorFrame", (0.84, 0.30, 0.80), center=(0.0, 0.22, -0.02), bevel=0.025)

    # Sleek faceted Strider cockpit body
    cowl_zy = [
        (-0.52, 0.28),
        (0.42, 0.28),
        (0.46, 0.90),
        (0.06, 0.96),
        (-0.42, 0.92),
        (-0.74, 0.60),
    ]
    m.add_extruded_x("ArmorMain", cowl_zy, width_x=1.08, center=(0.0, 0.0, 0.0))

    # Forward nose canopy sensor strip & utility floodlights
    m.add_chamfer_box("ArmorFrame", (0.64, 0.18, 0.18), center=(0.0, 0.62, -0.68), bevel=0.02, rot_deg=(-18.0, 0.0, 0.0))
    m.add_chamfer_box("SensorGlass", (0.50, 0.07, 0.04), center=(0.0, 0.63, -0.77), bevel=0.005, rot_deg=(-18.0, 0.0, 0.0))
    for sx in (-0.40, 0.40):
        m.add_sensor_lens((sx, 0.78, -0.52), radius=0.055, depth=0.06, axis="z", forward_sign=-1.0)

    # Protective industrial roll-cage bars hugging nose canopy corners
    for sx in (-0.55, 0.55):
        m.add_piston((sx, 0.34, -0.68), (sx, 0.91, -0.40), r_housing=0.024, r_rod=0.020)
    m.add_cylinder("TurnPickSteel", 0.022, 0.022, 1.12, center=(0.0, 0.92, -0.40), axis="x", segments=8)

    # Shoulder outriggers
    for sx in (-1.0, 1.0):
        m.add_chamfer_box("ArmorFrame", (0.20, 0.40, 0.56), center=(sx * 0.60, 0.70, -0.02), bevel=0.02)
        m.add_cylinder("ArmorFrame", 0.17, 0.17, 0.10, center=(sx * 0.72, 0.74, -0.02), axis="x", segments=12)

    # Large Comms Backpack (大型通信バックパック) + Planar Radar Array + Antenna Mast
    m.add_chamfer_box("ArmorFrame", (0.92, 0.78, 0.46), center=(0.0, 0.66, 0.64), bevel=0.03)
    m.add_chamfer_box("ArmorMain", (0.50, 0.62, 0.18), center=(0.0, 0.70, 0.92), bevel=0.02)
    # Comms status lens & cooling grille
    m.add_sensor_lens((-0.14, 0.86, 1.01), radius=0.045, depth=0.04, axis="z", forward_sign=1.0)
    m.add_louvers((0.0, 0.52, 1.01), width=0.36, height=0.18, slat_count=4, facing="+z")
    # Folding comms dish / planar transceiver on top-left of backpack + tall whip mast on top-right
    m.add_cylinder("ArmorFrame", 0.035, 0.035, 0.24, center=(-0.30, 1.14, 0.70), axis="y", segments=8)
    m.add_chamfer_box("ArmorMain", (0.38, 0.24, 0.06), center=(-0.30, 1.28, 0.70), bevel=0.012, rot_deg=(-18.0, 22.0, 0.0))
    m.add_cylinder("ArmorFrame", 0.04, 0.03, 0.22, center=(0.34, 1.14, 0.74), axis="y", segments=8)
    m.add_cylinder("TurnPickSteel", 0.014, 0.006, 0.68, center=(0.34, 1.56, 0.74), axis="y", segments=8)

    # Twin Pressurized Repair-Agent Tanks (修理用タンク) strapped on backpack flanks
    for sx in (-0.42, 0.42):
        m.add_cylinder("ArmorMain", 0.14, 0.14, 0.66, center=(sx, 0.56, 0.88), axis="y", segments=14)
        # Dome caps & clamping bands
        m.add_cylinder("ArmorFrame", 0.145, 0.09, 0.08, center=(sx, 0.93, 0.88), axis="y", segments=14)
        m.add_cylinder("ArmorFrame", 0.09, 0.145, 0.08, center=(sx, 0.19, 0.88), axis="y", segments=14)
        for by in (0.38, 0.74):
            m.add_cylinder("TurnPickSteel", 0.15, 0.15, 0.04, center=(sx, by, 0.88), axis="y", segments=14)
        # Feed manifold pipe into lower frame
        m.add_piston((sx, 0.20, 0.82), (sx * 0.75, 0.24, 0.36), r_housing=0.032, r_rod=0.022)

    # Neck collar
    m.add_cylinder("ArmorFrame", 0.23, 0.22, 0.07, center=(0.0, 0.96, -0.10), axis="y", segments=14)

    # LogoDecal plates on front nose cowl & rear comms backpack
    m.add_decal_plate((0.0, 0.82, -0.56), normal=(0.0, 0.48, -0.88), width=0.26, height=0.22)
    m.add_decal_plate((0.0, 0.72, 1.01), normal=(0.0, 0.0, 1.0), width=0.22, height=0.22)

    root = scene.add_node("TorsoSupport", mesh=m)
    scene.add_node("Socket_Neck", translation=(0.0, 0.96, -0.10), parent=root)
    scene.add_node("Socket_Shoulder_R", translation=(0.74, 0.74, -0.02), parent=root)
    scene.add_node("Socket_Shoulder_L", translation=(-0.74, 0.74, -0.02), parent=root)
    return scene.export_glb(out_dir / "torso_support.glb")


def build_head_visor(out_dir: Path) -> dict:
    """黒鉄重工: ターレットレンズ付きバイザー頭部（ボトムズ風3連レンズ）"""
    scene = GltfSceneBuilder("head_visor")
    m = MeshBuilder()

    # Neck rotating ring & armored collar (origin = neck mount y=0)
    m.add_cylinder("ArmorFrame", 0.22, 0.24, 0.08, center=(0.0, 0.04, 0.0), axis="y", segments=14)

    # Dome-like faceted AT helmet shell (octagonal lower + tapered upper dome)
    m.add_cylinder("ArmorMain", 0.29, 0.28, 0.22, center=(0.0, 0.18, 0.0), axis="y", segments=12, smooth=False)
    m.add_cylinder("ArmorMain", 0.28, 0.21, 0.16, center=(0.0, 0.37, 0.01), axis="y", segments=12, smooth=False)
    m.add_cylinder("ArmorMain", 0.21, 0.09, 0.08, center=(0.0, 0.49, 0.02), axis="y", segments=12, smooth=False)

    # Forehead crest block & brow visor overhang
    m.add_chamfer_box("ArmorMain", (0.30, 0.14, 0.24), center=(0.0, 0.40, -0.14), bevel=0.02, rot_deg=(12.0, 0.0, 0.0))
    m.add_chamfer_box("ArmorFrame", (0.52, 0.15, 0.22), center=(0.0, 0.23, -0.20), bevel=0.02)
    # Recessed visor track slot
    m.add_chamfer_box("SensorGlass", (0.44, 0.05, 0.04), center=(0.0, 0.23, -0.30), bevel=0.005)

    # Iconic 3-Lens Rotating Turret Assembly on front visor plate!
    m.add_cylinder("ArmorFrame", 0.115, 0.12, 0.06, center=(0.04, 0.23, -0.31), axis="z", segments=14)
    # 1) Main large zoom lens (right-lower of turret)
    m.add_sensor_lens((0.085, 0.215, -0.365), radius=0.058, depth=0.08, axis="z", forward_sign=-1.0)
    # 2) Secondary medium wide-angle lens (left-lower)
    m.add_sensor_lens((-0.025, 0.205, -0.355), radius=0.040, depth=0.065, axis="z", forward_sign=-1.0)
    # 3) Top precision targeter lens
    m.add_sensor_lens((0.035, 0.285, -0.350), radius=0.030, depth=0.055, axis="z", forward_sign=-1.0)

    # Side ear sensor pods + stubby blade antenna on right ear
    for sx in (-1.0, 1.0):
        m.add_cylinder("ArmorFrame", 0.10, 0.10, 0.08, center=(sx * 0.29, 0.24, 0.02), axis="x", segments=10, smooth=False)
        m.add_hex_bolts([(sx * 0.335, 0.24, 0.02)], axis="x", radius=0.024)
    m.add_chamfer_box("ArmorFrame", (0.04, 0.12, 0.08), center=(0.31, 0.34, 0.06), bevel=0.008)
    m.add_tapered_box("TurnPickSteel", 0.02, 0.06, 0.012, 0.025, 0.34, center=(0.32, 0.56, 0.08), top_shift_z=0.04)

    # Rear neck cable conduit guard
    m.add_chamfer_box("ArmorFrame", (0.28, 0.16, 0.14), center=(0.0, 0.14, 0.26), bevel=0.02)

    # LogoDecal on forehead crest
    m.add_decal_plate((0.0, 0.42, -0.26), normal=(0.0, 0.22, -0.975), width=0.14, height=0.14)

    scene.add_node("HeadVisor", mesh=m)
    return scene.export_glb(out_dir / "head_visor.glb")


def build_head_heavy(out_dir: Path) -> dict:
    """ヴァルキリア重機: 低背重装甲センサーポッド"""
    scene = GltfSceneBuilder("head_heavy")
    m = MeshBuilder()

    # Wide armored cupola base ring
    m.add_cylinder("ArmorFrame", 0.28, 0.30, 0.07, center=(0.0, 0.035, 0.0), axis="y", segments=16, smooth=False)

    # Low-profile sloped citadel bunker shell
    m.add_tapered_box(
        "ArmorMain",
        bot_x=0.68, bot_z=0.66, top_x=0.52, top_z=0.48, height=0.26,
        center=(0.0, 0.19, 0.02), top_shift_z=0.05
    )
    # Heavy overhanging brow armor shield
    m.add_chamfer_box("ArmorMain", (0.62, 0.08, 0.24), center=(0.0, 0.30, -0.24), bevel=0.018, rot_deg=(8.0, 0.0, 0.0))

    # Recessed armored periscope slit + offset heavy coaxial thermal drum on right
    m.add_chamfer_box("ArmorFrame", (0.48, 0.12, 0.12), center=(-0.06, 0.18, -0.30), bevel=0.015)
    m.add_chamfer_box("SensorGlass", (0.36, 0.055, 0.04), center=(-0.06, 0.18, -0.35), bevel=0.005)
    m.add_chamfer_box("ArmorFrame", (0.18, 0.18, 0.22), center=(0.24, 0.19, -0.26), bevel=0.02)
    m.add_sensor_lens((0.24, 0.19, -0.37), radius=0.062, depth=0.06, axis="z", forward_sign=-1.0)

    # Bolted commander top hatch & heavy IFF armored stubs
    m.add_cylinder("ArmorFrame", 0.16, 0.15, 0.04, center=(-0.08, 0.34, 0.06), axis="y", segments=10, smooth=False)
    m.add_hex_bolts(
        [(-0.22, 0.325, -0.10), (0.22, 0.325, -0.10), (-0.22, 0.325, 0.20), (0.22, 0.325, 0.20)],
        axis="y",
    )
    m.add_cylinder("TurnPickSteel", 0.022, 0.014, 0.22, center=(0.22, 0.42, 0.18), axis="y", segments=8)

    # LogoDecal on top-front sloped brow shield
    m.add_decal_plate((-0.08, 0.34, -0.22), normal=(0.0, 0.98, -0.18), width=0.16, height=0.16, up_hint=(0.0, 0.0, 1.0))

    scene.add_node("HeadHeavy", mesh=m)
    return scene.export_glb(out_dir / "head_heavy.glb")


def build_head_recon(out_dir: Path) -> dict:
    """ストライダー技研: 広角レーダー＆アンテナ付き偵察頭部"""
    scene = GltfSceneBuilder("head_recon")
    m = MeshBuilder()

    # Gimballed neck servo mount
    m.add_cylinder("ArmorFrame", 0.20, 0.21, 0.08, center=(0.0, 0.04, 0.0), axis="y", segments=14)

    # Forward-swept aerodynamic/angular recon sensor hull
    recon_zy = [
        (-0.44, 0.10),
        (0.32, 0.08),
        (0.38, 0.32),
        (-0.08, 0.36),
        (-0.48, 0.22),
    ]
    m.add_extruded_x("ArmorMain", recon_zy, width_x=0.46, center=(0.0, 0.0, 0.0))

    # Compound wide-angle panoramic visor + angled side peripheral sensors
    m.add_chamfer_box("ArmorFrame", (0.42, 0.11, 0.14), center=(0.0, 0.18, -0.40), bevel=0.015)
    m.add_chamfer_box("SensorGlass", (0.36, 0.06, 0.05), center=(0.0, 0.18, -0.46), bevel=0.006)
    for sx in (-1.0, 1.0):
        m.add_chamfer_box("SensorGlass", (0.04, 0.055, 0.18), center=(sx * 0.23, 0.19, -0.28), bevel=0.005)
    # Left cheek laser target designator pod
    m.add_chamfer_box("ArmorFrame", (0.12, 0.12, 0.26), center=(-0.27, 0.20, -0.14), bevel=0.015)
    m.add_sensor_lens((-0.27, 0.20, -0.28), radius=0.042, depth=0.05, axis="z", forward_sign=-1.0)

    # Top Rotating Planar Phased-Array Radar Bar (広角レーダー)
    m.add_cylinder("ArmorFrame", 0.07, 0.07, 0.08, center=(0.0, 0.38, 0.04), axis="y", segments=10)
    m.add_chamfer_box("ArmorMain", (0.68, 0.11, 0.10), center=(0.0, 0.45, 0.04), bevel=0.015, rot_deg=(-8.0, 0.0, 0.0))
    m.add_chamfer_box("SensorGlass", (0.58, 0.05, 0.02), center=(0.0, 0.45, -0.01), bevel=0.004, rot_deg=(-8.0, 0.0, 0.0))

    # Dual Long Comms Whip & Blade Antennas on rear-right
    m.add_chamfer_box("ArmorFrame", (0.08, 0.10, 0.12), center=(0.20, 0.34, 0.24), bevel=0.01)
    m.add_cylinder("TurnPickSteel", 0.014, 0.005, 0.56, center=(0.21, 0.64, 0.26), axis="y", segments=8, rot_deg=(-10.0, 0.0, -6.0))
    m.add_cylinder("TurnPickSteel", 0.011, 0.004, 0.40, center=(0.17, 0.54, 0.31), axis="y", segments=8, rot_deg=(-18.0, 0.0, 4.0))

    # LogoDecal on sloped front-top sensor hood
    m.add_decal_plate((0.0, 0.29, -0.28), normal=(0.0, 0.94, -0.34), width=0.16, height=0.14, up_hint=(0.0, 0.0, 1.0))

    scene.add_node("HeadRecon", mesh=m)
    return scene.export_glb(out_dir / "head_recon.glb")


def build_arm_assault(out_dir: Path) -> dict:
    """黒鉄重工: 肩アーマー・前腕シールド・マニピュレータ（原点=右肩ジョイント, +X外側, -Z前方）"""
    scene = GltfSceneBuilder("arm_assault")
    m = MeshBuilder()

    # Shoulder ball/drum joint at (0, 0, 0)
    m.add_cylinder("ArmorFrame", 0.15, 0.15, 0.24, center=(0.04, 0.0, 0.0), axis="x", segments=12)

    # Iconic Kurogane heavy riveted shoulder pauldron (+X outer overhang)
    m.add_tapered_box(
        "ArmorMain",
        bot_x=0.46, bot_z=0.66, top_x=0.38, top_z=0.56, height=0.34,
        center=(0.14, 0.08, 0.0), top_shift_x=-0.04
    )
    # Rolled lower rim & lift ring on top of shoulder armor
    m.add_chamfer_box("ArmorFrame", (0.48, 0.06, 0.68), center=(0.15, -0.09, 0.0), bevel=0.012)
    m.add_hollow_tube("TurnPickSteel", 0.045, 0.025, 0.03, center=(0.12, 0.27, -0.14), axis="z", segments=10)
    m.add_hex_bolts(
        [(0.375, 0.16, -0.22), (0.375, 0.16, 0.22), (0.385, -0.02, -0.24), (0.385, -0.02, 0.24)],
        axis="x",
    )

    # Upper arm armored bicep + inner hydraulic line
    m.add_chamfer_box("ArmorFrame", (0.22, 0.34, 0.24), center=(0.08, -0.22, 0.0), bevel=0.02)
    m.add_chamfer_box("ArmorMain", (0.26, 0.24, 0.28), center=(0.09, -0.23, 0.0), bevel=0.02)

    # Elbow hinge drum & rear elbow guard at y = -0.42
    m.add_cylinder("ArmorFrame", 0.12, 0.12, 0.28, center=(0.14, -0.42, 0.0), axis="x", segments=12)
    m.add_chamfer_box("ArmorMain", (0.24, 0.18, 0.14), center=(0.14, -0.42, 0.12), bevel=0.02)

    # Forearm extending forward (-Z) offset slightly +X so weapon receiver sits cleanly along inner wrist
    m.add_chamfer_box("ArmorMain", (0.24, 0.22, 0.48), center=(0.16, -0.42, -0.24), bevel=0.025)
    # Heavy outer forearm buckler shield (+X side)
    m.add_chamfer_box("ArmorMain", (0.08, 0.36, 0.62), center=(0.31, -0.41, -0.24), bevel=0.02)
    m.add_chamfer_box("ArmorFrame", (0.04, 0.10, 0.54), center=(0.36, -0.41, -0.24), bevel=0.01)
    m.add_hex_bolts([(0.355, -0.28, -0.44), (0.355, -0.28, -0.04), (0.355, -0.54, -0.44), (0.355, -0.54, -0.04)], axis="x")

    # Angled wrist & 3-finger industrial manipulator claw gripping inward at x = 0.04, y = -0.48, z = -0.56
    m.add_chamfer_box("ArmorFrame", (0.20, 0.14, 0.14), center=(0.10, -0.45, -0.50), bevel=0.015)
    for fx in (-0.01, 0.09):
        m.add_chamfer_box("TurnPickSteel", (0.038, 0.045, 0.12), center=(fx, -0.42, -0.60), bevel=0.006, rot_deg=(12.0, 0.0, 0.0))
    m.add_chamfer_box("TurnPickSteel", (0.05, 0.045, 0.12), center=(0.04, -0.52, -0.60), bevel=0.006, rot_deg=(-14.0, 0.0, 0.0))

    # LogoDecal on outer (+X) shoulder pauldron
    m.add_decal_plate((0.36, 0.08, 0.0), normal=(0.99, 0.12, 0.0), width=0.24, height=0.22)

    root = scene.add_node("ArmAssault", mesh=m)
    scene.add_node("Socket_Weapon", translation=(0.04, -0.48, -0.56), parent=root)
    return scene.export_glb(out_dir / "arm_assault.glb")


def build_arm_heavy(out_dir: Path) -> dict:
    """ヴァルキリア重機: 重装甲肩・油圧シリンダー・砲架マウント"""
    scene = GltfSceneBuilder("arm_heavy")
    m = MeshBuilder()

    # Heavy trunnion shoulder hub at (0, 0, 0)
    m.add_cylinder("ArmorFrame", 0.18, 0.18, 0.28, center=(0.06, 0.0, 0.0), axis="x", segments=14)

    # Massive layered composite Valkyria shoulder armor block + spaced side shield
    m.add_chamfer_box("ArmorMain", (0.50, 0.40, 0.76), center=(0.18, 0.08, 0.0), bevel=0.035)
    m.add_chamfer_box("ArmorMain", (0.09, 0.34, 0.64), center=(0.46, 0.06, 0.0), bevel=0.02)
    m.add_louvers((0.18, 0.12, 0.39), width=0.30, height=0.18, slat_count=4, facing="+z")
    m.add_hex_bolts([(0.51, 0.18, -0.22), (0.51, 0.18, 0.22), (0.51, -0.06, -0.22), (0.51, -0.06, 0.22)], axis="x")

    # Reinforced outboard strut + Twin Exposed Hydraulic Cylinders (油圧シリンダー)
    m.add_chamfer_box("ArmorFrame", (0.24, 0.34, 0.30), center=(0.20, -0.20, 0.02), bevel=0.02)
    m.add_piston((0.34, -0.06, -0.14), (0.32, -0.36, -0.26), r_housing=0.044, r_rod=0.025)
    m.add_piston((0.34, -0.06, 0.16), (0.32, -0.36, 0.06), r_housing=0.044, r_rod=0.025)

    # Outboard Gun-Carriage Trunnion Arm + Unterslung Cannon Saddle Clamp (砲架マウント)
    m.add_cylinder("ArmorFrame", 0.14, 0.14, 0.28, center=(0.24, -0.38, 0.0), axis="x", segments=14)
    m.add_chamfer_box("ArmorMain", (0.26, 0.24, 0.56), center=(0.28, -0.38, -0.22), bevel=0.025)
    # Underslung heavy recoil saddle extending inward to hold cannon at (0.06, -0.50, -0.38)
    m.add_chamfer_box("ArmorFrame", (0.34, 0.10, 0.38), center=(0.16, -0.52, -0.34), bevel=0.018)
    m.add_chamfer_box("TurnPickSteel", (0.08, 0.20, 0.30), center=(0.26, -0.44, -0.36), bevel=0.012)

    # LogoDecal on outer spaced shoulder armor plate
    m.add_decal_plate((0.505, 0.06, 0.0), normal=(1.0, 0.0, 0.0), width=0.28, height=0.26)

    root = scene.add_node("ArmHeavy", mesh=m)
    scene.add_node("Socket_Weapon", translation=(0.04, -0.48, -0.38), parent=root)
    return scene.export_glb(out_dir / "arm_heavy.glb")


def build_arm_support(out_dir: Path) -> dict:
    """ストライダー技研: 軽量フレーム腕・リペアトーチ用アタッチメント"""
    scene = GltfSceneBuilder("arm_support")
    m = MeshBuilder()

    # Compact servo shoulder joint + lightweight angular shoulder guard
    m.add_cylinder("ArmorFrame", 0.13, 0.13, 0.22, center=(0.04, 0.0, 0.0), axis="x", segments=12)
    m.add_tapered_box(
        "ArmorMain",
        bot_x=0.38, bot_z=0.52, top_x=0.28, top_z=0.42, height=0.26,
        center=(0.12, 0.08, -0.02),
    )

    # Open-truss lightweight upper arm frame (twin vertical struts + cross brace + piston)
    for sz in (-0.08, 0.08):
        m.add_chamfer_box("ArmorFrame", (0.07, 0.36, 0.06), center=(0.10, -0.20, sz), bevel=0.008)
    m.add_piston((0.18, -0.06, 0.0), (0.18, -0.36, -0.04), r_housing=0.032, r_rod=0.018)

    # Precision servo elbow + forearm frame
    m.add_cylinder("ArmorFrame", 0.105, 0.105, 0.24, center=(0.12, -0.40, 0.0), axis="x", segments=12)
    m.add_chamfer_box("ArmorMain", (0.20, 0.20, 0.44), center=(0.14, -0.40, -0.22), bevel=0.02)

    # 3-finger precision utility manipulator gripping at (0.04, -0.46, -0.52)
    m.add_chamfer_box("ArmorFrame", (0.16, 0.12, 0.12), center=(0.08, -0.44, -0.47), bevel=0.012)
    for fx in (0.00, 0.08):
        m.add_chamfer_box("TurnPickSteel", (0.03, 0.035, 0.10), center=(fx, -0.41, -0.55), bevel=0.005)
    m.add_chamfer_box("TurnPickSteel", (0.04, 0.035, 0.10), center=(0.04, -0.49, -0.55), bevel=0.005)

    # Outboard Repair Torch Attachment (リペアトーチ用アタッチメント) on +X forearm side!
    m.add_chamfer_box("ArmorFrame", (0.12, 0.14, 0.34), center=(0.28, -0.42, -0.26), bevel=0.015)
    # Twin mini acetylene/argon canisters under forearm
    for dy in (-0.37, -0.47):
        m.add_cylinder("ArmorMain", 0.042, 0.042, 0.26, center=(0.33, dy, -0.18), axis="z", segments=10)
    # Perforated heat-shielded welding torch barrel & glowing arc igniter tip
    m.add_hollow_tube("TurnPickSteel", 0.045, 0.028, 0.26, center=(0.29, -0.42, -0.52), axis="z", segments=10)
    m.add_cylinder("SensorGlass", 0.026, 0.018, 0.05, center=(0.29, -0.42, -0.66), axis="z", segments=10)

    # LogoDecal on outer shoulder guard
    m.add_decal_plate((0.29, 0.08, -0.02), normal=(0.98, 0.19, 0.0), width=0.20, height=0.18)

    root = scene.add_node("ArmSupport", mesh=m)
    scene.add_node("Socket_Weapon", translation=(0.04, -0.46, -0.52), parent=root)
    scene.add_node("Socket_Torch", translation=(0.29, -0.42, -0.68), parent=root)
    return scene.export_glb(out_dir / "arm_support.glb")


# ---------------------------------------------------------------------------
# Section 3: Legs (3), Weapons (4), and Main Generator / Validator CLI
# ---------------------------------------------------------------------------

def _build_biped_standard_leg_side(
    scene: GltfSceneBuilder,
    side_sign: float,
    leg_name: str,
) -> None:
    """Builds LeftLeg (-1) or RightLeg (+1) for leg_biped_standard with exact suspension joints."""
    leg_root = scene.add_node(leg_name, translation=(side_sign * 0.42, 1.25, 0.0))

    # UpperLeg: rest rotation +12 deg X (matches LegSuspensionAnimator standard_biped)
    thigh_m = MeshBuilder()
    # Hip ball drum & upper thigh frame
    thigh_m.add_cylinder("ArmorFrame", 0.14, 0.14, 0.26, center=(0.0, 0.0, 0.0), axis="x", segments=12)
    thigh_m.add_chamfer_box("ArmorFrame", (0.24, 0.54, 0.28), center=(0.0, -0.29, 0.0), bevel=0.02)
    thigh_m.add_chamfer_box("ArmorMain", (0.36, 0.48, 0.42), center=(side_sign * 0.02, -0.28, -0.01), bevel=0.03)
    thigh_m.add_hex_bolts(
        [(side_sign * 0.205, -0.14, -0.12), (side_sign * 0.205, -0.14, 0.10), (side_sign * 0.205, -0.42, -0.12), (side_sign * 0.205, -0.42, 0.10)],
        axis="x",
    )
    upper_node = scene.add_node("UpperLeg", mesh=thigh_m, rot_deg=(12.0, 0.0, 0.0), parent=leg_root)

    # KneePivot at (0, -0.58, 0): rest rotation -24 deg X
    knee_m = MeshBuilder()
    knee_m.add_cylinder("ArmorFrame", 0.14, 0.14, 0.34, center=(0.0, 0.0, 0.0), axis="x", segments=12)
    # Sloped front knee armor block & spike bumper
    knee_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.38, bot_z=0.20, top_x=0.34, top_z=0.26, height=0.28,
        center=(0.0, 0.03, -0.20), top_shift_z=0.03,
    )
    knee_m.add_chamfer_box("TurnPickSteel", (0.18, 0.08, 0.08), center=(0.0, 0.02, -0.32), bevel=0.012)
    knee_node = scene.add_node("KneePivot", mesh=knee_m, translation=(0.0, -0.58, 0.0), rot_deg=(-24.0, 0.0, 0.0), parent=upper_node)

    # LowerLeg (Flared VOTOMS-style AT shin cowling + rear hydraulic piston + outer LogoDecal)
    shin_m = MeshBuilder()
    shin_m.add_chamfer_box("ArmorFrame", (0.24, 0.54, 0.28), center=(0.0, -0.29, 0.0), bevel=0.02)
    shin_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.48, bot_z=0.56, top_x=0.38, top_z=0.42, height=0.50,
        center=(side_sign * 0.02, -0.30, 0.01),
    )
    # Rear calf hydraulic shock absorber & cooling louvers
    shin_m.add_piston((0.0, -0.08, 0.22), (0.0, -0.48, 0.26), r_housing=0.045, r_rod=0.026)
    shin_m.add_louvers((side_sign * 0.02, -0.24, -0.25), width=0.22, height=0.16, slat_count=4, facing="-z")
    # Outer shin LogoDecal plate (0.01m offset)
    shin_m.add_decal_plate(
        (side_sign * 0.24, -0.30, 0.01),
        normal=(side_sign * 0.995, 0.098, 0.0),
        width=0.22,
        height=0.22,
    )
    scene.add_node("LowerLeg", mesh=shin_m, parent=knee_node)

    # RollerFoot at (0, -0.58, 0): rest rotation +12 deg X -> world y = 0.11534m, world rot = 0 deg
    # Ground y=0.0000m corresponds to local y = -0.11534m!
    foot_m = MeshBuilder()
    # Armored boot chassis (sole at local y = -0.092 -> 2.3cm ground clearance)
    foot_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.52, bot_z=0.88, top_x=0.42, top_z=0.66, height=0.18,
        center=(0.0, -0.002, -0.04), top_shift_z=0.04,
    )
    foot_m.add_chamfer_box("ArmorFrame", (0.56, 0.08, 0.94), center=(0.0, -0.052, -0.04), bevel=0.014)
    # Toe bumper guard
    foot_m.add_chamfer_box("TurnPickSteel", (0.42, 0.08, 0.10), center=(0.0, -0.05, -0.52), bevel=0.012)

    # Main wide rear dash-roller wheel (radius 0.155 -> center y = +0.03966 touches y=-0.11534 = world 0.000m!)
    foot_m.add_cylinder("ArmorFrame", 0.155, 0.155, 0.34, center=(0.0, 0.0397, 0.18), axis="x", segments=16)
    foot_m.add_cylinder("TurnPickSteel", 0.158, 0.158, 0.10, center=(-0.09, 0.0397, 0.18), axis="x", segments=16)
    foot_m.add_cylinder("TurnPickSteel", 0.158, 0.158, 0.10, center=(0.09, 0.0397, 0.18), axis="x", segments=16)
    # Front guide roller wheel (radius 0.105 -> center y = -0.01034 touches world 0.000m!)
    foot_m.add_cylinder("ArmorFrame", 0.105, 0.105, 0.30, center=(0.0, -0.0103, -0.28), axis="x", segments=14)
    foot_m.add_cylinder("TurnPickSteel", 0.108, 0.108, 0.12, center=(0.0, -0.0103, -0.28), axis="x", segments=14)

    # Heel Turn-Pick Actuator Housing (踵のターンピック打ち込み機構ハウジング — 0.52mフルストローク対応ロングシリンダー)
    foot_m.add_chamfer_box("ArmorFrame", (0.24, 0.16, 0.20), center=(0.0, 0.04, 0.42), bevel=0.018)
    foot_m.add_cylinder("ArmorFrame", 0.082, 0.082, 0.46, center=(0.0, 0.26, 0.44), axis="y", segments=12)
    foot_m.add_piston((side_sign * 0.10, 0.34, 0.34), (side_sign * 0.10, 0.06, 0.44), r_housing=0.026, r_rod=0.015)

    foot_node = scene.add_node("RollerFoot", mesh=foot_m, translation=(0.0, -0.58, 0.0), rot_deg=(12.0, 0.0, 0.0), parent=knee_node)

    # Movable TurnPickSpike node (TurnPickComponent drives this node along -Y by up to 0.52m!)
    # Local origin (0, 0.12, 0.44) in RollerFoot -> world (±0.42, 0.2353, 0.44)
    # Retracted tip at local y = -0.195 -> world y = +0.040m; top hammer cap at +0.42 stays in housing at full stroke!
    spike_m = MeshBuilder()
    spike_m.add_cylinder("ArmorFrame", 0.068, 0.068, 0.06, center=(0.0, 0.41, 0.0), axis="y", segments=10)
    spike_m.add_cylinder("TurnPickSteel", 0.046, 0.046, 0.44, center=(0.0, 0.17, 0.0), axis="y", segments=8, smooth=False)
    # Hardened 4-fluted / octagonal armor-piercing ground spike tip
    spike_m.add_cylinder("TurnPickSteel", 0.006, 0.050, 0.145, center=(0.0, -0.122, 0.0), axis="y", segments=8, smooth=False)
    scene.add_node("TurnPickSpike", mesh=spike_m, translation=(0.0, 0.12, 0.44), parent=foot_node)


def build_leg_biped_standard(out_dir: Path) -> dict:
    """黒鉄重工: 通常関節二足・足裏ローラー車輪・踵に金属杭ターンピック機構（原点 y=0 接地）"""
    scene = GltfSceneBuilder("leg_biped_standard")

    # Pelvis at (0, 1.35, 0)
    pelvis_m = MeshBuilder()
    pelvis_m.add_chamfer_box("ArmorFrame", (0.92, 0.30, 0.72), center=(0.0, 0.0, 0.0), bevel=0.025)
    pelvis_m.add_cylinder("ArmorFrame", 0.14, 0.14, 1.04, center=(0.0, -0.08, 0.0), axis="x", segments=12)
    # Waist upper bearing ring
    pelvis_m.add_cylinder("ArmorFrame", 0.42, 0.44, 0.10, center=(0.0, 0.17, 0.0), axis="y", segments=16, smooth=False)
    # Front groin block + angled hip armor skirts
    pelvis_m.add_tapered_box("ArmorMain", bot_x=0.34, bot_z=0.24, top_x=0.44, top_z=0.30, height=0.34, center=(0.0, -0.04, -0.34))
    for sx in (-1.0, 1.0):
        pelvis_m.add_chamfer_box("ArmorMain", (0.34, 0.26, 0.10), center=(sx * 0.34, -0.02, -0.40), bevel=0.018, rot_deg=(-12.0, sx * -8.0, 0.0))
        pelvis_m.add_chamfer_box("ArmorMain", (0.10, 0.28, 0.64), center=(sx * 0.52, 0.02, 0.0), bevel=0.018, rot_deg=(0.0, 0.0, sx * 10.0))
    # Rear pelvis thruster/vent block
    pelvis_m.add_chamfer_box("ArmorMain", (0.76, 0.28, 0.20), center=(0.0, 0.02, 0.40), bevel=0.02)
    pelvis_m.add_louvers((0.0, 0.02, 0.50), width=0.48, height=0.16, slat_count=4, facing="+z")
    scene.add_node("Pelvis", mesh=pelvis_m, translation=(0.0, 1.35, 0.0))

    _build_biped_standard_leg_side(scene, -1.0, "LeftLeg")
    _build_biped_standard_leg_side(scene, 1.0, "RightLeg")
    scene.add_node("Socket_Waist", translation=(0.0, 1.52, 0.0))
    return scene.export_glb(out_dir / "leg_biped_standard.glb")


def _build_biped_reverse_leg_side(
    scene: GltfSceneBuilder,
    side_sign: float,
    leg_name: str,
) -> None:
    """Builds LeftLeg (-1) or RightLeg (+1) for leg_biped_reverse with exact reverse-joint kinematics."""
    leg_root = scene.add_node(leg_name, translation=(side_sign * 0.46, 1.36, 0.0))

    # UpperLeg: rest rotation -26 deg X (sweeps thigh backward-down toward reverse knee)
    thigh_m = MeshBuilder()
    thigh_m.add_cylinder("ArmorFrame", 0.13, 0.13, 0.24, center=(0.0, 0.0, 0.0), axis="x", segments=12)
    thigh_m.add_chamfer_box("ArmorFrame", (0.20, 0.58, 0.24), center=(0.0, -0.31, 0.0), bevel=0.018)
    thigh_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.28, bot_z=0.34, top_x=0.36, top_z=0.44, height=0.52,
        center=(side_sign * 0.02, -0.29, 0.0),
    )
    upper_node = scene.add_node("UpperLeg", mesh=thigh_m, rot_deg=(-26.0, 0.0, 0.0), parent=leg_root)

    # KneePivot at (0, -0.62, 0): rest rotation +48.1 deg X (26 + 26*0.85 = 48.1 deg)
    knee_m = MeshBuilder()
    knee_m.add_cylinder("ArmorFrame", 0.15, 0.15, 0.32, center=(0.0, 0.0, 0.0), axis="x", segments=14)
    # Rear-jutting reverse-knee actuator counterweight & bumper fin
    knee_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.28, bot_z=0.22, top_x=0.22, top_z=0.34, height=0.26,
        center=(0.0, 0.04, 0.16), top_shift_z=0.06,
    )
    knee_node = scene.add_node("KneePivot", mesh=knee_m, translation=(0.0, -0.62, 0.0), rot_deg=(48.1, 0.0, 0.0), parent=upper_node)

    # LowerLeg (Long digitigrade shin blade + dual exposed hydraulic pistons + LogoDecal)
    shin_m = MeshBuilder()
    shin_m.add_chamfer_box("ArmorFrame", (0.18, 0.70, 0.22), center=(0.0, -0.37, 0.0), bevel=0.016)
    shin_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.26, bot_z=0.30, top_x=0.32, top_z=0.38, height=0.62,
        center=(side_sign * 0.02, -0.36, -0.03),
    )
    # Dual high-stroke hydraulic dampers along rear of shin
    shin_m.add_piston((-0.07, -0.04, 0.16), (-0.07, -0.64, 0.14), r_housing=0.034, r_rod=0.020)
    shin_m.add_piston((0.07, -0.04, 0.16), (0.07, -0.64, 0.14), r_housing=0.034, r_rod=0.020)
    # Outer shin LogoDecal plate
    shin_m.add_decal_plate(
        (side_sign * 0.165, -0.34, -0.03),
        normal=(side_sign * 0.998, -0.048, 0.0),
        width=0.20,
        height=0.20,
    )
    scene.add_node("LowerLeg", mesh=shin_m, parent=knee_node)

    # RollerFoot at (0, -0.74, 0): rest rotation -22.1 deg X -> world y = 0.11713m, world rot = 0 deg
    # Ground y=0.0000m corresponds to local y = -0.11713m!
    foot_m = MeshBuilder()
    foot_m.add_chamfer_box("ArmorFrame", (0.44, 0.12, 0.98), center=(0.0, -0.02, -0.04), bevel=0.016)
    # Split-toe forward stabilizer claws
    for tx in (-0.14, 0.14):
        foot_m.add_tapered_box(
            "ArmorMain",
            bot_x=0.14, bot_z=0.34, top_x=0.12, top_z=0.24, height=0.12,
            center=(tx, -0.035, -0.42), top_shift_z=0.05,
        )
        foot_m.add_chamfer_box("TurnPickSteel", (0.10, 0.06, 0.12), center=(tx, -0.065, -0.60), bevel=0.008)

    # Oversized High-Speed Rear Roller Wheel (radius 0.175 -> center y = +0.0579 touches world y=0.000m!)
    foot_m.add_cylinder("ArmorFrame", 0.175, 0.175, 0.32, center=(0.0, 0.0579, 0.20), axis="x", segments=18)
    foot_m.add_cylinder("TurnPickSteel", 0.178, 0.178, 0.12, center=(0.0, 0.0579, 0.20), axis="x", segments=18)
    # Roller fender cowl
    foot_m.add_chamfer_box("ArmorMain", (0.40, 0.10, 0.36), center=(0.0, 0.22, 0.20), bevel=0.018)
    # Front auxiliary roller (radius 0.110 -> center y = -0.0071 touches world y=0.000m!)
    foot_m.add_cylinder("ArmorFrame", 0.110, 0.110, 0.26, center=(0.0, -0.0071, -0.28), axis="x", segments=14)

    # Heavy Ironclad Heel Turn-Pick Housing (0.52mフルストローク対応ロングシリンダー)
    foot_m.add_chamfer_box("ArmorFrame", (0.26, 0.18, 0.22), center=(0.0, 0.06, 0.46), bevel=0.018)
    foot_m.add_cylinder("ArmorFrame", 0.088, 0.088, 0.48, center=(0.0, 0.28, 0.48), axis="y", segments=12)

    foot_node = scene.add_node("RollerFoot", mesh=foot_m, translation=(0.0, -0.74, 0.0), rot_deg=(-22.1, 0.0, 0.0), parent=knee_node)

    # Movable TurnPickSpike node (local (0, 0.14, 0.48) -> world (±0.46, 0.2571, 0.4734))
    spike_m = MeshBuilder()
    spike_m.add_cylinder("ArmorFrame", 0.072, 0.072, 0.06, center=(0.0, 0.43, 0.0), axis="y", segments=10)
    spike_m.add_cylinder("TurnPickSteel", 0.050, 0.050, 0.46, center=(0.0, 0.18, 0.0), axis="y", segments=8, smooth=False)
    spike_m.add_cylinder("TurnPickSteel", 0.006, 0.054, 0.16, center=(0.0, -0.13, 0.0), axis="y", segments=8, smooth=False)
    scene.add_node("TurnPickSpike", mesh=spike_m, translation=(0.0, 0.14, 0.48), parent=foot_node)


def build_leg_biped_reverse(out_dir: Path) -> dict:
    """ストライダー技研: 逆関節二足・大型ローラー＆ターンピック杭機構（原点 y=0 接地）"""
    scene = GltfSceneBuilder("leg_biped_reverse")

    pelvis_m = MeshBuilder()
    pelvis_m.add_chamfer_box("ArmorFrame", (0.94, 0.28, 0.80), center=(0.0, 0.0, 0.0), bevel=0.025)
    pelvis_m.add_cylinder("ArmorFrame", 0.38, 0.40, 0.10, center=(0.0, 0.16, 0.0), axis="y", segments=14)
    # Forward aerodynamic nose wedge & side thruster fins
    pelvis_m.add_tapered_box("ArmorMain", bot_x=0.30, bot_z=0.32, top_x=0.46, top_z=0.42, height=0.26, center=(0.0, -0.02, -0.36))
    for sx in (-1.0, 1.0):
        pelvis_m.add_chamfer_box("ArmorMain", (0.14, 0.22, 0.68), center=(sx * 0.52, 0.04, 0.04), bevel=0.018, rot_deg=(8.0, 0.0, sx * -16.0))
    # Rear vernier exhaust pods
    for sx in (-0.24, 0.24):
        pelvis_m.add_hollow_tube("TurnPickSteel", 0.075, 0.052, 0.16, center=(sx, 0.02, 0.46), axis="z", segments=12)
    scene.add_node("Pelvis", mesh=pelvis_m, translation=(0.0, 1.44, 0.0))

    _build_biped_reverse_leg_side(scene, -1.0, "LeftLeg")
    _build_biped_reverse_leg_side(scene, 1.0, "RightLeg")
    scene.add_node("Socket_Waist", translation=(0.0, 1.62, 0.0))
    return scene.export_glb(out_dir / "leg_biped_reverse.glb")


def _build_quad_leg_corner(
    scene: GltfSceneBuilder,
    leg_name: str,
    origin: Vec3,
    yaw_deg: float,
) -> None:
    """Builds one articulated quadruped tank leg matching LegSuspensionAnimator quad_tank."""
    leg_root = scene.add_node(leg_name, translation=origin, rot_deg=(0.0, yaw_deg, 0.0))

    # UpperStrut: rest rotation +12 deg Z (local +X points radially outward from hull)
    up_m = MeshBuilder()
    up_m.add_cylinder("ArmorFrame", 0.16, 0.16, 0.30, center=(0.0, 0.0, 0.0), axis="z", segments=12)
    up_m.add_chamfer_box("ArmorMain", (0.54, 0.28, 0.34), center=(0.26, 0.02, 0.0), bevel=0.025)
    up_m.add_piston((0.08, 0.18, 0.0), (0.48, 0.14, 0.0), r_housing=0.050, r_rod=0.028)
    upper_node = scene.add_node("UpperStrut", mesh=up_m, rot_deg=(0.0, 0.0, 12.0), parent=leg_root)

    # KneePivot at (0.52, 0, 0): rest rotation -20 deg Z
    knee_m = MeshBuilder()
    knee_m.add_cylinder("ArmorFrame", 0.16, 0.16, 0.38, center=(0.0, 0.0, 0.0), axis="z", segments=12)
    knee_node = scene.add_node("KneePivot", mesh=knee_m, translation=(0.52, 0.0, 0.0), rot_deg=(0.0, 0.0, -20.0), parent=upper_node)

    # LowerStrut: heavy armored outer leg shield + hydraulic shock damper
    low_m = MeshBuilder()
    low_m.add_chamfer_box("ArmorFrame", (0.28, 0.86, 0.32), center=(0.0, -0.46, 0.0), bevel=0.02)
    low_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.34, bot_z=0.46, top_x=0.42, top_z=0.52, height=0.76,
        center=(0.12, -0.44, 0.0),
    )
    low_m.add_piston((-0.14, -0.10, 0.0), (-0.12, -0.80, 0.0), r_housing=0.055, r_rod=0.032)
    low_m.add_hex_bolts([(0.30, -0.20, -0.16), (0.30, -0.20, 0.16), (0.26, -0.68, -0.14), (0.26, -0.68, 0.14)], axis="x")
    scene.add_node("LowerStrut", mesh=low_m, parent=knee_node)

    # FootPad at (0, -0.92, 0): rest rotation +8 deg Z -> world y = 0.11706m, world rot = 0 deg
    # Ground y=0.0000m corresponds to local y = -0.11706m!
    pad_m = MeshBuilder()
    # Wide octagonal heavy tank footpad (bottom at -0.1171 -> world y = 0.0000m!)
    pad_m.add_cylinder("ArmorFrame", 0.36, 0.31, 0.16, center=(0.04, -0.0371, 0.0), axis="y", segments=8, smooth=False)
    pad_m.add_chamfer_box("ArmorMain", (0.50, 0.10, 0.52), center=(0.04, 0.05, 0.0), bevel=0.018)
    # Hydraulic anchor bracket on outer side (+X)
    pad_m.add_chamfer_box("ArmorFrame", (0.18, 0.16, 0.24), center=(0.34, 0.04, 0.0), bevel=0.015)
    foot_node = scene.add_node("FootPad", mesh=pad_m, translation=(0.0, -0.92, 0.0), rot_deg=(0.0, 0.0, 8.0), parent=knee_node)

    # Deployable Ground-Anchor Claw (接地アンカー, TurnPickSteel)
    claw_m = MeshBuilder()
    claw_m.add_tapered_box("TurnPickSteel", bot_x=0.06, bot_z=0.22, top_x=0.12, top_z=0.26, height=0.20, center=(0.0, -0.02, 0.0))
    scene.add_node("TurnPickSpike", mesh=claw_m, translation=(0.42, 0.03, 0.0), parent=foot_node)


def build_leg_quad_tank(out_dir: Path) -> dict:
    """ヴァルキリア重機: 四脚戦車脚部・接地アンカー・油圧ダンパー（原点 y=0 接地）"""
    scene = GltfSceneBuilder("leg_quad_tank")

    # ChassisHull at (0, 1.05, 0)
    hull_m = MeshBuilder()
    hull_m.add_chamfer_box("ArmorMain", (1.88, 0.62, 2.16), center=(0.0, 0.0, 0.0), bevel=0.04)
    hull_m.add_chamfer_box("ArmorFrame", (1.64, 0.16, 1.92), center=(0.0, -0.34, 0.0), bevel=0.025)
    # Top turret ring bearing collar up to world y = 1.46m (local y = +0.41m)
    hull_m.add_cylinder("ArmorFrame", 0.74, 0.72, 0.14, center=(0.0, 0.35, 0.0), axis="y", segments=18, smooth=False)
    # Rear diesel engine deck louvers & dual tow shackles
    hull_m.add_louvers((-0.44, 0.08, 1.09), width=0.52, height=0.28, slat_count=5, facing="+z")
    hull_m.add_louvers((0.44, 0.08, 1.09), width=0.52, height=0.28, slat_count=5, facing="+z")
    for sx in (-0.56, 0.56):
        hull_m.add_hollow_tube("TurnPickSteel", 0.07, 0.04, 0.05, center=(sx, -0.14, 1.12), axis="x", segments=10)
    # Side hull LogoDecal plates
    hull_m.add_decal_plate((0.94, 0.04, 0.0), normal=(1.0, 0.0, 0.0), width=0.28, height=0.28)
    hull_m.add_decal_plate((-0.94, 0.04, 0.0), normal=(-1.0, 0.0, 0.0), width=0.28, height=0.28)
    scene.add_node("ChassisHull", mesh=hull_m, translation=(0.0, 1.05, 0.0))

    # FrontGlacis at (0, 1.00, -1.16)
    glacis_m = MeshBuilder()
    glacis_m.add_tapered_box(
        "ArmorMain",
        bot_x=1.68, bot_z=0.46, top_x=1.56, top_z=0.32, height=0.48,
        center=(0.0, 0.02, 0.0), top_shift_z=0.08,
    )
    # Armored headlights + dozer teeth + front LogoDecal
    for sx in (-0.62, 0.62):
        glacis_m.add_sensor_lens((sx, 0.14, -0.20), radius=0.055, depth=0.06, axis="z", forward_sign=-1.0)
    for sx in (-0.52, 0.0, 0.52):
        glacis_m.add_chamfer_box("TurnPickSteel", (0.14, 0.16, 0.12), center=(sx, -0.16, -0.24), bevel=0.012)
    glacis_m.add_decal_plate((0.0, 0.06, -0.19), normal=(0.0, 0.28, -0.96), width=0.24, height=0.22)
    scene.add_node("FrontGlacis", mesh=glacis_m, translation=(0.0, 1.00, -1.16))

    _build_quad_leg_corner(scene, "LegFL", (-0.92, 0.92, -0.82), 135.0)
    _build_quad_leg_corner(scene, "LegFR", (0.92, 0.92, -0.82), 45.0)
    _build_quad_leg_corner(scene, "LegRL", (-0.92, 0.92, 0.82), -135.0)
    _build_quad_leg_corner(scene, "LegRR", (0.92, 0.92, 0.82), -45.0)
    scene.add_node("Socket_Waist", translation=(0.0, 1.46, 0.0))
    return scene.export_glb(out_dir / "leg_quad_tank.glb")


# ---------------------------------------------------------------------------
# Weapons (4): Origin (0,0,0) = Grip / Mount, -Z = Muzzle Forward
# ---------------------------------------------------------------------------

def build_weapon_heavy_mg(out_dir: Path) -> dict:
    """アイアンクラッド兵器廠: 30mm 重機関銃・ドラムマガジン・放熱バレル"""
    scene = GltfSceneBuilder("weapon_heavy_mg")
    m = MeshBuilder()

    # Grip & trigger mount at (0, 0, 0)
    m.add_chamfer_box("ArmorFrame", (0.09, 0.22, 0.12), center=(0.0, -0.08, 0.02), bevel=0.01, rot_deg=(16.0, 0.0, 0.0))
    m.add_chamfer_box("ArmorFrame", (0.12, 0.12, 0.22), center=(0.0, 0.02, 0.0), bevel=0.012)

    # Heavy milled steel receiver body (z = +0.28 .. -0.62)
    m.add_chamfer_box("ArmorMain", (0.24, 0.26, 0.90), center=(0.0, 0.08, -0.17), bevel=0.022)
    m.add_chamfer_box("ArmorFrame", (0.20, 0.08, 0.72), center=(0.0, 0.23, -0.18), bevel=0.012)
    # Rear recoil buffer block
    m.add_chamfer_box("ArmorFrame", (0.18, 0.20, 0.16), center=(0.0, 0.07, 0.34), bevel=0.018)

    # Top carry handle & optical reflex sight
    for sz in (-0.06, -0.36):
        m.add_chamfer_box("ArmorFrame", (0.04, 0.10, 0.04), center=(0.0, 0.31, sz), bevel=0.005)
    m.add_cylinder("TurnPickSteel", 0.020, 0.020, 0.34, center=(0.0, 0.36, -0.21), axis="z", segments=10)
    m.add_sensor_lens((0.0, 0.30, 0.08), radius=0.032, depth=0.06, axis="z", forward_sign=-1.0)

    # Right-underslung Large Cylindrical Drum Magazine (ドラムマガジン) + ammo feed chute
    m.add_cylinder("ArmorMain", 0.19, 0.19, 0.26, center=(0.14, -0.14, -0.30), axis="z", segments=16)
    m.add_cylinder("ArmorFrame", 0.12, 0.12, 0.28, center=(0.14, -0.14, -0.30), axis="z", segments=12)
    m.add_chamfer_box("ArmorFrame", (0.14, 0.16, 0.20), center=(0.10, -0.02, -0.30), bevel=0.012)

    # Perforated / Finned Cooling Barrel Shroud (放熱バレル) + gas tube + hollow 30mm barrel
    m.add_cylinder("ArmorFrame", 0.078, 0.078, 0.58, center=(0.0, 0.10, -0.90), axis="z", segments=12, smooth=False)
    for fz in (-0.70, -0.80, -0.90, -1.00, -1.10):
        m.add_cylinder("TurnPickSteel", 0.090, 0.090, 0.024, center=(0.0, 0.10, fz), axis="z", segments=12)
    # Lower gas recovery tube
    m.add_cylinder("ArmorFrame", 0.028, 0.028, 0.54, center=(0.0, 0.01, -0.88), axis="z", segments=10)
    # Forward heavy barrel & slotted flash hider (hollow bore!)
    m.add_hollow_tube("ArmorFrame", 0.048, 0.026, 0.36, center=(0.0, 0.10, -1.36), axis="z", segments=14)
    m.add_hollow_tube("TurnPickSteel", 0.062, 0.032, 0.14, center=(0.0, 0.10, -1.58), axis="z", segments=10, smooth=False)

    # Corporate LogoDecal on left & right receiver faces
    m.add_decal_plate((0.12, 0.09, -0.04), normal=(1.0, 0.0, 0.0), width=0.20, height=0.15)
    m.add_decal_plate((-0.12, 0.09, -0.04), normal=(-1.0, 0.0, 0.0), width=0.20, height=0.15)

    root = scene.add_node("WeaponHeavyMG", mesh=m)
    scene.add_node("Socket_Muzzle", translation=(0.0, 0.10, -1.66), parent=root)
    return scene.export_glb(out_dir / "weapon_heavy_mg.glb")


def build_weapon_auto_cannon(out_dir: Path) -> dict:
    """アイアンクラッド兵器廠: 40mm 短砲身オートキャノン・マズルブレーキ"""
    scene = GltfSceneBuilder("weapon_auto_cannon")
    m = MeshBuilder()

    # Heavy cradle grip mount at (0, 0, 0)
    m.add_chamfer_box("ArmorFrame", (0.14, 0.22, 0.18), center=(0.0, -0.06, 0.0), bevel=0.015)

    # Chunky boxy 40mm autocannon receiver + bolted breech cover
    m.add_chamfer_box("ArmorMain", (0.30, 0.34, 0.96), center=(0.0, 0.10, -0.14), bevel=0.028)
    m.add_chamfer_box("ArmorFrame", (0.24, 0.10, 0.78), center=(0.0, 0.30, -0.14), bevel=0.016)
    m.add_hex_bolts(
        [(0.155, 0.20, 0.18), (0.155, 0.20, -0.44), (0.155, 0.0, 0.18), (0.155, 0.0, -0.44)],
        axis="x",
    )

    # Left-side horizontal armored box magazine + right-side brass ejection chute
    m.add_chamfer_box("ArmorMain", (0.26, 0.20, 0.36), center=(-0.26, 0.12, -0.24), bevel=0.02)
    m.add_chamfer_box("ArmorFrame", (0.08, 0.12, 0.18), center=(0.18, 0.10, -0.24), bevel=0.01)
    # Top target acquisition sight pod
    m.add_chamfer_box("ArmorFrame", (0.12, 0.12, 0.24), center=(0.0, 0.39, -0.08), bevel=0.014)
    m.add_sensor_lens((0.0, 0.39, -0.21), radius=0.038, depth=0.05, axis="z", forward_sign=-1.0)

    # Recoil recuperator housing + thick short 40mm barrel + Double-Baffle Box Muzzle Brake
    m.add_chamfer_box("ArmorFrame", (0.22, 0.24, 0.28), center=(0.0, 0.11, -0.74), bevel=0.02)
    m.add_piston((0.0, 0.24, -0.60), (0.0, 0.24, -1.04), r_housing=0.040, r_rod=0.024)
    m.add_hollow_tube("ArmorFrame", 0.068, 0.038, 0.44, center=(0.0, 0.10, -1.08), axis="z", segments=14)

    # Heavy double-baffle box muzzle brake (マズルブレーキ)
    m.add_chamfer_box("TurnPickSteel", (0.22, 0.18, 0.24), center=(0.0, 0.10, -1.38), bevel=0.018)
    m.add_hollow_tube("TurnPickSteel", 0.055, 0.038, 0.26, center=(0.0, 0.10, -1.38), axis="z", segments=12)

    # LogoDecal on left & right receiver faces
    m.add_decal_plate((0.15, 0.11, 0.06), normal=(1.0, 0.0, 0.0), width=0.22, height=0.18)
    m.add_decal_plate((-0.15, 0.11, 0.06), normal=(-1.0, 0.0, 0.0), width=0.22, height=0.18)

    root = scene.add_node("WeaponAutoCannon", mesh=m)
    scene.add_node("Socket_Muzzle", translation=(0.0, 0.10, -1.52), parent=root)
    return scene.export_glb(out_dir / "weapon_auto_cannon.glb")


def build_weapon_smoothbore(out_dir: Path) -> dict:
    """ヴァルキリア重機: 120mm 大口径滑腔砲・駐退復座機"""
    scene = GltfSceneBuilder("weapon_smoothbore")
    m = MeshBuilder()

    # Heavy trunnion cradle mount at (0, 0, 0)
    m.add_chamfer_box("ArmorFrame", (0.34, 0.24, 0.36), center=(0.0, -0.04, 0.0), bevel=0.02)

    # Massive armored breech block & sloped gun mantlet shield
    m.add_chamfer_box("ArmorMain", (0.42, 0.44, 1.08), center=(0.0, 0.14, 0.06), bevel=0.03)
    m.add_tapered_box(
        "ArmorMain",
        bot_x=0.58, bot_z=0.36, top_x=0.50, top_z=0.28, height=0.48,
        center=(0.0, 0.14, -0.56),
    )

    # Twin Hydropneumatic Recoil Recuperator Cylinders (駐退復座機) above & below barrel
    m.add_cylinder("ArmorFrame", 0.075, 0.075, 0.68, center=(0.0, 0.34, -0.96), axis="z", segments=12)
    m.add_cylinder("TurnPickSteel", 0.048, 0.048, 0.32, center=(0.0, 0.34, -1.36), axis="z", segments=12)
    m.add_cylinder("ArmorFrame", 0.070, 0.070, 0.56, center=(0.0, -0.06, -0.92), axis="z", segments=12)

    # Coaxial ballistic rangefinder box on top-right of breech
    m.add_chamfer_box("ArmorFrame", (0.16, 0.16, 0.34), center=(0.24, 0.38, -0.34), bevel=0.016)
    m.add_sensor_lens((0.24, 0.38, -0.52), radius=0.052, depth=0.06, axis="z", forward_sign=-1.0)

    # Long 120mm Smoothbore Barrel + Octagonal Thermal Shroud + Bore Evacuator + Muzzle Brake
    m.add_cylinder("ArmorMain", 0.115, 0.105, 0.88, center=(0.0, 0.14, -1.16), axis="z", segments=8, smooth=False)
    # Mid-barrel Bore Evacuator (fume extractor bulge)
    m.add_cylinder("ArmorFrame", 0.135, 0.130, 0.42, center=(0.0, 0.14, -1.78), axis="z", segments=16)
    # Forward smoothbore tube (hollow 120mm bore!)
    m.add_hollow_tube("ArmorFrame", 0.092, 0.060, 0.72, center=(0.0, 0.14, -2.32), axis="z", segments=16)
    # Heavy slotted artillery muzzle brake
    m.add_chamfer_box("TurnPickSteel", (0.30, 0.24, 0.32), center=(0.0, 0.14, -2.76), bevel=0.022)
    m.add_hollow_tube("TurnPickSteel", 0.088, 0.060, 0.34, center=(0.0, 0.14, -2.76), axis="z", segments=14)

    # LogoDecal on left & right armored breech shields
    m.add_decal_plate((0.21, 0.15, 0.10), normal=(1.0, 0.0, 0.0), width=0.26, height=0.22)
    m.add_decal_plate((-0.21, 0.15, 0.10), normal=(-1.0, 0.0, 0.0), width=0.26, height=0.22)

    root = scene.add_node("WeaponSmoothbore", mesh=m)
    scene.add_node("Socket_Muzzle", translation=(0.0, 0.14, -2.94), parent=root)
    return scene.export_glb(out_dir / "weapon_smoothbore.glb")


def build_weapon_smg(out_dir: Path) -> dict:
    """アイアンクラッド兵器廠: 20mm コンパクトSMG・ボックスマガジン"""
    scene = GltfSceneBuilder("weapon_smg")
    m = MeshBuilder()

    # Pistol grip at (0, 0, 0) + folding skeleton stock (+Z)
    m.add_chamfer_box("ArmorFrame", (0.08, 0.20, 0.10), center=(0.0, -0.07, 0.01), bevel=0.008, rot_deg=(15.0, 0.0, 0.0))
    m.add_chamfer_box("ArmorFrame", (0.06, 0.05, 0.28), center=(0.0, 0.12, 0.28), bevel=0.006)
    m.add_chamfer_box("ArmorFrame", (0.08, 0.18, 0.04), center=(0.0, 0.06, 0.42), bevel=0.006)

    # Compact stamped-steel SMG upper/lower receiver
    m.add_chamfer_box("ArmorMain", (0.18, 0.22, 0.64), center=(0.0, 0.08, -0.14), bevel=0.018)
    m.add_chamfer_box("ArmorFrame", (0.12, 0.05, 0.52), center=(0.0, 0.21, -0.14), bevel=0.008)
    # Compact holo/reflex sight
    m.add_chamfer_box("ArmorFrame", (0.09, 0.08, 0.14), center=(0.0, 0.26, -0.08), bevel=0.008)
    m.add_sensor_lens((0.0, 0.26, -0.15), radius=0.026, depth=0.03, axis="z", forward_sign=-1.0)

    # Forward-angled Vertical Box Magazine (ボックスマガジン) + front vertical foregrip
    m.add_chamfer_box("ArmorFrame", (0.10, 0.34, 0.13), center=(0.0, -0.17, -0.28), bevel=0.01, rot_deg=(-12.0, 0.0, 0.0))
    m.add_chamfer_box("TurnPickSteel", (0.11, 0.05, 0.14), center=(0.0, -0.33, -0.31), bevel=0.006, rot_deg=(-12.0, 0.0, 0.0))
    m.add_chamfer_box("ArmorFrame", (0.07, 0.16, 0.08), center=(0.0, -0.08, -0.56), bevel=0.008)

    # Ventilated barrel handguard + short 20mm hollow barrel + compensator
    m.add_chamfer_box("ArmorMain", (0.15, 0.16, 0.32), center=(0.0, 0.08, -0.60), bevel=0.015)
    m.add_hollow_tube("ArmorFrame", 0.038, 0.020, 0.24, center=(0.0, 0.09, -0.86), axis="z", segments=12)
    m.add_hollow_tube("TurnPickSteel", 0.048, 0.024, 0.10, center=(0.0, 0.09, -1.01), axis="z", segments=10, smooth=False)

    # LogoDecal on left & right receiver faces
    m.add_decal_plate((0.09, 0.09, -0.10), normal=(1.0, 0.0, 0.0), width=0.16, height=0.12)
    m.add_decal_plate((-0.09, 0.09, -0.10), normal=(-1.0, 0.0, 0.0), width=0.16, height=0.12)

    root = scene.add_node("WeaponSMG", mesh=m)
    scene.add_node("Socket_Muzzle", translation=(0.0, 0.09, -1.07), parent=root)
    return scene.export_glb(out_dir / "weapon_smg.glb")


def build_weapon_pile_bunker(out_dir: Path) -> dict:
    """黒鉄重工: 右腕マウント型パイルバンカー（ハウジング・油圧シリンダー・撃発ドラム・可動杭 PileSpike）"""
    scene = GltfSceneBuilder("weapon_pile_bunker")
    m = MeshBuilder()

    # Heavy forearm grip & wrist-clamp saddle at (0, 0, 0)
    m.add_chamfer_box("ArmorFrame", (0.12, 0.22, 0.16), center=(0.0, -0.08, 0.02), bevel=0.012, rot_deg=(12.0, 0.0, 0.0))
    m.add_chamfer_box("ArmorFrame", (0.20, 0.14, 0.34), center=(0.0, -0.02, -0.06), bevel=0.014)

    # Massive industrial main housing block (z = +0.34 .. -0.82)
    m.add_chamfer_box("ArmorMain", (0.34, 0.34, 1.16), center=(0.0, 0.08, -0.24), bevel=0.028)
    # Upper reinforced spine rail & side armor cheek plates
    m.add_chamfer_box("ArmorFrame", (0.24, 0.09, 0.96), center=(0.0, 0.28, -0.24), bevel=0.014)
    for sx in (-1.0, 1.0):
        m.add_chamfer_box("ArmorMain", (0.06, 0.26, 0.86), center=(sx * 0.19, 0.08, -0.26), bevel=0.014)
        m.add_hex_bolts(
            [(sx * 0.225, 0.16, 0.08), (sx * 0.225, 0.16, -0.60), (sx * 0.225, 0.00, 0.08), (sx * 0.225, 0.00, -0.60)],
            axis="x",
        )

    # Heavy rear percussion breech drum & pyrotechnic charge chamber (+Z rear & top-right)
    m.add_cylinder("ArmorFrame", 0.17, 0.17, 0.28, center=(0.0, 0.09, 0.40), axis="z", segments=16)
    m.add_cylinder("ArmorMain", 0.15, 0.15, 0.24, center=(0.14, 0.26, 0.04), axis="z", segments=14)
    m.add_cylinder("TurnPickSteel", 0.08, 0.08, 0.27, center=(0.14, 0.26, 0.04), axis="z", segments=10)
    # Rear blowback exhaust louvers & pressure charge status lens
    m.add_louvers((0.0, 0.09, 0.54), width=0.22, height=0.18, slat_count=4, facing="+z")
    m.add_sensor_lens((-0.10, 0.29, 0.18), radius=0.032, depth=0.04, axis="y", forward_sign=1.0)

    # Twin heavy exposed hydraulic drive cylinders flanking the housing along -Z
    for sx in (-1.0, 1.0):
        m.add_piston((sx * 0.23, 0.18, 0.24), (sx * 0.23, 0.18, -0.84), r_housing=0.046, r_rod=0.026)
        m.add_piston((sx * 0.23, -0.02, 0.20), (sx * 0.23, -0.02, -0.80), r_housing=0.038, r_rod=0.022)

    # Front heavy guide barrel shroud & reinforced armor impact bumper collar (z = -0.82 .. -1.08)
    m.add_hollow_tube("ArmorFrame", 0.125, 0.072, 0.28, center=(0.0, 0.08, -0.94), axis="z", segments=14)
    m.add_chamfer_box("TurnPickSteel", (0.32, 0.30, 0.08), center=(0.0, 0.08, -0.84), bevel=0.015)
    # Twin front contact-anchor prongs flanking the pile exit
    for sx in (-1.0, 1.0):
        m.add_tapered_box(
            "TurnPickSteel",
            bot_x=0.06, bot_z=0.22, top_x=0.05, top_z=0.14, height=0.12,
            center=(sx * 0.14, 0.08, -1.02),
        )

    # Corporate LogoDecal on left & right armored cheek plates
    m.add_decal_plate((0.22, 0.08, -0.26), normal=(1.0, 0.0, 0.0), width=0.24, height=0.18)
    m.add_decal_plate((-0.22, 0.08, -0.26), normal=(-1.0, 0.0, 0.0), width=0.24, height=0.18)

    root = scene.add_node("WeaponPileBunker", mesh=m)

    # Distinct movable heavy steel pile spike child node (thrusts forward along -Z)
    spike_m = MeshBuilder()
    # Rear ram piston flange (stays inside housing even at full ~0.85m forward stroke)
    spike_m.add_cylinder("ArmorFrame", 0.076, 0.076, 0.08, center=(0.0, 0.0, 0.52), axis="z", segments=10)
    # Long forged octagonal steel shaft (local z = +0.54 .. -0.66)
    spike_m.add_cylinder("TurnPickSteel", 0.058, 0.058, 1.20, center=(0.0, 0.0, -0.06), axis="z", segments=8, smooth=False)
    # Reinforced collar ring before spearhead
    spike_m.add_cylinder("ArmorFrame", 0.068, 0.068, 0.07, center=(0.0, 0.0, -0.64), axis="z", segments=8, smooth=False)
    # Hardened armor-piercing spearhead tip pointing along -Z (local z = -0.66 .. -0.98)
    spike_m.add_cylinder("TurnPickSteel", 0.008, 0.064, 0.32, center=(0.0, 0.0, -0.82), axis="z", segments=8, smooth=False)
    scene.add_node("PileSpike", mesh=spike_m, translation=(0.0, 0.08, -0.55), parent=root)

    scene.add_node("Socket_Muzzle", translation=(0.0, 0.08, -1.55), parent=root)
    return scene.export_glb(out_dir / "weapon_pile_bunker.glb")


# ---------------------------------------------------------------------------
# Section 4: Striker (Gekko-motif) & Vanguard (Tieren-motif) Models (10)
# ---------------------------------------------------------------------------

def _add_muscle_strand(
    m: MeshBuilder,
    p0: Vec3,
    p1: Vec3,
    radius: float,
    material: str = "MuscleFiber",
    segments: int = 12,
) -> None:
    """Adds a smooth multi-ring sculpted organic muscle fiber belly between p0 and p1."""
    diff = v_sub(p1, p0)
    total_len = v_len(diff)
    if total_len < 1e-4:
        return
    profile = [
        (0.00, 0.58),
        (0.14, 0.90),
        (0.32, 1.14),
        (0.50, 1.20),
        (0.68, 1.12),
        (0.86, 0.88),
        (1.00, 0.58),
    ]
    rings = [(v_lerp(p0, p1, t), radius * s, radius * s) for t, s in profile]
    m.add_lofted_tube(
        material,
        rings,
        segments=segments,
        cap_start=True,
        cap_end=True,
        flute_amp=0.05,
        flute_count=6,
        uv_u_scale=1.0,
        uv_v_scale=1.5,
        dome_cap=radius * 0.25,
    )


def build_torso_striker(out_dir: Path) -> dict:
    """ストライダー技研: 月光モチーフ・コンパクトステルス骨盤コア＆ネックペデスタル（腕なし構造）"""
    scene = GltfSceneBuilder("torso_striker")
    m = MeshBuilder()

    # Compact gimbaled waist ring directly atop the hips (y = 0)
    m.add_cylinder("ArmorFrame", 0.30, 0.34, 0.09, center=(0.0, 0.045, 0.0), axis="y", segments=16)

    # Compact, angular dark stealth pelvis/waist core (NO bulky humanoid chest, NO shoulder sponsons)
    core_zy = [
        (-0.46, 0.12),
        (0.38, 0.10),
        (0.44, 0.36),
        (0.18, 0.48),
        (-0.26, 0.46),
        (-0.54, 0.28),
    ]
    m.add_extruded_x("ArmorMain", core_zy, width_x=0.64, center=(0.0, 0.0, 0.0))

    # Sleek faceted dorsal stealth carapace & subtle side cheek armor plates (flush, no arm sockets)
    m.add_tapered_box(
        "ArmorMain",
        bot_x=0.68, bot_z=0.72, top_x=0.46, top_z=0.48, height=0.14,
        center=(0.0, 0.46, -0.02), top_shift_z=0.02,
    )
    for sx in (-1.0, 1.0):
        m.add_chamfer_box("ArmorFrame", (0.06, 0.22, 0.56), center=(sx * 0.34, 0.28, -0.02), bevel=0.014)
        m.add_louvers((sx * 0.37, 0.26, 0.12), width=0.22, height=0.10, slat_count=3, facing="+x" if sx > 0 else "-x")

    # Forward angular chin sensor housing under core nose (matches Gekko lower belly optic)
    m.add_chamfer_box("ArmorFrame", (0.28, 0.12, 0.18), center=(0.0, 0.18, -0.50), bevel=0.014)
    m.add_sensor_lens((0.0, 0.18, -0.59), radius=0.042, depth=0.04, axis="z", forward_sign=-1.0)

    # Rear compact turbine / heat-sink vent bustle
    m.add_chamfer_box("ArmorFrame", (0.48, 0.24, 0.22), center=(0.0, 0.26, 0.46), bevel=0.018)
    m.add_louvers((0.0, 0.26, 0.57), width=0.32, height=0.14, slat_count=4, facing="+z")

    # Clean narrow neck pedestal on top for the wide hammerhead head turret
    m.add_cylinder("ArmorFrame", 0.16, 0.15, 0.12, center=(0.0, 0.54, -0.04), axis="y", segments=14)
    m.add_chamfer_box("ArmorMain", (0.26, 0.08, 0.28), center=(0.0, 0.50, -0.04), bevel=0.012)

    # LogoDecal on left & right stealth flanks
    m.add_decal_plate((-0.375, 0.30, -0.10), normal=(-1.0, 0.0, 0.0), width=0.18, height=0.14)
    m.add_decal_plate((0.375, 0.30, -0.10), normal=(1.0, 0.0, 0.0), width=0.18, height=0.14)

    root = scene.add_node("TorsoStriker", mesh=m)
    scene.add_node("Socket_Neck", translation=(0.0, 0.60, -0.04), parent=root)
    # Flush compatibility shoulder sockets (unused when is_armless=true)
    scene.add_node("Socket_Shoulder_R", translation=(0.36, 0.32, -0.02), parent=root)
    scene.add_node("Socket_Shoulder_L", translation=(-0.36, 0.32, -0.02), parent=root)
    return scene.export_glb(out_dir / "torso_striker.glb")


def build_head_striker(out_dir: Path) -> dict:
    """ストライダー技研: 月光モチーフ・ワイドハンマーヘッド型ステルスカメラ砲塔（上部Socket_Weapon付）"""
    scene = GltfSceneBuilder("head_striker")
    m = MeshBuilder()

    # Gimbal turret neck base collar at (0, 0, 0)
    m.add_cylinder("ArmorFrame", 0.17, 0.19, 0.08, center=(0.0, 0.04, 0.0), axis="y", segments=14)

    # Wide angular hammerhead stealth turret body (horizontal wedge/box profile)
    hammer_zy = [
        (-0.34, 0.08),
        (0.28, 0.09),
        (0.32, 0.30),
        (-0.08, 0.34),
        (-0.38, 0.24),
    ]
    m.add_extruded_x("ArmorMain", hammer_zy, width_x=1.12, center=(0.0, 0.0, 0.0))

    # Tapered stealth upper deck & subtle angled brow overhangs
    m.add_tapered_box(
        "ArmorMain",
        bot_x=1.08, bot_z=0.58, top_x=0.92, top_z=0.44, height=0.07,
        center=(0.0, 0.34, -0.02),
    )

    # Recessed central armored camera / optic sensor pod protruding forward
    m.add_chamfer_box("ArmorMain", (0.34, 0.24, 0.28), center=(0.0, 0.22, -0.34), bevel=0.02)
    m.add_chamfer_box("ArmorFrame", (0.28, 0.16, 0.14), center=(0.0, 0.20, -0.44), bevel=0.012)
    m.add_sensor_lens((0.0, 0.21, -0.50), radius=0.048, depth=0.05, axis="z", forward_sign=-1.0)
    m.add_chamfer_box("SensorGlass", (0.22, 0.032, 0.03), center=(0.0, 0.27, -0.48), bevel=0.004)
    # Lower chin micro-sensor array under central pod
    m.add_chamfer_box("ArmorFrame", (0.22, 0.08, 0.16), center=(0.0, 0.09, -0.34), bevel=0.01)

    # Twin vertical slotted side weapon/sensor pods on the left and right hammerhead tips!
    for sx in (-1.0, 1.0):
        # Strut collar joining hammerhead body to vertical tip pod
        m.add_chamfer_box("ArmorFrame", (0.10, 0.20, 0.28), center=(sx * 0.56, 0.21, -0.02), bevel=0.012)
        # Tall vertical angular stealth wingtip pod (iconic Gekko silhouette)
        m.add_chamfer_box("ArmorMain", (0.16, 0.44, 0.34), center=(sx * 0.66, 0.24, -0.02), bevel=0.018)
        # Vertical recessed dark frontal slot & internal sensor bar
        m.add_chamfer_box("ArmorFrame", (0.09, 0.34, 0.10), center=(sx * 0.66, 0.24, -0.17), bevel=0.008)
        m.add_chamfer_box("SensorGlass", (0.04, 0.22, 0.03), center=(sx * 0.66, 0.24, -0.21), bevel=0.004)
        # Outer flank reinforcement rib
        m.add_chamfer_box("ArmorFrame", (0.03, 0.36, 0.18), center=(sx * 0.745, 0.24, 0.0), bevel=0.006)
        # Top/bottom stealth bevel caps on vertical pods
        m.add_tapered_box(
            "ArmorFrame",
            bot_x=0.14, bot_z=0.30, top_x=0.10, top_z=0.22, height=0.06,
            center=(sx * 0.66, 0.48, -0.02),
        )

    # Rear sensor spine & dual fine comms whip antennas
    m.add_chamfer_box("ArmorFrame", (0.42, 0.16, 0.20), center=(0.0, 0.22, 0.34), bevel=0.016)
    m.add_louvers((0.0, 0.21, 0.44), width=0.28, height=0.10, slat_count=3, facing="+z")
    for sx in (-0.16, 0.16):
        m.add_cylinder("TurnPickSteel", 0.008, 0.004, 0.36, center=(sx, 0.46, 0.26), axis="y", segments=8, rot_deg=(-12.0, 0.0, 0.0))

    # Top dorsal weapon turret mount ring (for coaxial twin machine guns)
    m.add_cylinder("ArmorFrame", 0.13, 0.12, 0.05, center=(0.0, 0.38, -0.04), axis="y", segments=14)

    # LogoDecal on left & right front-upper hammerhead panels
    m.add_decal_plate((-0.36, 0.22, -0.37), normal=(0.0, 0.18, -0.984), width=0.18, height=0.12)
    m.add_decal_plate((0.36, 0.22, -0.37), normal=(0.0, 0.18, -0.984), width=0.18, height=0.12)

    root = scene.add_node("HeadStriker", mesh=m)
    scene.add_node("Socket_Weapon", translation=(0.0, 0.40, -0.04), parent=root)
    return scene.export_glb(out_dir / "head_striker.glb")


def build_arm_striker(out_dir: Path) -> dict:
    """ストライダー技研: 腕部レス互換マイクロキャップ（is_armless=true時は非生成）"""
    scene = GltfSceneBuilder("arm_striker")
    m = MeshBuilder()

    # Minimal flush micro-cap passing validate_glb_file (ArmorMain + ArmorFrame + LogoDecal)
    m.add_chamfer_box("ArmorMain", (0.06, 0.08, 0.08), center=(0.02, 0.0, 0.0), bevel=0.01)
    m.add_cylinder("ArmorFrame", 0.03, 0.03, 0.04, center=(0.0, 0.0, 0.0), axis="x", segments=8)
    m.add_decal_plate((0.05, 0.0, 0.0), normal=(1.0, 0.0, 0.0), width=0.05, height=0.05)

    root = scene.add_node("ArmStriker", mesh=m)
    scene.add_node("Socket_Weapon", translation=(0.0, 0.0, 0.0), parent=root)
    return scene.export_glb(out_dir / "arm_striker.glb")


def _build_biped_muscle_leg_side(
    scene: GltfSceneBuilder,
    side_sign: float,
    leg_name: str,
) -> None:
    """Builds LeftLeg (-1) or RightLeg (+1) for leg_biped_muscle with sculpted glossy bio-muscle & raptor claws."""
    leg_root = scene.add_node(leg_name, translation=(side_sign * 0.42, 1.36, 0.0))

    # UpperLeg: rest rotation -26 deg X (matches LegSuspensionAnimator reverse/muscle kinematics)
    thigh_m = MeshBuilder()
    # Hip mechanical ball-joint hub
    thigh_m.add_cylinder("ArmorFrame", 0.11, 0.11, 0.18, center=(0.0, 0.0, 0.0), axis="x", segments=12)

    # Angular stealth hip armor pod overhanging upper-outer thigh + iconic amber circular side marker
    thigh_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.14, bot_z=0.34, top_x=0.20, top_z=0.40, height=0.24,
        center=(side_sign * 0.12, -0.05, 0.02), rot_deg=(12.0, 0.0, side_sign * -10.0),
    )
    # Amber/yellow circular side hip marker (iconic Gekko detail)
    thigh_m.add_cylinder("ArmorFrame", 0.052, 0.052, 0.04, center=(side_sign * 0.21, -0.06, -0.05), axis="x", segments=14)
    thigh_m.add_cylinder("SensorGlass", 0.038, 0.038, 0.05, center=(side_sign * 0.215, -0.06, -0.05), axis="x", segments=14)
    # Subtle dark stealth upper-thigh cap plate hugging top-front of thigh (leaving muscle exposed)
    thigh_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.14, bot_z=0.10, top_x=0.20, top_z=0.16, height=0.22,
        center=(side_sign * 0.02, -0.14, -0.13), rot_deg=(8.0, 0.0, 0.0),
    )

    # Sculpted primary organic thigh muscle mass (bulging quadriceps & hamstrings, smooth lofted tube)
    thigh_rings = [
        ((0.0, -0.02, 0.00), 0.135, 0.155),
        ((side_sign * 0.01, -0.10, -0.01), 0.168, 0.198),
        ((side_sign * 0.015, -0.22, -0.015), 0.186, 0.224),
        ((side_sign * 0.01, -0.34, -0.01), 0.174, 0.206),
        ((side_sign * 0.005, -0.46, 0.00), 0.146, 0.168),
        ((0.0, -0.56, 0.005), 0.122, 0.134),
        ((0.0, -0.62, 0.00), 0.110, 0.118),
    ]
    thigh_m.add_lofted_tube(
        "MuscleFiber",
        thigh_rings,
        segments=18,
        cap_start=True,
        cap_end=True,
        flute_amp=0.055,
        flute_count=6,
        uv_u_scale=1.5,
        uv_v_scale=2.0,
        dome_cap=0.04,
    )
    # Distinct anterior quadriceps ridge & posterior hamstring belly for sculpted organic contour
    quad_rings = [
        ((0.0, -0.08, -0.06), 0.065, 0.065),
        ((0.0, -0.24, -0.11), 0.115, 0.105),
        ((0.0, -0.42, -0.09), 0.098, 0.088),
        ((0.0, -0.58, -0.05), 0.062, 0.058),
    ]
    thigh_m.add_lofted_tube("MuscleFiber", quad_rings, segments=14, flute_amp=0.04, flute_count=4, uv_v_scale=1.6, dome_cap=0.025)
    ham_rings = [
        ((0.0, -0.06, 0.06), 0.075, 0.070),
        ((0.0, -0.24, 0.11), 0.122, 0.110),
        ((0.0, -0.44, 0.08), 0.095, 0.085),
        ((0.0, -0.58, 0.04), 0.060, 0.055),
    ]
    thigh_m.add_lofted_tube("MuscleFiber", ham_rings, segments=14, flute_amp=0.04, flute_count=4, uv_v_scale=1.6, dome_cap=0.025)

    # LogoDecal on angular stealth hip pod outer face
    thigh_m.add_decal_plate(
        (side_sign * 0.215, -0.03, 0.08),
        normal=(side_sign * 0.985, -0.17, 0.0),
        width=0.14,
        height=0.12,
    )
    upper_node = scene.add_node("UpperLeg", mesh=thigh_m, rot_deg=(-26.0, 0.0, 0.0), parent=leg_root)

    # KneePivot at (0, -0.62, 0): rest rotation +48.1 deg X (tapered muscular knee joint)
    knee_m = MeshBuilder()
    knee_m.add_cylinder("ArmorFrame", 0.095, 0.095, 0.22, center=(0.0, 0.0, 0.0), axis="x", segments=14)
    # Rounded organic muscular knee capsule
    knee_rings = [
        ((0.0, 0.07, 0.0), 0.105, 0.115),
        ((0.0, 0.00, 0.01), 0.124, 0.136),
        ((0.0, -0.07, 0.0), 0.108, 0.118),
    ]
    knee_m.add_lofted_tube("MuscleFiber", knee_rings, segments=16, uv_v_scale=0.6, dome_cap=0.02)
    # Subtle dark stealth patella/knee-cap plate
    knee_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.14, bot_z=0.10, top_x=0.18, top_z=0.12, height=0.16,
        center=(0.0, 0.01, 0.11), rot_deg=(-10.0, 0.0, 0.0),
    )
    knee_node = scene.add_node("KneePivot", mesh=knee_m, translation=(0.0, -0.62, 0.0), rot_deg=(48.1, 0.0, 0.0), parent=upper_node)

    # LowerLeg: sculpted glossy-black gastrocnemius calf tapering into pale greyish-tan sinewy ankle
    shin_m = MeshBuilder()
    # Sculpted organic black calf muscle mass (y = -0.02 down to ankle transition at y = -0.52)
    calf_rings = [
        ((0.0, -0.02, 0.00), 0.112, 0.122),
        ((0.0, -0.10, 0.015), 0.142, 0.164),
        ((0.0, -0.20, 0.030), 0.156, 0.186),
        ((0.0, -0.32, 0.022), 0.138, 0.160),
        ((0.0, -0.43, 0.010), 0.106, 0.118),
        ((0.0, -0.52, 0.000), 0.084, 0.092),
    ]
    shin_m.add_lofted_tube(
        "MuscleFiber",
        calf_rings,
        segments=18,
        cap_start=True,
        cap_end=True,
        flute_amp=0.06,
        flute_count=6,
        uv_u_scale=1.5,
        uv_v_scale=2.0,
        dome_cap=0.02,
    )
    # Twin sculpted gastrocnemius muscle heads on posterior calf
    for gx in (-0.052, 0.052):
        gastro_rings = [
            ((gx, -0.06, 0.04), 0.052, 0.056),
            ((gx * 1.15, -0.20, 0.095), 0.086, 0.092),
            ((gx * 0.9, -0.36, 0.065), 0.068, 0.072),
            ((gx * 0.5, -0.49, 0.030), 0.042, 0.044),
        ]
        shin_m.add_lofted_tube("MuscleFiber", gastro_rings, segments=12, flute_amp=0.04, flute_count=4, uv_v_scale=1.4, dome_cap=0.018)

    # Subtle ankle transition collar separating black bio-muscle from pale greyish-tan sinew
    shin_m.add_cylinder("ArmorFrame", 0.088, 0.088, 0.032, center=(0.0, -0.52, 0.0), axis="y", segments=16)

    # Lower ankle pale greyish-tan sinewy tendon sleeve (MuscleTendon) running down to foot joint (-0.74)
    tendon_rings = [
        ((0.0, -0.52, 0.00), 0.084, 0.092),
        ((0.0, -0.60, 0.005), 0.074, 0.082),
        ((0.0, -0.68, 0.00), 0.068, 0.076),
        ((0.0, -0.74, 0.00), 0.072, 0.080),
    ]
    shin_m.add_lofted_tube(
        "MuscleTendon",
        tendon_rings,
        segments=16,
        cap_start=True,
        cap_end=True,
        flute_amp=0.085,
        flute_count=8,
        uv_u_scale=1.5,
        uv_v_scale=1.4,
    )
    # Prominent rear Achilles tendon cord (MuscleTendon)
    achilles_rings = [
        ((0.0, -0.44, 0.068), 0.034, 0.034),
        ((0.0, -0.58, 0.064), 0.032, 0.034),
        ((0.0, -0.73, 0.056), 0.030, 0.032),
    ]
    shin_m.add_lofted_tube("MuscleTendon", achilles_rings, segments=10, uv_v_scale=1.2)
    scene.add_node("LowerLeg", mesh=shin_m, parent=knee_node)

    # RollerFoot at (0, -0.74, 0): rest rotation -22.1 deg X -> world y = 0.11712m, world rot = 0 deg
    # Ground y=0.0000m corresponds to local y = -0.11712m!
    # Pale greyish-tan sinewy ankle/foot transitioning into 3-toed splayed raptor/bird claws gripping y=0.0!
    foot_m = MeshBuilder()
    # Organic sinewy ankle-to-instep hub (MuscleTendon)
    instep_rings = [
        ((0.0, 0.02, 0.00), 0.074, 0.082),
        ((0.0, -0.03, -0.02), 0.090, 0.105),
        ((0.0, -0.075, -0.04), 0.095, 0.115),
    ]
    foot_m.add_lofted_tube("MuscleTendon", instep_rings, segments=14, flute_amp=0.06, flute_count=6, dome_cap=0.015)

    # 3 forward splayed organic raptor/bird toes (left, center, right) gripping the ground at local y = -0.1171m
    toe_specs = [
        # (tip_x, tip_z, mid_x, mid_z, width_r)
        (-0.19, -0.46, -0.10, -0.24, 0.036),
        (0.00, -0.54, 0.00, -0.28, 0.042),
        (0.19, -0.46, 0.10, -0.24, 0.036),
    ]
    for tx, tz, mx, mz, wr in toe_specs:
        # Organic sinewy toe shaft arching down onto the ground
        toe_rings = [
            ((mx * 0.35, -0.035, -0.05), wr * 1.15, wr * 1.05),
            ((mx, -0.062, mz), wr * 0.96, wr * 0.90),
            ((tx * 0.80, -0.082, tz * 0.80), wr * 0.80, wr * 0.72),
            ((tx * 0.94, -0.092, tz * 0.94), wr * 0.62, wr * 0.54),
        ]
        foot_m.add_lofted_tube("MuscleTendon", toe_rings, segments=10, flute_amp=0.05, flute_count=4, dome_cap=0.01)
        # Ground-gripping raptor claw pad & dark talon tip (bottom precisely at local y = -0.1171m)
        yaw = math.degrees(math.atan2(-tx, -tz))
        foot_m.add_tapered_box(
            "ArmorFrame",
            bot_x=wr * 1.65, bot_z=0.14, top_x=wr * 1.15, top_z=0.09, height=0.050,
            center=(tx * 0.98, -0.0921, tz * 0.98), top_shift_z=0.02, rot_deg=(0.0, yaw, 0.0),
        )
        foot_m.add_tapered_box(
            "TurnPickSteel",
            bot_x=wr * 1.10, bot_z=0.09, top_x=wr * 0.45, top_z=0.04, height=0.042,
            center=(tx * 1.10, -0.0961, tz * 1.10), top_shift_z=0.015, rot_deg=(0.0, yaw, 0.0),
        )

    # Rear balancing raptor dewclaw / heel spur touching local y = -0.1171m
    heel_rings = [
        ((0.0, -0.035, 0.04), 0.044, 0.042),
        ((0.0, -0.065, 0.16), 0.036, 0.034),
        ((0.0, -0.088, 0.27), 0.028, 0.026),
    ]
    foot_m.add_lofted_tube("MuscleTendon", heel_rings, segments=10, dome_cap=0.01)
    foot_m.add_tapered_box(
        "ArmorFrame",
        bot_x=0.075, bot_z=0.13, top_x=0.050, top_z=0.08, height=0.050,
        center=(0.0, -0.0921, 0.30), top_shift_z=-0.02,
    )
    foot_m.add_tapered_box(
        "TurnPickSteel",
        bot_x=0.048, bot_z=0.08, top_x=0.022, top_z=0.035, height=0.040,
        center=(0.0, -0.0971, 0.38), top_shift_z=-0.015,
    )
    scene.add_node("RollerFoot", mesh=foot_m, translation=(0.0, -0.74, 0.0), rot_deg=(-22.1, 0.0, 0.0), parent=knee_node)


def build_leg_biped_muscle(out_dir: Path) -> dict:
    """ストライダー技研: 月光モチーフ・彫刻的人工筋繊維二足＆猛禽類3本爪（原点 y=0 接地）"""
    scene = GltfSceneBuilder("leg_biped_muscle")

    pelvis_m = MeshBuilder()
    pelvis_m.add_chamfer_box("ArmorFrame", (0.64, 0.20, 0.56), center=(0.0, 0.0, 0.0), bevel=0.02)
    pelvis_m.add_cylinder("ArmorFrame", 0.30, 0.32, 0.08, center=(0.0, 0.13, 0.0), axis="y", segments=14)
    # Angular dark stealth pelvis front wedge
    pelvis_m.add_tapered_box("ArmorMain", bot_x=0.26, bot_z=0.26, top_x=0.38, top_z=0.36, height=0.24, center=(0.0, -0.03, -0.22))
    # Sculpted glossy-black gluteal / hip flexor muscles bridging pelvis to hip joints
    for sx in (-1.0, 1.0):
        _add_muscle_strand(pelvis_m, (sx * 0.20, 0.04, -0.14), (sx * 0.40, -0.06, -0.02), 0.065, "MuscleFiber", 12)
        _add_muscle_strand(pelvis_m, (sx * 0.20, 0.04, 0.14), (sx * 0.40, -0.06, 0.04), 0.072, "MuscleFiber", 12)
    scene.add_node("Pelvis", mesh=pelvis_m, translation=(0.0, 1.42, 0.0))

    _build_biped_muscle_leg_side(scene, -1.0, "LeftLeg")
    _build_biped_muscle_leg_side(scene, 1.0, "RightLeg")
    scene.add_node("Socket_Waist", translation=(0.0, 1.58, 0.0))
    return scene.export_glb(out_dir / "leg_biped_muscle.glb")


def build_weapon_rotary_mg(out_dir: Path) -> dict:
    """ストライダー技研: 月光モチーフ・頭部砲塔上面マウント連装同軸機銃"""
    scene = GltfSceneBuilder("weapon_rotary_mg")
    m = MeshBuilder()

    # Low-profile dorsal turret elevation cradle at (0, 0, 0)
    m.add_cylinder("ArmorFrame", 0.11, 0.10, 0.06, center=(0.0, 0.03, 0.0), axis="y", segments=12)
    m.add_chamfer_box("ArmorFrame", (0.18, 0.10, 0.22), center=(0.0, 0.09, -0.02), bevel=0.012)

    # Sleek stealth coaxial twin-gun receiver housing
    m.add_chamfer_box("ArmorMain", (0.24, 0.15, 0.60), center=(0.0, 0.15, -0.12), bevel=0.016)
    # Compact rear dual-feed ammo drum / box
    m.add_chamfer_box("ArmorFrame", (0.28, 0.14, 0.22), center=(0.0, 0.13, 0.24), bevel=0.014)
    # Coaxial top micro-optic sight
    m.add_chamfer_box("ArmorFrame", (0.08, 0.06, 0.14), center=(0.0, 0.24, -0.16), bevel=0.008)
    m.add_sensor_lens((0.0, 0.24, -0.24), radius=0.022, depth=0.03, axis="z", forward_sign=-1.0)

    # Sleek twin parallel long coaxial machine gun barrels (matching Gekko's dual top guns)
    for bx in (-0.062, 0.062):
        # Ventilated cooling jacket
        m.add_cylinder("ArmorFrame", 0.032, 0.030, 0.42, center=(bx, 0.15, -0.62), axis="z", segments=12)
        # Long slender precision barrel
        m.add_hollow_tube("ArmorFrame", 0.022, 0.012, 0.62, center=(bx, 0.15, -1.12), axis="z", segments=12)
        # Crisp flash hider tip
        m.add_hollow_tube("TurnPickSteel", 0.028, 0.014, 0.10, center=(bx, 0.15, -1.46), axis="z", segments=10, smooth=False)
    # Twin barrel stabilizer yoke
    m.add_chamfer_box("ArmorFrame", (0.17, 0.07, 0.06), center=(0.0, 0.15, -0.82), bevel=0.008)

    m.add_decal_plate((-0.12, 0.15, -0.10), normal=(-1.0, 0.0, 0.0), width=0.16, height=0.10)
    m.add_decal_plate((0.12, 0.15, -0.10), normal=(1.0, 0.0, 0.0), width=0.16, height=0.10)

    root = scene.add_node("WeaponRotaryMG", mesh=m)
    scene.add_node("Socket_Muzzle", translation=(0.0, 0.15, -1.52), parent=root)
    return scene.export_glb(out_dir / "weapon_rotary_mg.glb")


def build_torso_vanguard(out_dir: Path) -> dict:
    """黒鉄重工: ティエレンモチーフ・無骨陸戦胴体（前面中央ブロック・左胸リブドラム・橙インテーク・長鞭アンテナ）"""
    scene = GltfSceneBuilder("torso_vanguard")
    m = MeshBuilder()

    # Heavy cast-steel waist ring & dark mechanical abdomen drum (y = 0 .. 0.24)
    m.add_cylinder("ArmorFrame", 0.48, 0.50, 0.14, center=(0.0, 0.07, 0.0), axis="y", segments=16, smooth=False)
    m.add_cylinder("ArmorFrame", 0.42, 0.44, 0.14, center=(0.0, 0.19, 0.0), axis="y", segments=16, smooth=False)
    m.add_chamfer_box("ArmorFrame", (0.98, 0.16, 0.86), center=(0.0, 0.24, 0.0), bevel=0.024)

    # Bulky boxy Tieren-style rolled steel torso hull
    vanguard_zy = [
        (-0.52, 0.28),
        (0.54, 0.28),
        (0.58, 0.96),
        (0.18, 1.04),
        (-0.44, 1.00),
        (-0.58, 0.66),
        (-0.56, 0.34),
    ]
    m.add_extruded_x("ArmorMain", vanguard_zy, width_x=1.40, center=(0.0, 0.0, 0.0))

    # Protruding central rectangular chest armor block (iconic Tieren flat-faced center chest)
    m.add_chamfer_box("ArmorMain", (0.50, 0.58, 0.32), center=(0.06, 0.62, -0.58), bevel=0.025)
    # Recessed central port/viewport indentation on front center block
    m.add_cylinder("ArmorFrame", 0.048, 0.048, 0.04, center=(0.06, 0.64, -0.74), axis="z", segments=10)
    m.add_hex_bolts(
        [(-0.12, 0.82, -0.74), (0.24, 0.82, -0.74), (-0.12, 0.42, -0.74), (0.24, 0.42, -0.74)],
        axis="z",
    )

    # Ribbed left-chest cylindrical drum (mech's left = -X side of center chest, matching reference!)
    m.add_cylinder("ArmorMain", 0.19, 0.19, 0.36, center=(-0.26, 0.64, -0.56), axis="y", segments=14)
    for ry in (0.52, 0.62, 0.72):
        m.add_cylinder("ArmorFrame", 0.205, 0.205, 0.032, center=(-0.26, ry, -0.56), axis="y", segments=14)
    m.add_chamfer_box("ArmorMain", (0.30, 0.12, 0.26), center=(-0.26, 0.42, -0.54), bevel=0.016)

    # Bright "AccentOrange" upper-chest intake accents on left & right flanks (matching Tieren reference!)
    for sx in (-1.0, 1.0):
        # Armored intake shroud frame
        m.add_chamfer_box("ArmorFrame", (0.20, 0.28, 0.22), center=(sx * 0.56, 0.70, -0.54), bevel=0.016)
        # Prominent matte military caution orange intake housing & angled louvers
        m.add_chamfer_box("AccentOrange", (0.16, 0.24, 0.20), center=(sx * 0.57, 0.70, -0.58), bevel=0.012, rot_deg=(-12.0, sx * -10.0, 0.0))
        m.add_chamfer_box("ArmorFrame", (0.12, 0.04, 0.05), center=(sx * 0.57, 0.74, -0.68), bevel=0.005)
        m.add_chamfer_box("ArmorFrame", (0.12, 0.04, 0.05), center=(sx * 0.57, 0.66, -0.68), bevel=0.005)

    # Heavy blocky upper-shoulder deck armor blocks + shoulder mounting sponsons
    for sx in (-1.0, 1.0):
        m.add_chamfer_box("ArmorMain", (0.34, 0.18, 0.78), center=(sx * 0.56, 0.96, -0.02), bevel=0.022)
        m.add_chamfer_box("ArmorMain", (0.24, 0.56, 0.80), center=(sx * 0.76, 0.72, 0.0), bevel=0.03)
        m.add_cylinder("ArmorFrame", 0.22, 0.22, 0.14, center=(sx * 0.88, 0.80, 0.0), axis="x", segments=12)
        m.add_hex_bolts([(sx * 0.89, 0.90, -0.26), (sx * 0.89, 0.90, 0.26), (sx * 0.89, 0.54, -0.26), (sx * 0.89, 0.54, 0.26)], axis="x")

    # Recessed neck well (Tieren head sits low between blocky shoulder decks)
    m.add_cylinder("ArmorFrame", 0.30, 0.32, 0.08, center=(0.0, 0.98, -0.06), axis="y", segments=14, smooth=False)

    # Tall thin rear-left whip antenna (iconic Tieren silhouette, rising high on -X rear deck!)
    m.add_cylinder("ArmorFrame", 0.045, 0.035, 0.14, center=(-0.44, 1.08, 0.34), axis="y", segments=10)
    m.add_cylinder("TurnPickSteel", 0.014, 0.007, 0.88, center=(-0.44, 1.56, 0.34), axis="y", segments=8)
    m.add_cylinder("ArmorFrame", 0.022, 0.022, 0.04, center=(-0.44, 2.01, 0.34), axis="y", segments=8)

    # Heavy Rear Diesel/Generator Backpack + Twin Cylindrical Fuel Tanks
    m.add_chamfer_box("ArmorFrame", (1.12, 0.72, 0.46), center=(0.0, 0.62, 0.70), bevel=0.03)
    m.add_chamfer_box("ArmorMain", (1.00, 0.58, 0.18), center=(0.0, 0.64, 0.94), bevel=0.025)
    m.add_louvers((0.0, 0.44, 1.03), width=0.64, height=0.22, slat_count=5, facing="+z")
    for sx in (-0.36, 0.36):
        m.add_cylinder("ArmorMain", 0.14, 0.14, 0.54, center=(sx, 0.64, 0.92), axis="y", segments=12)
        m.add_hollow_tube("TurnPickSteel", 0.072, 0.050, 0.22, center=(sx, 1.02, 0.80), axis="y", segments=12, rot_deg=(18.0, 0.0, 0.0))

    # LogoDecal on protruding central chest block and rear generator pack
    m.add_decal_plate((0.06, 0.48, -0.742), normal=(0.0, 0.0, -1.0), width=0.24, height=0.20)
    m.add_decal_plate((0.0, 0.76, 1.03), normal=(0.0, 0.0, 1.0), width=0.26, height=0.24)

    root = scene.add_node("TorsoVanguard", mesh=m)
    scene.add_node("Socket_Neck", translation=(0.0, 0.98, -0.06), parent=root)
    scene.add_node("Socket_Shoulder_R", translation=(0.90, 0.80, 0.0), parent=root)
    scene.add_node("Socket_Shoulder_L", translation=(-0.90, 0.80, 0.0), parent=root)
    return scene.export_glb(out_dir / "torso_vanguard.glb")


def build_head_vanguard(out_dir: Path) -> dict:
    """黒鉄重工: ティエレンモチーフ・低背埋込ドーム型モノアイ頭部（上部センサーナブ付）"""
    scene = GltfSceneBuilder("head_vanguard")
    m = MeshBuilder()

    # Wide low-profile armored neck ring
    m.add_cylinder("ArmorFrame", 0.24, 0.26, 0.06, center=(0.0, 0.03, 0.0), axis="y", segments=14, smooth=False)

    # Squat, recessed armored dome head sitting low in torso collar
    m.add_cylinder("ArmorMain", 0.32, 0.30, 0.14, center=(0.0, 0.12, 0.0), axis="y", segments=14, smooth=False)
    m.add_cylinder("ArmorMain", 0.30, 0.20, 0.09, center=(0.0, 0.235, 0.02), axis="y", segments=14, smooth=False)
    # Rear armored dome hump
    m.add_chamfer_box("ArmorMain", (0.34, 0.14, 0.22), center=(0.0, 0.15, 0.18), bevel=0.02)

    # Dark recessed horizontal mono-eye visor slit + glowing mono-eye lens
    m.add_chamfer_box("ArmorFrame", (0.44, 0.08, 0.18), center=(0.0, 0.12, -0.22), bevel=0.012)
    m.add_chamfer_box("SensorGlass", (0.32, 0.032, 0.03), center=(0.0, 0.12, -0.305), bevel=0.004)
    m.add_sensor_lens((0.0, 0.12, -0.32), radius=0.040, depth=0.04, axis="z", forward_sign=-1.0)

    # Iconic Tieren small top-front sensor nub / camera barrel
    m.add_chamfer_box("ArmorMain", (0.14, 0.09, 0.18), center=(0.0, 0.27, -0.06), bevel=0.014)
    m.add_sensor_lens((0.0, 0.27, -0.16), radius=0.032, depth=0.04, axis="z", forward_sign=-1.0)
    m.add_hex_bolts([(-0.14, 0.28, 0.06), (0.14, 0.28, 0.06)], axis="y")

    m.add_decal_plate((0.0, 0.275, 0.08), normal=(0.0, 0.94, 0.34), width=0.14, height=0.14, up_hint=(0.0, 0.0, -1.0))

    scene.add_node("HeadVanguard", mesh=m)
    return scene.export_glb(out_dir / "head_vanguard.glb")


def build_arm_vanguard(out_dir: Path) -> dict:
    """黒鉄重工: ティエレンモチーフ・超大型L/U字ラップアラウンド肩シールド付き重腕部（原点=右肩ジョイント）"""
    scene = GltfSceneBuilder("arm_vanguard")
    m = MeshBuilder()

    # Heavy shoulder drum joint at (0, 0, 0)
    m.add_cylinder("ArmorFrame", 0.18, 0.18, 0.28, center=(0.06, 0.0, 0.0), axis="x", segments=14)
    # Inner dark mechanical bracket supporting the massive wrap-around shoulder shield
    m.add_chamfer_box("ArmorFrame", (0.34, 0.34, 0.50), center=(0.24, 0.10, 0.0), bevel=0.022)

    # ICONIC TIEREN MASSIVE L/U-SHAPED WRAP-AROUND SHOULDER ARMOR BLOCK SHIELD!
    # 1) Thick top overhang rising high above the shoulder line (y = +0.24 .. +0.46)
    m.add_chamfer_box("ArmorMain", (0.58, 0.22, 0.78), center=(0.24, 0.35, 0.0), bevel=0.03)
    # Ribbed inner-top overhang edge (4 thick structural ribs facing inward over shoulder)
    for rz in (-0.27, -0.09, 0.09, 0.27):
        m.add_chamfer_box("ArmorMain", (0.18, 0.24, 0.11), center=(-0.06, 0.35, rz), bevel=0.015)
        m.add_chamfer_box("ArmorFrame", (0.14, 0.18, 0.05), center=(-0.05, 0.35, rz + 0.09 if rz < 0.2 else rz - 0.09), bevel=0.008)

    # 2) Thick massive outer vertical armored slab (~0.24 x 0.98 x 0.78m) extending down to elbow height!
    m.add_chamfer_box("ArmorMain", (0.24, 0.98, 0.78), center=(0.48, -0.08, 0.0), bevel=0.032)
    # Outer vertical slab horizontal reinforcing bands & rivet panels
    for by in (0.24, -0.10, -0.44):
        m.add_chamfer_box("ArmorMain", (0.28, 0.14, 0.82), center=(0.49, by, 0.0), bevel=0.02)
        m.add_chamfer_box("ArmorFrame", (0.26, 0.04, 0.74), center=(0.49, by - 0.08, 0.0), bevel=0.008)
    m.add_hex_bolts(
        [
            (0.635, 0.28, -0.30), (0.635, 0.28, 0.30),
            (0.635, -0.06, -0.30), (0.635, -0.06, 0.30),
            (0.635, -0.40, -0.30), (0.635, -0.40, 0.30),
        ],
        axis="x",
    )

    # Chunky heavy industrial upper arm, elbow hinge drum, and thick blocky forearm
    m.add_chamfer_box("ArmorFrame", (0.26, 0.36, 0.28), center=(0.14, -0.22, 0.0), bevel=0.02)
    m.add_chamfer_box("ArmorMain", (0.30, 0.26, 0.32), center=(0.14, -0.22, 0.0), bevel=0.022)
    m.add_cylinder("ArmorFrame", 0.15, 0.15, 0.32, center=(0.16, -0.42, 0.0), axis="x", segments=12)
    m.add_chamfer_box("ArmorMain", (0.32, 0.28, 0.56), center=(0.18, -0.42, -0.24), bevel=0.026)
    # Heavy outer forearm knuckle guard cuff
    m.add_chamfer_box("ArmorMain", (0.10, 0.30, 0.44), center=(0.35, -0.42, -0.26), bevel=0.018)

    # Heavy industrial manipulator clamp at weapon socket
    m.add_chamfer_box("ArmorFrame", (0.24, 0.18, 0.18), center=(0.10, -0.46, -0.52), bevel=0.016)
    for fx in (-0.01, 0.09):
        m.add_chamfer_box("TurnPickSteel", (0.045, 0.055, 0.13), center=(fx, -0.42, -0.62), bevel=0.006)
    m.add_chamfer_box("TurnPickSteel", (0.065, 0.055, 0.13), center=(0.04, -0.52, -0.62), bevel=0.006)

    # LogoDecal prominently centered on the massive outer shoulder shield slab
    m.add_decal_plate((0.635, -0.10, 0.0), normal=(1.0, 0.0, 0.0), width=0.34, height=0.32)

    root = scene.add_node("ArmVanguard", mesh=m)
    scene.add_node("Socket_Weapon", translation=(0.04, -0.48, -0.56), parent=root)
    return scene.export_glb(out_dir / "arm_vanguard.glb")


def _build_tieren_left_leg_shield() -> MeshBuilder:
    """
    Builds the iconic Tieren huge asymmetric front-outer knee/shin shield (~0.56 x 1.02 x 0.13m)
    in its own local frame: top U-notch cutout, slight lower forward curve/lip, central bolt/port
    indentation, rear mounting bracket, and front LogoDecal.
    """
    sb = MeshBuilder()
    # Main thick armored shield slab (width 0.56, height 0.70, thickness 0.13)
    sb.add_chamfer_box("ArmorMain", (0.56, 0.70, 0.13), center=(0.0, 0.02, 0.0), bevel=0.024)

    # Distinct top U-notch cutout: two sturdy vertical upper armor prongs flanking open center notch
    for px in (-0.20, 0.20):
        sb.add_chamfer_box("ArmorMain", (0.16, 0.20, 0.13), center=(px, 0.43, 0.0), bevel=0.02)
    # Recessed dark trim lip inside the U-notch floor
    sb.add_chamfer_box("ArmorFrame", (0.24, 0.05, 0.11), center=(0.0, 0.36, 0.0), bevel=0.008)

    # Slight lower forward curve/lip (angled plow-like lower skirt, total height ~1.04m)
    sb.add_chamfer_box(
        "ArmorMain", (0.54, 0.24, 0.13),
        center=(0.0, -0.41, -0.045), bevel=0.022, rot_deg=(24.0, 0.0, 0.0),
    )
    sb.add_chamfer_box(
        "ArmorFrame", (0.48, 0.06, 0.11),
        center=(0.0, -0.51, -0.095), bevel=0.01, rot_deg=(24.0, 0.0, 0.0),
    )

    # Side reinforcing flange ribs & central recessed bolt/port indentation
    for sx in (-0.285, 0.285):
        sb.add_chamfer_box("ArmorFrame", (0.03, 0.64, 0.09), center=(sx, 0.02, 0.01), bevel=0.006)
    sb.add_cylinder("ArmorFrame", 0.044, 0.044, 0.04, center=(0.0, 0.12, -0.065), axis="z", segments=12)
    sb.add_cylinder("TurnPickSteel", 0.022, 0.022, 0.05, center=(0.0, 0.12, -0.070), axis="z", segments=8, smooth=False)
    sb.add_hex_bolts([(-0.20, 0.46, -0.066), (0.20, 0.46, -0.066), (-0.20, -0.28, -0.066), (0.20, -0.28, -0.066)], axis="z")

    # Rear heavy mounting arm bracket (+Z side joining into left knee/shin)
    sb.add_chamfer_box("ArmorFrame", (0.26, 0.32, 0.18), center=(0.04, 0.08, 0.14), bevel=0.018)

    # Prominent LogoDecal on front face of the shield
    sb.add_decal_plate((0.0, -0.10, -0.068), normal=(0.0, 0.0, -1.0), width=0.26, height=0.24)
    return sb


def _build_biped_heavy_leg_side(
    scene: GltfSceneBuilder,
    side_sign: float,
    leg_name: str,
) -> None:
    """Builds LeftLeg (-1, with huge asymmetric front shield) or RightLeg (+1, blocky unshielded) for leg_biped_heavy."""
    leg_root = scene.add_node(leg_name, translation=(side_sign * 0.46, 1.25, 0.0))

    # UpperLeg: rest rotation +12 deg X (standard biped kinematics)
    thigh_m = MeshBuilder()
    thigh_m.add_cylinder("ArmorFrame", 0.15, 0.15, 0.28, center=(0.0, 0.0, 0.0), axis="x", segments=12)
    thigh_m.add_chamfer_box("ArmorFrame", (0.30, 0.54, 0.34), center=(0.0, -0.28, 0.0), bevel=0.02)
    # Chunky blocky thigh armor + curved/beveled outer cheek plate
    thigh_m.add_chamfer_box("ArmorMain", (0.46, 0.50, 0.52), center=(side_sign * 0.02, -0.27, 0.0), bevel=0.032)
    thigh_m.add_chamfer_box("ArmorMain", (0.10, 0.44, 0.44), center=(side_sign * 0.27, -0.26, 0.02), bevel=0.02)
    thigh_m.add_hex_bolts(
        [(side_sign * 0.325, -0.14, -0.14), (side_sign * 0.325, -0.14, 0.14), (side_sign * 0.325, -0.40, -0.14), (side_sign * 0.325, -0.40, 0.14)],
        axis="x",
    )
    upper_node = scene.add_node("UpperLeg", mesh=thigh_m, rot_deg=(12.0, 0.0, 0.0), parent=leg_root)

    # KneePivot at (0, -0.58, 0): rest rotation -24 deg X
    knee_m = MeshBuilder()
    # Chunky circular knee joint drums protruding prominently on outer & inner sides!
    knee_m.add_cylinder("ArmorFrame", 0.175, 0.175, 0.48, center=(0.0, 0.0, 0.0), axis="x", segments=16)
    knee_m.add_cylinder("TurnPickSteel", 0.10, 0.10, 0.52, center=(0.0, 0.0, 0.0), axis="x", segments=12)
    if side_sign > 0.0:
        # RightLeg: blocky unshielded rectangular knee bumper lip (matching reference)
        knee_m.add_chamfer_box("ArmorMain", (0.44, 0.26, 0.22), center=(0.0, 0.02, -0.22), bevel=0.022)
        knee_m.add_chamfer_box("ArmorFrame", (0.34, 0.09, 0.08), center=(0.0, -0.06, -0.34), bevel=0.01)
    else:
        # LeftLeg: compact inner knee cap behind the huge asymmetric front shield
        knee_m.add_chamfer_box("ArmorMain", (0.38, 0.24, 0.18), center=(0.0, 0.02, -0.18), bevel=0.02)
    knee_node = scene.add_node("KneePivot", mesh=knee_m, translation=(0.0, -0.58, 0.0), rot_deg=(-24.0, 0.0, 0.0), parent=upper_node)

    # LowerLeg: blocky armored shin + rear twin hydraulic shock dampers + ASYMMETRIC LEFT SHIELD!
    shin_m = MeshBuilder()
    shin_m.add_chamfer_box("ArmorFrame", (0.28, 0.54, 0.34), center=(0.0, -0.29, 0.0), bevel=0.02)
    shin_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.54, bot_z=0.62, top_x=0.46, top_z=0.48, height=0.52,
        center=(side_sign * 0.02, -0.30, 0.01),
    )
    shin_m.add_piston((-0.10, -0.08, 0.26), (-0.10, -0.48, 0.30), r_housing=0.046, r_rod=0.026)
    shin_m.add_piston((0.10, -0.08, 0.26), (0.10, -0.48, 0.30), r_housing=0.046, r_rod=0.026)

    if side_sign < 0.0:
        # LeftLeg ONLY: mount the iconic HUGE diagonally-angled front-outer knee/shin shield!
        shield_b = _build_tieren_left_leg_shield()
        shin_m.add_transformed_builder(
            shield_b,
            offset=(-0.08, 0.08, -0.36),
            rot_euler_deg=(12.0, 22.0, -24.0),
        )
    else:
        # RightLeg: blocky unshielded front-shin hardpoint/sensor block (matching Tieren reference)
        shin_m.add_chamfer_box("ArmorMain", (0.20, 0.22, 0.14), center=(0.02, -0.24, -0.30), bevel=0.018)
        shin_m.add_chamfer_box("ArmorFrame", (0.12, 0.12, 0.06), center=(0.02, -0.24, -0.38), bevel=0.01)
        shin_m.add_decal_plate(
            (side_sign * 0.275, -0.30, 0.01),
            normal=(side_sign * 0.995, 0.08, 0.0),
            width=0.22,
            height=0.22,
        )
    scene.add_node("LowerLeg", mesh=shin_m, parent=knee_node)

    # RollerFoot at (0, -0.58, 0): rest rotation +12 deg X -> world y = 0.11535m, world rot = 0 deg
    # Ground y=0.0000m corresponds to local y = -0.11535m!
    foot_m = MeshBuilder()
    foot_m.add_tapered_box(
        "ArmorMain",
        bot_x=0.60, bot_z=0.92, top_x=0.48, top_z=0.70, height=0.19,
        center=(0.0, 0.0, -0.04), top_shift_z=0.04,
    )
    foot_m.add_chamfer_box("ArmorFrame", (0.64, 0.08, 0.96), center=(0.0, -0.052, -0.04), bevel=0.014)
    # Heavy industrial toe bumper & cleat studs along front sole
    foot_m.add_chamfer_box("TurnPickSteel", (0.50, 0.08, 0.12), center=(0.0, -0.05, -0.54), bevel=0.012)
    for tx in (-0.18, 0.0, 0.18):
        foot_m.add_chamfer_box("ArmorFrame", (0.09, 0.04, 0.08), center=(tx, -0.095, -0.52), bevel=0.006)

    # Heavy wide rear & front steel roller wheels touching local y = -0.11535 (world 0.000m)
    foot_m.add_cylinder("ArmorFrame", 0.155, 0.155, 0.40, center=(0.0, 0.0397, 0.18), axis="x", segments=16)
    foot_m.add_cylinder("TurnPickSteel", 0.158, 0.158, 0.12, center=(-0.11, 0.0397, 0.18), axis="x", segments=16)
    foot_m.add_cylinder("TurnPickSteel", 0.158, 0.158, 0.12, center=(0.11, 0.0397, 0.18), axis="x", segments=16)
    foot_m.add_cylinder("ArmorFrame", 0.105, 0.105, 0.36, center=(0.0, -0.0103, -0.28), axis="x", segments=14)

    # Pronounced rear industrial heel spurs (matching Tieren reference, touching local y = -0.11535)
    for hx in (-0.18, 0.18):
        foot_m.add_tapered_box(
            "ArmorMain",
            bot_x=0.14, bot_z=0.28, top_x=0.11, top_z=0.18, height=0.09,
            center=(hx, -0.0703, 0.52), top_shift_z=-0.04,
        )
        foot_m.add_chamfer_box("TurnPickSteel", (0.12, 0.045, 0.08), center=(hx, -0.0928, 0.66), bevel=0.006)

    # Heel Turn-Pick Actuator Housing (preserved for TurnPickComponent!)
    foot_m.add_chamfer_box("ArmorFrame", (0.26, 0.18, 0.22), center=(0.0, 0.05, 0.44), bevel=0.018)
    foot_m.add_cylinder("ArmorFrame", 0.088, 0.088, 0.46, center=(0.0, 0.26, 0.46), axis="y", segments=12)

    foot_node = scene.add_node("RollerFoot", mesh=foot_m, translation=(0.0, -0.58, 0.0), rot_deg=(12.0, 0.0, 0.0), parent=knee_node)

    spike_m = MeshBuilder()
    spike_m.add_cylinder("ArmorFrame", 0.070, 0.070, 0.06, center=(0.0, 0.41, 0.0), axis="y", segments=10)
    spike_m.add_cylinder("TurnPickSteel", 0.048, 0.048, 0.44, center=(0.0, 0.17, 0.0), axis="y", segments=8, smooth=False)
    spike_m.add_cylinder("TurnPickSteel", 0.006, 0.052, 0.145, center=(0.0, -0.122, 0.0), axis="y", segments=8, smooth=False)
    scene.add_node("TurnPickSpike", mesh=spike_m, translation=(0.0, 0.12, 0.46), parent=foot_node)


def build_leg_biped_heavy(out_dir: Path) -> dict:
    """黒鉄重工: ティエレンモチーフ・非対称左脚前面大型シールド＆踵スパー付き重二足脚部（原点 y=0 接地）"""
    scene = GltfSceneBuilder("leg_biped_heavy")

    pelvis_m = MeshBuilder()
    pelvis_m.add_chamfer_box("ArmorFrame", (1.02, 0.30, 0.80), center=(0.0, 0.0, 0.0), bevel=0.025)
    pelvis_m.add_cylinder("ArmorFrame", 0.15, 0.15, 1.14, center=(0.0, -0.08, 0.0), axis="x", segments=12)
    pelvis_m.add_cylinder("ArmorFrame", 0.46, 0.48, 0.10, center=(0.0, 0.17, 0.0), axis="y", segments=16, smooth=False)
    # Chunky blocky front groin armor + thick angled side hip armor skirts
    pelvis_m.add_tapered_box("ArmorMain", bot_x=0.42, bot_z=0.30, top_x=0.54, top_z=0.36, height=0.36, center=(0.0, -0.04, -0.36))
    for sx in (-1.0, 1.0):
        pelvis_m.add_chamfer_box("ArmorMain", (0.40, 0.28, 0.14), center=(sx * 0.36, -0.02, -0.42), bevel=0.02, rot_deg=(-10.0, sx * -6.0, 0.0))
        pelvis_m.add_chamfer_box("ArmorMain", (0.14, 0.34, 0.76), center=(sx * 0.58, 0.00, 0.02), bevel=0.022, rot_deg=(0.0, 0.0, sx * 8.0))
    scene.add_node("Pelvis", mesh=pelvis_m, translation=(0.0, 1.35, 0.0))

    _build_biped_heavy_leg_side(scene, -1.0, "LeftLeg")
    _build_biped_heavy_leg_side(scene, 1.0, "RightLeg")
    scene.add_node("Socket_Waist", translation=(0.0, 1.50, 0.0))
    return scene.export_glb(out_dir / "leg_biped_heavy.glb")


def build_weapon_land_smoothbore(out_dir: Path) -> dict:
    """黒鉄重工: 200mm 陸戦滑腔砲・大型マズルブレーキ付き"""
    scene = GltfSceneBuilder("weapon_land_smoothbore")
    m = MeshBuilder()

    # Forearm mount & heavy rear receiver bracket
    m.add_chamfer_box("ArmorFrame", (0.16, 0.22, 0.24), center=(0.0, -0.06, 0.0), bevel=0.015)
    m.add_chamfer_box("ArmorMain", (0.32, 0.34, 1.04), center=(0.0, 0.10, -0.10), bevel=0.025)
    # Side-mounted rectangular 200mm drum/box magazine
    m.add_chamfer_box("ArmorMain", (0.24, 0.28, 0.42), center=(0.24, 0.06, -0.22), bevel=0.02)
    m.add_hex_bolts([(0.365, 0.16, -0.34), (0.365, 0.16, -0.10), (0.365, -0.04, -0.34), (0.365, -0.04, -0.10)], axis="x")

    # Top optical rangefinder sight
    m.add_chamfer_box("ArmorFrame", (0.12, 0.12, 0.28), center=(-0.10, 0.32, -0.18), bevel=0.012)
    m.add_sensor_lens((-0.10, 0.32, -0.33), radius=0.040, depth=0.05, axis="z", forward_sign=-1.0)

    # Heavy recoil jacket & long 200mm smoothbore barrel + slotted box muzzle brake
    m.add_chamfer_box("ArmorFrame", (0.24, 0.24, 0.44), center=(0.0, 0.12, -0.82), bevel=0.02)
    m.add_piston((0.0, -0.04, -0.58), (0.0, -0.04, -1.04), r_housing=0.044, r_rod=0.026)
    m.add_hollow_tube("ArmorFrame", 0.076, 0.048, 0.96, center=(0.0, 0.12, -1.50), axis="z", segments=14)
    m.add_chamfer_box("TurnPickSteel", (0.26, 0.22, 0.28), center=(0.0, 0.12, -2.08), bevel=0.02)
    m.add_hollow_tube("TurnPickSteel", 0.068, 0.048, 0.30, center=(0.0, 0.12, -2.08), axis="z", segments=12)

    m.add_decal_plate((-0.16, 0.10, 0.06), normal=(-1.0, 0.0, 0.0), width=0.22, height=0.18)
    m.add_decal_plate((0.365, 0.06, -0.22), normal=(1.0, 0.0, 0.0), width=0.20, height=0.18)

    root = scene.add_node("WeaponLandSmoothbore", mesh=m)
    scene.add_node("Socket_Muzzle", translation=(0.0, 0.12, -2.24), parent=root)
    return scene.export_glb(out_dir / "weapon_land_smoothbore.glb")


# ---------------------------------------------------------------------------
# Entrypoint: Build All 27 Models & Run Full Structural Validation
# ---------------------------------------------------------------------------

ALL_BUILDERS = [
    build_torso_assault,
    build_torso_heavy,
    build_torso_support,
    build_torso_striker,
    build_torso_vanguard,
    build_head_visor,
    build_head_heavy,
    build_head_recon,
    build_head_striker,
    build_head_vanguard,
    build_arm_assault,
    build_arm_heavy,
    build_arm_support,
    build_arm_striker,
    build_arm_vanguard,
    build_leg_biped_standard,
    build_leg_biped_reverse,
    build_leg_quad_tank,
    build_leg_biped_muscle,
    build_leg_biped_heavy,
    build_weapon_heavy_mg,
    build_weapon_auto_cannon,
    build_weapon_smoothbore,
    build_weapon_smg,
    build_weapon_pile_bunker,
    build_weapon_rotary_mg,
    build_weapon_land_smoothbore,
]


def generate_all(project_root: Optional[Path] = None) -> List[dict]:
    if project_root is None:
        project_root = Path(__file__).resolve().parent.parent
    out_dir = project_root / "assets" / "models" / "at"
    out_dir.mkdir(parents=True, exist_ok=True)

    reports: List[dict] = []
    for builder in ALL_BUILDERS:
        info = builder(out_dir)
        # Extra domain assertions for legs (ground contact y=0)
        if info["file"].startswith("leg_"):
            min_y = info["bbox_min"][1]
            assert abs(min_y) <= 0.008, f"{info['file']}: leg min_y={min_y} must touch ground y=0.0!"
        reports.append(info)

    assert len(reports) == len(ALL_BUILDERS), f"Expected {len(ALL_BUILDERS)} models, got {len(reports)}"
    return reports


if __name__ == "__main__":
    results = generate_all()
    print(f"Successfully generated and validated {len(results)} AT .glb models:")
    print("-" * 108)
    print(f"{'File':<26} {'Verts':>6} {'Tris':>6} {'Decal':>5} {'Size (W x H x D m)':<26} {'Sockets / Key Coords'}")
    print("-" * 108)
    for r in results:
        sx, sy, sz = r["size"]
        sz_str = f"{sx:.2f} x {sy:.2f} x {sz:.2f}"
        sock_str = ", ".join(f"{k}={v}" for k, v in r["sockets"].items()) or "(origin mount)"
        print(f"{r['file']:<26} {r['verts']:>6} {r['tris']:>6} {r['decal_tris']:>5} {sz_str:<26} {sock_str}")
