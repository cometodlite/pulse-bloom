// ══════════════════════════════════════════════════════
//  AQUARELLE — 곡 채보 편집 (Mode E)
//  기존 곡의 난이도를 열어 노트·선 개수·변속을 고치고 바로 저장한다.
//  저장은 scripts/editor-server.py 로 연 경우에만 파일에 쓰고, 아니면 JSON을 내려받는다.
// ══════════════════════════════════════════════════════
(() => {
"use strict";
const $ = id => document.getElementById(id);
// 채보 원본은 iOS songs.json. 웹 songs.js는 저장할 때 서버가 다시 만든다 (scripts/ios-to-web.py).
const WEB_DIFFS = ['easy', 'normal', 'hard', 'chaotic', 'end', 'torment'];
const IOS_DIFFS = ['practice', 'special', 'rorre'];
const EASY = new Set(['practice', 'easy', 'normal']);
const DIFF_LEVEL = { practice: 2, easy: 2, normal: 2, hard: 4, chaotic: 6, end: 8, torment: 11, special: 9, rorre: 12 };
const KIND = {
    tap:    { name: '탭',     color: '#5ee0ff' },
    hold:   { name: '홀드',   color: '#b07cff' },
    stair:  { name: '스테어', color: '#ffd166' },
    swipe:  { name: '스와이프', color: '#ff8fd0' },
    flower: { name: '플라워', color: '#ff9a5e' },
};
// 스와이프 사쿠라는 END 이상, 인피니트 플라워는 SPECIAL에만. practice = 튜토리얼이라 둘 다 가르친다.
const ALLOWED = { swipe: new Set(['end', 'torment', 'special', 'rorre', 'practice']), flower: new Set(['special', 'practice']) };
const allows = (k, d) => !ALLOWED[k] || ALLOWED[k].has(d);
const RULE_TEXT = { swipe: '스와이프는 END·TORMENT·SPECIAL·RORRE(·튜토리얼)에만', flower: '플라워는 SPECIAL(·튜토리얼)에만' };
const RULER = 24, MAIN = 300, STRIP = 26, H = RULER + MAIN + STRIP * 2 + 4;
const PAD = 16;   // 노트 영역 위아래 여백

// ── 상태 ──
const S = {
    song: null, diff: null, meta: {}, offset: 0,   // offset = 채보 offset(초). 화면 시각 = 원래 t + offset
    notes: [], lines: [], speeds: [],
    sel: new Set(), selMarker: null,               // selMarker = {list:'lines'|'speeds', item}
    tool: 'tap', div: 4, snapOn: true,
    view: 0, pps: 160,
    dirty: false, undo: [], redo: [],
    iosCharts: {}, server: false,
    clip: [],
};
let ctx = null, buffer = null, src = null, env = null, ENV_RATE = 200;
let playing = false, playFrom = 0, ctxStart = 0, rate = 1, lastScheduled = -1;
let ticksOn = true, metroOn = false;

// ── 시간 · 격자 ──
const beat = () => 60 / (S.song?.bpm || 120);
const gridStep = () => beat() / S.div;
const snap = t => {
    if (!S.snapOn || !S.song) return Math.max(0, t);
    const o = S.song.offset || 0, st = gridStep();
    return Math.max(0, o + Math.round((t - o) / st) * st);
};
const r3 = v => Math.round(v * 1000) / 1000;
function pos() { return playing ? playFrom + (ctx.currentTime - ctxStart) * rate : playFrom; }

// ── 캔버스 ──
const cv = $('e-canvas'), g = cv.getContext('2d');
let W = 800, dpr = 1;
function resize() {
    const r = cv.getBoundingClientRect();
    dpr = Math.min(devicePixelRatio || 1, 2); W = r.width;
    cv.width = W * dpr; cv.height = H * dpr; cv.style.height = H + 'px';
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
}
const tx = t => (t - S.view) * S.pps;
const xt = px => px / S.pps + S.view;
const ny = x => RULER + PAD + x * (MAIN - PAD * 2);
const yn = py => Math.min(1, Math.max(0, (py - RULER - PAD) / (MAIN - PAD * 2)));
const LINES_Y = RULER + MAIN + 2, SPEEDS_Y = LINES_Y + STRIP;

function draw() {
    g.clearRect(0, 0, W, H);
    g.fillStyle = '#08060f'; g.fillRect(0, 0, W, H);
    const t0 = S.view, t1 = xt(W);
    // 파형
    if (env) {
        g.fillStyle = 'rgba(176,124,255,.16)';
        const mid = RULER + MAIN / 2;
        for (let px = 0; px < W; px++) {
            const a = Math.max(0, Math.floor(xt(px) * ENV_RATE)), b = Math.max(a + 1, Math.floor(xt(px + 1) * ENV_RATE));
            let m = 0; for (let i = a; i < b && i < env.length; i++) if (env[i] > m) m = env[i];
            const h = m * (MAIN - 20) / 2; g.fillRect(px, mid - h, 1, h * 2);
        }
    }
    // 격자
    if (S.song) {
        const o = S.song.offset || 0, b = beat(), st = gridStep();
        const showSub = st * S.pps > 7;
        const k0 = Math.floor((t0 - o) / st), k1 = Math.ceil((t1 - o) / st);
        for (let k = k0; k <= k1; k++) {
            const t = o + k * st, px = Math.round(tx(t)) + .5;
            const onBeat = Math.abs(((t - o) / b) - Math.round((t - o) / b)) < 1e-6;
            const beatNo = Math.round((t - o) / b);
            if (!onBeat && !showSub) continue;
            g.strokeStyle = onBeat ? (beatNo % 4 === 0 ? 'rgba(176,124,255,.55)' : 'rgba(255,255,255,.16)') : 'rgba(255,255,255,.05)';
            g.beginPath(); g.moveTo(px, RULER); g.lineTo(px, RULER + MAIN); g.stroke();
            if (onBeat && beatNo % 4 === 0 && b * 4 * S.pps > 40) {
                g.fillStyle = '#6f6388'; g.font = '10px sans-serif';
                g.fillText(String(Math.floor(beatNo / 4) + 1), px + 3, RULER + 11);
            }
        }
    }
    // 눈금자
    g.fillStyle = '#0d0a18'; g.fillRect(0, 0, W, RULER);
    const step = S.pps > 120 ? 1 : S.pps > 40 ? 5 : 10;
    g.fillStyle = '#8a7da6'; g.font = '10px sans-serif';
    for (let t = Math.ceil(t0 / step) * step; t < t1; t += step) {
        const px = tx(t); g.fillRect(px, RULER - 6, 1, 6);
        g.fillText(`${Math.floor(t / 60)}:${String(Math.floor(t % 60)).padStart(2, '0')}`, px + 3, 14);
    }
    // 곡 끝
    if (S.song) {
        const px = tx(S.song.duration);
        if (px < W) { g.fillStyle = 'rgba(255,94,168,.12)'; g.fillRect(px, RULER, W - px, MAIN); }
    }
    // 가운데(왼쪽/오른쪽 경계) 안내선
    g.strokeStyle = 'rgba(255,255,255,.06)'; g.setLineDash([4, 6]);
    g.beginPath(); g.moveTo(0, ny(.5)); g.lineTo(W, ny(.5)); g.stroke(); g.setLineDash([]);
    g.fillStyle = '#4a405e'; g.font = '10px sans-serif';
    g.fillText('← 왼쪽 (x=0)', 6, ny(0) - 4); g.fillText('오른쪽 (x=1) →', 6, ny(1) + 12);

    // 노트
    const groups = new Map();
    for (const n of S.notes) { const k = n.t.toFixed(3); groups.set(k, (groups.get(k) || 0) + 1); }
    const bad = new Set(issues.flatMap(i => i.notes || []));
    for (const n of S.notes) {
        const end = n.t + (n.dur || 0);
        if (end < t0 - 0.2 || n.t > t1 + 0.2) continue;
        const px = tx(n.t), py = ny(n.x), col = KIND[n.type]?.color || '#fff';
        const sel = S.sel.has(n);
        if (n.dur > 0) {   // 꼬리
            g.fillStyle = col + (n.type === 'flower' ? '55' : '66');
            g.fillRect(px, py - 5, tx(end) - px, 10);
            g.fillStyle = col; g.fillRect(tx(end) - 2, py - 7, 3, 14);
        }
        g.lineWidth = sel ? 3 : 2;
        g.strokeStyle = sel ? '#fff' : col; g.fillStyle = col;
        g.beginPath();
        if (n.type === 'stair') { g.moveTo(px, py - 8); g.lineTo(px + 8, py); g.lineTo(px, py + 8); g.lineTo(px - 8, py); g.closePath(); g.fill(); }
        else if (n.type === 'swipe') {
            const d = n.dir === 'left' ? -1 : 1;
            g.moveTo(px + 9 * d, py); g.lineTo(px - 6 * d, py - 8); g.lineTo(px - 6 * d, py + 8); g.closePath(); g.fill();
        }
        else if (n.type === 'flower') { g.arc(px, py, 8, 0, Math.PI * 2); g.fill(); g.fillStyle = '#fff'; g.font = 'bold 9px sans-serif'; g.fillText(n.count || '?', px - 4, py + 3); }
        else if (n.type === 'hold') { g.arc(px, py, 7, 0, Math.PI * 2); g.fillStyle = '#08060f'; g.fill(); g.lineWidth = 3; }
        else { g.arc(px, py, 7, 0, Math.PI * 2); g.fill(); }
        if (n.type !== 'stair' && n.type !== 'swipe') { g.beginPath(); g.arc(px, py, 7, 0, Math.PI * 2); }
        g.stroke();
        if (groups.get(n.t.toFixed(3)) >= 2) { g.strokeStyle = 'rgba(255,255,255,.7)'; g.lineWidth = 1; g.beginPath(); g.arc(px, py, 11, 0, Math.PI * 2); g.stroke(); }
        if (bad.has(n)) { g.strokeStyle = '#ff4d6d'; g.lineWidth = 2; g.beginPath(); g.arc(px, py, 14, 0, Math.PI * 2); g.stroke(); }
    }
    // 선 개수 · 변속 띠
    drawStrip('lines', LINES_Y, '선 개수', c => c.count + '줄', '#5effa0');
    drawStrip('speeds', SPEEDS_Y, '변속', c => '×' + c.speed, '#ff8fd0');
    // 상자 선택
    if (drag?.kind === 'box') {
        g.strokeStyle = '#5ee0ff'; g.fillStyle = 'rgba(94,224,255,.08)'; g.lineWidth = 1;
        const x = Math.min(drag.x0, drag.x1), y = Math.min(drag.y0, drag.y1);
        g.fillRect(x, y, Math.abs(drag.x1 - drag.x0), Math.abs(drag.y1 - drag.y0));
        g.strokeRect(x, y, Math.abs(drag.x1 - drag.x0), Math.abs(drag.y1 - drag.y0));
    }
    // 재생 위치
    const ph = tx(pos());
    g.strokeStyle = '#ff5ea8'; g.lineWidth = 2; g.beginPath(); g.moveTo(ph, 0); g.lineTo(ph, H); g.stroke();
}
function drawStrip(list, y, label, fmt, col) {
    g.fillStyle = '#0d0a18'; g.fillRect(0, y, W, STRIP - 2);
    const items = S[list];
    for (let i = 0; i < items.length; i++) {
        const c = items[i], px = tx(c.t), nx = i + 1 < items.length ? tx(items[i + 1].t) : W;
        if (nx < 0 || px > W) continue;
        const sel = S.selMarker && S.selMarker.item === c;
        g.fillStyle = col + '22'; g.fillRect(px, y, nx - px, STRIP - 2);
        g.fillStyle = sel ? '#fff' : col; g.fillRect(px - 1, y, sel ? 3 : 2, STRIP - 2);
        g.font = '11px sans-serif'; g.fillText(fmt(c), px + 5, y + 16);
    }
    g.fillStyle = '#6f6388'; g.font = '10px sans-serif'; g.fillText(label, W - 50, y + 16);
}

// ── 검사 ──
let issues = [];
// 손가락은 동시에 2개까지. RORRE만 3개 동시 노트를 예외로 허용한다.
const maxFingers = d => d === 'rorre' ? 3 : 2;
function analyse() {
    const out = [], limit = maxFingers(S.diff);
    const ns = [...S.notes].sort((a, b) => a.t - b.t);
    const groups = [];
    for (const n of ns) {
        const last = groups[groups.length - 1];
        if (last && Math.abs(last.t - n.t) < 0.03) last.notes.push(n); else groups.push({ t: n.t, notes: [n] });
    }
    const dur = S.song?.duration || 1e9;
    let lastPair = null;
    for (let i = 0; i < groups.length; i++) {
        const gr = groups[i];
        const held = ns.filter(h => h.dur > 0 && (h.type === 'hold' || h.type === 'flower') && h.t < gr.t - 0.03 && h.t + h.dur > gr.t);
        const fingers = gr.notes.length + held.reduce((s, h) => s + (h.type === 'flower' ? 2 : 1), 0);
        if (fingers > limit) out.push({ t: gr.t, level: 'err', text: `손가락 ${fingers}개 필요 (최대 ${limit})`, notes: [...gr.notes, ...held] });
        if (gr.notes.length >= 2) {
            const prev = groups[i - 1];
            // 투클릭 연사는 어려운 난이도에선 괜찮고, 쉬운 채보(PRACTICE·NORMAL)에서만 문제다.
            if (prev && prev.notes.length >= 2 && gr.t - prev.t < 1.0) { if (EASY.has(S.diff)) out.push({ t: gr.t, level: 'err', text: '투클릭 연사 — 쉬운 채보에는 넣지 않기', notes: [...prev.notes, ...gr.notes] }); }
            else if (EASY.has(S.diff) && lastPair && gr.t - lastPair.t < 1.0) out.push({ t: gr.t, level: 'warn', text: `투클릭 간격 ${(gr.t - lastPair.t).toFixed(2)}초 (1초 미만)`, notes: gr.notes });
            lastPair = gr;
        }
        const prev = groups[i - 1];
        if (prev && gr.t - prev.t < 0.06) out.push({ t: gr.t, level: 'warn', text: `거의 겹친 노트 (${Math.round((gr.t - prev.t) * 1000)}ms)`, notes: [...prev.notes, ...gr.notes] });
        if (gr.t + Math.max(...gr.notes.map(n => n.dur || 0)) > dur) out.push({ t: gr.t, level: 'err', text: '곡이 끝난 뒤의 노트', notes: gr.notes });
    }
    for (const k of Object.keys(ALLOWED)) {
        const sp = ns.filter(n => n.type === k && !allows(k, S.diff));
        if (sp.length) out.push({ t: sp[0].t, level: 'err', text: `${KIND[k].name} ${sp.length}개 — ${RULE_TEXT[k]} 둘 수 있음`, notes: sp });
    }
    for (const n of ns) {
        if (n.type === 'swipe' && !['left', 'right'].includes(n.dir)) out.push({ t: n.t, level: 'err', text: '스와이프 방향 없음', notes: [n] });
        if (n.type === 'flower' && !(n.count > 0 && n.dur > 0)) out.push({ t: n.t, level: 'err', text: '플라워 길이·횟수 없음', notes: [n] });
    }
    issues = out.sort((a, b) => a.t - b.t);
    // 표시
    const box = $('e-issues');
    box.innerHTML = issues.length ? '' : `<div class="e-ok">문제 없음 ✓ (손가락 ${limit}개 이내` + (EASY.has(S.diff) ? ' · 투클릭 연사 없음' : '') + ')</div>';
    for (const it of issues.slice(0, 200)) {
        const d = document.createElement('div'); d.className = 'e-issue ' + it.level;
        d.textContent = `${fmtT(it.t)}  ${it.text}`;
        d.onclick = () => { S.sel = new Set(it.notes); S.selMarker = null; jump(it.t); inspector(); };
        box.appendChild(d);
    }
    // 통계
    const cnt = {}; for (const n of ns) cnt[n.type] = (cnt[n.type] || 0) + 1;
    const times = groups.map(x => x.t); let peak = 0;
    for (let i = 0, j = 0; i < times.length; i++) { while (times[i] - times[j] > 2) j++; peak = Math.max(peak, (i - j + 1) / 2); }
    const span = times.length > 1 ? times[times.length - 1] - times[0] : 1;
    $('e-stats').innerHTML =
        `<b>${ns.length}</b>노트 · ` + Object.entries(cnt).map(([k, v]) => `<span style="color:${KIND[k]?.color}">${KIND[k]?.name || k} ${v}</span>`).join(' · ') +
        ` · 투클릭 ${groups.filter(x => x.notes.length >= 2).length} · 평균 ${(groups.length / span).toFixed(1)}/초 · 최고 ${peak.toFixed(1)}/초(2초 구간)`;
}
const fmtT = t => `${Math.floor(t / 60)}:${(t % 60).toFixed(2).padStart(5, '0')}`;

// ── 변경 · 실행취소 ──
const snapshot = () => JSON.stringify({ n: S.notes, l: S.lines, s: S.speeds });
function restore(js) {
    const o = JSON.parse(js); S.notes = o.n; S.lines = o.l; S.speeds = o.s;
    S.sel = new Set(); S.selMarker = null;
}
function push() { S.undo.push(snapshot()); if (S.undo.length > 200) S.undo.shift(); S.redo = []; }
function changed() {
    S.dirty = true;
    S.notes.sort((a, b) => a.t - b.t); S.lines.sort((a, b) => a.t - b.t); S.speeds.sort((a, b) => a.t - b.t);
    analyse(); inspector(); status('저장 안 됨', 'warn');
    if (S.song) try { localStorage.setItem(draftKey(), snapshot()); } catch (e) {}
}
const draftKey = () => `pb-draft:${S.song.id}:${S.diff}`;
function undo() { if (!S.undo.length) return; S.redo.push(snapshot()); restore(S.undo.pop()); changed(); }
function redo() { if (!S.redo.length) return; S.undo.push(snapshot()); restore(S.redo.pop()); changed(); }

// ── 불러오기 ──
async function init() {
    const songSel = $('e-song');
    for (const s of window.SONGS || []) songSel.add(new Option(s.title, s.id));
    try {
        const r = await fetch('/api/ios-charts'); if (r.ok) { S.iosCharts = await r.json(); S.server = true; }
    } catch (e) {}
    $('e-server').textContent = S.server ? '저장하면 파일에 바로 씁니다 (editor-server.py)'
        : '⚠ 저장 서버 없이 열림 — 저장 버튼은 JSON 내려받기로 동작합니다. python3 scripts/editor-server.py 로 열면 바로 저장돼요.';
    $('e-server').style.color = S.server ? '#5effa0' : '#ffd166';
    songSel.onchange = () => fillDiffs();
    fillDiffs();
}
function fillDiffs() {
    const song = SONGS.find(s => s.id === $('e-song').value), sel = $('e-diff');
    sel.innerHTML = '';
    const ios = S.iosCharts[song.id] || {};
    for (const d of [...WEB_DIFFS, ...IOS_DIFFS]) {
        const has = ios[d] || song.charts[d];
        const lv = has?.level;
        sel.add(new Option(`${d.toUpperCase()}${has ? ' · Lv' + lv : ' (새로 만들기)'}${IOS_DIFFS.includes(d) ? ' · iOS 전용' : ''}`, d));
    }
    sel.value = song.ladder[song.ladder.length - 1];
}
async function load() {
    if (S.dirty && !confirm('저장하지 않은 변경이 있습니다. 버리고 불러올까요?')) return;
    stop();
    const song = SONGS.find(s => s.id === $('e-song').value), diff = $('e-diff').value;
    const raw = (S.iosCharts[song.id] || {})[diff] || song.charts[diff]
        || { level: DIFF_LEVEL[diff], objects: [] };
    S.song = song; S.diff = diff;
    S.meta = Object.fromEntries(Object.entries(raw).filter(([k]) => !['objects', 'lines', 'speeds'].includes(k)));
    S.offset = (raw.offset || 0) / 1000;
    S.notes = raw.objects.map(o => ({ ...o, t: o.t + S.offset, type: o.type === 'drag' ? 'stair' : o.type, dur: o.dur || 0 }));
    S.lines = (raw.lines || []).map(c => ({ ...c, t: c.t + S.offset }));
    S.speeds = (raw.speeds || []).map(c => ({ ...c, t: c.t + S.offset }));
    S.undo = []; S.redo = []; S.sel = new Set(); S.selMarker = null; S.dirty = false;
    $('e-level').value = S.meta.level ?? DIFF_LEVEL[diff];
    $('e-approach').value = S.meta.approach ?? '';
    $('e-approach').placeholder = String(song.approach ?? 1.2);
    $('e-bpm').textContent = `BPM ${song.bpm} · 첫 박 ${song.offset}s`;
    document.querySelectorAll('.e-tool[data-k=swipe], .e-tool[data-k=flower]').forEach(b => b.disabled = !allows(b.dataset.k, diff));
    if (!allows(S.tool, diff)) setTool('tap');
    const draft = localStorage.getItem(draftKey());
    if (draft && draft !== snapshot() && confirm('저장하지 않은 임시 저장본이 있습니다. 불러올까요?')) { restore(draft); S.dirty = true; }
    analyse(); inspector(); status(S.dirty ? '임시 저장본 (저장 안 됨)' : '불러옴', S.dirty ? 'warn' : 'ok');
    $('e-work').classList.remove('disabled-area');
    S.view = 0; playFrom = 0;
    await loadAudio(song);
}
async function loadAudio(song) {
    status('음원 불러오는 중…', 'warn');
    if (!ctx) ctx = new (window.AudioContext || window.webkitAudioContext)();
    let b64 = window.AUDIO?.[song.id];
    if (!b64) {
        await new Promise((ok, fail) => {
            const sc = document.createElement('script');
            sc.src = `assets/${song.id.replace(/-/g, '')}_audio.js`; sc.onload = ok; sc.onerror = fail;
            document.head.appendChild(sc);
        });
        b64 = window.AUDIO[song.id];
    }
    const bin = atob(b64), bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    buffer = await ctx.decodeAudioData(bytes.buffer);
    const ch = buffer.getChannelData(0), hop = Math.floor(buffer.sampleRate / ENV_RATE);
    env = new Float32Array(Math.ceil(ch.length / hop)); let top = 1e-6;
    for (let i = 0; i < env.length; i++) {
        let m = 0; for (let j = i * hop, e = Math.min(ch.length, j + hop); j < e; j++) { const v = Math.abs(ch[j]); if (v > m) m = v; }
        env[i] = m; if (m > top) top = m;
    }
    for (let i = 0; i < env.length; i++) env[i] /= top;
    status(S.dirty ? '저장 안 됨' : '불러옴', S.dirty ? 'warn' : 'ok');
}

// ── 재생 ──
function play() {
    if (!buffer) return;
    ctx.resume();
    src = ctx.createBufferSource(); src.buffer = buffer; src.playbackRate.value = rate;
    src.connect(ctx.destination);
    ctxStart = ctx.currentTime + 0.05; src.start(ctxStart, playFrom);
    playing = true; lastScheduled = playFrom; $('e-play').textContent = '❚❚ 정지';
}
function stop() {
    if (!playing) return;
    playFrom = pos(); try { src.stop(); } catch (e) {}
    playing = false; $('e-play').textContent = '▶ 재생';
}
function jump(t) {
    const was = playing; stop(); playFrom = Math.max(0, t);
    S.view = Math.max(0, t - (W / S.pps) * 0.25);
    if (was) play();
}
function click(at, freq, vol) {
    const o = ctx.createOscillator(), gn = ctx.createGain();
    o.frequency.value = freq; o.type = 'square'; o.connect(gn); gn.connect(ctx.destination);
    gn.gain.setValueAtTime(vol, at); gn.gain.exponentialRampToValueAtTime(0.0001, at + 0.04);
    o.start(at); o.stop(at + 0.05);
}
function schedule() {   // 노트 틱 · 메트로놈
    if (!playing) return;
    const now = pos(), until = now + 0.15 * rate;
    if (ticksOn) {
        const seen = new Set();
        for (const n of S.notes) if (n.t > lastScheduled && n.t <= until && !seen.has(n.t.toFixed(3))) {
            seen.add(n.t.toFixed(3)); click(ctxStart + (n.t - playFrom) / rate, n.type === 'hold' ? 1320 : 1760, 0.07);
        }
    }
    if (metroOn && S.song) {
        const o = S.song.offset || 0, b = beat();
        for (let k = Math.ceil((lastScheduled - o) / b + 1e-6); o + k * b <= until; k++)
            click(ctxStart + (o + k * b - playFrom) / rate, k % 4 === 0 ? 880 : 660, 0.05);
    }
    lastScheduled = until;
}

// ── 마우스 ──
let drag = null;
function noteAt(px, py) {
    let best = null, bd = 12;
    for (const n of S.notes) {
        const x = tx(n.t), y = ny(n.x);
        if (n.dur > 0 && Math.abs(tx(n.t + n.dur) - px) < 7 && Math.abs(y - py) < 9) return { n, tail: true };
        const d = Math.hypot(x - px, y - py); if (d < bd) { bd = d; best = n; }
    }
    return best ? { n: best, tail: false } : null;
}
function markerAt(list, px) {
    return S[list].find(c => Math.abs(tx(c.t) - px) < 6) || null;
}
cv.addEventListener('contextmenu', e => e.preventDefault());
cv.addEventListener('mousedown', e => {
    if (!S.song) return;
    const r = cv.getBoundingClientRect(), px = e.clientX - r.left, py = e.clientY - r.top;
    if (py < RULER) { const was = playing; stop(); playFrom = Math.max(0, xt(px)); if (was) play(); return; }
    if (py >= LINES_Y) {   // 선 개수 · 변속 띠
        const list = py < SPEEDS_Y ? 'lines' : 'speeds';
        const m = markerAt(list, px);
        if (e.button === 2) { if (m) { push(); S[list].splice(S[list].indexOf(m), 1); S.selMarker = null; changed(); } return; }
        if (m) { S.selMarker = { list, item: m }; S.sel = new Set(); push(); drag = { kind: 'marker', m }; }
        else {
            push();
            const t = r3(snap(xt(px))), prev = [...S[list]].reverse().find(c => c.t <= t);
            const item = list === 'lines' ? { t, count: prev ? (prev.count % 4) + 1 : 2 } : { t, speed: prev ? prev.speed : 1.0 };
            S[list].push(item); S.selMarker = { list, item }; S.sel = new Set(); changed();
            drag = { kind: 'marker', m: item };
        }
        inspector(); return;
    }
    const hit = noteAt(px, py);
    if (e.button === 2) { if (hit) { push(); S.notes.splice(S.notes.indexOf(hit.n), 1); S.sel.delete(hit.n); changed(); } return; }
    S.selMarker = null;
    if (hit) {
        if (e.shiftKey) { S.sel.has(hit.n) ? S.sel.delete(hit.n) : S.sel.add(hit.n); inspector(); return; }
        if (!S.sel.has(hit.n)) S.sel = new Set([hit.n]);
        push();
        drag = hit.tail ? { kind: 'tail', n: hit.n }
            : { kind: 'move', t0: xt(px), y0: py, orig: [...S.sel].map(n => ({ n, t: n.t, x: n.x })), anchor: hit.n };
        inspector(); return;
    }
    if (S.tool === 'select' || e.altKey) {
        if (!e.shiftKey) S.sel = new Set();
        drag = { kind: 'box', x0: px, y0: py, x1: px, y1: py, base: new Set(S.sel) }; inspector(); return;
    }
    // 새 노트
    push();
    const n = { t: r3(snap(xt(px))), x: r3(yn(py)), type: S.tool, dur: 0 };
    if (n.type === 'hold' || n.type === 'flower') n.dur = r3(Math.max(gridStep(), beat() / 2));
    if (n.type === 'swipe') n.dir = n.x < 0.5 ? 'right' : 'left';
    if (n.type === 'flower') n.count = 8;
    S.notes.push(n); S.sel = new Set([n]); changed();
    if (n.dur > 0) drag = { kind: 'tail', n };
});
window.addEventListener('mousemove', e => {
    if (!drag) return;
    const r = cv.getBoundingClientRect(), px = e.clientX - r.left, py = e.clientY - r.top;
    if (drag.kind === 'box') {
        drag.x1 = px; drag.y1 = py;
        const ta = xt(Math.min(drag.x0, px)), tb = xt(Math.max(drag.x0, px));
        const xa = yn(Math.min(drag.y0, py)), xb = yn(Math.max(drag.y0, py));
        S.sel = new Set([...drag.base, ...S.notes.filter(n => n.t >= ta && n.t <= tb && n.x >= xa && n.x <= xb)]);
    } else if (drag.kind === 'tail') {
        drag.n.dur = r3(Math.max(gridStep() / 2, snap(xt(px)) - drag.n.t)); drag.moved = true;
    } else if (drag.kind === 'move') {
        const a = drag.orig.find(o => o.n === drag.anchor);
        const dt = snap(a.t + xt(px) - drag.t0) - a.t, dx = yn(py) - yn(drag.y0);
        for (const o of drag.orig) { o.n.t = r3(Math.max(0, o.t + dt)); o.n.x = r3(Math.min(1, Math.max(0, o.x + dx))); }
        drag.moved = true;
    } else if (drag.kind === 'marker') {
        drag.m.t = r3(snap(xt(px))); drag.moved = true;
    }
});
window.addEventListener('mouseup', () => {
    if (!drag) return;
    const d = drag; drag = null;
    if (d.kind === 'box') { inspector(); return; }
    if (d.moved) changed(); else if (d.kind !== 'tail') S.undo.pop();
    inspector();
});
cv.addEventListener('wheel', e => {
    e.preventDefault();
    const r = cv.getBoundingClientRect(), px = e.clientX - r.left;
    if (e.ctrlKey || e.metaKey) {
        const t = xt(px); S.pps = Math.min(1200, Math.max(10, S.pps * Math.exp(-e.deltaY * 0.002)));
        S.view = Math.max(0, t - px / S.pps);
    } else {
        S.view = Math.max(0, S.view + (Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY) / S.pps);
    }
}, { passive: false });

// ── 키보드 ──
window.addEventListener('keydown', e => {
    if (!S.song || currentTabE() !== 'e') return;
    if (e.target.matches('input, select, textarea')) return;
    const mod = e.metaKey || e.ctrlKey, k = e.key;
    if (k === ' ') { e.preventDefault(); playing ? stop() : play(); return; }
    if (mod && k.toLowerCase() === 'z') { e.preventDefault(); e.shiftKey ? redo() : undo(); return; }
    if (mod && k.toLowerCase() === 'y') { e.preventDefault(); redo(); return; }
    if (mod && k.toLowerCase() === 's') { e.preventDefault(); save(); return; }
    if (mod && k.toLowerCase() === 'a') { e.preventDefault(); S.sel = new Set(S.notes); inspector(); return; }
    if (mod && k.toLowerCase() === 'c') { copy(); return; }
    if (mod && k.toLowerCase() === 'v') { e.preventDefault(); paste(); return; }
    if (k === 'Delete' || k === 'Backspace') {
        e.preventDefault();
        if (S.selMarker) { push(); const L = S[S.selMarker.list]; L.splice(L.indexOf(S.selMarker.item), 1); S.selMarker = null; changed(); }
        else if (S.sel.size) { push(); S.notes = S.notes.filter(n => !S.sel.has(n)); S.sel = new Set(); changed(); }
        return;
    }
    if (k === 'Escape') { S.sel = new Set(); S.selMarker = null; inspector(); return; }
    const tools = { v: 'select', '1': 'tap', '2': 'hold', '3': 'stair', '4': 'swipe', '5': 'flower' };
    if (!mod && tools[k.toLowerCase()]) { setTool(tools[k.toLowerCase()]); return; }
    if (!S.sel.size) return;
    if (k === 'ArrowLeft' || k === 'ArrowRight') {
        e.preventDefault(); push();
        const d = (k === 'ArrowLeft' ? -1 : 1) * (e.shiftKey ? 0.001 : gridStep());
        for (const n of S.sel) n.t = r3(Math.max(0, n.t + d)); changed();
    } else if (k === 'ArrowUp' || k === 'ArrowDown') {
        e.preventDefault(); push();
        const d = (k === 'ArrowUp' ? -1 : 1) * (e.shiftKey ? 0.01 : 0.05);
        for (const n of S.sel) n.x = r3(Math.min(1, Math.max(0, n.x + d))); changed();
    } else if (k.toLowerCase() === 'm') {   // 좌우 뒤집기
        push(); for (const n of S.sel) { n.x = r3(1 - n.x); if (n.dir) n.dir = n.dir === 'left' ? 'right' : 'left'; } changed();
    } else if (k.toLowerCase() === 'd') {   // 스와이프 방향
        push(); for (const n of S.sel) if (n.type === 'swipe') n.dir = n.dir === 'left' ? 'right' : 'left'; changed();
    } else if (k.toLowerCase() === 'p') {   // 투클릭으로 만들기 (반대쪽에 하나 더)
        push(); const add = [...S.sel].filter(n => n.type === 'tap').map(n => ({ ...n, x: r3(1 - n.x) }));
        S.notes.push(...add); add.forEach(n => S.sel.add(n)); changed();
    }
});
function copy() {
    if (!S.sel.size) return;
    const t0 = Math.min(...[...S.sel].map(n => n.t));
    S.clip = [...S.sel].map(n => ({ ...n, t: n.t - t0 }));
    status(`${S.clip.length}개 복사 — 재생선 위치에 붙여넣기(⌘V)`, 'ok');
}
function paste() {
    if (!S.clip.length) return;
    push(); const t0 = snap(pos());
    const add = S.clip.map(n => ({ ...n, t: r3(t0 + n.t) }));
    S.notes.push(...add); S.sel = new Set(add); changed();
}

// ── 도구 · 속성 창 ──
function setTool(k) {
    if (!allows(k, S.diff)) { status(RULE_TEXT[k] + ' 쓸 수 있어요', 'warn'); return; }
    S.tool = k;
    document.querySelectorAll('.e-tool').forEach(b => b.classList.toggle('sel', b.dataset.k === k));
}
function inspector() {
    const box = $('e-inspect');
    if (S.selMarker) {
        const { list, item } = S.selMarker;
        box.innerHTML = list === 'lines'
            ? `<span class="lbl">선 개수</span> 시각 <input type="number" step="0.001" id="ei-t" value="${item.t}"> 개수 <select id="ei-v">${[1, 2, 3, 4].map(v => `<option ${v === item.count ? 'selected' : ''}>${v}</option>`).join('')}</select>`
            : `<span class="lbl">변속</span> 시각 <input type="number" step="0.001" id="ei-t" value="${item.t}"> 배속 <input type="number" step="0.05" min="0" max="4" id="ei-v" value="${item.speed}">`;
        bindField('ei-t', v => item.t = r3(+v)); bindField('ei-v', v => list === 'lines' ? item.count = +v : item.speed = +v);
        return;
    }
    if (S.sel.size !== 1) {
        box.innerHTML = S.sel.size ? `<span class="lbl">${S.sel.size}개 선택</span> <kbd>←</kbd><kbd>→</kbd> 격자 이동 · <kbd>↑</kbd><kbd>↓</kbd> 위치 · <kbd>M</kbd> 좌우 뒤집기 · <kbd>⌘C</kbd>/<kbd>⌘V</kbd> 복사·붙여넣기 · <kbd>Del</kbd> 삭제`
            : '<span class="lbl">노트를 클릭하면 여기서 고칠 수 있어요</span>';
        return;
    }
    const n = [...S.sel][0];
    const kinds = Object.keys(KIND).filter(k => allows(k, S.diff) || k === n.type);
    box.innerHTML =
        `종류 <select id="ei-type">${kinds.map(k => `<option value="${k}" ${k === n.type ? 'selected' : ''}>${KIND[k].name}</option>`).join('')}</select>` +
        ` 시각 <input type="number" step="0.001" id="ei-t" value="${n.t}">` +
        ` x <input type="number" step="0.05" min="0" max="1" id="ei-x" value="${n.x}">` +
        (n.type === 'hold' || n.type === 'flower' ? ` 길이 <input type="number" step="0.01" min="0" id="ei-dur" value="${n.dur}">` : '') +
        (n.type === 'swipe' ? ` 방향 <select id="ei-dir"><option value="left" ${n.dir === 'left' ? 'selected' : ''}>← 왼쪽</option><option value="right" ${n.dir === 'right' ? 'selected' : ''}>→ 오른쪽</option></select>` : '') +
        (n.type === 'flower' ? ` 횟수 <input type="number" step="1" min="1" id="ei-count" value="${n.count || 8}">` : '');
    bindField('ei-type', v => {
        n.type = v;
        if ((v === 'hold' || v === 'flower') && !n.dur) n.dur = r3(beat());
        if (v !== 'hold' && v !== 'flower') n.dur = 0;
        if (v === 'swipe' && !n.dir) n.dir = 'right'; if (v !== 'swipe') delete n.dir;
        if (v === 'flower' && !n.count) n.count = 8; if (v !== 'flower') delete n.count;
    }, true);
    bindField('ei-t', v => n.t = r3(Math.max(0, +v))); bindField('ei-x', v => n.x = r3(Math.min(1, Math.max(0, +v))));
    bindField('ei-dur', v => n.dur = r3(Math.max(0, +v))); bindField('ei-dir', v => n.dir = v);
    bindField('ei-count', v => n.count = Math.max(1, Math.round(+v)));
}
function bindField(id, set, rebuild) {
    const el = $(id); if (!el) return;
    el.onchange = () => { push(); set(el.value); changed(); if (!rebuild) return; };
}

// ── 저장 ──
function buildChart() {
    const objects = [...S.notes].sort((a, b) => a.t - b.t).map(n => {
        const o = { ...n, t: r3(n.t - S.offset), x: r3(n.x) };
        delete o.y;
        if (!(o.dur > 0)) delete o.dur; else o.dur = r3(o.dur);
        return o;
    });
    const chart = { ...S.meta, level: parseInt($('e-level').value, 10) || DIFF_LEVEL[S.diff], objects };
    const ap = parseFloat($('e-approach').value);
    if (ap > 0) chart.approach = ap; else delete chart.approach;
    const sh = c => ({ ...c, t: r3(c.t - S.offset) });
    if (S.lines.length) chart.lines = S.lines.map(sh); else delete chart.lines;
    if (S.speeds.length) chart.speeds = S.speeds.map(sh); else delete chart.speeds;
    return chart;
}
async function save() {
    if (!S.song) return;
    const errs = issues.filter(i => i.level === 'err');
    if (errs.length && !confirm(`검사에서 문제 ${errs.length}개가 나왔습니다 (예: ${errs[0].text}). 그래도 저장할까요?`)) return;
    const chart = buildChart();
    if (!S.server) {
        const a = document.createElement('a');
        a.href = URL.createObjectURL(new Blob([JSON.stringify(chart, null, 1)], { type: 'application/json' }));
        a.download = `${S.song.id}_${S.diff}.json`; a.click();
        status('JSON 내려받음 (파일에 직접 쓰려면 editor-server.py 로 여세요)', 'warn'); return;
    }
    status('저장 중…', 'warn');
    try {
        const r = await fetch('/api/save', { method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ song: S.song.id, difficulty: S.diff, chart }) });
        const res = await r.json();
        if (!r.ok) throw new Error(res.error);
        (S.iosCharts[S.song.id] ||= {})[S.diff] = res.chart || chart;
        S.dirty = false; localStorage.removeItem(draftKey());
        status(`저장됨 → ${res.where} (앱은 다시 빌드해야 반영)`, 'ok');
        const keep = $('e-diff').value; fillDiffs(); $('e-diff').value = keep;
    } catch (e) { status('저장 실패: ' + e.message, 'err'); }
}
function status(text, level) { const el = $('e-status'); el.textContent = text; el.className = 'e-status ' + (level || ''); }

