#!/usr/bin/env python3
"""곡을 '그림 악보'로 바꾼다 — 소리를 직접 못 듣는 Claude가 곡을 보고 판단하기 위한 도구.

만드는 것 (reports/listen/):
  <곡>.png        한 장짜리 곡 그림: 스펙트로그램 + 악기별(보컬·드럼·베이스·그 외) 음량 + 구간 + 채보 노트
  <곡>.md         구간 요약: 구간마다 어떤 악기가 얼마나 나오는지, 빌드업·드롭, BPM
  <곡>_<초>s.png  확대 보기 (--at): 몇 초만 크게, 박자선과 악기별 타격음·노트까지

    python3 scripts/listen.py want-you                      # 곡 전체 + 요약
    python3 scripts/listen.py want-you -d torment           # TORMENT 노트를 겹쳐서
    python3 scripts/listen.py want-you -d torment --at 102 --span 6   # 102초 앞뒤 확대
    python3 scripts/listen.py path/to/song.mp3              # 앱에 없는 곡도 가능
    python3 scripts/listen.py want-you -d all               # 그 곡의 모든 난이도
    python3 scripts/listen.py all                           # 앱의 모든 곡 × 모든 난이도
"""
import argparse
import importlib.util
import json
from pathlib import Path

import librosa
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "reports" / "listen"
SONGS = ROOT / "ios" / "PulseBloom" / "Resources" / "songs.json"
SR, HOP = 22050, 256
STEMS = [("vocals", "보컬", "#ff7eb6"), ("drums", "드럼", "#ffd166"),
         ("bass", "베이스", "#5ee0ff"), ("other", "그 외 악기", "#a78bfa")]
NOTE_COLORS = {"tap": "#ffffff", "hold": "#7cf29c", "stair": "#5ee0ff", "swipe": "#ffb7d5", "flower": "#ff5ea8"}

plt.rcParams["font.family"] = "Apple SD Gothic Neo"
plt.rcParams["axes.unicode_minus"] = False

spec = importlib.util.spec_from_file_location("ai_chart", ROOT / "scripts" / "ai-chart.py")
ai = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ai)


def find_song(arg):
    """곡 id(앱에 있는 곡) 또는 오디오 파일 경로"""
    songs = json.loads(SONGS.read_text()) if SONGS.exists() else []
    song = next((s for s in songs if s["id"] == arg), None)
    if song:
        return song, ROOT / "ios" / "PulseBloom" / "Resources" / f"{arg}.mp3"
    path = Path(arg)
    if not path.exists():
        raise SystemExit(f"곡을 찾을 수 없습니다: {arg} (앱 곡 id: {', '.join(s['id'] for s in songs)})")
    return None, path


def analyse(audio):
    stems = ai.separate(audio, "mps")
    mix = librosa.load(audio, sr=SR, mono=True)[0]
    out = {"mix": mix, "duration": len(mix) / SR, "stems": {}}
    for key, *_ in STEMS:
        y = librosa.load(stems / f"{key}.wav", sr=SR, mono=True)[0]
        rms = librosa.feature.rms(y=y, hop_length=HOP)[0]
        env = librosa.onset.onset_strength(y=y, sr=SR, hop_length=HOP)
        frames = librosa.onset.onset_detect(onset_envelope=env, sr=SR, hop_length=HOP, delta=0.07, units="frames")
        floor = np.percentile(rms, 95) * 0.08
        frames = [f for f in frames if rms[f:f + 8].max(initial=0) >= floor]
        out["stems"][key] = {"rms": rms, "onsets": librosa.frames_to_time(frames, sr=SR, hop_length=HOP),
                             "strength": env[frames] / (np.percentile(env[frames], 95) if frames else 1)}
    env = librosa.onset.onset_strength(y=mix, sr=SR, hop_length=HOP)
    tempo, beats = librosa.beat.beat_track(onset_envelope=env, sr=SR, hop_length=HOP, units="time")
    out["tempo"], out["beats"] = float(np.atleast_1d(tempo)[0]), beats
    out["sections"] = sections(out)
    return out


def level(rms, ref):
    return np.clip(rms / ref, 0, 1.2)


