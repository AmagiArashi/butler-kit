#!/usr/bin/env node
// butler-heavy.mjs - 整套測試/整個專案型別檢查的排隊(同一份 butler-kit 開的窗共用一條隊伍)。用法見 docs/how-to/test-queue.md 或 --help。
//
// 一次一套由兩件事保證:
//   1. named pipe(作業系統層的鎖;持有者程序一死就自動放掉)
//   2. 排隊單檔 coordination/live/heavy-queue/<時間>-<pid>.json(看得到順序;包裝程式死了但它開的測試還在跑時,仍算有人在跑)
// 本程式不停任何別人的程序,只刪「程序已經不在」的排隊單。
import { execFile, spawn } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const DIR = process.env.BUTLER_HEAVY_DIR || path.join(HERE, '..', '..', 'coordination', 'live', 'heavy-queue');
const PIPE = `\\\\.\\pipe\\butler-heavy-${createHash('sha1').update(path.resolve(DIR).toLowerCase()).digest('hex').slice(0, 12)}`;
const POLL_MS = Number(process.env.BUTLER_HEAVY_POLL_MS || 5000);
const CPU_SAMPLE_MS = Number(process.env.BUTLER_HEAVY_CPU_SAMPLE_MS || 10000);
const REPORT_MS = 5 * 60_000;
const START_TOLERANCE_MS = 5000;
const BEAT_MS = 15_000;        // 排隊單每 15 秒更新一次時間,證明包裝程式還活著
const BEAT_STALE_MS = 60_000;  // 超過這麼久沒更新才需要查程序清單(查一次很貴)
const SNAP_TIMEOUT_MS = 60_000;
const SNAP_REUSE_MS = 15_000;
const SLOW_SNAP_MS = Number(process.env.BUTLER_HEAVY_SLOW_SNAP_MS || 10_000);
export const EXIT_NOT_RUN = 75;
export const EXIT_USAGE = 2;
const WORKERS = 4;

/** 開跑門檻:命令列 > personal\\butler.cfg(heavy_cpu_max / heavy_mem_min)> 預設。記憶體預設 = 這台電腦的 20%,最少 2、最多 12 GB。 */
export const defaultMemMin = (totalBytes) => Math.round(Math.min(12, Math.max(2, totalBytes / 2 ** 30 * 0.2)) * 10) / 10;
export function limits(cfgText = '', totalBytes = os.totalmem()) {
    const num = (k, d) => { const m = new RegExp(`^\\s*${k}\\s*=\\s*(\\d+(?:\\.\\d+)?)\\s*$`, 'mi').exec(cfgText); return m ? Number(m[1]) : d; };
    return { cpuMax: num('heavy_cpu_max', 70), memMin: num('heavy_mem_min', defaultMemMin(totalBytes)) };
}
function readCfg() {
    try { return fs.readFileSync(path.join(HERE, '..', '..', 'personal', 'butler.cfg'), 'utf8'); } catch { return ''; }
}
const LIMITS = limits(readCfg());

const HELP = `用法:
  node butler-heavy.mjs run --task T-xxx [--max-wait 120] [--cwd <目錄>] -- <原本的指令>
  node butler-heavy.mjs status

run     排隊,輪到且機器有空才開始;指令的輸出與結束碼原樣傳回。
        串接多個指令時整段加引號:-- "npm run typecheck && npm test"
status  誰在跑、誰在排、機器負載、最近幾筆紀錄。

選項:--max-wait 分鐘(預設 120)、--cpu-max 百分比(這台預設 ${LIMITS.cpuMax})、--mem-min GB(這台預設 ${LIMITS.memMin})
      要固定改預設:personal\\butler.cfg 寫 heavy_cpu_max= / heavy_mem_min=
結束碼:${EXIT_NOT_RUN} = 等到逾時,指令「沒有跑」;${EXIT_USAGE} = 用法錯,也沒有跑;其他 = 指令自己的結束碼。
等待可能很久,請用背景執行(Claude Code 的前景指令 10 分鐘就會被中斷)。`;

const say = (s) => process.stderr.write(`[排隊 ${hhmm(Date.now())}] ${s}\n`);
const hhmm = (ms) => new Date(ms).toTimeString().slice(0, 5);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mins = (ms) => `${Math.max(0, Math.round(ms / 60000))} 分`;

// ---------- 程序 ----------
function pidExists(pid) {
    try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; }
}

/**
 * 全機程序清單(只讀)。拿不到回 null,呼叫端要當成「不知道」,不能當成「沒有人」。
 * Windows 的程序清單查詢(WMI)是排隊處理的:平常約 1 秒,很多人同時查或機器忙時會到十幾秒以上。
 * 所以一定要非同步(等待上限與回報才準),而且只在真的需要時才查。
 */
