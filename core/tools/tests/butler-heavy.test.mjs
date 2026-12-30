// node --test core/tools/tests/butler-heavy.test.mjs   只用小型假指令與暫存排隊夾,不碰真的排隊、不跑真的測試
import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { defaultMemMin, heavyKind, limits, quickAlive, snapAlive } from '../butler-heavy.mjs';

const TOOL = fileURLToPath(new URL('../butler-heavy.mjs', import.meta.url));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function sandbox(t) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'butlerheavy-'));
    t.after(() => { try { fs.rmSync(dir, { recursive: true, force: true }); } catch { /* 剛結束的程序還握著檔 */ } });
    fs.writeFileSync(path.join(dir, 'job.mjs'), `import fs from 'node:fs';
const [,, name, ms, code] = process.argv; const w = (s) => fs.appendFileSync(${JSON.stringify(path.join(dir, 'out.log'))}, s + ' ' + name + '\\n');
w('S'); const end = () => { w('E'); process.exit(Number(code || 0)); };
if (ms === 'hold') setInterval(() => fs.existsSync('go-' + name) && end(), 50); else setTimeout(end, Number(ms));`);
    const out = () => { try { return fs.readFileSync(path.join(dir, 'out.log'), 'utf8').trim().split('\n'); } catch { return []; } };
    return { dir, q: path.join(dir, 'q'), out, go: (n) => fs.writeFileSync(path.join(dir, `go-${n}`), '') };
}
function start(box, task, cmd, opts = [], env = {}) {
    const c = spawn(process.execPath, [TOOL, 'run', '--task', task, '--cpu-max', '100', '--mem-min', '0', ...opts, '--cwd', box.dir, '--', ...cmd], {
        env: { ...process.env, BUTLER_HEAVY_DIR: box.q, BUTLER_HEAVY_POLL_MS: '200', BUTLER_HEAVY_CPU_SAMPLE_MS: '100', BUTLER_HEAVY_IGNORE_OUTSIDE: '1', ...env },
    });
    let text = ''; c.stdout.on('data', (d) => { text += d; }); c.stderr.on('data', (d) => { text += d; });
    const done = new Promise((r) => c.on('close', (code) => r({ code, text })));
    return { c, done, text: () => text };
}
// 等不到時把工具當下說的原因一起印出來,才分得出是工具卡住還是機器慢
const until = async (what, f, ...runs) => { const end = Date.now() + 30000; while (!f()) { if (Date.now() > end) throw new Error(`等不到:${what}\n${runs.map((r) => r.text()).join('\n---\n')}`); await sleep(50); } };
// 不是在測程序清單的題目不去查真的清單(查一次平常 1 秒、忙時十幾秒,還會拖慢全機)
const NOLIST = { BUTLER_HEAVY_TEST_SNAPSHOT: 'empty' };

