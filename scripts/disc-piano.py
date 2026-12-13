"""디스크를 돌릴 때 나는 펠트 피아노 음을 만들어 ios/PulseBloom/Resources/disc-piano.flac에 쓴다.

녹음이 아니라 계산으로 만든 소리라 저작권 걱정이 없다. 음 순서와 SLOT은 DiscSound.swift의 Piano와 같아야 한다.
"""
import sys
from pathlib import Path

import numpy as np
import soundfile as sf
from scipy.signal import butter, fftconvolve, sosfilt

RATE = 44_100
SLOT = 3.0  # 음 하나가 차지하는 길이(초)
NOTES = [41, 48, 50, 53, 57, 60, 64, 65, 67, 69, 72, 76, 79]
OUT = Path(__file__).resolve().parent.parent / "ios/PulseBloom/Resources/disc-piano.flac"


def board(rng):
    """향판: 짧게 울리는 나무 공명. 좌우가 조금씩 다르다."""
    t = np.arange(int(0.16 * RATE)) / RATE
    ir = np.zeros((len(t), 2))
    for f in np.geomspace(260, 4200, 130) * rng.uniform(0.97, 1.03, 130):
        decay = 0.045 * (200 / max(f, 200)) ** 0.45
        for side in range(2):
            ir[:, side] += rng.normal() * np.exp(-t / decay) * np.sin(2 * np.pi * f * t + rng.uniform(0, 6.28))
    ir /= np.sqrt((ir ** 2).sum(axis=0))
    ir *= 0.24
    ir[0] += 1
    return ir


def note(midi, ir, rng):
    f0 = 440 * 2 ** ((midi - 69) / 12)
    t = np.arange(int(SLOT * RATE)) / RATE
    stiff = 0.00032 * 2 ** ((midi - 60) / 9)  # 현이 뻣뻣해 배음이 조금씩 높아진다
    soft = 620 + 1.05 * f0  # 펠트가 높은 배음을 먹는다
    out = np.zeros((len(t), 2))
    for n in range(1, 40):
        f = n * f0 * np.sqrt((1 + stiff * n * n) / (1 + stiff))
        if f > 9000:
            break
        amp = abs(np.sin(np.pi * n * 0.118)) / n ** 0.55 * np.exp(-((f / soft) ** 0.95)) * rng.uniform(0.8, 1.2)
        slow = 0.42 + f0 / 900 + (f / 2600) ** 1.5  # 초당 감쇠
        # 세 줄이 아주 조금 어긋나 처음엔 빨리, 나중엔 천천히 사그라든다.
        for cents, gain, speed in ((-0.45, 0.34, 2.6), (0.0, 0.40, 1.0), (0.55, 0.26, 3.4)):
            g = f * 2 ** (cents / 1200)
            wave = amp * gain * np.exp(-t * slow * speed) * np.sin(2 * np.pi * g * t + rng.uniform(-0.5, 0.5))
            pan = 0.5 + (midi - 62) / 160 + rng.uniform(-0.13, 0.13)
            out += wave[:, None] * np.array([np.sqrt(1 - pan), np.sqrt(pan)])
    out *= (1 - np.exp(-t / 0.0028))[:, None] ** 1.5
    peak = np.abs(out).max()
    # 해머가 펠트 너머로 줄에 닿는 작은 소리
    knock = sosfilt(butter(2, [90, 900], "bandpass", fs=RATE, output="sos"), rng.normal(size=(len(t), 2)), axis=0)
    knock *= (np.exp(-t / 0.014) * (1 - np.exp(-t / 0.0015)))[:, None]
    out += knock / np.abs(knock).max() * peak * 0.10
    out = np.stack([fftconvolve(out[:, s], ir[:, s])[: len(t)] for s in range(2)], axis=1)
    out = sosfilt(butter(2, 35, "highpass", fs=RATE, output="sos"), out, axis=0)
    out[-int(0.5 * RATE):] *= np.cos(np.linspace(0, np.pi / 2, int(0.5 * RATE)))[:, None] ** 2
    # 귀에 같은 크기로 들리게 첫 0.4초의 세기를 맞춘다.
    loud = np.sqrt((out[: int(0.4 * RATE)] ** 2).mean())
    return out / loud * 0.11 * 2 ** ((60 - midi) / 60)


def main():
    rng = np.random.default_rng(7)
    ir = board(rng)
    sheet = np.concatenate([note(m, ir, rng) for m in NOTES])
    print("peak", np.abs(sheet).max())
    assert np.abs(sheet).max() < 1
    sf.write(OUT, sheet, RATE, subtype="PCM_16")
    print(OUT, OUT.stat().st_size // 1024, "KB")


if __name__ == "__main__":
    sys.exit(main())
