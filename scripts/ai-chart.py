#!/usr/bin/env python3
"""음원 분리 기반 자동 채보 생성기 (연주곡 중심).

음원 → Demucs로 drums/bass/other/vocals 분리 → 악기별 타격 시점을 모아 노트 배치.
여러 악기가 같이 치는 곳일수록 우선하고, 드럼이 쉬는데 멜로디가 길게 울리면 홀드.
보컬이 있는 곡은 자동으로 감지해 목소리를 따라간다.
결과는 에디터의 'JSON 가져오기'로 바로 열 수 있는 objects JSON.

    python3 scripts/ai-chart.py "노래.mp3"                      # 4개 난이도 전부
    python3 scripts/ai-chart.py "노래.mp3" -d hard --out charts
    python3 scripts/ai-chart.py "노래.mp3" -d hard --ios        # 특수 채보 포함 (iOS 앱용)

필요: demucs, librosa, numpy (첫 실행 때 htdemucs 모델 약 84MB 다운로드)
"""
import argparse
import hashlib
import json
import subprocess
import sys
from pathlib import Path

import librosa
import numpy as np
import soundfile as sf

SR = 22050
HOP = 256
CACHE = Path.home() / ".cache" / "pulse-bloom" / "stems"

# nps: 목표 초당 노트 수, gap: 노트 최소 간격(초, 기존 수작업 채보가 쓰는 8분·16분 간격 기준),
# hold: 홀드가 되는 최소 지속 길이, max: 홀드 최대 길이, chord: 동시치기(투클릭) 비율
# pair_gap: 투클릭끼리 최소 간격(초), pair_room: 투클릭 앞뒤로 비워 둘 시간(초)
# 투클릭 연사는 난이도와 상관없이 금지: 어떤 난이도도 투클릭이 1초 안에 이어지거나,
# 투클릭 사이에 한 손 노트가 하나도 없으면 안 된다 (양손을 다시 준비할 수 없어 못 깬다).
PAIR_GAP_FLOOR = 1.0
# approach: 노트가 화면 위에서 판정선까지 내려오는 시간(초). 낮은 난이도일수록 느긋하게.
PROFILES = {
    "easy":    {"nps": 1.2, "gap": 0.40,  "hold": 0.70, "max": 4.0, "chord": 0.05,
                "pair_gap": 3.0, "pair_room": 0.6,  "approach": 1.6},
    "normal":  {"nps": 2.2, "gap": 0.28,  "hold": 0.55, "max": 3.0, "chord": 0.08,
                "pair_gap": 2.0, "pair_room": 0.45, "approach": 1.4},
    "hard":    {"nps": 3.4, "gap": 0.155, "hold": 0.50, "max": 2.0, "chord": 0.06,
                "pair_gap": 1.5, "pair_room": 0.3,  "approach": 1.2},
    "extreme": {"nps": 4.8, "gap": 0.095, "hold": 0.45, "max": 1.2, "chord": 0.18,
                "pair_gap": 1.2, "pair_room": 0.25, "approach": 1.0},
    "torment": {"nps": 6.0, "gap": 0.08,  "hold": 0.40, "max": 1.0, "chord": 0.25,
                "pair_gap": 1.0, "pair_room": 0.25, "approach": 0.9},
    # 특수 채보(스와이프 사쿠라·인피니트 플라워)는 이 난이도에만 들어간다. 밀도는 hard 정도.
    "special": {"nps": 3.4, "gap": 0.155, "hold": 0.50, "max": 2.0, "chord": 0.08,
                "pair_gap": 1.5, "pair_room": 0.3,  "approach": 1.2},
}
HOLD_RELEASE = 0.15   # 홀드가 끝난 뒤 다음 노트까지 여유


