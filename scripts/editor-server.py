#!/usr/bin/env python3
"""채보 에디터용 로컬 서버. 저장소를 그대로 서빙하고, 에디터의 '저장' 버튼을 받아 파일에 쓴다.

    python3 scripts/editor-server.py        →  http://localhost:5501/editor.html

채보 원본은 ios/PulseBloom/Resources/songs.json 이다. 저장하면 그 파일의 해당 난이도를 바꾸고
(덮어쓰기 전 원본은 source/backups/ 에 시각을 붙여 남긴다), ios-to-web.py 로 웹 songs.js 와
편집용 사본(source/charts)까지 맞춘다. 127.0.0.1 에만 열린다.
"""
import datetime
import http.server
import json
import pathlib
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from charts_io import ROOT, WEB_ORDER, editor_chart, ios_chart, put_chart, read_ios, write_ios  # noqa: E402

BACKUP = ROOT / "source" / "backups"
DIFFS = set(WEB_ORDER) | {"practice", "special", "rorre"}
KINDS = {"tap", "hold", "drag", "stair", "swipe", "flower"}
# 스와이프 사쿠라는 END 이상, 인피니트 플라워는 SPECIAL에만 (practice 는 튜토리얼이라 둘 다 가르친다)
ALLOWED = {"swipe": {"end", "torment", "special", "rorre", "practice"}, "flower": {"special", "practice"}}
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 5501


def check(chart, difficulty):
    if difficulty not in DIFFS:
        raise ValueError(f"알 수 없는 난이도: {difficulty}")
    if not isinstance(chart.get("objects"), list):
        raise ValueError("objects 가 없습니다")
    if not isinstance(chart.get("level"), int):
        raise ValueError("level(정수)이 필요합니다")
    for n in chart["objects"]:
        if n.get("type") not in KINDS or not isinstance(n.get("t"), (int, float)):
            raise ValueError(f"알 수 없는 노트: {n}")
        if n["type"] in ALLOWED and difficulty not in ALLOWED[n["type"]]:
            raise ValueError(f"{n['type']} 노트는 {', '.join(sorted(ALLOWED[n['type']]))} 난이도에만 둘 수 있습니다")


def backup(name, text):
    BACKUP.mkdir(parents=True, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    (BACKUP / f"{name}_{stamp}.json").write_text(text, encoding="utf-8")


def save(song_id, difficulty, chart):
    check(chart, difficulty)
    songs = read_ios()
    old = put_chart(songs, song_id, ios_chart(difficulty, chart))
    if old is not None:
        backup(f"{song_id}_{difficulty}", json.dumps(old, ensure_ascii=False, indent=1))
    write_ios(songs)
    r = subprocess.run([sys.executable, "scripts/ios-to-web.py"], cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0:
        raise ValueError(f"ios-to-web.py 실패: {(r.stderr or r.stdout).strip()[-400:]}")
    return {"ok": True, "where": "ios/PulseBloom/Resources/songs.json · assets/songs.js",
            "chart": editor_chart(next(c for s in songs if s["id"] == song_id
                                               for c in s["charts"] if c["difficulty"] == difficulty)), "log": r.stdout.strip().splitlines()[-1:]}


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=str(ROOT), **k)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def reply(self, code, body):
        data = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/api/ios-charts":   # 모든 채보 (원본 songs.json, 에디터 형식)
            return self.reply(200, {s["id"]: {c["difficulty"]: editor_chart(c) for c in s["charts"]}
                                    for s in read_ios()})
        return super().do_GET()

    def do_POST(self):
        if self.path != "/api/save":
            return self.reply(404, {"error": "없는 주소"})
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            self.reply(200, save(body["song"], body["difficulty"], body["chart"]))
        except Exception as e:  # 에디터 화면에 그대로 보여준다
            self.reply(400, {"error": str(e)})

    def log_message(self, fmt, *args):
        if "/api/" in (args[0] if args else ""):
            super().log_message(fmt, *args)


if __name__ == "__main__":
    print(f"채보 에디터: http://localhost:{PORT}/editor.html")
    http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