function snapshot(signal) {
    const fake = process.env.BUTLER_HEAVY_TEST_SNAPSHOT; // 只給測試用:empty、slow:<毫秒>
    if (fake) return new Promise((r) => { const t = setTimeout(() => r(new Map()), Number(fake.split(':')[1] || 0)); signal?.addEventListener('abort', () => { clearTimeout(t); r(null); }); });
    const ps = '[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-CimInstance Win32_Process | ForEach-Object { [pscustomobject]@{ p=$_.ProcessId; pp=$_.ParentProcessId; n=$_.Name; s=if($_.CreationDate){([DateTimeOffset]$_.CreationDate).ToUnixTimeMilliseconds()}else{0}; c=if($_.Name -eq "node.exe"){$_.CommandLine}else{""} } } | ConvertTo-Json -Compress';
    return new Promise((resolve) => {
        execFile('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', ps], { encoding: 'utf8', maxBuffer: 64e6, timeout: SNAP_TIMEOUT_MS, windowsHide: true, signal }, (err, out) => {
            try { resolve(err ? null : new Map(JSON.parse(out).map((x) => [x.p, x]))); } catch { resolve(null); }
        });
    });
}

function splitCmd(line) {
    return [...(line || '').matchAll(/"([^"]*)"|(\S+)/g)].map((m) => m[1] ?? m[2]);
}
const VITEST_VALUE_OPTS = new Set(['--config', '-c', '--root', '-r', '--dir', '--project', '--reporter', '--outputFile', '--maxWorkers', '--pool', '--environment', '--testNamePattern', '-t', '--testTimeout', '--hookTimeout', '--shard', '--mode', '--exclude', '--retry', '--bail']);

/** 這一行 node 指令是不是「整套測試」或「整個專案型別檢查」;是就回說明,不是回 null。 */
export function heavyKind(line) {
    const a = splitCmd(line).slice(1);
    const i = a.findIndex((x) => !x.startsWith('-'));
    if (i < 0) return null;
    const script = a[i].replaceAll('\\', '/');
    const rest = a.slice(i + 1);
    if (/(^|\/)vitest\.mjs$|\/vitest\/dist\/cli\.js$/.test(script)) {
        const pos = [];
        for (let k = 0; k < rest.length; k++) {
            if (VITEST_VALUE_OPTS.has(rest[k])) { k++; continue; }
            if (!rest[k].startsWith('-')) pos.push(rest[k]);
        }
        if (rest.includes('--help') || rest.includes('-h') || rest.includes('--version')) return null;
        if (['run', undefined].includes(pos[0]) && pos.length <= 1) return '整套測試';
        return null;
    }
    if (/\/typescript\/(bin\/tsc|lib\/(_?tsc)\.js)$/.test(script)) {
        return rest.some((x) => ['--version', '-v', '--help', '-h', '--showConfig'].includes(x)) ? null : '整個專案型別檢查';
    }
    return null;
}

/** 沒走排隊、直接在跑的整套(排除各排隊單自己開的)。 */
function outsiders(snap, tickets) {
    const mine = new Set(tickets.flatMap((t) => [t.pid, t.childPid]).filter(Boolean));
    const res = [];
    for (const x of snap.values()) {
        const kind = x.n === 'node.exe' && heavyKind(x.c);
        if (!kind) continue;
        let p = x, own = false;
        for (let d = 0; p && d < 30; d++) { if (mine.has(p.p)) { own = true; break; } p = snap.get(p.pp); }
        if (!own) res.push({ pid: x.p, kind, start: x.s, cmd: x.c });
    }
    return res;
}

// ---------- 排隊單 ----------
function readTickets() {
    let names = [];
    try { names = fs.readdirSync(DIR).filter((n) => /^\d+-\d+\.json$/.test(n)).sort(); } catch { return []; }
    return names.flatMap((n) => {
        const file = path.join(DIR, n);
        try { return [{ ...JSON.parse(fs.readFileSync(file, 'utf8')), beat: fs.statSync(file).mtimeMs, file, name: n }]; } catch { return []; } // 剛被刪掉
    });
}
/**
 * 排隊單還算不算數:true / false / 'ask'(要看程序清單才知道)。
 * 平常只看 pid 與心跳,不查清單。
 */
