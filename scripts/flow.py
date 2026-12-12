#!/usr/bin/env python3
"""선 흐름 도구 — 노트의 x만 수식으로 옮겨 선이 휘어지며 흐르게 한다.

게임의 선은 그 선에 놓인 노트를 차례로 잇는 곡선이다. 그래서 같은 선의 노트가
칸 안에서 조금씩 옆으로 옮겨 가면 선이 S자로 흐르고, 같은 자리에 있으면 곧은 기둥이 된다.
이 도구는 시각·노트 종류·길이는 건드리지 않고 x만 바꾼다.

    # 지금 채보의 흐름 수치만 보기
    python3 scripts/flow.py lunatic-dive -d end

    # 85~92.5초를 4박 주기로 흔들어 보기 (바꾸지 않고 수치와 그림만)
    python3 scripts/flow.py lunatic-dive -d end --from 85 --to 92.5 --shape wave --period 4

    # 0~15초 동안 왼쪽에서 오른쪽으로 S자 가속, 선끼리 서로 반대로 (벌어졌다 모이기)
    python3 scripts/flow.py unfold-the-mind-leaf -d end --from 0 --to 15 \\
        --shape sweep --ease inout --start -1 --end 1 --pattern mirror

    # 멜로디 높낮이를 따라가기, 마음에 들면 --write 로 songs.json 에 쓴다
    python3 scripts/flow.py blue-shiny -d end --from 14 --to 36 --shape follow --write

모양 (--shape)
    wave    사인파. --period 주기(박), --phase 시작 위상(0~1)
    sweep   --start 에서 --end 로 (-1 왼쪽 끝 ~ 1 오른쪽 끝) 이징을 따라 이동
            --ease linear | in | out | inout | sine | bezier:x1,y1,x2,y2 (CSS cubic-bezier 와 같음)
    follow  음원 멜로디(화성 성분)의 높낮이를 따라간다. 올라가면 오른쪽

공통
    --amp      흔들림 크기 0~1 (1 = 칸 절반 폭, 최대 0.2). 기본 0.7
    --pattern  together: 모든 선이 같은 쪽으로 / mirror: 왼쪽 선과 오른쪽 선이 반대로
    --lanes    움직일 선 번호 (예: 0,2). 기본은 전부

안전장치
    노트가 자기 칸을 넘지 않게 막는다(x 0.12~0.88). 그리고 게임과 똑같은 규칙으로
    선 배정·투클릭 짝·스테어 홀드·계단 연결을 바꾸기 전후로 계산해 비교한다.
    달라지는 노트가 있으면 그 주변의 흔들림을 줄이고, 그래도 안 되면 원래 x로 둔다.

결과 그림은 reports/flow/ 에, --write 전의 채보는 source/backups/ 에 남는다.
"""
import argparse
import copy
import datetime
import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from charts_io import IOS_SONGS  # noqa: E402

X_MIN, X_MAX = 0.12, 0.88   # 기존 채보가 쓰는 x 범위 (GameScene.x 참고)
EDGE = 0.01                  # 칸 경계에서 띄울 여백
STILL = 0.02                 # 이보다 덜 움직이면 '제자리'


# ---------------------------------------------------------------- 게임 규칙 옮김
def line_count(lines, t):
    count = 2  # Chart.defaultLineCount
    for change in lines:
        if change["t"] <= t:
            count = change["count"]
    return count


def column(x, count):
    return min(int(x * count), count - 1)