def sections(a):
    """악기별 음량 + 음색 변화로 곡을 구간으로 나누고, 구간마다 성격을 붙인다."""
    sec = 0.5                                   # 0.5초 단위로 본다
    step = int(sec * SR / HOP)
    n = int(a["duration"] / sec)
    feats = []
    for key, *_ in STEMS:
        rms = a["stems"][key]["rms"]
        ref = np.percentile(rms, 95) + 1e-9
        feats.append([level(rms[i * step:(i + 1) * step], ref).mean() if i * step < len(rms) else 0
                      for i in range(n)])
    feats = np.array(feats)                     # (4, n)
    chroma = librosa.feature.chroma_cqt(y=a["mix"], sr=SR, hop_length=HOP * step)[:, :n]
    stacked = np.vstack([feats * 3, chroma[:, :feats.shape[1]]])
    k = max(4, int(a["duration"] / 16))
    bounds = librosa.segment.agglomerative(stacked, k)
    bounds = sorted(set([0, *bounds.tolist(), n]))
    # 너무 짧은 구간(6초 미만)은 앞 구간에 합친다
    merged = [bounds[0]]
    for b in bounds[1:]:
        if (b - merged[-1]) * sec < 6 and b != n:
            continue
        merged.append(b)
    if len(merged) > 2 and (merged[-1] - merged[-2]) * sec < 6:
        merged.pop(-2)
    total = feats.sum(0)
    loud_ref = np.percentile(total, 95) + 1e-9
    result, prev = [], None
    for s, e in zip(merged, merged[1:]):
        lv = feats[:, s:e].mean(1)
        energy = float(total[s:e].mean() / loud_ref)
        half = (e - s) // 2
        rise = float(total[s + half:e].mean() - total[s:s + half].mean()) / loud_ref if half else 0
        onsets = sum(((a["stems"][k]["onsets"] >= s * sec) & (a["stems"][k]["onsets"] < e * sec)).sum()
                     for k, *_ in STEMS)
        tags = []
        if prev is not None and energy - prev > 0.25:
            tags.append("드롭/분위기 폭발")
        if prev is not None and prev - energy > 0.25:
            tags.append("갑자기 조용해짐")
        if rise > 0.2:
            tags.append("빌드업(점점 커짐)")
        if energy < 0.35:
            tags.append("조용함")
        elif energy > 0.75:
            tags.append("최고조")
        result.append({"t0": s * sec, "t1": e * sec, "energy": energy, "levels": dict(zip([k for k, *_ in STEMS], lv)),
                       "density": onsets / ((e - s) * sec), "tags": tags})
        prev = energy
    return result


def describe(a, song, chart):
    names = {k: n for k, n, _ in STEMS}
    lines = [f"# {song['title'] if song else a['name']}", "",
             f"- 길이 {a['duration']:.1f}초 · 분석 BPM {a['tempo']:.1f}" + (f" (채보 BPM {song['bpm']})" if song else ""),
             f"- 악기별 타격음 수: " + ", ".join(f"{names[k]} {len(a['stems'][k]['onsets'])}" for k, *_ in STEMS), ""]
    if chart:
        lines.insert(3, f"- 겹친 채보: {chart['difficulty'].upper()} Lv.{chart['level']} · {len(chart['notes'])}노트")
    lines += ["| 구간 | 세기 | 보컬 | 드럼 | 베이스 | 그 외 | 소리/초 | " + ("노트/초 | " if chart else "") + "성격 |",
              "|---|---|---|---|---|---|---|" + ("---|" if chart else "") + "---|"]
    bar = lambda v: "█" * int(round(min(v, 1) * 5)) or "·"
    for s in a["sections"]:
        row = f"| {s['t0']:5.1f}–{s['t1']:5.1f}초 | {bar(s['energy'])} | " + " | ".join(bar(s["levels"][k]) for k, *_ in STEMS)
        row += f" | {s['density']:.1f} | "
        if chart:
            n = sum(s["t0"] <= x["t"] < s["t1"] for x in chart["notes"])
            row += f"{n / (s['t1'] - s['t0']):.1f} | "
        lead = max(s["levels"], key=s["levels"].get)
        row += ", ".join(s["tags"] + [f"주도: {names[lead]}"]) + " |"
        lines.append(row)
    lines += ["", "세기·악기 막대는 곡 안에서의 상대값 (█████ = 그 악기가 가장 클 때)."]
    return "\n".join(lines) + "\n"