export function quickAlive(t, now = Date.now()) {
    if (pidExists(t.pid)) return now - t.beat < BEAT_STALE_MS ? true : 'ask'; // 心跳停了:可能 pid 被別的程序重用,也可能電腦睡過
    if (t.state !== 'running') return false;
    if (!t.childPid && now - t.startedAt < 10_000) return true; // 剛要開、還沒記下 pid
    return 'ask'; // 包裝程式死了,它開的測試可能還在跑
}
/** 用程序清單判斷。snap 必須是在這張單建立之後才讀的;更早的清單沒有它,不能拿來判死。 */
export function snapAlive(t, snap) {
    const same = (pid, start) => { const x = pid && snap.get(pid); return Boolean(x) && Math.abs(x.s - start) < START_TOLERANCE_MS; };
    if (same(t.pid, t.pidStart) || same(t.childPid, t.childStart)) return true;
    // 指令那層 shell 死了但底下的程序還在(Windows 上包裝程式被砍時就是這樣)
    return t.state === 'running' && Boolean(t.childPid) && [...snap.values()].some((x) => x.pp === t.childPid && x.s >= t.childStart - START_TOLERANCE_MS);
}
/** getSnap(不早於) → 清單或 null。 */
async function liveTickets(getSnap, clean) {
    const res = [];
    for (const t of readTickets()) {
        let v = quickAlive(t);
        if (v === 'ask') { const snap = await getSnap(Math.max(t.queuedAt, t.childStart ?? 0, t.startedAt ?? 0)); v = snap ? snapAlive(t, snap) : true; } // 不知道就當作還在
        if (v) res.push(t); else if (clean) fs.rmSync(t.file, { force: true });
    }
    return res;
}
function writeTicket(t) {
    const { file, name, beat, ...data } = t;
    const tmp = `${file}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(data, null, 1));
    fs.renameSync(tmp, file); // 別窗不會讀到寫一半的檔
}

// ---------- 鎖與負載 ----------
function acquirePipe() {
    return new Promise((resolve, reject) => {
        const s = net.createServer((c) => c.destroy());
        s.once('error', (e) => (['EADDRINUSE', 'EACCES'].includes(e.code) ? resolve(null) : reject(e)));
        s.listen(PIPE, () => { s.unref(); resolve(s); });
    });
}
async function cpuPercent(ms = CPU_SAMPLE_MS) {
    const read = () => os.cpus().reduce((a, c) => { const t = Object.values(c.times).reduce((x, y) => x + y, 0); return [a[0] + t, a[1] + c.times.idle]; }, [0, 0]);
    const [t0, i0] = read();
    await sleep(ms);
    const [t1, i1] = read();
    return t1 === t0 ? 0 : 100 * (1 - (i1 - i0) / (t1 - t0));
}
const freeGB = () => os.freemem() / 2 ** 30;

// ---------- 指令 ----------
function parse(argv) {
    const cut = argv.indexOf('--');
    const head = cut < 0 ? argv : argv.slice(0, cut);
    const o = { maxWait: 120, ...LIMITS, cwd: process.cwd(), task: '', cmd: cut < 0 ? [] : argv.slice(cut + 1) };
    const names = { '--task': 'task', '--max-wait': 'maxWait', '--cpu-max': 'cpuMax', '--mem-min': 'memMin', '--cwd': 'cwd' };
    for (let i = 0; i < head.length; i += 2) {
        const k = names[head[i]];
        const v = head[i + 1];
        if (!k || v === undefined) throw new Error(`不認得或缺值的選項:${head[i]}`);
        if (typeof o[k] === 'number') {
            if (!Number.isFinite(Number(v)) || Number(v) < 0) throw new Error(`${head[i]} 要給數字,收到 ${v}`);
            o[k] = Number(v);
        } else o[k] = v;
    }
    if (!/^T-\w+$/.test(o.task)) throw new Error('要給 --task T-xxx,別窗才看得出是誰在跑');
    if (!o.cmd.length) throw new Error('缺少指令;寫在 -- 之後');
    if (!fs.existsSync(o.cwd)) throw new Error(`目錄不存在:${o.cwd}`);
    return o;
}
/** 一個參數=整段交給 shell(可含 &&);多個參數=逐一加引號。 */
const shellLine = (cmd) => (cmd.length === 1 ? cmd[0] : cmd.map((a) => (/[\s&|<>^()"]/.test(a) ? `"${a.replaceAll('"', '\\"')}"` : a)).join(' '));

function workerWarning(line, cwd) {
    let text = line;
    try {
        const scripts = JSON.parse(fs.readFileSync(path.join(cwd, 'package.json'), 'utf8')).scripts || {};
        for (const m of line.matchAll(/npm(?:\.cmd)?\s+(?:run\s+)?([\w:.-]+)/g)) text += ` ${scripts[m[1]] || ''}`;
    } catch { /* 沒有 package.json 就只看指令本身 */ }
    const n = Math.max(0, ...[...text.matchAll(/--maxWorkers[= ](\d+)/g)].map((m) => Number(m[1])));
    return n > WORKERS ? `這個指令自己寫了 --maxWorkers=${n},高於建議的 ${WORKERS};照跑,但會比較吃機器。` : '';
}

function runChild(line, cwd, onStart) {
    return new Promise((resolve) => {
        const child = spawn(line, { cwd, shell: true, stdio: 'inherit', env: { VITEST_MAX_WORKERS: String(WORKERS), ...process.env, BUTLER_HEAVY_HELD: '1' } });
        if (child.pid) onStart?.(child.pid);
        child.on('error', (e) => { say(`指令沒有跑起來:${e.message}`); resolve(127); });
        child.on('close', (code, sig) => resolve(code ?? (sig ? 1 : 0)));
    });
}

async function run(argv) {
    const o = parse(argv);
    const line = shellLine(o.cmd);
    const warn = workerWarning(line, o.cwd);
    if (warn) say(warn);
    if (process.env.BUTLER_HEAVY_HELD) return runChild(line, o.cwd); // 已經在輪到的那一套裡面,不再排

    fs.mkdirSync(DIR, { recursive: true });
    const now = Date.now();
    const name = `${now}-${process.pid}.json`;
    const me = { file: path.join(DIR, name), name, task: o.task, cmd: line, cwd: o.cwd, pid: process.pid, pidStart: Math.round(now - process.uptime() * 1000), queuedAt: now, state: 'waiting', reason: '' };
    writeTicket(me);
    let running = false;
    process.on('exit', () => { if (!running) fs.rmSync(me.file, { force: true }); });
    for (const s of ['SIGINT', 'SIGTERM', 'SIGHUP', 'SIGBREAK']) process.on(s, () => { if (!running) process.exit(130); });

    setInterval(() => { try { const d = new Date(); fs.utimesSync(me.file, d, d); } catch { /* 已收掉 */ } }, BEAT_MS).unref();

    let lock = null, lastReason = '', lastSay = 0, cache = null;
    const deadline = now + o.maxWait * 60_000;
    const waitFor = (reason) => {
        if (reason.key !== lastReason || Date.now() - lastSay > REPORT_MS) { say(reason.text); lastReason = reason.key; lastSay = Date.now(); }
        if (me.reason !== reason.text) { me.reason = reason.text; writeTicket(me); }
    };
    /** 讀程序清單:慢就講出來,到等待上限就放棄。 */
    const getSnap = async (notBefore) => {
        if (cache && cache.at >= notBefore && Date.now() - cache.at < SNAP_REUSE_MS) return cache.snap;
        const at = Date.now();
        const stop = new AbortController();
        const end = setTimeout(() => stop.abort(), Math.max(0, deadline - at));
        const slow = setInterval(() => waitFor({ key: 'slow', text: `讀程序清單已 ${Math.round((Date.now() - at) / 1000)} 秒還沒回來(機器很忙),讀到才能確認有沒有人在跑` }), SLOW_SNAP_MS);
        const snap = await snapshot(stop.signal);
        clearTimeout(end); clearInterval(slow);
        if (snap) cache = { at, snap };
        return snap;
    };
    for (;;) {
        const others = (await liveTickets(getSnap, true)).filter((t) => t.name !== me.name);
        const busy = others.find((t) => t.state === 'running');
        const ahead = others.filter((t) => t.state !== 'running' && t.name < me.name);
        let ready = false;
        if (busy) waitFor({ key: `b${busy.name}${ahead.length}`, text: `${busy.task} 正在跑(${hhmm(busy.startedAt)} 開始),我前面還有 ${ahead.length} 個在排` });
        else if (ahead.length) waitFor({ key: `a${ahead.length}`, text: `排第 ${ahead.length + 1},前面是 ${ahead.map((t) => t.task).join('、')}` });
        else if (!(lock ??= await acquirePipe())) waitFor({ key: 'pipe', text: '前一套正在交接' });
        else {
            // 先看負載(便宜);機器忙就不查程序清單,免得更忙
            const cpu = await cpuPercent();
            const mem = freeGB();
            if (cpu > o.cpuMax || mem < o.memMin) waitFor({ key: 'load', text: `輪到了,但機器忙:CPU ${cpu.toFixed(0)}%(要 ≤${o.cpuMax})、可用記憶體 ${mem.toFixed(1)}GB(要 ≥${o.memMin})` });
            else {
                const snap = await getSnap(Date.now()); // 一定要新的
                // 拿到鎖之後再看一次:剛才讀排隊單到拿鎖之間可能有人開始又交接
                const again = (await liveTickets(getSnap, true)).find((t) => t.name !== me.name && t.state === 'running');
                const out = snap && !process.env.BUTLER_HEAVY_IGNORE_OUTSIDE ? outsiders(snap, readTickets()) : [];
                if (again) waitFor({ key: `b${again.name}`, text: `${again.task} 正在跑` });
                else if (!snap) waitFor({ key: 'snap', text: '讀不到程序清單(逾時或失敗),無法確認有沒有人在跑,先等' });
                else if (out.length) waitFor({ key: `o${out.map((x) => x.pid)}`, text: `有人沒走排隊直接在跑:${out.map((x) => `${x.kind} pid ${x.pid}(${hhmm(x.start)} 開始)`).join('、')}` });
                else ready = true;
            }
        }
        if (ready) break;
        if (Date.now() >= deadline) {
            say(`等了 ${mins(Date.now() - now)} 仍沒輪到,退出排隊。指令「沒有跑」,不是通過也不是失敗。最後狀況:${me.reason}`);
            log({ ...me, result: '逾時未跑' });
            return EXIT_NOT_RUN;
        }
        await sleep(Math.max(50, Math.min(POLL_MS, deadline - Date.now())));
    }

    running = true;
    Object.assign(me, { state: 'running', startedAt: Date.now(), reason: '' });
    writeTicket(me);
    say(`開始跑(等了 ${mins(me.startedAt - now)}):${line}`);
    const code = await runChild(line, o.cwd, (pid) => { Object.assign(me, { childPid: pid, childStart: Date.now() }); writeTicket(me); });
    fs.rmSync(me.file, { force: true });
    lock.close();
    log({ ...me, result: `結束碼 ${code}`, endedAt: Date.now() });
    say(`跑完,結束碼 ${code},花了 ${mins(Date.now() - me.startedAt)}`);
    return code;
}

function log(t) {
    const d = new Date(t.queuedAt);
    const day = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    const wait = mins((t.startedAt ?? Date.now()) - t.queuedAt);
    fs.appendFileSync(path.join(DIR, 'history.log'), `${day} ${hhmm(t.queuedAt)} ${t.task} 等 ${wait} 跑 ${t.endedAt ? mins(t.endedAt - t.startedAt) : '-'} ${t.result} | ${t.cmd}\n`);
}

async function status() {
    const snap = await snapshot();
    const ts = await liveTickets(async () => snap, false);
    const out = snap ? outsiders(snap, ts) : [];
    const running = ts.filter((t) => t.state === 'running');
    const waiting = ts.filter((t) => t.state !== 'running');
    const p = console.log;
    if (!snap) p('⚠ 讀不到程序清單,下面可能不完整');
    for (const t of running) p(`在跑  ${t.task}  ${hhmm(t.startedAt)} 開始,已 ${mins(Date.now() - t.startedAt)}  ${t.cmd}  (${t.cwd})${pidExists(t.pid) ? '' : '  ⚠ 包裝程式已不在,測試還在跑'}`);
    for (const x of out) p(`在跑  沒走排隊  ${x.kind} pid ${x.pid}  ${hhmm(x.start)} 開始`);
    if (!running.length && !out.length) p('在跑  無');
    waiting.forEach((t, i) => p(`排 ${i + 1}  ${t.task}  ${hhmm(t.queuedAt)} 開始排,已 ${mins(Date.now() - t.queuedAt)}  ${t.cmd}  ${t.reason}`));
    if (!waiting.length) p('排隊  無');
    p(`機器  CPU ${(await cpuPercent(Math.min(2000, CPU_SAMPLE_MS))).toFixed(0)}%、可用記憶體 ${freeGB().toFixed(1)}GB`);
    try {
        const h = fs.readFileSync(path.join(DIR, 'history.log'), 'utf8').trim().split('\n').slice(-5);
        p('最近:'); h.forEach((x) => p(`  ${x}`));
    } catch { /* 還沒有紀錄 */ }
    return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
    const [sub, ...rest] = process.argv.slice(2);
    try {
        if (!sub || ['--help', '-h', 'help'].includes(sub)) { console.log(HELP); process.exitCode = sub ? 0 : EXIT_USAGE; }
        else if (sub === 'run') process.exitCode = await run(rest);
        else if (sub === 'status') process.exitCode = await status();
        else throw new Error(`不認得的子指令:${sub}`);
    } catch (e) {
        console.error(`[排隊] ${e.message}。指令沒有跑。用法:node butler-heavy.mjs --help`);
        process.exitCode = EXIT_USAGE;
    }
}
