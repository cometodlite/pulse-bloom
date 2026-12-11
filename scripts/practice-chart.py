#!/usr/bin/env python3
"""Miss Master PRACTICE 채보(iOS 전용) 생성기.

모든 노트는 음원에서 찾은 실제 소리(보컬 발음·드럼 타격) 위에 놓는다.
구간마다 채보 종류 하나를 연습하고, 마지막에 전부 섞는다.

    python3 scripts/practice-chart.py --force   # songs.json 의 miss-master practice 를 새로 만든 것으로 바꾼다

지금 게임의 practice 채보는 에디터에서 손본 것이라 생성기 결과와 다르다. 그래서 --force 없이는 쓰지 않는다.

바뀌기 전 채보는 source/backups/ 에 남는다.
"""
import datetime
import importlib.util
import json
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
AUDIO = ROOT / "ios" / "PulseBloom" / "Resources" / "miss-master.mp3"
sys.path.insert(0, str(ROOT / "scripts"))
from charts_io import IOS_SONGS, ios_chart, put_chart, read_ios, write_ios  # noqa: E402
BPM, OFFSET = 125.074, 0.206

spec = importlib.util.spec_from_file_location("ai_chart", ROOT / "scripts" / "ai-chart.py")
ai = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ai)

# (자막, 시작 초, 끝 초, 종류) — 곡의 구간에 맞춘 순서
SECTIONS = [
    ("원클릭 · 작은 원이 판정선에 닿으면 터치", 4, 15, "tap"),
    ("투클릭 · 빛나는 원 2개는 양손으로 동시에", 15, 26, "two"),
    ("원홀드 · 꼬리가 끝날 때까지 꾹", 26, 36, "hold"),
    ("투홀드 · 양손으로 동시에 꾹", 36, 46, "twohold"),
    ("탭홀드 · 한 손은 누른 채로 다른 손으로 터치", 46, 58, "taphold"),
    ("스테어 탭 · 누른 채로 있으면 차례로 처리", 58, 72, "stair"),
    ("스와이프 사쿠라 · 화살표 방향으로 밀기", 72, 84, "swipe"),
    ("인피니트 플라워 · 터질 때까지 연타!", 84, 95, "flower"),
    ("마무리 · 선이 나뉘고 속도가 바뀌어도 침착하게", 95, 113, "mix"),
]
# 선 개수 변화: 기본 2개 → 플라워 구간은 1개로 합쳐지고, 마무리는 3개 → 4개 → 다시 2개
LINES = [{"t": 84, "count": 1}, {"t": 95, "count": 3}, {"t": 103, "count": 4}, {"t": 111, "count": 2}]
# 변속: 마무리 구간에서 한 번 느려졌다가 한 번 빨라지고 원래대로
SPEEDS = [{"t": 95, "speed": 0.6}, {"t": 103, "speed": 1.4}, {"t": 111, "speed": 1.0}]