def link_notes(notes, lines):
    """GameScene.linkNotes 의 선 배정 부분을 그대로 옮긴 것.

    돌려주는 값: 노트별 (선, 짝, 부모 홀드, 다음 계단) 튜플 목록.
    """
    n = len(notes)
    kind = [note["type"] for note in notes]
    t = [note["t"] for note in notes]
    x = [note["x"] for note in notes]

    partner = [None] * n
    paired = set()
    for i in range(n):
        if kind[i] in ("tap", "hold") and i not in paired:
            chord = [i]
            for j in range(i + 1, n):
                if t[j] - t[i] >= 0.01:
                    break
                if kind[j] == kind[i] and j not in paired:
                    chord.append(j)
            paired.update(chord)
            if len(chord) >= 2:
                ordered = sorted(chord, key=lambda k: x[k])
                for a, b in zip(ordered, ordered[1:]):
                    partner[a] = b
                partner[ordered[-1]] = ordered[-2]

    lane = [None] * n
    for i in range(n):
        if kind[i] == "stair":
            continue
        count = line_count(lines, t[i])
        p = partner[i]
        if p is not None and count > 1:
            left = column(min(x[i], x[p]), count)
            right = column(max(x[i], x[p]), count)
            if left == right:
                if right + 1 < count:
                    right += 1
                else:
                    left -= 1
            lane[i] = left if x[i] <= x[p] else right
        else:
            lane[i] = column(x[i], count)

    holds = [i for i in range(n) if kind[i] == "hold"]
    parent = [None] * n
    for h in holds:
        start, end = t[h] + 0.05, t[h] + notes[h]["dur"] + 0.05
        for i in range(n):
            if kind[i] == "stair" and start <= t[i] <= end:
                dx = abs(x[i] - x[h])
                if dx > 0.30:
                    continue
                if parent[i] is not None and abs(x[i] - x[parent[i]]) <= dx:
                    continue
                parent[i] = h

    next_stair = [None] * n
    inherited = {}
    for i in range(n):
        if kind[i] != "tap":
            continue
        opposite = any(t[h] - 0.02 <= t[i] < t[h] + notes[h]["dur"] and abs(x[h] - x[i]) > 0.30
                       for h in holds)
        if not opposite:
            continue
        for j in range(i + 1, n):
            if t[j] - t[i] > 0.50:
                break
            if kind[j] == "stair" and parent[j] is None and t[j] > t[i] + 0.01 and abs(x[j] - x[i]) <= 0.30:
                next_stair[i] = j
                inherited[j] = lane[i]
                break

    for i in range(n):
        if kind[i] != "stair":
            continue
        count = line_count(lines, t[i])
        if parent[i] is not None:
            lane[i] = min(lane[parent[i]], count - 1)
        elif i in inherited:
            lane[i] = min(inherited[i], count - 1)
        else:
            lane[i] = column(x[i], count)
        for j in range(i + 1, n):
            if t[j] - t[i] > 0.50:
                break
            if kind[j] != "stair" or t[j] <= t[i] or parent[j] != parent[i]:
                continue
            same = parent[i] is not None or abs(x[j] - x[i]) <= 0.30 or line_count(lines, t[j]) == 1
            if not same:
                continue
            next_stair[i] = j
            if parent[i] is None:
                inherited[j] = lane[i]
            break

    return [(lane[i], partner[i], parent[i], next_stair[i]) for i in range(n)]


# ---------------------------------------------------------------- 흐름 수치
def flow_stats(notes, lines):
    links = link_notes(notes, lines)
    by_lane = {}
    for note, (lane, *_rest) in zip(notes, links):
        if note["type"] != "stair":
            by_lane.setdefault(lane, []).append(note)
    steps = still = 0
    moves = []
    for seq in by_lane.values():
        for a, b in zip(seq, seq[1:]):
            d = abs(b["x"] - a["x"])
            steps += 1
            still += d < STILL
            moves.append(d)
    return {
        "still": still / steps * 100 if steps else 0.0,
        "distinct": len({round(n["x"], 2) for n in notes}),
        "move": sum(moves) / len(moves) if moves else 0.0,
    }


def describe(stats):
    return f"같은 선 제자리 {stats['still']:.0f}% · 서로 다른 x {stats['distinct']}곳 · 평균 이동 {stats['move']:.3f}"


# ---------------------------------------------------------------- 모양
def ease_fn(name):
    if name == "linear":
        return lambda u: u
    if name == "in":
        return lambda u: u ** 3
    if name == "out":
        return lambda u: 1 - (1 - u) ** 3
    if name == "inout":
        return lambda u: 4 * u ** 3 if u < 0.5 else 1 - (-2 * u + 2) ** 3 / 2
    if name == "sine":
        return lambda u: -(math.cos(math.pi * u) - 1) / 2
    if name.startswith("bezier:"):
        x1, y1, x2, y2 = (float(v) for v in name.split(":", 1)[1].split(","))
        return cubic_bezier(x1, y1, x2, y2)
    raise SystemExit(f"모르는 이징: {name}")


def cubic_bezier(x1, y1, x2, y2):
    """CSS cubic-bezier(x1, y1, x2, y2) 와 같은 이징."""
    def coord(s, p1, p2):
        return 3 * (1 - s) ** 2 * s * p1 + 3 * (1 - s) * s ** 2 * p2 + s ** 3

    def solve(u):
        lo, hi = 0.0, 1.0
        for _ in range(40):
            mid = (lo + hi) / 2
            if coord(mid, x1, x2) < u:
                lo = mid
            else:
                hi = mid
        return (lo + hi) / 2

    return lambda u: coord(solve(u), y1, y2)


