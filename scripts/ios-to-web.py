#!/usr/bin/env python3
"""iOS 채보(원본: ios/PulseBloom/Resources/songs.json)를 웹 assets/songs.js 에 맞춘다.

    python3 scripts/ios-to-web.py            # songs.js 갱신 + sync-charts.py --export
    python3 scripts/ios-to-web.py --check    # 바뀔 내용만 보여주고 쓰지 않음

웹이 다룰 수 있는 난이도(easy/normal/hard/chaotic/end/torment, 플라워 없음)만 옮긴다.
BPM·첫 박·길이도 iOS 값으로 맞춘다. 제목·오디오 경로·ladder 순서 등은 songs.js 것을 둔다.
"""
import subprocess
import sys

from charts_io import ROOT, WEB_ORDER, read_ios, read_web, web_chart, web_playable, write_web


def main():
    check = "--check" in sys.argv
    web = read_web()
    by_id = {s["id"]: s for s in web}
    changed = 0
    for song in read_ios():
        target = by_id.get(song["id"])
        if target is None:
            print(f"{song['id']}: 웹 songs.js 에 없는 곡이라 건너뜀")
            continue
        for key in ("bpm", "offset", "duration"):
            if target.get(key) != song[key]:
                print(f"{song['id']}: {key} {target.get(key)} → {song[key]}")
                target[key] = song[key]
        for chart in song["charts"]:
            d = chart["difficulty"]
            if not web_playable(d, chart):
                continue
            new = web_chart(chart)
            if target["charts"].get(d) != new:
                old = len(target["charts"].get(d, {}).get("objects", []))
                print(f"{song['id']}/{d}: {old} → {len(new['objects'])}개")
                target["charts"][d] = new
                changed += 1
        # 화면은 charts 키 순서대로 난이도를 늘어놓는다: 쉬운 것부터
        rank = lambda d: WEB_ORDER.index(d) if d in WEB_ORDER else len(WEB_ORDER)
        target["charts"] = dict(sorted(target["charts"].items(), key=lambda kv: rank(kv[0])))
        ladder = target.get("ladder", [])
        target["ladder"] = ([d for d in WEB_ORDER if d in ladder or d in target["charts"]]
                            + [d for d in ladder if d not in WEB_ORDER])
    if check:
        print(f"바뀔 채보 {changed}개 (--check 라서 쓰지 않음)")
        return
    write_web(web)
    r = subprocess.run([sys.executable, "scripts/sync-charts.py", "--export"], cwd=ROOT)
    print(f"songs.js 갱신: 채보 {changed}개")
    sys.exit(r.returncode)


if __name__ == "__main__":
    main()