// 各測試用自己的暫存排隊夾(鎖的名稱跟著夾走),可以同時跑
describe('butler-heavy', { concurrency: 4 }, () => {
test('三個同時排:不重疊、先到先跑、結束碼原樣傳回', async (t) => {
    const box = sandbox(t);
    const a = start(box, 'T-1', ['node', 'job.mjs', 'a', 'hold']);
    await until('a 開始', () => box.out().includes('S a'), a);
    const b = start(box, 'T-2', ['node', 'job.mjs', 'b', '300', '7']);
    await until('b 排進去', () => /T-1 正在跑/.test(b.text()), b);
    const c = start(box, 'T-3', ['node', 'job.mjs', 'c', '300', '0']);
    await until('c 排進去', () => /前面還有 1 個/.test(c.text()), c);
    box.go('a');
    const r = await Promise.all([a.done, b.done, c.done]);
    assert.deepEqual(r.map((x) => x.code), [0, 7, 0]);
    assert.deepEqual(box.out(), ['S a', 'E a', 'S b', 'E b', 'S c', 'E c']);
    assert.deepEqual(fs.readdirSync(box.q), ['history.log']);
});

test('同一瞬間開五個也不重疊', async (t) => {
    const box = sandbox(t);
    const all = [1, 2, 3, 4, 5].map((i) => start(box, `T-${i}`, ['node', 'job.mjs', `${i}`, '300'], [], NOLIST));
    for (const x of all) assert.equal((await x.done).code, 0);
    const o = box.out();
    assert.equal(o.length, 10);
    for (let i = 0; i < 10; i += 2) assert.equal(o[i].slice(2), o[i + 1].slice(2), o.join(','));
});

test('排隊中的程序死掉 → 後面的遞補,死單被清掉', async (t) => {
    const box = sandbox(t);
    const a = start(box, 'T-1', ['node', 'job.mjs', 'a', 'hold'], [], NOLIST);
    await until('a 開始', () => box.out().includes('S a'), a);
    const b = start(box, 'T-2', ['node', 'job.mjs', 'b', '100'], [], NOLIST);
    await until('b 排進去', () => /T-1 正在跑/.test(b.text()), b);
    const c = start(box, 'T-3', ['node', 'job.mjs', 'c', '100'], [], NOLIST);
    await until('c 排在 b 後面', () => /前面還有 1 個/.test(c.text()), c);
    b.c.kill('SIGKILL'); await b.done; box.go('a');
    await a.done; assert.equal((await c.done).code, 0);
    assert.deepEqual(box.out(), ['S a', 'E a', 'S c', 'E c']);
});

test('持有者死掉但它開的測試還在跑 → 等測試結束才換人', async (t) => {
    const box = sandbox(t);
    const a = start(box, 'T-1', ['node', 'job.mjs', 'a', 'hold']);
    await until('a 開始', () => box.out().includes('S a'), a);
    a.c.kill('SIGKILL');
    const b = start(box, 'T-2', ['node', 'job.mjs', 'b', '100']);
    await until('b 看到 a 還在', () => /T-1 正在跑/.test(b.text()), b);
    assert.deepEqual(box.out(), ['S a']);
    box.go('a');
    assert.equal((await b.done).code, 0);
    assert.deepEqual(box.out(), ['S a', 'E a', 'S b', 'E b']);
});

test('逾時 → 75、明說沒有跑、排隊單收掉', async (t) => {
    const box = sandbox(t);
    const a = start(box, 'T-1', ['node', 'job.mjs', 'a', 'hold'], [], NOLIST);
    await until('a 開始', () => box.out().includes('S a'), a);
    const r = await start(box, 'T-2', ['node', 'job.mjs', 'b', '100'], ['--max-wait', '0.01'], NOLIST).done;
    assert.equal(r.code, 75); assert.match(r.text, /沒有跑/);
    box.go('a'); await a.done;
    assert.ok(!box.out().includes('S b'));
    assert.deepEqual(fs.readdirSync(box.q), ['history.log']);
});

test('讀程序清單很慢:說得出原因、等待上限照樣準、回來後照常開跑', async (t) => {
    const box = sandbox(t);
    const slow = (ms) => ({ BUTLER_HEAVY_TEST_SNAPSHOT: `slow:${ms}`, BUTLER_HEAVY_SLOW_SNAP_MS: '500' });
    const s = Date.now();
    const r = await start(box, 'T-1', ['node', 'job.mjs', 'a', '50'], ['--max-wait', '0.05'], slow(60000)).done;
    assert.equal(r.code, 75); assert.match(r.text, /讀程序清單已 \d+ 秒還沒回來/); assert.match(r.text, /沒有跑/);
    assert.ok(Date.now() - s < 20000, `上限 3 秒,實際 ${Date.now() - s} 毫秒`);
    assert.deepEqual(box.out(), []);
    const ok = await start(box, 'T-1', ['node', 'job.mjs', 'b', '50'], [], slow(2500)).done;
    assert.equal(ok.code, 0); assert.match(ok.text, /還沒回來/); assert.deepEqual(box.out(), ['S b', 'E b']);
});

test('死活判斷:pid 被重用、心跳停了、shell 死了底下還在', () => {
    const now = Date.now();
    const me = { pid: process.pid, pidStart: now - 1000, state: 'waiting', beat: now };
    assert.equal(quickAlive(me), true);
    assert.equal(quickAlive({ ...me, beat: now - 120_000 }), 'ask');
    assert.equal(quickAlive({ ...me, pid: 2 ** 30 }), false);
    assert.equal(quickAlive({ ...me, pid: 2 ** 30, state: 'running', childPid: 5, startedAt: now }), 'ask');
    const snap = (...xs) => new Map(xs.map((x) => [x.p, x]));
    assert.equal(snapAlive({ ...me, pid: 9 }, snap({ p: 9, s: now - 1000 })), true);
    assert.equal(snapAlive({ ...me, pid: 9 }, snap({ p: 9, s: now - 900_000 })), false);
    const run = { ...me, pid: 9, state: 'running', childPid: 5, childStart: now };
    assert.equal(snapAlive(run, snap({ p: 7, pp: 5, s: now + 100 })), true);
    assert.equal(snapAlive(run, snap({ p: 7, pp: 5, s: now - 900_000 })), false);
});

test('機器忙就不開跑', async (t) => {
    const box = sandbox(t);
    const r = await start(box, 'T-1', ['node', 'job.mjs', 'a', '100'], ['--mem-min', '99999', '--max-wait', '0.05'], NOLIST).done;
    assert.equal(r.code, 75); assert.match(r.text, /機器忙/); assert.deepEqual(box.out(), []);
});

test('沒走排隊的整套也會等', async (t) => {
    const box = sandbox(t);
    fs.writeFileSync(path.join(box.dir, 'vitest.mjs'), 'setInterval(() => {}, 1000);');
    const x = spawn(process.execPath, [path.join(box.dir, 'vitest.mjs'), 'run', '--maxWorkers=4']);
    t.after(() => x.kill());
    const r = start(box, 'T-1', ['node', 'job.mjs', 'a', '100'], [], { BUTLER_HEAVY_IGNORE_OUTSIDE: '' });
    t.after(() => r.c.kill());
    await until('偵測到沒走排隊的那一套', () => new RegExp(`沒走排隊.*pid ${x.pid}\\D`).test(r.text()), r);
    assert.deepEqual(box.out(), []);
});

test('串接指令、預設 workers、巢狀呼叫不會自己等自己', async (t) => {
    const box = sandbox(t);
    fs.writeFileSync(path.join(box.dir, 'w.mjs'), 'console.log("W=" + process.env.VITEST_MAX_WORKERS)');
    const r = await start(box, 'T-1', [`node w.mjs && node "${TOOL}" run --task T-1 -- node job.mjs in 50`]).done;
    assert.equal(r.code, 0); assert.match(r.text, /W=4/); assert.deepEqual(box.out(), ['S in', 'E in']);
});

test('用法錯 → 2,不跑', async (t) => {
    const box = sandbox(t);
    assert.equal((await start(box, 'abc', ['node', 'job.mjs', 'a', '1']).done).code, 2);
    assert.equal((await start(box, 'T-1', ['node', 'job.mjs', 'a', '1'], ['--nope', '1']).done).code, 2);
    assert.deepEqual(box.out(), []);
});

test('開跑門檻:依電腦大小,設定檔可改', () => {
    const gb = (n) => n * 2 ** 30;
    assert.deepEqual([8, 16, 32, 64, 128].map((n) => defaultMemMin(gb(n))), [2, 3.2, 6.4, 12, 12]);
    assert.deepEqual(limits('', gb(16)), { cpuMax: 70, memMin: 3.2 });
    assert.deepEqual(limits('auto_switch=on\r\nheavy_mem_min=5\r\nheavy_cpu_max = 85\r\n', gb(16)), { cpuMax: 85, memMin: 5 });
    assert.deepEqual(limits('#heavy_mem_min=5\nheavy_mem_min=abc', gb(16)), { cpuMax: 70, memMin: 3.2 });
});

test('heavyKind:整套與帶篩選的分辨', () => {
    const v = '"C:\\Program Files\\nodejs\\node.exe" "D:\\x y\\node_modules\\vitest\\vitest.mjs"';
    for (const s of ['run', 'run --maxWorkers=4', 'run --maxWorkers 4', '', 'run --project packages/app']) assert.equal(heavyKind(`${v} ${s}`), '整套測試', s);
    for (const s of ['run tests/a.test.ts', 'run --maxWorkers 4 w-flow', 'related src/a.ts', 'list', 'watch', '--version']) assert.equal(heavyKind(`${v} ${s}`), null, s);
    const tsc = 'node "C:\\r\\node_modules\\typescript\\bin\\tsc"';
    assert.equal(heavyKind(`${tsc} --noEmit -p tsconfig.json`), '整個專案型別檢查');
    assert.equal(heavyKind(`${tsc} --version`), null);
    assert.equal(heavyKind('node C:\\r\\node_modules\\vitest\\dist\\workers\\forks.js'), null);
    assert.equal(heavyKind('node server.js'), null);
});
});
