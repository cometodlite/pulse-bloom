#!/usr/bin/env python3
"""웹 버전의 곡(assets/songs.js, *_audio.js)을 iOS 앱 리소스로 변환한다.

source/ios-charts/<곡id>_<난이도>.json 은 iOS 전용 채보로, 해당 곡에 난이도를 하나 더 붙인다.
(스테어 탭·스와이프·인피니트 플라워는 웹 버전에 없어서 여기에만 둘 수 있다.)

채보나 음원을 고친 뒤 저장소 루트에서 실행: python3 scripts/export-ios.py
"""
import base64
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "ios" / "PulseBloom" / "Resources"
# assets/app-state.js 의 PREVIEW_STARTS
PREVIEW_STARTS = {"miss-master": 46, "want-you": 125, "cut-your-string": 53, "dear-to-my-love": 65.4, "why-we-still-live": 20.5, "0click": 116}
KINDS = {"tap", "hold", "stair", "swipe", "flower"}
EXTRA = ROOT / "source" / "ios-charts"


def convert(song, difficulty, chart):
    # 웹의 drag(누르고만 있으면 처리되는 노트)는 iOS의 스테어 탭과 같다.
    chart = {**chart, "objects": [{**n, "type": "stair"} if n["type"] == "drag" else n
                                  for n in chart["objects"]]}
    unknown = {n["type"] for n in chart["objects"]} - KINDS
    if unknown or chart.get("events"):
        raise SystemExit(f"{song['id']}/{difficulty}: iOS 앱이 아직 지원하지 않는 항목 {unknown or 'events'}")
    shift = chart.get("offset", 0) / 1000
    notes = []
    for n in sorted(chart["objects"], key=lambda n: n["t"]):
        note = {"t": round(n["t"] + shift, 4), "type": n["type"], "dur": n.get("dur", 0), "x": n["x"]}
        note.update({k: n[k] for k in ("hint", "dir", "count") if n.get(k)})
        if n["type"] == "swipe" and note.get("dir") not in ("left", "right"):
            raise SystemExit(f"{song['id']}/{difficulty} {n['t']}초: swipe에는 dir(left/right)이 필요합니다")
        if n["type"] == "flower" and not (note.get("count") and note["dur"] > 0):
            raise SystemExit(f"{song['id']}/{difficulty} {n['t']}초: flower에는 count와 dur이 필요합니다")
        notes.append(note)
    lines = sorted(chart.get("lines", []), key=lambda c: c["t"])
    if any(c["count"] not in (1, 2, 3, 4) for c in lines):
        raise SystemExit(f"{song['id']}/{difficulty}: 선 개수(lines.count)는 1~4입니다")
    speeds = sorted(chart.get("speeds", []), key=lambda c: c["t"])
    if any(not 0 <= c["speed"] <= 4 for c in speeds):
        raise SystemExit(f"{song['id']}/{difficulty}: 변속(speeds.speed)은 0~4배입니다")
    return {
        **({"speeds": [{"t": round(c["t"] + shift, 4), "speed": c["speed"]} for c in speeds]} if speeds else {}),
        **({"lines": [{"t": round(c["t"] + shift, 4), "count": c["count"]} for c in lines]} if lines else {}),
        "difficulty": difficulty,
        "level": chart["level"],
        "approach": chart.get("approach") or song.get("approach") or 1.2,
        "notes": notes,
        "captions": chart.get("captions", []),
    }


def main():
    text = (ROOT / "assets" / "songs.js").read_text(encoding="utf-8")
    songs = json.loads(text.split("=", 1)[1].strip().rstrip(";"))
    OUT.mkdir(parents=True, exist_ok=True)
    result = []
    for song in songs:
        song_id = song["id"]
        script = ROOT / "assets" / (song_id.replace("-", "") + "_audio.js")
        encoded = re.search(r"\['%s'\]\s*=\s*['\"]([^'\"]+)" % re.escape(song_id),
                            script.read_text()).group(1)
        (OUT / f"{song_id}.mp3").write_bytes(base64.b64decode(encoded))

        charts = []
        for difficulty in song["ladder"]:
            chart = song["charts"].get(difficulty)
            if chart:
                charts.append(convert(song, difficulty, chart))
        for path in sorted(EXTRA.glob(f"{song_id}_*.json")):
            difficulty = path.stem[len(song_id) + 1:]
            charts.append(convert(song, difficulty, json.loads(path.read_text(encoding="utf-8"))))
        result.append({
            "id": song_id, "title": song["title"], "subtitle": song.get("subtitle", ""),
            "bpm": song["bpm"], "offset": song["offset"], "duration": song["duration"],
            "preview": PREVIEW_STARTS.get(song_id, 0), "charts": charts,
        })
        print(song_id, [(c["difficulty"], len(c["notes"])) for c in charts])
    (OUT / "songs.json").write_text(json.dumps(result, ensure_ascii=False, separators=(",", ":")),
                                    encoding="utf-8")


if __name__ == "__main__":
    main()