def main():
    import torch
    device = "mps" if torch.backends.mps.is_available() else "cpu"
    stems = ai.separate(AUDIO, device)
    mix = ai.load(AUDIO)
    duration = len(mix) / ai.SR
    vocals = ai.vocal_notes(ai.load(stems / "vocals.wav"))
    drums = ai.onsets_of(ai.load(stems / "drums.wav"), delta=0.07)
    # 노트는 귀에 들리는 원곡(mix)의 타격음 위에 놓는다. 분리된 스템의 온셋은
    # 원곡과 수십 ms씩 어긋날 수 있어서, 보컬은 홀드 길이를 재는 데만 쓴다.
    import librosa
    env = librosa.onset.onset_strength(y=mix, sr=ai.SR, hop_length=ai.HOP)
    frames = librosa.onset.onset_detect(onset_envelope=env, sr=ai.SR, hop_length=ai.HOP, units="frames")
    top = np.percentile(env[frames], 95)
    beat = 60 / BPM
    # 연습 채보는 박자를 익히는 곳이라 정박·반박에 있는 소리만 쓰고,
    # 노트 시각은 박자 격자에 정확히 맞춘다 (NORMAL 채보와 같은 방식).
    half = beat / 2
    events = {}
    for f in frames:
        t = float(librosa.frames_to_time(f, sr=ai.SR, hop_length=ai.HOP))
        k = round((t - OFFSET) / half)
        g = round(OFFSET + k * half, 3)
        if abs(t - g) > 0.04:
            continue
        sung = [v for v in vocals if abs(v["t"] - t) < 0.08]
        e = {"t": g, "s": min(1.0, env[f] / top) + (0.4 if k % 2 == 0 else 0) + (0.3 if sung else 0),
             "sustain": max((v["end"] - t for v in sung), default=0.0)}
        if g not in events or e["s"] > events[g]["s"]:
            events[g] = e
    events = list(events.values())
    _ = drums

    def pick(a, b, gap, limit=None):
        """[a, b) 구간에서 강한 소리부터, 서로 gap 이상 떨어지게 고른다."""
        chosen = []
        for e in sorted((e for e in events if a <= e["t"] < b), key=lambda e: -e["s"]):
            if all(abs(e["t"] - c["t"]) >= gap for c in chosen):
                chosen.append(e)
            if limit and len(chosen) >= limit:
                break
        return sorted(chosen, key=lambda e: e["t"])

    def hold_len(e, until):
        """보컬이 실제로 이어지는 길이. 짧으면 다음 소리 직전까지 늘린다."""
        nxt = [x["t"] for x in events if x["t"] > e["t"] + 0.2]
        room = (min(nxt) if nxt else until) - e["t"]
        dur = float(np.clip(max(e["sustain"], min(room - 0.15, 1.6)), 0.5, 2.4))
        # 홀드 끝도 반박 격자에 맞춘다
        end = OFFSET + round((e["t"] + dur - OFFSET) / half) * half
        return round(max(half, end - e["t"]), 3)

    notes, caps = [], []
    side = 1
    for text, a, b, kind in SECTIONS:
        caps.append({"t0": a, "t1": b, "text": text})
        start = a + 2.5  # 자막을 읽을 시간
        if kind == "tap":
            for i, e in enumerate(pick(start, b, 1.0, 6)):
                notes.append({"t": e["t"], "type": "tap", "x": [0.5, 0.35, 0.65][i % 3]})
        elif kind == "two":
            # 투클릭은 연달아 두지 않는다: 투클릭 사이마다 한 손 탭을 하나 넣는다.
            # 사이에 넣을 소리가 없는 투클릭은 건너뛴다.
            last = None
            for e in pick(start, b, 1.6, 8):
                if last is not None:
                    mid = pick(last + 0.45, e["t"] - 0.45, 0.5, 1)
                    if not mid:
                        continue
                    notes.append({"t": mid[0]["t"], "type": "tap", "x": 0.5})
                notes += [{"t": e["t"], "type": "tap", "x": 0.27}, {"t": e["t"], "type": "tap", "x": 0.73}]
                last = e["t"]
        elif kind in ("hold", "twohold"):
            t = start
            for e in pick(start, b, 2.4, 3):
                if e["t"] < t:
                    continue
                dur = min(hold_len(e, b), b - e["t"] - 0.3)
                xs = [0.27, 0.73] if kind == "twohold" else [0.5 + side * 0.15]
                side = -side
                notes += [{"t": e["t"], "type": "hold", "x": x, "dur": dur} for x in xs]
                t = e["t"] + dur + 0.4
        elif kind == "taphold":
            for e in pick(start, b - 2, 4.5, 2):
                dur = 2.6
                x = 0.5 + side * 0.22
                side = -side
                notes.append({"t": e["t"], "type": "hold", "x": x, "dur": dur})
                # 홀드를 누르는 동안 들리는 소리에 반대쪽 탭
                for f in pick(e["t"] + 0.4, e["t"] + dur - 0.2, 0.45, 4):
                    notes.append({"t": f["t"], "type": "tap", "x": round(1 - x, 2)})
        elif kind == "stair":
            # 촘촘하게 이어지는 소리(0.12~0.4초 간격) 4~6개를 찾아 계단으로
            made, t = 0, start
            ts = [e["t"] for e in events if start <= e["t"] < b]
            i = 0
            while i < len(ts) and made < 3:
                # 반박 간격으로 5칸. 스테어는 누르고만 있으면 되므로 칸마다 소리가 없어도 되지만,
                # 절반 넘게는 실제 소리 위에 있어야 한다.
                run = [round(ts[i] + n * half, 3) for n in range(5)]
                heard = sum(any(abs(x - y) < 0.01 for y in ts) for x in run)
                if heard >= 3 and run[-1] < b and run[0] >= t:
                    x0 = 0.25 if made % 2 == 0 else 0.75
                    x1 = 0.5 if made == 2 else 1 - x0
                    if made == 2:
                        x0 = 0.5   # 세 번째는 직선
                    for n, x in enumerate(run):
                        notes.append({"t": x, "type": "stair",
                                      "x": round(x0 + (x1 - x0) * n / (len(run) - 1), 3)})
                    made, t = made + 1, run[-1] + 1.0
                    i = next((j for j, y in enumerate(ts) if y > run[-1] + 1.0), len(ts))
                else:
                    i += 1
            if made == 0:
                raise SystemExit("스테어 탭을 만들 만큼 촘촘한 소리가 없습니다")
        elif kind == "swipe":
            for e in pick(start, b, 1.6, 5):
                d = "right" if side > 0 else "left"
                side = -side
                notes.append({"t": e["t"], "type": "swipe", "x": 0.35 if d == "right" else 0.65, "dir": d})
        elif kind == "flower":
            e = pick(start, start + 2, 0.5, 1)[0]
            dur = 4.0
            notes.append({"t": e["t"], "type": "flower", "x": 0.5, "dur": dur, "count": 12})
            # 터뜨린 뒤 떨어지는 탭
            for i, f in enumerate(pick(e["t"] + dur + 0.4, b, 0.5, 4)):
                notes.append({"t": f["t"], "type": "tap", "x": [0.3, 0.45, 0.6, 0.7][i]})
        elif kind == "mix":
            plan = ["tap", "two", "swipe", "tap", "taphold", "stair", "twohold", "tap", "flower", "two"]
            t = start
            for k in plan:
                e = next((e for e in sorted(events, key=lambda e: (e["t"] < t, -e["s"]))
                          if t <= e["t"] < min(t + 2.5, b - 1.5)), None)
                if not e:
                    continue
                at = e["t"]
                if k == "tap":
                    notes.append({"t": at, "type": "tap", "x": 0.5 + side * 0.2}); side = -side; t = at + 0.6
                elif k == "two":
                    notes += [{"t": at, "type": "tap", "x": 0.27}, {"t": at, "type": "tap", "x": 0.73}]; t = at + 0.8
                elif k == "swipe":
                    notes.append({"t": at, "type": "swipe", "x": 0.35, "dir": "right"}); t = at + 0.8
                elif k == "taphold":
                    notes.append({"t": at, "type": "hold", "x": 0.28, "dur": 1.8})
                    for f in pick(at + 0.4, at + 1.6, 0.45, 2):
                        notes.append({"t": f["t"], "type": "tap", "x": 0.72})
                    t = at + 2.2
                elif k == "stair":
                    run = [e2["t"] for e2 in events if at <= e2["t"] < at + 1.6]
                    run = [x for n, x in enumerate(run) if n == 0 or x - run[n - 1] >= 0.12][:5]
                    if len(run) >= 3:
                        for n, x in enumerate(run):
                            notes.append({"t": x, "type": "stair", "x": round(0.7 - 0.4 * n / (len(run) - 1), 3)})
                        t = run[-1] + 0.8
                elif k == "twohold":
                    notes += [{"t": at, "type": "hold", "x": 0.27, "dur": 1.5},
                              {"t": at, "type": "hold", "x": 0.73, "dur": 1.5}]
                    t = at + 2.0
                elif k == "flower":
                    notes.append({"t": at, "type": "flower", "x": 0.5, "dur": 3.0, "count": 10}); t = at + 3.5

    for n in notes:
        n["t"] = round(float(n["t"]), 3)
    notes.sort(key=lambda n: n["t"])
    assert notes[-1]["t"] + notes[-1].get("dur", 0) < duration - 0.5
    if "--force" not in sys.argv:
        print(f"{len(notes)}노트 생성함. 손본 practice 채보를 덮어쓰지 않도록 저장은 건너뜀 (--force 로 저장)")
        return
    songs = read_ios()
    old = put_chart(songs, "miss-master", ios_chart("practice", {
        "level": 2, "approach": 1.5, "captions": caps, "lines": LINES, "speeds": SPEEDS, "objects": notes}))
    if old is not None:
        backup = ROOT / "source" / "backups" / f"miss-master_practice_{datetime.datetime.now():%Y%m%d-%H%M%S}.json"
        backup.parent.mkdir(parents=True, exist_ok=True)
        backup.write_text(json.dumps(old, ensure_ascii=False, indent=1), encoding="utf-8")
    write_ios(songs)
    kinds = {}
    for n in notes:
        kinds[n["type"]] = kinds.get(n["type"], 0) + 1
    print(f"{len(notes)}노트 {kinds} → {IOS_SONGS}")


if __name__ == "__main__":
    main()