def separate(audio: Path, device: str) -> Path:
    """Demucs 4-stem 분리. 같은 파일은 캐시를 재사용."""
    key = hashlib.sha1(audio.read_bytes()).hexdigest()[:16] + "-wav"
    out = CACHE / key
    stems = out / "htdemucs" / "input"
    if all((stems / f"{s}.wav").exists() for s in ("vocals", "drums", "bass", "other")):
        return stems
    out.mkdir(parents=True, exist_ok=True)
    # mp3를 그대로 넘기면 Demucs의 디코더가 인코더 지연(약 25ms)을 남겨 노트가 늦어진다.
    wav = out / "input.wav"
    y, sr = librosa.load(audio, sr=None, mono=False)
    sf.write(wav, y.T, sr, subtype="FLOAT")
    print("· 악기 분리 중 (Demucs)…", flush=True)
    try:
        subprocess.run(
            [sys.executable, "-m", "demucs", "-n", "htdemucs", "-d", device, "-o", str(out), str(wav)],
            check=True,
        )
    finally:
        wav.unlink(missing_ok=True)
    return stems


def load(path: Path) -> np.ndarray:
    return librosa.load(path, sr=SR, mono=True)[0]


def onsets_of(y: np.ndarray, delta: float):
    """(시각, 0~1 세기) 목록. 거의 무음인 구간의 가짜 온셋은 제외."""
    env = librosa.onset.onset_strength(y=y, sr=SR, hop_length=HOP)
    frames = librosa.onset.onset_detect(onset_envelope=env, sr=SR, hop_length=HOP, delta=delta, units="frames")
    rms = librosa.feature.rms(y=y, hop_length=HOP)[0]
    floor = np.percentile(rms, 95) * 0.08
    top = np.percentile(env[frames], 95) if len(frames) else 1.0
    out = []
    for f in frames:
        if rms[f : f + 8].max(initial=0) < floor:
            continue
        out.append((float(librosa.frames_to_time(f, sr=SR, hop_length=HOP)), float(min(1.0, env[f] / (top + 1e-9)))))
    return out


def vocal_notes(y: np.ndarray):
    """보컬(또는 리드 악기) 스템 → [{t, end, midi, strength, phrase}] (음 하나 = 항목 하나)."""
    print("· 멜로디 음정 추적 중…", flush=True)
    f0, voiced, _ = librosa.pyin(y, fmin=80, fmax=1000, sr=SR, frame_length=2048, hop_length=HOP, fill_na=None)
    rms = librosa.feature.rms(y=y, hop_length=HOP)[0]
    n = min(len(f0), len(rms))
    f0, voiced, rms = f0[:n], voiced[:n], rms[:n]
    # 발성 구간은 음량으로 판정 (분리된 스템이라 충분히 깨끗함). pyin의 유성음 판정은
    # 숨소리·비브라토에서 긴 음을 잘게 끊어 홀드가 사라진다. 시작 12% / 유지 6% 히스테리시스.
    p95 = np.percentile(rms, 95)
    active = np.zeros(n, dtype=bool)
    on = False
    for k in range(n):
        on = rms[k] > p95 * (0.06 if on else 0.12)
        active[k] = on

    midi = np.where(active & voiced, librosa.hz_to_midi(f0), np.nan)
    times = librosa.frames_to_time(np.arange(n), sr=SR, hop_length=HOP)
    fps = SR / HOP

    # 유성 구간 추출 (60ms 이하의 끊김은 같은 구간으로)
    runs, i = [], 0
    while i < n:
        if not active[i]:
            i += 1
            continue
        j = i
        while True:
            while j + 1 < n and active[j + 1]:
                j += 1
            k = j + 1
            while k < n and not active[k] and k - j <= int(0.06 * fps):
                k += 1
            if k < n and active[k]:
                j = k
                continue
            break
        runs.append((i, j + 1))
        i = j + 1

    onset_frames = librosa.onset.onset_detect(y=y, sr=SR, hop_length=HOP, delta=0.15, wait=int(0.16 * SR / HOP), units="frames")
    notes, prev_end = [], -10.0
    win = int(0.07 * fps)
    for a, b in runs:
        if (b - a) / fps < 0.07:
            continue
        cuts = {a}
        pitch_cut = -10**9
        # 새 발음에서 자르기 — 직전에 음량이 꺼졌다 다시 올라온 온셋만 (긴 음의 떨림은 무시)
        for f in map(int, onset_frames):
            if a < f < b and rms[max(a, f - win) : f + 1].min() < 0.6 * rms[f : f + win].max(initial=0):
                cuts.add(f)
        # 음정이 반음 가까이 바뀌고 유지되면 자르기 (비브라토는 중앙값으로 걸러짐)
        for f in range(a + win, b - win):
            left, right = midi[f - win : f], midi[f : f + win]
            if np.isfinite(left).sum() > win // 2 and np.isfinite(right).sum() > win // 2:
                # 옥타브 튐(약 12반음)은 인식 오류라 무시
                jump = abs(np.nanmedian(right) - np.nanmedian(left))
                if 1.8 <= jump <= 9 and f - pitch_cut > 2 * win:
                    cuts.add(f)
                    pitch_cut = f
        cuts = sorted(cuts)
        merged = [cuts[0]]
        for c in cuts[1:]:
            if (c - merged[-1]) / fps >= 0.16 and (b - c) / fps >= 0.1:
                merged.append(c)
        for idx, c in enumerate(merged):
            e = merged[idx + 1] if idx + 1 < len(merged) else b
            seg = midi[c:e]
            pitched = np.isfinite(seg).any()
            if not pitched and (e - c) / fps < 0.12:
                continue
            t = float(times[c])
            end = float(times[min(e, n - 1)])
            loud = float(min(1.0, rms[c:e].max(initial=0) / (np.percentile(rms, 95) + 1e-9)))
            notes.append({"t": t, "end": end, "midi": float(np.nanmedian(seg)) if pitched else None, "strength": loud,
                          "phrase": t - prev_end > 0.35})
            prev_end = end
    return notes


