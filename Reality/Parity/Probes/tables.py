#!/usr/bin/env python3
"""Turns light.swift's pictures into LightTables.swift's numbers, and says how
well the whole model (Sources/RealityGLES/Shaders.swift, `lit`) fits them.

    python3 tables.py <folder>      (needs numpy)
"""
import pathlib
import sys

import numpy as np

np.seterr(all="ignore")
folder = pathlib.Path(sys.argv[1])
SIDE = 256
across = (np.arange(SIDE) + 0.5) / SIDE
u, v = np.meshgrid(across, 1 - across)
x, y = u * 2 - 1, v * 2 - 1
z = np.sqrt(np.maximum(0, 1 - x * x - y * y))
inside = x * x + y * y < 0.95
looks = [
    (tuple(map(float, line.split())), np.fromfile(folder / f"{i}.bin", np.float32).reshape(SIDE, SIDE).astype(float))
    for i, line in enumerate((folder / "index.txt").read_text().splitlines())
]
# The renderer widens every roughness by how fast the normal turns.
turning = sum(((np.roll(n, -1, a) - np.roll(n, 1, a)) / 2) ** 2 for n in (x, y, z) for a in (0, 1))


def angles(tilt):
    light = np.array([np.sin(np.radians(tilt)), np.cos(np.radians(tilt))])
    half = light + np.array([0, 1])
    size = np.linalg.norm(half)
    NL = x * light[0] + z * light[1]
    return NL, z, np.clip((NL + z) / size, 1e-3, 1), (1 + light[1]) / size, light[1]


def widened(roughness):
    return np.minimum(1, roughness**4 + np.minimum(0.25 * turning, 0.18))


def single(NL, NV, NH, a2):
    d = NH * NH * (a2 - 1) + 1
    return a2 / (np.pi * d * d) * 0.5 / (NL * np.sqrt(NV * NV * (1 - a2) + a2) + NV * np.sqrt(NL * NL * (1 - a2) + a2))


def reflected(a2, mu, count=40000):
    """How much a white metal reflects towards one direction in one bounce."""
    u1 = (np.arange(count) + 0.5) / count
    turn = 2 * np.pi * np.random.default_rng(1).random(count)
    view = np.array([np.sqrt(1 - mu * mu), 0, mu])
    cosine = np.sqrt((1 - u1) / (1 + (a2 - 1) * u1))
    sine = np.sqrt(1 - cosine * cosine)
    half = np.stack([sine * np.cos(turn), sine * np.sin(turn), cosine])
    VH = view @ half
    NL = (2 * VH * half - view[:, None])[2]
    seen = 0.5 / (np.maximum(NL, 1e-6) * np.sqrt(mu * mu * (1 - a2) + a2) + mu * np.sqrt(np.maximum(NL, 0) ** 2 * (1 - a2) + a2))
    return np.where((NL > 0) & (VH > 0), seen * 4 * NL * VH / np.maximum(cosine, 1e-6), 0).mean()


cosines = (np.arange(16) + 0.5) / 16
bounced, average = np.zeros((21, 16)), np.ones(21)
for step in range(1, 21):
    roughness = step / 20
    once = np.array([reflected(roughness**4, mu) for mu in cosines])
    average[step] = 2 * (once * cosines).mean()
    if roughness < 0.24:
        # Too little to measure: what theory says.
        bounced[step] = np.maximum(0, 1 - once) / np.sqrt(max(1 - average[step], 1e-6))
        continue
    # log h(NL) + log h(NV), as one polynomial in both.
    rows, values = [], []
    for (base, tilt, r, metallic, _), picture in looks:
        if base != 1 or metallic != 1 or tilt == 0 or abs(r - roughness) > 1e-3:
            continue
        NL, NV, NH, _, _ = angles(tilt)
        one = single(NL, NV, NH, widened(roughness))
        rest = (picture / NL - one) * np.pi
        use = inside & (NL > 0.05) & (NV > 0.22) & (one * np.pi < np.maximum(12 * np.abs(rest), 0.02)) & (rest > 1e-4)
        rows.append(np.stack([NL[use] ** i + NV[use] ** i for i in range(6)], 1))
        values.append(np.log(rest[use]))
    fit = np.linalg.lstsq(np.concatenate(rows), np.concatenate(values), rcond=None)[0]
    bounced[step] = np.exp(np.polynomial.polynomial.polyval(np.maximum(cosines, 0.06), fit))

light, seen = np.loadtxt(folder / "tone.txt").T
stops = np.linspace(-11, 2.275, 128)
tone = 2 ** (np.interp(stops, np.log2(light), np.log2(seen)) - stops)


def write(name, values, width):
    print(f"\n{name}:")
    values = np.ravel(values)
    for i in range(0, len(values), width):
        print("        " + ", ".join("%.4g" % round(float(n), 4) for n in values[i : i + width]) + ",")


write("bounced", bounced, 16)
write("reflected", average, 11)
write("tone", tone, 12)


def look_up(table, roughness):
    place = roughness * 20
    low = np.minimum(place.astype(int), 19)
    return table[low] + (table[low + 1] - table[low]) * (place - low)


def bounce(mu, roughness):
    column = np.clip(mu * 16 - 0.5, 0, 15)
    low = np.minimum(column.astype(int), 14)
    row = np.minimum((roughness * 20).astype(int), 19)
    down = roughness * 20 - row
    at = lambda r, c: bounced[r, c]
    upper = at(row, low) + (at(row, low + 1) - at(row, low)) * (column - low)
    lower = at(row + 1, low) + (at(row + 1, low + 1) - at(row + 1, low)) * (column - low)
    return upper + (lower - upper) * down


off = []
for (base, tilt, roughness, metallic, specular), picture in looks:
    NL, NV, NH, VH, LV = angles(tilt)
    a2 = widened(roughness)
    a = np.sqrt(a2)
    r = np.sqrt(a)
    F0 = 0.08 * specular * (1 - metallic) + base * metallic
    albedo = base * (1 - metallic)
    left = 1 - F0 * (1 - 0.35 * a + 0.05 * a * a) - 0.1 * metallic * np.minimum(1, 1.9 * a)
    facing = 0.5 + 0.5 * LV
    rough = facing * (0.9 - 0.4 * facing) * ((0.5 + NH) / NH)
    smooth = 1.05 * (1 - (1 - NL) ** 5) * (1 - (1 - NV) ** 5)
    diffuse = albedo * ((smooth * (1 - a) + rough * a) / np.pi + albedo * 0.1159 * a) * left
    mean, E = (20 * F0 + 1) / 21, look_up(average, r)
    many = mean * mean * E / (1 - mean * (1 - E)) * bounce(NV, r) * bounce(NL, r) / np.pi
    mine = (diffuse + single(NL, NV, NH, a2) * (F0 + (1 - F0) * (1 - VH) ** 5) + many) * NL
    use = inside & (NL > 0.05) & (NV > 0.25)
    off.append((np.abs(mine - picture)[use] > np.maximum(0.02 * picture[use], 0.004)).mean())
print(f"\n{100 * np.mean(off):.2f}% of the pixels of {len(off)} looks are off by over 2%")
