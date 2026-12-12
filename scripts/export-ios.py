#!/usr/bin/env python3
"""웹 곡(assets/songs.js, *_audio.js)의 음원·곡 정보를 iOS 앱 리소스로 내보낸다.

채보의 원본은 ios/PulseBloom/Resources/songs.json 이다. 이 스크립트는 거기 이미 있는 곡 정보와
채보를 절대 덮어쓰지 않고, 없는 것만 채운다:
  - 새 곡: songs.js 의 채보와 source/ios-charts/<곡id>_<난이도>.json 으로 처음 만든다.
  - 기존 곡에 없는 난이도: songs.js 나 source/ios-charts 에 있으면 추가한다.
웹 쪽을 iOS 채보에 맞추려면 scripts/ios-to-web.py 를 쓴다.

음원을 바꾸거나 새 곡을 넣은 뒤 저장소 루트에서 실행: python3 scripts/export-ios.py
"""
import base64
import json
import re

from charts_io import IOS_SONGS, ROOT, ios_chart, read_web, write_ios

OUT = IOS_SONGS.parent
# assets/app-state.js 의 PREVIEW_STARTS
PREVIEW_STARTS = {"miss-master": 46, "dear-to-my-love": 65.4, "why-we-still-live": 20.5, "blue-shiny": 75.89, "lunatic-dive": 142.14, "unfold-the-mind-leaf": 128.03}
# 웹에만 있는 곡. iOS에서는 2026-12-13에 뺐으니 다시 넣지 않는다.
WEB_ONLY = {"want-you", "cut-your-string", "0click", "wannacry", "0day"}
KINDS = {"tap", "hold", "stair", "swipe", "flower"}
EXTRA = ROOT / "source" / "ios-charts"


def convert(song, difficulty, chart):
    try:
        out = ios_chart(difficulty, chart, song.get("approach") or 1.2)
    except ValueError as e:
        raise SystemExit(f"{song['id']}/{e}")
    unknown = {n["type"] for n in out["notes"]} - KINDS
    if unknown or chart.get("events"):
        raise SystemExit(f"{song['id']}/{difficulty}: iOS 앱이 아직 지원하지 않는 항목 {unknown or 'events'}")
    return out


def main():
    current = {s["id"]: s for s in json.loads(IOS_SONGS.read_text(encoding="utf-8"))} if IOS_SONGS.exists() else {}
    OUT.mkdir(parents=True, exist_ok=True)
    result = []
    for song in read_web():
        song_id = song["id"]
        if song_id in WEB_ONLY:
            continue
        script = ROOT / "assets" / (song_id.replace("-", "") + "_audio.js")
        encoded = re.search(r"\['%s'\]\s*=\s*['\"]([^'\"]+)" % re.escape(song_id),
                            script.read_text()).group(1)
        (OUT / f"{song_id}.mp3").write_bytes(base64.b64decode(encoded))

        charts = list(current.get(song_id, {}).get("charts", []))
        have = {c["difficulty"] for c in charts}
        added = []
        for difficulty in song["ladder"]:
            chart = song["charts"].get(difficulty)
            if chart and difficulty not in have:
                charts.append(convert(song, difficulty, chart)); have.add(difficulty); added.append(difficulty)
        for path in sorted(EXTRA.glob(f"{song_id}_*.json")):
            difficulty = path.stem[len(song_id) + 1:]
            if difficulty not in have:
                charts.append(convert(song, difficulty, json.loads(path.read_text(encoding="utf-8"))))
                have.add(difficulty); added.append(difficulty)
        # 이미 있는 곡은 곡 정보(BPM·첫 박 등)도 songs.json 것을 그대로 쓴다.
        result.append({**(current.get(song_id) or {
            "id": song_id, "title": song["title"], "subtitle": song.get("subtitle", ""),
            "bpm": song["bpm"], "offset": song["offset"], "duration": song["duration"],
            "preview": PREVIEW_STARTS.get(song_id, 0)}), "charts": charts})
        print(song_id, [(c["difficulty"], len(c["notes"])) for c in charts], f"새로 추가: {added}" if added else "")
    # songs.js 에 없는 곡도 iOS 쪽에 있으면 남긴다.
    result += [s for sid, s in current.items() if sid not in {r["id"] for r in result}]
    write_ios(result)


if __name__ == "__main__":
    main()