def has_vocals(y: np.ndarray) -> bool:
    """연주곡이면 보컬 스템에 잔향만 남는다. 그걸 음으로 잡지 않도록 절대 음량으로 판정."""
    rms = librosa.feature.rms(y=y, hop_length=HOP)[0]
    return float(np.percentile(rms, 95)) >= 0.01


def instrumental_candidates(drums_y, melody_y, bass_y, beats, grid):
    """연주곡: 드럼·멜로디·베이스의 타격 시점을 합친다. 겹쳐서 치는 곳일수록 높은 점수."""
    drums = onsets_of(drums_y, delta=0.05)
    melody = onsets_of(melody_y, delta=0.05)
    bass = onsets_of(bass_y, delta=0.08)
    rms = librosa.feature.rms(y=melody_y, hop_length=HOP)[0]
    centroid = librosa.feature.spectral_centroid(y=melody_y, sr=SR, hop_length=HOP)[0]
    fps = SR / HOP
    loud_drums = np.array([t for t, s in drums if s > 0.25])

    def sustain(t):
        """멜로디가 처음 음량의 55% 이상을 유지하고 드럼이 끼어들지 않는 길이."""
        a = int(t * fps)
        peak = rms[a : a + 12].max(initial=0)
        if peak < np.percentile(rms, 95) * 0.25:
            return 0.0
        b = a + 12
        while b < len(rms) and rms[b] > peak * 0.55 and (b - a) / fps < 4.0:
            b += 1
        length = (b - a) / fps
        later = loud_drums[(loud_drums > t + 0.1)]
        return min(length, later[0] - t) if len(later) else length

    hits = []
    for src, weight, onsets in (("drum", 2.0, drums), ("melody", 1.8, melody), ("bass", 0.9, bass)):
        hits += [(snap(t, grid), weight + strength, src) for t, strength in onsets]
    hits.sort()

    groups = []
    for h in hits:
        if groups and h[0] - groups[-1][0][0] <= 0.045:
            groups[-1].append(h)
        else:
            groups.append([h])

    out = []
    for g in groups:
        t, score, src = max(g, key=lambda h: h[1])
        layers = {h[2] for h in g}
        score += 0.6 * (len(layers) - 1)
        if len(beats):
            d = np.min(np.abs(beats - t))
            half = np.min(np.abs((beats[:-1] + beats[1:]) / 2 - t))
            score += 0.7 if d < 0.05 else 0.35 if half < 0.05 else 0.0
        midi, hold = None, 0.0
        if "melody" in layers:
            f = min(int(t * fps) + 3, len(centroid) - 1)
            midi = float(librosa.hz_to_midi(max(centroid[f], 50.0)))
            hold = sustain(t)
        out.append({"t": t, "score": score, "src": src, "sustain": hold, "midi": midi})
    return out, (len(drums), len(melody), len(bass))