def draw_notes(ax, chart, t0, t1, lane_y):
    if not chart:
        return
    for n in chart["notes"]:
        if not t0 <= n["t"] <= t1:
            continue
        c = NOTE_COLORS.get(n["type"], "#fff")
        y = lane_y[0] + (lane_y[1] - lane_y[0]) * n.get("x", 0.5)
        if n.get("dur"):
            ax.plot([n["t"], n["t"] + n["dur"]], [y, y], color=c, lw=2.5, alpha=0.7, solid_capstyle="round")
        ax.plot(n["t"], y, "o", color=c, ms=3.5 if t1 - t0 > 30 else 7, mec="#000", mew=0.4)


def figure(a, song, chart, t0, t1, path, zoom=False):
    rows = 2 + len(STEMS) + (1 if chart else 0)
    ratios = [2.2, 0.6] + [1] * len(STEMS) + ([1.4] if chart else [])
    width = 22 if not zoom else 16
    fig, axes = plt.subplots(rows, 1, figsize=(width, 1.25 * sum(ratios) + 1), sharex=True,
                             gridspec_kw={"height_ratios": ratios, "hspace": 0.08})
    fig.patch.set_facecolor("#141019")
    for ax in axes:
        ax.set_facecolor("#1d1726")
        ax.tick_params(colors="#bbb", labelsize=9)
        for s in ax.spines.values():
            s.set_color("#333")
    i0, i1 = int(t0 * SR), int(t1 * SR)
    # 1) 스펙트로그램
    S = librosa.amplitude_to_db(np.abs(librosa.stft(a["mix"][i0:i1], n_fft=2048, hop_length=HOP)), ref=np.max)
    librosa.display.specshow(S, sr=SR, hop_length=HOP, x_axis="time", y_axis="log", ax=axes[0],
                             cmap="magma", x_coords=np.linspace(t0, t1, S.shape[1]))
    axes[0].set_ylabel("음역", color="#ddd")
    axes[0].set_title(f"{song['title'] if song else a['name']}"
                      + (f"  ·  {chart['difficulty'].upper()} {len(chart['notes'])}노트" if chart else "")
                      + f"  ·  {t0:.1f}–{t1:.1f}초", color="#fff", fontsize=14, loc="left")
    # 2) 구간 띠
    ax = axes[1]
    for s in a["sections"]:
        if s["t1"] < t0 or s["t0"] > t1:
            continue
        ax.axvspan(s["t0"], s["t1"], color=plt.cm.plasma(s["energy"] * 0.9), alpha=0.85)
        # 좁은 구간은 시작 초만, 넓으면 성격까지
        room = (min(s["t1"], t1) - max(s["t0"], t0)) / (t1 - t0)
        label = f"{s['t0']:.0f}s" + (" " + " · ".join(s["tags"][:2]) if room > 0.07 else "")
        ax.text(max(s["t0"], t0) + (t1 - t0) * 0.003, 0.5, label,
                va="center", fontsize=8, color="#000", clip_on=True)
    ax.set_yticks([]); ax.set_ylabel("구간", color="#ddd", rotation=0, ha="right", va="center")
    # 3) 악기별
    for ax, (key, name, color) in zip(axes[2:], STEMS):
        st = a["stems"][key]
        rms = st["rms"]
        ref = np.percentile(rms, 95) + 1e-9
        tt = librosa.frames_to_time(np.arange(len(rms)), sr=SR, hop_length=HOP)
        m = (tt >= t0) & (tt <= t1)
        ax.fill_between(tt[m], 0, level(rms[m], ref), color=color, alpha=0.55, lw=0)
        on = (st["onsets"] >= t0) & (st["onsets"] <= t1)
        ax.vlines(st["onsets"][on], 0, np.clip(st["strength"][on], 0.15, 1.1), color=color, lw=1.2 if zoom else 0.5)
        ax.set_ylim(0, 1.25); ax.set_yticks([])
        ax.set_ylabel(name, color=color, rotation=0, ha="right", va="center", fontsize=11)
    # 4) 채보
    if chart:
        ax = axes[-1]
        draw_notes(ax, chart, t0, t1, (0.05, 0.95))
        for ch in chart.get("speeds", []):
            if t0 <= ch["t"] <= t1:
                ax.axvline(ch["t"], color="#ff5ea8", ls="--", lw=1)
                ax.text(ch["t"], 1.0, f" ×{ch['speed']}", color="#ff5ea8", fontsize=8, va="top")
        ax.set_ylim(0, 1.05); ax.set_yticks([])
        ax.set_ylabel("채보\n(높이=x)", color="#fff", rotation=0, ha="right", va="center")
    # 박자선 (확대 보기)
    if zoom:
        for b in a["beats"][(a["beats"] >= t0) & (a["beats"] <= t1)]:
            for ax in axes[1:]:
                ax.axvline(b, color="#ffffff", alpha=0.18, lw=0.8)
        axes[-1].xaxis.set_major_locator(matplotlib.ticker.MultipleLocator(0.5))
        axes[-1].xaxis.set_major_formatter(matplotlib.ticker.FormatStrFormatter("%.1f"))
    else:
        axes[-1].xaxis.set_major_locator(matplotlib.ticker.MultipleLocator(10))
        axes[-1].xaxis.set_major_formatter(matplotlib.ticker.FormatStrFormatter("%d"))
    axes[-1].set_xlim(t0, t1)
    axes[-1].set_xlabel("초", color="#ddd")
    fig.savefig(path, dpi=90 if not zoom else 110, bbox_inches="tight", facecolor=fig.get_facecolor())
    plt.close(fig)