def melody_curve(song, t0, t1):
    """음원 화성 성분의 높낮이(-1~1)를 시간 함수로 돌려준다."""
    import librosa
    import numpy as np

    audio = ROOT / "ios" / "PulseBloom" / "Resources" / song.get("audio", f"{song['id']}.mp3")
    y, sr = librosa.load(str(audio), sr=22050, mono=True, offset=max(t0 - 1, 0), duration=t1 - t0 + 2)
    base = max(t0 - 1, 0)
    harmonic = librosa.effects.harmonic(y)
    hop = 512
    cqt = np.abs(librosa.cqt(harmonic, sr=sr, hop_length=hop, fmin=librosa.note_to_hz("C3"), n_bins=48))
    weight = cqt ** 2
    pitch = (weight * np.arange(48)[:, None]).sum(0) / (weight.sum(0) + 1e-9)
    beat = 60 / song["bpm"]
    width = max(int(beat / 2 * sr / hop), 1)
    pitch = np.convolve(pitch, np.ones(width) / width, mode="same")
    lo, hi = np.percentile(pitch, [10, 90])
    curve = np.clip((pitch - lo) / max(hi - lo, 1e-6) * 2 - 1, -1, 1)
    times = base + np.arange(len(curve)) * hop / sr
    return lambda t: float(np.interp(t, times, curve))


def shape_fn(args, song):
    if args.shape == "wave":
        period = args.period * 60 / song["bpm"]
        return lambda t: math.sin(2 * math.pi * ((t - args.start_t) / period + args.phase))
    if args.shape == "sweep":
        ease = ease_fn(args.ease)
        span = max(args.end_t - args.start_t, 1e-6)
        return lambda t: args.start + (args.end - args.start) * ease(min(max((t - args.start_t) / span, 0), 1))
    if args.shape == "follow":
        return melody_curve(song, args.start_t, args.end_t)
    raise SystemExit(f"모르는 모양: {args.shape}")


# ---------------------------------------------------------------- 적용
def apply(notes, lines, args, g, scale):
    """scale[i] 만큼 줄인 흔들림을 적용한 새 노트 목록."""
    before = link_notes(notes, lines)
    out = copy.deepcopy(notes)
    lanes = set(args.lanes) if args.lanes else None
    for i, note in enumerate(notes):
        if not (args.start_t <= note["t"] <= args.end_t) or scale[i] == 0:
            continue
        lane = before[i][0]
        if lanes is not None and lane not in lanes:
            continue
        count = line_count(lines, note["t"])
        width = 1 / count
        direction = 1
        if args.pattern == "mirror" and count > 1:
            direction = -1 if lane < (count - 1) / 2 else (1 if lane > (count - 1) / 2 else 0)
        offset = args.amp * min(width / 2, 0.2) * g(note["t"]) * direction * scale[i]
        col = column(note["x"], count)
        low = max(col * width + EDGE, X_MIN)
        high = min((col + 1) * width - EDGE, X_MAX)
        moved = min(max(note["x"] + offset, low), high)
        # 원래부터 칸 여백 밖에 있던 노트는 더 바깥으로 밀지 않는다.
        if not (low <= note["x"] <= high):
            moved = note["x"]
        out[i]["x"] = round(moved, 3)
    return out


def safe_apply(notes, lines, args, g):
    """선 배정·연결이 바뀌지 않을 때까지 문제 노트 주변의 흔들림을 줄인다."""
    before = link_notes(notes, lines)
    scale = [1.0] * len(notes)
    for attempt in range(6):
        out = apply(notes, lines, args, g, scale)
        after = link_notes(out, lines)
        bad = [i for i in range(len(notes)) if before[i] != after[i]]
        if not bad:
            return out, attempt
        for i in bad:
            for j, note in enumerate(notes):
                if abs(note["t"] - notes[i]["t"]) <= 0.6:
                    scale[j] = 0 if attempt >= 4 else scale[j] / 2
    raise SystemExit("선 배정을 지키면서 옮길 수 없었다. 구간이나 --amp 를 줄여 보자.")


# ---------------------------------------------------------------- 그림
def draw(path, title, panels, t0, t1):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.path import Path as MPath
    from matplotlib.patches import PathPatch

    plt.rcParams["font.family"] = ["AppleGothic", "sans-serif"]
    fig, axes = plt.subplots(1, len(panels), figsize=(5 * len(panels), 9), sharey=True)
    if len(panels) == 1:
        axes = [axes]
    colors = {"tap": "#f5f5f5", "hold": "#7ee08a", "stair": "#6fd3ff", "swipe": "#ff9de0"}
    lane_colors = ["#f4a259", "#8cb8ff", "#e88fb5", "#9be3c4"]
    for ax, (label, notes, lines, stats) in zip(axes, panels):
        ax.set_facecolor("#16131d")
        links = link_notes(notes, lines)
        by_lane = {}
        for note, (lane, *_rest) in zip(notes, links):
            if t0 - 2 <= note["t"] <= t1 + 2:
                by_lane.setdefault(lane, []).append(note)
        for lane, seq in by_lane.items():
            verts, codes = [(seq[0]["x"], seq[0]["t"])], [MPath.MOVETO]
            for a, b in zip(seq, seq[1:]):
                mid = (a["t"] + b["t"]) / 2
                verts += [(a["x"], mid), (b["x"], mid), (b["x"], b["t"])]
                codes += [MPath.CURVE4] * 3
            ax.add_patch(PathPatch(MPath(verts, codes), fill=False, lw=2.2, alpha=0.75,
                                   edgecolor=lane_colors[lane % 4]))
        for note in notes:
            if t0 - 2 <= note["t"] <= t1 + 2:
                if note["type"] == "hold":
                    ax.plot([note["x"]] * 2, [note["t"], note["t"] + note["dur"]], color=colors["hold"], lw=5, alpha=0.5)
                ax.scatter(note["x"], note["t"], s=22, color=colors.get(note["type"], "white"), zorder=3)
        ax.axhspan(t0, t1, color="white", alpha=0.04)
        ax.set_xlim(0, 1)
        ax.set_ylim(t0 - 2, t1 + 2)
        ax.set_title(f"{label}\n{describe(stats)}", fontsize=10)
        ax.set_xlabel("x")
    axes[0].set_ylabel("초 (아래 → 위로 진행)")
    fig.suptitle(title)
    fig.tight_layout()
    path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(path, dpi=110)
    plt.close(fig)