def beat_grid(y: np.ndarray, bpm_hint):
    """추적한 박 위치를 4등분한 격자 (곡 중간의 템포 흔들림을 따라감)."""
    kw = {"y": y, "sr": SR, "hop_length": HOP, "units": "time"}
    if bpm_hint:
        kw["bpm"] = bpm_hint
    tempo, beats = librosa.beat.beat_track(**kw)
    tempo = float(np.atleast_1d(tempo)[0])
    if len(beats) < 4:
        return tempo, np.array([]), np.array([])
    period = float(np.median(np.diff(beats)))
    head = np.arange(beats[0] - period, 0, -period)[::-1]
    tail = np.arange(beats[-1] + period, len(y) / SR, period)
    beats = np.concatenate([head, beats, tail])
    sub = np.concatenate([np.linspace(a, b, 4, endpoint=False) for a, b in zip(beats[:-1], beats[1:])])
    return tempo, beats, sub


def snap(t, grid, max_err=0.055):
    if not len(grid):
        return t
    g = grid[np.argmin(np.abs(grid - t))]
    return float(g) if abs(g - t) <= max_err else t


def candidates(vocals, drums, others, beats, grid):
    """모든 노트 후보에 우선순위 점수를 매긴다. 보컬 > (보컬 쉴 때) 드럼 > 반주."""
    def on_beat(t):
        return 0.5 if len(beats) and np.min(np.abs(beats - t)) < 0.06 else 0.0

    def singing(t, margin=0.2):
        return any(v["t"] - margin <= t <= v["end"] + margin for v in vocals)

    out = []
    for v in vocals:
        t = snap(v["t"], grid)
        score = 3.0 + v["strength"] + on_beat(t) + (1.0 if v["phrase"] else 0.0)
        out.append({"t": t, "score": score, "src": "vocal", "sustain": v["end"] - t, "midi": v["midi"]})
    for t0, s in drums:
        t = snap(t0, grid)
        base = 0.4 if singing(t) else 2.0
        out.append({"t": t, "score": base + s + on_beat(t), "src": "drum", "sustain": 0, "midi": None})
    for t0, s in others:
        t = snap(t0, grid)
        if singing(t):
            continue
        out.append({"t": t, "score": 1.0 + s + on_beat(t), "src": "other", "sustain": 0, "midi": None})
    return out


