#!/usr/bin/env python3
"""Synthesizes the car and voice mode's two sounds (#667), so no recording and
no license is involved: python3 tool/sounds/make_cues.py"""

import math
from pathlib import Path
import struct
import wave

RATE = 22050
OUT = Path(__file__).resolve().parents[2] / "assets/sounds"


def glide(start, end, seconds, gain, wobble=0.0):
    """A tone that slides from start to end Hz, with soft edges."""
    count = int(RATE * seconds)
    phase = 0.0
    samples = []
    for i in range(count):
        t = i / count
        pitch = start * (end / start) ** t
        pitch *= 1 + wobble * math.sin(2 * math.pi * 28 * i / RATE)
        phase += 2 * math.pi * pitch / RATE
        edge = min(1.0, i / (RATE * 0.006), (count - i) / (RATE * 0.03))
        tone = math.sin(phase) + 0.25 * math.sin(2 * phase)
        samples.append(gain * edge * tone / 1.25)
    return samples


def rest(seconds):
    return [0.0] * int(RATE * seconds)


def write(name, samples):
    OUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT / name), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(
            b"".join(struct.pack("<h", round(s * 32767)) for s in samples)
        )


# A bubble that pops up twice, the second time with a wobble.
write(
    "sent.wav",
    glide(300, 720, 0.09, 0.5) + rest(0.035) + glide(480, 1500, 0.15, 0.5, 0.06),
)
# Two low, quiet steps down.
write("failed.wav", glide(330, 311, 0.14, 0.4) + rest(0.04) + glide(233, 208, 0.2, 0.4))