# ---------------------------------------------------------------- 실행
def main():
    p = argparse.ArgumentParser(description="노트 x를 수식으로 옮겨 선이 흐르게 한다.")
    p.add_argument("song")
    p.add_argument("-d", "--difficulty", default="end")
    p.add_argument("--from", dest="start_t", type=float)
    p.add_argument("--to", dest="end_t", type=float)
    p.add_argument("--shape", choices=["wave", "sweep", "follow"])
    p.add_argument("--amp", type=float, default=0.7)
    p.add_argument("--period", type=float, default=4, help="wave 주기(박)")
    p.add_argument("--phase", type=float, default=0, help="wave 시작 위상 0~1")
    p.add_argument("--ease", default="inout")
    p.add_argument("--start", type=float, default=-1)
    p.add_argument("--end", type=float, default=1)
    p.add_argument("--pattern", choices=["together", "mirror"], default="together")
    p.add_argument("--lanes", type=lambda s: [int(v) for v in s.split(",")])
    p.add_argument("--songs", type=Path, default=IOS_SONGS, help="읽을 songs.json (시험용 사본)")
    p.add_argument("--write", action="store_true", help="결과를 --songs 파일에 쓴다")
    args = p.parse_args()

    songs = json.loads(args.songs.read_text(encoding="utf-8"))
    song = next((s for s in songs if s["id"] == args.song), None)
    if song is None:
        raise SystemExit(f"곡이 없다: {args.song}")
    chart = next((c for c in song["charts"] if c["difficulty"] == args.difficulty), None)
    if chart is None:
        raise SystemExit(f"{args.song} 에 {args.difficulty} 채보가 없다")
    notes, lines = chart["notes"], chart.get("lines") or []

    print(f"{song['title']} · {args.difficulty.upper()}")
    print("  지금   " + describe(flow_stats(notes, lines)))
    if not args.shape:
        return
    if args.start_t is None:
        args.start_t = 0.0
    if args.end_t is None:
        args.end_t = song["duration"]

    g = shape_fn(args, song)
    new, attempts = safe_apply(notes, lines, args, g)
    changed = sum(1 for a, b in zip(notes, new) if a["x"] != b["x"])
    print("  바꾼 뒤 " + describe(flow_stats(new, lines)))
    print(f"  x가 바뀐 노트 {changed}개" + (f" (선 배정을 지키려고 {attempts}번 줄임)" if attempts else ""))

    stamp = f"{args.song}_{args.difficulty}_{args.start_t:g}-{args.end_t:g}_{args.shape}"
    png = ROOT / "reports" / "flow" / f"{stamp}.png"
    draw(png, f"{song['title']} · {args.difficulty.upper()} · {args.shape} {args.start_t:g}–{args.end_t:g}초",
         [("전", notes, lines, flow_stats(notes, lines)), ("후", new, lines, flow_stats(new, lines))],
         args.start_t, args.end_t)
    print(f"  → {png}")

    if args.write:
        if args.songs.resolve() == IOS_SONGS.resolve():
            backup = ROOT / "source" / "backups" / f"{args.song}_{args.difficulty}_{datetime.datetime.now():%Y%m%d-%H%M%S}_before-flow.json"
            backup.write_text(json.dumps(chart, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            print(f"  전 채보 → {backup}")
        chart["notes"] = new
        args.songs.write_text(json.dumps(songs, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"  썼다 → {args.songs}")
        if args.songs.resolve() == IOS_SONGS.resolve():
            print("  웹에도 반영하려면: python3 scripts/ios-to-web.py")


if __name__ == "__main__":
    main()