def select(cands, profile, duration, sung=True):
    """점수 높은 순으로 채우되 최소 간격, 4초 구간별 상한, 홀드 구간 비우기를 지킨다."""
    target = int(profile["nps"] * duration)
    cap = int(np.ceil(profile["nps"] * 4 * 1.4))
    kept, per_win = [], {}
    # 악기는 음이 오래 울리므로 더 긴 음만 홀드로
    hold_from = profile["hold"] * (1.0 if sung else 1.4)
    for c in sorted(cands, key=lambda c: (-c["score"], c["t"])):
        if len(kept) >= target:
            break
        t = c["t"]
        w = int(t // 4)
        if per_win.get(w, 0) >= cap or t < 0.2 or t > duration - 0.2:
            continue
        hold = 0.0
        if c["sustain"] >= hold_from:
            hold = min(c["sustain"], profile["max"], duration - t - 0.2)
        clash = False
        for k in kept:
            if abs(k["t"] - t) < profile["gap"] - 1e-3:
                clash = True
            # 다른 홀드 안에 들어가는 노트 금지
            elif k["hold"] and k["t"] < t < k["t"] + k["hold"] + HOLD_RELEASE:
                clash = True
            if clash:
                break
        if clash:
            continue
        # 이 홀드 뒤에 이미 더 중요한 노트가 있으면 그 앞까지로 줄인다
        later = [k["t"] for k in kept if k["t"] > t]
        if hold and later:
            hold = min(hold, min(later) - t - HOLD_RELEASE)
        kept.append({**c, "hold": hold if hold >= 0.35 else 0.0})
        per_win[w] = per_win.get(w, 0) + 1
    return sorted(kept, key=lambda c: c["t"])


def to_objects(kept, profile, seed):
    """홀드 길이 = 실제 발성 길이(select에서 확정). 가로는 자유 배회, 세로는 음높이(높은 음 = 위)."""
    rng = np.random.default_rng(seed)
    pitches = [c["midi"] for c in kept if c["midi"] is not None]
    lo, hi = (np.percentile(pitches, [10, 90]) if pitches else (55, 70))
    wx = wy = 0.0
    side, prev, out = 1, None, []
    for c in kept:
        wx += (rng.random() - 0.5) * 0.42 - wx * 0.22
        wy += (rng.random() - 0.5) * 0.20 - wy * 0.35
        x = 0.5 + wx
        if c["midi"] is not None:
            y = 0.5 - (np.clip((c["midi"] - lo) / max(hi - lo, 1), 0, 1) - 0.5) * 0.40 + wy * 0.5
        elif c["src"] == "drum":
            side = -side
            x, y = x + side * 0.18, 0.58 + wy
        else:
            y = 0.5 + wy
        x, y = float(np.clip(x, 0.13, 0.87)), float(np.clip(y, 0.20, 0.80))
        # 연달아 나오는 노트가 겹쳐 보이지 않게
        if prev and c["t"] - prev["t"] < 0.6 and abs(x - prev["x"]) < 0.13 and abs(y - prev["y"]) < 0.13:
            x = float(x + 0.24 if x < 0.5 else x - 0.24)
        obj = {"t": round(c["t"], 3), "x": round(x, 3), "y": round(y, 3), "type": "tap"}
        if c["hold"]:
            obj["type"], obj["dur"] = "hold", round(float(c["hold"]), 3)
        out.append(obj)
        prev = obj

    # 동시치기(투클릭): 점수 높은 탭에 좌우 대칭 짝을 추가.
    # 연사되지 않게 투클릭끼리 pair_gap만큼 띄우고, 앞뒤 pair_room 안에 다른 노트가 없는 탭만 쓴다.
    taps = [(c["score"], o) for c, o in zip(kept, out) if o["type"] == "tap"]
    taps.sort(key=lambda p: -p[0])
    times = sorted(o["t"] for o in out)
    ends = [(o["t"], o["t"] + o.get("dur", 0)) for o in out if o.get("dur")]
    pairs = []
    for _, o in taps:
        if len(pairs) >= int(len(out) * profile["chord"]):
            break
        t = o["t"]
        if any(abs(t - p) < max(profile["pair_gap"], PAIR_GAP_FLOOR) for p in pairs):
            continue
        # 바로 앞뒤 노트가 투클릭이면 연사가 되므로 금지 (사이에 한 손 노트가 있어야 한다)
        i = times.index(t)
        neighbours = times[max(i - 1, 0):i] + times[i + 1:i + 2]
        if any(u in pairs for u in neighbours):
            continue
        room = profile["pair_room"]
        if room and any(0 < abs(u - t) < room for u in times):
            continue
        # 홀드를 누르는 중에는 양손 동시치기를 만들지 않는다.
        if any(a < t <= b + HOLD_RELEASE for a, b in ends):
            continue
        x = 1 - o["x"] if abs(o["x"] - 0.5) > 0.12 else (0.78 if o["x"] < 0.5 else 0.22)
        out.append({**o, "x": round(x, 3)})
        pairs.append(t)
    return sorted(out, key=lambda o: o["t"])


# iOS용 채보(--ios)에 넣는 종류. 원클릭·원홀드·투클릭(chord)은 모든 채보의 기본.
#   easy·normal: 투홀드·탭홀드까지
#   hard·extreme·torment: + 스테어 탭 (탭의 한 종류)
#   special: 위 전부 + 특수 채보(스와이프 사쿠라·인피니트 플라워). 특수 채보는 여기에만.
# 이미 만든 채보에는 적용하지 않는다. 새로 생성하는 채보부터.
BASIC = {"twohold", "taphold"}
SPECIAL = {
    "easy":    {"level": 3,  "kinds": BASIC},
    "normal":  {"level": 5,  "kinds": BASIC},
    "hard":    {"level": 8,  "kinds": BASIC | {"stair"}},
    "extreme": {"level": 11, "kinds": BASIC | {"stair"}},
    "torment": {"level": 13, "kinds": BASIC | {"stair"}},
    "special": {"level": 9,  "kinds": BASIC | {"stair", "swipe", "flower"}},
}


def mirror(x):
    """짝 노트의 가로 위치: 좌우 대칭, 가운데 근처면 벌려 놓는다."""
    return round(1 - x if abs(x - 0.5) > 0.12 else (0.75 if x < 0.5 else 0.25), 3)


def line_changes(objs, name, duration):
    """노트 밀도로 선 개수를 정한다. 기본 2개, 한산한 구간은 1개,
    빽빽한 구간은 3개(hard 이상)·4개(extreme). 8초보다 자주 바꾸지 않는다."""
    window = 8.0
    starts = np.arange(0, duration, window)
    density = np.array([sum(a <= o["t"] < a + window for o in objs) for a in starts], dtype=float)
    busy = density[density > 0]
    if not len(busy):
        return []
    mid = float(np.median(busy))
    top = {"easy": 2, "normal": 2, "hard": 3, "extreme": 4, "torment": 4, "special": 3}[name]
    changes, current = [], 2
    for a, d in zip(starts, density):
        count = 1 if d < mid * 0.55 else 4 if d > mid * 1.6 else 3 if d > mid * 1.3 else 2
        count = min(count, top)
        if count != current:
            changes.append({"t": round(float(a), 3), "count": count})
            current = count
    return changes


# 변속: (조용한 구간 배속, 몰아치는 구간 배속). 낮은 난이도일수록 폭이 작다.
SPEEDS = {"easy": (0.85, 1.15), "normal": (0.8, 1.25), "hard": (0.7, 1.4),
          "extreme": (0.6, 1.6), "torment": (0.6, 1.6), "special": (0.5, 1.6)}
SPEED_MIN_GAP = 20.0     # 변속끼리 최소 간격(초) — 곡 분위기가 바뀌는 큰 구간에서만
SPEED_MIN_SECTION = 12.0 # 이보다 짧은 구간에는 변속을 걸지 않는다
MIN_VISIBLE = 0.6        # 빨라져도 노트가 최소 이만큼(초)은 보이게


def speed_changes(objs, name, duration):
    """노트 밀도로 곡의 큰 구간을 나눠, 조용한 구간은 느리게, 몰아치는 구간은 빠르게.

    변속은 가끔만: 구간이 12초 이상 이어질 때만 걸고, 변속끼리 20초 이상 띄운다.
    """
    window = 4.0
    starts = np.arange(0, duration, window)
    density = np.array([sum(a <= o["t"] < a + window for o in objs) for a in starts], dtype=float)
    smooth = np.convolve(density, np.ones(3) / 3, mode="same")
    busy = smooth[smooth > 0]
    if not len(busy):
        return []
    mid = float(np.median(busy))
    slow, fast = SPEEDS[name]
    fast = min(fast, PROFILES[name]["approach"] / MIN_VISIBLE)
    want = np.where(smooth < mid * 0.6, slow, np.where(smooth > mid * 1.35, fast, 1.0))
    first = min((o["t"] for o in objs), default=0)
    changes, current, last = [], 1.0, -1e9
    run = int(SPEED_MIN_SECTION / window)
    for i, a in enumerate(starts):
        speed = float(want[i])
        if speed == current or a < first + 4 or a - last < SPEED_MIN_GAP:
            continue
        if not all(want[i:i + run] == speed):
            continue
        changes.append({"t": round(float(a), 3), "speed": round(speed, 2)})
        current, last = speed, a
    return changes


def add_special(objs, name, duration):
    """탭/홀드 채보의 일부를 스테어 탭·스와이프·인피니트 플라워·투홀드·탭홀드로 바꾼다.

    투클릭은 같은 시각의 탭 2개라 이미 들어 있다(chord).
    """
    kinds = SPECIAL[name]["kinds"]
    objs = [dict(o) for o in sorted(objs, key=lambda o: o["t"])]
    end = lambda o: o["t"] + o.get("dur", 0)

    # 인피니트 플라워: 가장 긴 쉬는 구간에 최대 2개. 쉬는 구간이 없으면 곡 중후반을 비워서 1개.
    gaps, reach = [], objs[0]["t"] if objs else 0
    for o in objs:
        if o["t"] - reach >= 2.4:
            gaps.append((o["t"] - reach, reach))
        reach = max(reach, end(o))
    flowers = [(a + 0.5, min(g - 1.2, 2.5)) for g, a in sorted(gaps, reverse=True)[:2]]
    if "flower" not in kinds:
        flowers = []
    elif not flowers and duration > 30:
        flowers = [(duration * 0.6, 2.4)]
    for t, dur in flowers:
        objs = [o for o in objs if end(o) < t - 0.4 or o["t"] > t + dur + 0.4]
        objs.append({"t": round(t, 3), "x": 0.5, "y": 0.5, "type": "flower",
                     "dur": round(dur, 3), "count": max(6, int(dur * 5))})
    objs.sort(key=lambda o: o["t"])

    def single(i):
        """짝도 없고 홀드·플라워와 겹치지 않는 탭인가"""
        o = objs[i]
        return o["type"] == "tap" and not any(
            k is not o and (abs(k["t"] - o["t"]) < 0.01
                            or (k.get("dur") and k["t"] <= o["t"] <= end(k) + HOLD_RELEASE))
            for k in objs)

    # 스테어 탭: 빠르게 이어지는 탭 4~6개. 두 번은 계단, 세 번째는 직선.
    if "stair" in kinds:
        i, last, made = 0, -99.0, 0
        while i < len(objs):
            run = [i]
            while (len(run) < 6 and run[-1] + 1 < len(objs) and single(run[-1] + 1)
                   and objs[run[-1] + 1]["t"] - objs[run[-1]]["t"] <= 0.5):
                run.append(run[-1] + 1)
            if single(i) and len(run) >= 4 and objs[i]["t"] - last >= 12:
                x0 = objs[i]["x"]
                x1 = x0 if made % 3 == 2 else (0.78 if x0 < 0.5 else 0.22)
                for n, j in enumerate(run):
                    objs[j]["type"] = "stair"
                    objs[j]["x"] = round(x0 + (x1 - x0) * n / (len(run) - 1), 3)
                last, made, i = objs[run[-1]]["t"], made + 1, run[-1]
            i += 1

    # 스와이프 사쿠라: 앞뒤로 여유가 있는 탭을 8초에 하나 정도
    if "swipe" in kinds:
        last = -99.0
        for i, o in enumerate(objs):
            roomy = (single(i) and (i == 0 or o["t"] - end(objs[i - 1]) >= 0.4)
                     and (i + 1 == len(objs) or objs[i + 1]["t"] - o["t"] >= 0.4))
            if roomy and o["t"] - last >= 8:
                o["type"], o["dir"] = "swipe", "right" if o["x"] < 0.5 else "left"
                last = o["t"]

    holds = [o for o in objs if o["type"] == "hold"]
    extra = []
    for n, h in enumerate(holds):
        if "twohold" in kinds and n % 5 == 2:
            extra.append({**h, "x": mirror(h["x"])})
        elif "taphold" in kinds and h["dur"] >= 0.9:
            # 홀드를 누른 채 반대쪽 탭
            parts = (0.34, 0.67) if h["dur"] >= 1.6 else (0.5,)
            extra += [{"t": round(h["t"] + h["dur"] * p, 3), "x": mirror(h["x"]), "y": h["y"], "type": "tap"}
                      for p in parts]
    return sorted(objs + extra, key=lambda o: o["t"])


MAX_FINGERS = 2


def two_hands(objs):
    """한 순간에 손가락 2개를 넘게 쓰는 노트를 뺀다 (쓰리홀드·홀드 2개 + 탭 금지).

    같은 시각이면 홀드를 먼저 남기고, 넘치는 노트(대개 탭)를 지운다.
    """
    kept, holds = [], []          # holds: 누르고 있는 홀드의 끝 시각
    order = sorted(objs, key=lambda o: (o["t"], o["type"] != "hold"))
    i = 0
    while i < len(order):
        t = order[i]["t"]
        group = [o for o in order[i:] if o["t"] - t < 0.03]
        i += len(group)
        holds = [e for e in holds if e > t]          # 끝난 홀드의 손은 바로 다시 쓸 수 있다
        room = MAX_FINGERS - len(holds)
        for o in group[:max(room, 0)]:
            kept.append(o)
            if o["type"] == "hold":
                holds.append(o["t"] + o["dur"])
    return sorted(kept, key=lambda o: o["t"])


def main():
    ap = argparse.ArgumentParser(description="보컬 분리 기반 자동 채보 생성")
    ap.add_argument("audio", type=Path)
    ap.add_argument("-d", "--difficulty", choices=[*PROFILES, "all"], default="all")
    ap.add_argument("--bpm", type=float, help="BPM을 알면 지정 (박자 격자 정확도 향상)")
    ap.add_argument("--instrumental", action="store_true", help="보컬이 있어도 악기 위주로 생성")
    ap.add_argument("--out", type=Path, default=Path("."), help="출력 폴더")
    ap.add_argument("--ios", action="store_true",
                    help="특수 채보를 넣은 iOS용 파일로 저장 (source/ios-charts/<곡id>_<난이도>.json 으로 옮기고 export-ios.py 를 돌리면 songs.json 에 그 난이도가 없을 때만 추가됨. 있는 채보는 에디터로 고친다)")
    ap.add_argument("--device", default=None, help="mps / cpu / cuda (기본: 자동)")
    args = ap.parse_args()
    if not args.audio.is_file():
        sys.exit(f"파일이 없습니다: {args.audio}")

    import torch
    device = args.device or ("mps" if torch.backends.mps.is_available()
                             else "cuda" if torch.cuda.is_available() else "cpu")
    stems = separate(args.audio, device)

    mix = load(args.audio)
    duration = len(mix) / SR
    voice = load(stems / "vocals.wav")
    drums_y = load(stems / "drums.wav")
    inst = load(stems / "other.wav")
    tempo, beats, grid = beat_grid(mix, args.bpm)
    sung = has_vocals(voice) and not args.instrumental
    if sung:
        vocals = vocal_notes(voice)
        print("· 드럼/반주 분석 중…", flush=True)
        drums = onsets_of(drums_y, delta=0.07)
        others = onsets_of(inst, delta=0.09)
        cands = candidates(vocals, drums, others, beats, grid)
        print(f"· 보컬곡 · BPM≈{tempo:.1f} · 보컬 음 {len(vocals)} · 드럼 {len(drums)} · 반주 {len(others)}")
    else:
        print("· 악기 분석 중…", flush=True)
        cands, (nd, nm, nb) = instrumental_candidates(drums_y, inst, load(stems / "bass.wav"), beats, grid)
        print(f"· 연주곡 · BPM≈{tempo:.1f} · 드럼 {nd} · 멜로디 {nm} · 베이스 {nb}")

    args.out.mkdir(parents=True, exist_ok=True)
    seed = int(duration * 1000)
    names = list(PROFILES) if args.difficulty == "all" else [args.difficulty]
    for name in names:
        kept = select(cands, PROFILES[name], duration, sung)
        objs = to_objects(kept, PROFILES[name], seed)
        if args.ios:
            objs = add_special(objs, name, duration)
        objs = two_hands(objs)
        if args.ios:
            path = args.out / f"{args.audio.stem}_{name}.json"
            data = {"level": SPECIAL[name]["level"], "approach": PROFILES[name]["approach"],
                    "lines": line_changes(objs, name, duration),
                    "speeds": speed_changes(objs, name, duration), "objects": objs}
        else:
            path = args.out / f"{args.audio.stem}_{name}_objects.json"
            data = objs
        path.write_text(json.dumps(data, ensure_ascii=False, indent=1))
        holds = sum(o["type"] == "hold" for o in objs)
        share = {k: sum(c["src"] == k for c in kept) * 100 // max(len(kept), 1)
                 for k in (("vocal", "drum") if sung else ("drum", "melody", "bass"))}
        label = {"vocal": "보컬", "drum": "드럼", "melody": "멜로디", "bass": "베이스"}
        mixing = " ".join(f"{label[k]} {v}%" for k, v in share.items())
        print(f"  {name:8s} {len(objs):4d}노트 ({len(objs)/duration:.2f}/s) · 홀드 {holds} · {mixing} → {path}")


if __name__ == "__main__":
    main()