// ── 연결 ──
function currentTabE() { return document.getElementById('mode-e-section').style.display === 'none' ? '' : 'e'; }
$('e-load').onclick = load;
$('e-play').onclick = () => playing ? stop() : play();
$('e-home').onclick = () => jump(0);
$('e-save').onclick = save;
$('e-undo').onclick = undo; $('e-redo').onclick = redo;
$('e-snap').onchange = e => S.snapOn = e.target.checked;
$('e-div').onchange = e => S.div = +e.target.value;
$('e-ticks').onchange = e => ticksOn = e.target.checked;
$('e-metro').onchange = e => metroOn = e.target.checked;
$('e-rate').onchange = e => { const was = playing; stop(); rate = +e.target.value; if (was) play(); };
$('e-level').onchange = $('e-approach').onchange = () => { if (S.song) { S.dirty = true; status('저장 안 됨', 'warn'); } };
$('e-zoom-in').onclick = () => { S.pps = Math.min(1200, S.pps * 1.4); };
$('e-zoom-out').onclick = () => { S.pps = Math.max(10, S.pps / 1.4); };
document.querySelectorAll('.e-tool').forEach(b => b.onclick = () => setTool(b.dataset.k));
window.addEventListener('beforeunload', e => { if (S.dirty) { e.preventDefault(); e.returnValue = ''; } });
window.addEventListener('resize', resize);
window.peResize = resize;

function frame() {
    if (currentTabE() === 'e') {
        if (playing) {
            schedule();
            const t = pos(), span = W / S.pps;
            if (t > S.view + span * 0.75 || t < S.view) S.view = Math.max(0, t - span * 0.25);
            if (S.song && t > S.song.duration + 0.5) stop();
        }
        $('e-time').textContent = `${fmtT(pos())} / ${S.song ? fmtT(S.song.duration) : '0:00.00'}`;
        draw();
    }
    requestAnimationFrame(frame);
}
resize(); init(); frame();
})();