def main():
    import librosa.display  # noqa: F401  (specshow)
    ap = argparse.ArgumentParser()
    ap.add_argument("song", help="앱 곡 id 또는 오디오 파일")
    ap.add_argument("-d", "--difficulty", help="겹쳐 그릴 채보 난이도")
    ap.add_argument("--at", type=float, help="확대할 시각(초)")
    ap.add_argument("--span", type=float, default=8, help="확대 폭(초)")
    args = ap.parse_args()

    if args.song == "all":
        # 앱의 모든 곡 × 모든 난이도. 곡마다 분석은 한 번만.
        for song in json.loads(SONGS.read_text()):
            audio = ROOT / "ios" / "PulseBloom" / "Resources" / f"{song['id']}.mp3"
            a = analyse(audio)
            a["name"] = audio.stem
            for chart in song["charts"]:
                render(a, song, chart, args)
        return
    song, audio = find_song(args.song)
    a = analyse(audio)
    a["name"] = audio.stem
    if args.difficulty == "all":
        if not song:
            raise SystemExit("채보를 겹치려면 앱 곡 id를 주세요")
        for chart in song["charts"]:
            render(a, song, chart, args)
        return
    chart = None
    if args.difficulty:
        if not song:
            raise SystemExit("채보를 겹치려면 앱 곡 id를 주세요")
        chart = next((c for c in song["charts"] if c["difficulty"] == args.difficulty), None)
        if not chart:
            raise SystemExit(f"{args.song}에 {args.difficulty} 채보가 없습니다")
    render(a, song, chart, args)


def render(a, song, chart, args):
    OUT.mkdir(parents=True, exist_ok=True)
    stem = (song["id"] if song else a["name"]) + (f"_{chart['difficulty']}" if chart else "")
    if args.at is not None:
        t0, t1 = max(0, args.at - args.span / 2), min(a["duration"], args.at + args.span / 2)
        path = OUT / f"{stem}_{args.at:g}s.png"
        figure(a, song, chart, t0, t1, path, zoom=True)
        print(f"→ {path}")
        return
    path = OUT / f"{stem}.png"
    figure(a, song, chart, 0, a["duration"], path)
    md = OUT / f"{stem}.md"
    md.write_text(describe(a, song, chart), encoding="utf-8")
    print(f"→ {path}\n→ {md}")

if __name__ == "__main__":
    main()
