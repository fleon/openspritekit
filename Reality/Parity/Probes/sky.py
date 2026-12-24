#!/usr/bin/env python3
"""Turns what sky.swift prints into LightTables.swift's `sky`.

    python3 sky.py <file>
"""
import sys

rows = {}
for line in open(sys.argv[1]):
    column, look, *values = line.split()
    rows[int(column), int(look)] = list(map(float, values))
ACROSS, STEPS = len(rows[0, 0]), 20


def cell(column, at):
    metal, clay, sent, white, gray = (rows[column, look][at] for look in range(5))
    # The mirror's: F0 × first + second, of an F0 of 1 and of 0.04.
    first = (metal - clay) / 0.96
    # The diffuse: base × third + base² × what grows with roughness.
    return first, metal - first, 4 * gray - white, sent


for row in range(STEPS + 1):
    # Between two of what was measured.
    place = row / STEPS * ACROSS - 0.5
    low = min(max(int(place), 0), ACROSS - 2)
    part = min(max(place - low, 0), 1)
    values = []
    for column in range(32):
        near, far = cell(column, low), cell(column, low + 1)
        values += [round(1000 * (a * (1 - part) + b * part)) for a, b in zip(near, far)]
    print("        " + ", ".join(map(str, values)) + ",")

# What grows with roughness, over its square: one number for all.
grown = [(2 * rows[column, 3][at] - 4 * rows[column, 4][at]) / ((at + 0.5) / ACROSS) ** 2 for column in range(32) for at in range(ACROSS // 2, ACROSS)]
print("\nbase²:", round(sum(grown) / len(grown), 4))
