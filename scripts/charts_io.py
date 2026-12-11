"""채보 파일 읽기·쓰기 공용 코드.

채보의 원본은 iOS 리소스 ios/PulseBloom/Resources/songs.json 이다.
assets/songs.js(웹)는 여기서 만들어지는 사본이라 직접 고치지 않는다 (scripts/ios-to-web.py).
"""
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
IOS_SONGS = ROOT / "ios" / "PulseBloom" / "Resources" / "songs.json"
WEB_SONGS = ROOT / "assets" / "songs.js"
WEB_PRE = "window.SONGS="

# 웹에서도 고를 수 있는 난이도 (순서대로). 나머지(practice/special/rorre…)는 iOS 전용.
WEB_ORDER = ["easy", "normal", "hard", "chaotic", "end", "torment"]
NOTE_KEYS = ("hint", "dir", "count")


def dump(obj):
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":"))


def read_ios():
    return json.loads(IOS_SONGS.read_text(encoding="utf-8"))


def write_ios(songs):
    IOS_SONGS.write_text(dump(songs), encoding="utf-8")


def read_web():
    text = WEB_SONGS.read_text(encoding="utf-8")
    return json.loads(text.removeprefix(WEB_PRE).rstrip().removesuffix(";"))


def write_web(songs):
    WEB_SONGS.write_text(WEB_PRE + dump(songs) + ";", encoding="utf-8")


def ios_chart(difficulty, chart, default_approach=1.2):
    """웹·에디터 형식(objects) → iOS 형식(notes). 모르는 키(예: RORRE의 audio)는 그대로 둔다."""
    shift = chart.get("offset", 0) / 1000
    notes = []
    for n in sorted(chart["objects"], key=lambda n: n["t"]):
        kind = "stair" if n["type"] == "drag" else n["type"]
        note = {"t": round(n["t"] + shift, 4), "type": kind, "dur": n.get("dur", 0), "x": n["x"]}
        note.update({k: n[k] for k in NOTE_KEYS if n.get(k)})
        if kind == "swipe" and note.get("dir") not in ("left", "right"):
            raise ValueError(f"{difficulty} {n['t']}초: swipe에는 dir(left/right)이 필요합니다")
        if kind == "flower" and not (note.get("count") and note["dur"] > 0):
            raise ValueError(f"{difficulty} {n['t']}초: flower에는 count와 dur이 필요합니다")
        notes.append(note)
    timed = lambda key: [{**c, "t": round(c["t"] + shift, 4)} for c in sorted(chart.get(key, []), key=lambda c: c["t"])]
    out = {k: v for k, v in chart.items() if k not in ("objects", "offset", "y")}
    out.update({"difficulty": difficulty, "level": chart["level"],
                "approach": chart.get("approach") or default_approach,
                "notes": notes, "captions": chart.get("captions", [])})
    for key in ("lines", "speeds"):
        out.pop(key, None)
        if chart.get(key):
            out[key] = timed(key)
    if any(c["count"] not in (1, 2, 3, 4) for c in out.get("lines", [])):
        raise ValueError(f"{difficulty}: 선 개수(lines.count)는 1~4입니다")
    if any(not 0 <= c["speed"] <= 4 for c in out.get("speeds", [])):
        raise ValueError(f"{difficulty}: 변속(speeds.speed)은 0~4배입니다")
    return out


def put_chart(songs, song_id, new):
    """songs.json 목록에 채보 하나를 넣는다. 같은 난이도가 있으면 키 순서를 지킨 채 바꾸고
    (바뀐 내용만 diff에 나오게), 없으면 난이도 순서에 맞는 자리에 끼운다. 바뀌기 전 채보를 돌려준다."""
    song = next((s for s in songs if s["id"] == song_id), None)
    if song is None:
        raise ValueError(f"곡 없음: {song_id}")
    charts, d = song["charts"], new["difficulty"]
    i = next((k for k, c in enumerate(charts) if c["difficulty"] == d), None)
    if i is not None:
        old, charts[i] = charts[i], {**{k: new[k] for k in charts[i] if k in new}, **new}
        return old
    order = WEB_ORDER + ["practice", "special", "rorre"]
    rank = lambda x: order.index(x) if x in order else len(order)
    charts.insert(sum(1 for c in charts if rank(c["difficulty"]) <= rank(d)), new)
    return None


def editor_chart(chart):
    """iOS 형식 → 에디터·웹 형식(objects). 스테어는 웹 이름인 drag로 바꾸지 않는다(에디터가 처리)."""
    out = {k: v for k, v in chart.items() if k not in ("notes", "difficulty")}
    out["objects"] = [dict(n) for n in chart["notes"]]
    if not out.get("captions"):
        out.pop("captions", None)
    return out


def web_chart(chart):
    """iOS 형식 → 웹 songs.js 형식. 웹은 스테어를 drag라고 부르고, 스와이프는 탭으로 친다."""
    out = editor_chart(chart)
    out["objects"] = [{**n, "type": "drag" if n["type"] == "stair" else n["type"]} for n in out["objects"]]
    for n in out["objects"]:
        if not n.get("dur"):
            n.pop("dur", None)
    return out


def web_playable(difficulty, chart):
    """웹 버전에 넣을 수 있는 채보인가 (플라워·음원 변조는 웹이 못 다룬다)."""
    return (difficulty in WEB_ORDER and "audio" not in chart
            and not any(n["type"] == "flower" for n in chart["notes"]))
