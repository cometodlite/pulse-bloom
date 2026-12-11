#!/usr/bin/env python3
"""채보 에디터용 로컬 서버. 저장소를 그대로 서빙하고, 에디터의 '저장' 버튼을 받아 파일에 쓴다.

    python3 scripts/editor-server.py        →  http://localhost:5501/editor.html

- 웹 난이도(normal/chaotic/end/torment): assets/songs.js 에 쓴다.
- iOS 전용 난이도(practice/special): source/ios-charts/<곡>_<난이도>.json 에 쓴다.
덮어쓰기 전 원본은 source/backups/ 에 시각을 붙여 남기고, 저장 뒤에는
sync-charts.py --export 와 export-ios.py 를 돌려 편집용 사본과 iOS 리소스까지 맞춘다.
127.0.0.1 에만 열린다.
"""
import datetime
import http.server
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SONGS = ROOT / "assets" / "songs.js"
IOS = ROOT / "source" / "ios-charts"
BACKUP = ROOT / "source" / "backups"
PRE = "window.SONGS="
WEB = ["normal", "chaotic", "end", "torment"]
IOS_ONLY = {"practice", "special"}
KINDS = {"tap", "hold", "drag", "stair", "swipe", "flower"}
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 5501


def read_songs():
    return json.loads(SONGS.read_text(encoding="utf-8").removeprefix(PRE).rstrip().removesuffix(";"))


def check(chart, difficulty):
    if not isinstance(chart.get("objects"), list):
        raise ValueError("objects 가 없습니다")
    if not isinstance(chart.get("level"), int):
        raise ValueError("level(정수)이 필요합니다")
    for n in chart["objects"]:
        if n.get("type") not in KINDS or not isinstance(n.get("t"), (int, float)):
            raise ValueError(f"알 수 없는 노트: {n}")
        if n["type"] in ("swipe", "flower") and difficulty not in IOS_ONLY:
            raise ValueError("스와이프·플라워는 special(·practice 튜토리얼) 난이도에만 둘 수 있습니다")
        if difficulty not in IOS_ONLY and n["type"] == "stair":
            n["type"] = "drag"          # 웹은 같은 노트를 drag 라고 부른다
        if difficulty in IOS_ONLY and n["type"] == "drag":
            n["type"] = "stair"


def backup(name, text):
    BACKUP.mkdir(parents=True, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    (BACKUP / f"{name}_{stamp}.json").write_text(text, encoding="utf-8")


def save(song_id, difficulty, chart):
    check(chart, difficulty)
    if difficulty in IOS_ONLY:
        path = IOS / f"{song_id}_{difficulty}.json"
        if path.exists():
            backup(f"{song_id}_{difficulty}", path.read_text(encoding="utf-8"))
        IOS.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(chart, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
        where = str(path.relative_to(ROOT))
    elif difficulty in WEB:
        songs = read_songs()
        song = next((s for s in songs if s["id"] == song_id), None)
        if song is None:
            raise ValueError(f"곡 없음: {song_id}")
        if difficulty in song["charts"]:
            backup(f"{song_id}_{difficulty}", json.dumps(song["charts"][difficulty], ensure_ascii=False, indent=1))
        song["charts"][difficulty] = chart
        if difficulty not in song["ladder"]:
            song["ladder"] = [d for d in WEB if d in song["ladder"] or d == difficulty]
        SONGS.write_text(PRE + json.dumps(songs, ensure_ascii=False, separators=(",", ":")) + ";", encoding="utf-8")
        where = "assets/songs.js"
    else:
        raise ValueError(f"알 수 없는 난이도: {difficulty}")
    log = []
    for cmd in (["scripts/sync-charts.py", "--export"], ["scripts/export-ios.py"]):
        r = subprocess.run([sys.executable, *cmd], cwd=ROOT, capture_output=True, text=True)
        log.append((r.stdout + r.stderr).strip().splitlines()[-1:] or [""])
        if r.returncode != 0:
            raise ValueError(f"{cmd[0]} 실패: {(r.stderr or r.stdout).strip()[-400:]}")
    return {"ok": True, "where": where, "log": [l[0] for l in log]}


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
        if self.path == "/api/ios-charts":
            out = {}
            for p in sorted(IOS.glob("*.json")):
                song_id, _, diff = p.stem.rpartition("_")
                out.setdefault(song_id, {})[diff] = json.loads(p.read_text(encoding="utf-8"))
            return self.reply(200, out)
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
