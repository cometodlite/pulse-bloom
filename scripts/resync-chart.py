#!/usr/bin/env python3
"""기존 채보의 패턴은 그대로 두고, 타이밍을 실제 소리에 최대한 맞춘다.

1. 전체 싱크: 노트와 원곡 타격음의 차이(중앙값)만큼 채보 전체를 민다.
2. 노트별: 각 노트(동시치기는 묶어서)를 가장 가까운 실제 소리로 옮긴다.
   소리 후보 = 원곡(mix)의 타격음 + 악기별 스템(보컬·드럼·베이스·기타 악기)에서만
   잡히는 소리. 순서가 바뀌거나 다른 노트와 너무 가까워지면 옮기지 않는다.
3. 홀드는 시작만 옮기고 끝나는 시각은 유지한다.

노트를 지우거나 추가하지 않고 위치(x, y)와 종류도 그대로다.

    python3 scripts/resync-chart.py want-you chaotic end torment
    python3 scripts/resync-chart.py want-you torment --dry-run     # 측정만
"""
import argparse
import importlib.util
import json
from pathlib import Path

import librosa
import numpy as np

ROOT = Path(__file__).resolve().parent.parent
SONGS = ROOT / "assets" / "songs.js"
SR, HOP = 44100, 256            # 시간 해상도 약 5.8ms
SNAP = 0.06                     # 이 안의 소리로 옮긴다
FAR = 0.12                      # 소리 없는 곳에 있던 노트는 이만큼까지 찾아본다
MIN_SPACING = 0.04              # 옮긴 뒤 이웃 노트와 최소 간격
CHORD = 0.03                    # 이보다 가까운 노트는 동시치기로 본다
# 온셋 측정기는 실제 타격음(고역 진폭이 50%까지 올라온 순간)보다 약 8ms 늦게 잡는다.
# Want You의 강한 타격음 373개를 파형에서 직접 재서 얻은 값 (편차 ±2ms).
ATTACK_LAG = 0.008

spec = importlib.util.spec_from_file_location("ai_chart", ROOT / "scripts" / "ai-chart.py")
ai = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ai)


def detect(y, delta):
    env = librosa.onset.onset_strength(y=y, sr=SR, hop_length=HOP)
    frames = librosa.onset.onset_detect(onset_envelope=env, sr=SR, hop_length=HOP, delta=delta, units="frames")
    rms = librosa.feature.rms(y=y, hop_length=HOP)[0]
    floor = np.percentile(rms, 95) * 0.06
    frames = [f for f in frames if rms[f:f + 8].max(initial=0) >= floor]
    return np.array(librosa.frames_to_time(frames, sr=SR, hop_length=HOP))


def sound_times(audio: Path):
    """귀에 들리는 소리의 시각들. 원곡 타격음이 기준이고, 스템에서만 잡히는 소리를 더한다."""
    stems = ai.separate(audio, "mps")
    mix = librosa.load(audio, sr=SR, mono=True)[0]
    # base: 측정 기준(뚜렷한 타격음). 옮길 후보는 더 작은 소리까지 섬세하게 잡는다.
    base = detect(mix, 0.04)
    fine = detect(mix, 0.015)
    extra = []
    for name in ("vocals", "drums", "bass", "other"):
        y = librosa.load(stems / f"{name}.wav", sr=SR, mono=True)[0]
        for t in detect(y, 0.04):
            if np.min(np.abs(fine - t)) > 0.03:
                extra.append(t)
    sounds = np.sort(np.concatenate([fine, np.array(extra)]))
    return sounds - ATTACK_LAG, base - ATTACK_LAG


def report(label, times, base):
    err = np.array([base[np.argmin(np.abs(base - t))] - t for t in times])
    return (f"{label}: 소리 위(<50ms) {np.mean(np.abs(err) < 0.05):.0%} · "
            f"25ms 이내 {np.mean(np.abs(err) < 0.025):.0%} · 중앙 |오차| {np.median(np.abs(err)) * 1000:.0f}ms · "
            f"치우침 {np.median(err[np.abs(err) < 0.1]) * 1000:+.0f}ms · 소리 없는 곳 {np.sum(np.abs(err) > 0.08)}개")


def resync(objects, sounds, base):
    # 30ms 안에 붙은 노트는 사실상 동시치기라 한 묶음으로 같은 소리에 옮긴다.
    groups, anchor = {}, None
    for o in sorted(objects, key=lambda o: o["t"]):
        if anchor is None or o["t"] - anchor > CHORD:
            anchor = round(o["t"], 4)
        groups.setdefault(anchor, []).append(o)
    starts = np.array(sorted(groups))

    # 1. 전체 싱크
    err = np.array([base[np.argmin(np.abs(base - t))] - t for t in starts])
    shift = float(np.median(err[np.abs(err) < 0.1]))
    times = starts + shift

    # 2. 노트별로 가장 가까운 소리에
    moved = times.copy()
    used = set()
    snapped = far_fixed = 0
    for i, t in enumerate(times):
        lo = moved[i - 1] + MIN_SPACING if i else -1
        hi = times[i + 1] - MIN_SPACING if i + 1 < len(times) else 1e9
        k = int(np.argmin(np.abs(sounds - t)))
        d = abs(sounds[k] - t)
        window = SNAP if np.min(np.abs(base - t)) <= 0.08 else FAR
        if d <= window and k not in used and lo <= sounds[k] <= hi:
            moved[i] = sounds[k]
            used.add(k)
            snapped += 1
            far_fixed += window == FAR
    for start, new in zip(starts, moved):
        for o in groups[start]:
            delta = new - o["t"]
            o["t"] = round(float(new), 3)
            if o.get("dur"):
                # 홀드 끝은 그대로
                o["dur"] = round(max(0.1, o["dur"] - delta), 3)
    return shift, snapped, far_fixed, len(starts)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("song")
    ap.add_argument("difficulties", nargs="+")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    text = SONGS.read_text(encoding="utf-8")
    prefix = "window.SONGS="
    songs = json.loads(text.removeprefix(prefix).rstrip().removesuffix(";"))
    song = next(s for s in songs if s["id"] == args.song)
    audio = ROOT / "ios" / "PulseBloom" / "Resources" / f"{args.song}.mp3"
    sounds, base = sound_times(audio)

    for name in args.difficulties:
        chart = song["charts"][name]
        offset = chart.get("offset", 0) / 1000
        # 채보 offset(ms)을 노트 시각에 합쳐서 다룬다.
        for o in chart["objects"]:
            o["t"] += offset
        chart.pop("offset", None)
        before = sorted({o["t"] for o in chart["objects"]})
        shift, snapped, far_fixed, count = resync(chart["objects"], sounds, base)
        after = sorted({o["t"] for o in chart["objects"]})
        chart["objects"].sort(key=lambda o: o["t"])
        print(f"[{name}] 전체 {shift * 1000:+.0f}ms · 소리에 맞춤 {snapped}/{count} (소리 없던 곳에서 {far_fixed})")
        print("  " + report("보정 전", before, base))
        print("  " + report("보정 후", after, base))

    if not args.dry_run:
        SONGS.write_text(prefix + json.dumps(songs, ensure_ascii=False, separators=(",", ":")) + ";",
                         encoding="utf-8")
        print(f"→ {SONGS}")


if __name__ == "__main__":
    main()
