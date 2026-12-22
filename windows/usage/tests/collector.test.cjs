'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { zstdCompressSync } = require('node:zlib');
const { DatabaseSync } = require('node:sqlite');
const { readCached, refresh, query } = require('../collector.cjs');
const { sha } = require('../common.cjs');

const boundary = Date.parse('2026-10-31T16:00:00Z');
const base = () => ({
  daily: [{ period: '2026-10-31', totalTokens: 37, totalCost: 90, modelBreakdowns: [
    { modelName: 'k3', inputTokens: 10, outputTokens: 5, cacheCreationTokens: 2,
      cacheReadTokens: 20, missingPricing: true }
  ] }],
  monthly: [{ period: '2026-10', totalTokens: 37 }], totals: { totalTokens: 37 }
});
const noData = () => ({ daily: [], monthly: [], totals: { totalTokens: 0 } });
function setup(t) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), '用量 测试-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const dataDir = path.join(home, 'state');
  const opts = { home, dataDir };
  const run = (report = base()) => refresh(opts, () => report);
  const put = (name, data) => {
    const file = path.join(home, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, data);
    return file;
  };
  function session(name, ...items) {
    const frames = items.map(([id, time, n]) => {
      const message = { id, text: 'private-text', source: { model: 'glm-5.3', kind: 'model', provider: 'private-route' } };
      const usage = n == null ? null : { inputTokens: n - 3, outputTokens: 2, cacheReadTokens: 1, totalTokens: n };
      return zstdCompressSync(JSON.stringify({ type: 'assistant/message', time, data: { message, usage } }) + '\n');
    });
    return put('.dsh/sessions/' + name + '/session.v4.jsonl.zstd', Buffer.concat(frames));
  }
  return { opts, run, session, put };
}

test('ccusage Windows x64 official archive payload and version hash', () => {
  const file = fs.readFileSync(path.join(__dirname, '../ccusage.exe'));
  assert.equal(sha(file), '4815865722e54f72699c9111ff7312633e41f47b0f2f849a7487a03b09d164fd');
  assert.equal(file.readUInt16LE(file.readUInt32LE(60) + 4), 0x8664);
});

test('first run is empty and snapshots exclude cost data', t => {
  const { opts, run } = setup(t);
  assert.equal(readCached(opts).status.state, 'idle');
  assert.equal(run(noData()).status.state, 'success');
  const result = run();
  assert.equal(result.status.state, 'success');
  assert.deepEqual(result.data.kpi, { input: 10, output: 5, cacheCreate: 2, cacheRead: 20, totalTokens: 37 });
  assert.equal(result.data.metadata.timezone, 'Asia/Shanghai');
  assert.doesNotMatch(JSON.stringify(result), /cost|pricing/i);
  assert.deepEqual(readCached(opts).data, result.data);
  const notices = base();
  notices.daily[0].modelBreakdowns.push({ modelName: '<synthetic>', outputTokens: 0 });
  assert.deepEqual(run(notices).data.daily, result.data.daily);
});

test('inconsistent sections, invalid counts or injection-like model names preserve valid data', t => {
  const { run } = setup(t);
  const { data } = run();
  for (const change of [
    r => r.daily.push(...r.daily), r => r.monthly.push(...r.monthly), r => r.monthly.pop(),
    r => r.monthly[0].totalTokens++, r => r.daily[0].modelBreakdowns.pop(), r => r.totals.totalTokens--,
    r => { r.daily[0].period = '2026-02-30'; },
    ...[-1, NaN, true, 1.5, null].map(n => r => { r.daily[0].modelBreakdowns[0].inputTokens = n; }),
    ...['__proto__', '<img>'].map(n => r => { r.daily[0].modelBreakdowns[0].modelName = n; })
  ]) {
    const raw = base();
    change(raw);
    const result = run(raw);
    assert.equal(result.status.state, 'failed');
    assert.deepEqual(result.data, data);
  }
  assert.deepEqual(run(noData()).data, data);
});

test('Windows VC runtime and command errors are safe to display', t => {
  const { opts } = setup(t);
  for (const status of [0xc0000135, -1073741515, 1]) {
    const { status: out } = refresh(opts, () => { throw Object.assign(new Error('private-text'), { status }); });
    assert.equal(out.errorCode, status === 1 ? 'ccusage' : 'missingRuntime');
    if (status !== 1) assert.match(out.message, /Visual C\+\+/);
    assert.doesNotMatch(JSON.stringify(out), /private-/);
  }
});

test('Harness multi-frame zstd, month boundary, replay, no-usage messages and cache repair', t => {
  const { opts, session, run } = setup(t);
  const first = ['private-id-1', boundary - 1, 10];
  const file = session('private-a', first, ['private-id-2', boundary, 20], ['private-id-3', boundary, null]);
  session('private-b', first);
  const result = run();
  assert.equal(result.status.state, 'success');
  assert.deepEqual(result.data.daily, [
    { date: '2026-10-31', models: { k3: 37, 'glm-5.3': 10 } },
    { date: '2026-11-01', models: { 'glm-5.3': 20 } }
  ]);
  assert.deepEqual(result.data.monthly, [{ period: '2026-10', totalTokens: 47 }, { period: '2026-11', totalTokens: 20 }]);
  assert.deepEqual(result.data.kpi, { input: 34, output: 9, cacheCreate: 2, cacheRead: 22, totalTokens: 67 });
  assert.equal(result.data.metadata.sources[1].unquantifiedResponses, 1);
  const cache = path.join(opts.dataDir, 'usage-harness-v1.json');
  assert.doesNotMatch(fs.readFileSync(cache, 'utf8'), /private-|\.zstd/);
  assert.deepEqual(run().data.daily, result.data.daily);
  fs.writeFileSync(cache, '{');
  assert.deepEqual(run().data.daily, result.data.daily);
  fs.unlinkSync(file);
  assert.equal(run().data.kpi.totalTokens, 47);
  session('private-c', ['private-id-1', boundary - 1, 11]);
  assert.equal(run().status.state, 'failed');
  assert.equal(run().data.kpi.totalTokens, 47);
});

test('lost sources, corrupted compressed data and valid revisions', t => {
  const { session, run } = setup(t);
  const file = session('a', ['one', boundary, 10]);
  const first = run();
  assert.equal(run(noData()).status.errorCode, 'sourceMissing');
  fs.writeFileSync(file, 'broken');
  assert.deepEqual(run().data, first.data);
  fs.unlinkSync(file);
  assert.equal(run().status.errorCode, 'sourceMissing');
  session('a', ['one', boundary, 9]);
  assert.equal(run().data.kpi.totalTokens, 46);
});

function varint(n) {
  return n < 128 ? Buffer.from([n]) : Buffer.concat([Buffer.from([128 | (n & 127)]), varint(Math.floor(n / 128))]);
}
function proto(k, v) {
  if (typeof v === 'number') return Buffer.concat([varint(k * 8), varint(v)]);
  const bytes = Buffer.from(v);
  return Buffer.concat([varint(k * 8 + 2), varint(bytes.length), bytes]);
}
test('Antigravity model labels, replay IDs and exact-only reasoning attribution', t => {
  const { opts, run } = setup(t);
  const folder = path.join(opts.home, '.gemini/antigravity/conversations');
  fs.mkdirSync(folder, { recursive: true });
  const file = path.join(folder, 'private-a.db');
  const generation = (code, field, name, label) =>
    proto(1, Buffer.concat([proto(3, code), proto(field, name), proto(21, label)]));
  const legacy = 'model_placeholder_m535', native = 'gemini-4-neon-tiered-high';
  const db = new DatabaseSync(file);
  db.exec('CREATE TABLE gen_metadata(data BLOB); CREATE TABLE steps(metadata BLOB);');
  const insert = db.prepare('INSERT INTO gen_metadata VALUES (?)');
  insert.run(generation(91, 20, proto(2, legacy.toUpperCase()), 'Gemini 4 Neon (XHigh)'));
  insert.run(generation(92, 19, native, 'Gemini 4 Neon (High)'));
  const steps = db.prepare('INSERT INTO steps VALUES (?)');
  for (const code of [91, 92]) {
    const receipt = Buffer.concat([proto(1, code), proto(2, 10), proto(3, 8), proto(5, 20),
      proto(9, 3), proto(10, 5), proto(11, 'private-id-' + code)]);
    steps.run(Buffer.concat([proto(1, proto(1, boundary / 1000 - 2)), proto(8, proto(1, boundary / 1000 - 1)), proto(9, receipt)]));
  }
  db.close();
  fs.copyFileSync(file, path.join(folder, 'private-b.db'));
  const r = base();
  r.daily[0].modelBreakdowns = [legacy, native].map(modelName => ({ modelName, inputTokens: 10, outputTokens: 5, cacheReadTokens: 20 }));
  for (const row of [r.daily[0],r.monthly[0],r.totals]) row.totalTokens = 76;
  for (let i = 0; i < 2; i++) {
    const { data, status } = run(r);
    assert.equal(status.state, 'success');
    assert.deepEqual(data.metadata.modelAliases, { [legacy]: 'Gemini 4 Neon (XHigh)', [native]: 'Gemini 4 Neon (High)' });
    assert.deepEqual(data.daily[0].models, { [legacy]: 38, [native]: 38 });
    assert.equal(data.kpi.output, 16);
    assert.equal(data.kpi.totalTokens, 76);
  }
  assert.doesNotMatch(fs.readFileSync(path.join(opts.dataDir, 'usage-antigravity-v1.json'), 'utf8'), /private-/);
  r.daily[0].modelBreakdowns[0].inputTokens++;
  assert.equal(run(r).data.daily[0].models['未归属模型'], 5);
});

test('worker threads coalesce concurrent jobs and report a missing binary', async t => {
  const { opts } = setup(t);
  const dir = path.join(opts.home, 'worker');
  fs.mkdirSync(dir);
  for (const file of fs.readdirSync(path.join(__dirname, '..'))) {
    if (file.endsWith('.cjs')) fs.copyFileSync(path.join(__dirname, '..', file), path.join(dir, file));
  }
  const worker = require(path.join(dir, 'collector.cjs'));
  const first = worker.collect(opts);
  assert.equal(first, worker.collect(opts));
  assert.equal((await first).status.errorCode, 'ccusage');
});

const binary = process.env.TZSYNC_TEST_CCUSAGE;
test('isolated offline ccusage CLI with Codex, Claude, Kimi and Harness', { skip: !binary }, t => {
  const { opts, put, session } = setup(t);
  const home = opts.home;
  const env = { HOME: home, USERPROFILE: home, PATH: process.env.PATH, USER: 'test',
    APPDATA: path.join(home, 'AppData/Roaming'), LOCALAPPDATA: path.join(home, 'AppData/Local'),
    CLAUDE_CONFIG_DIR: path.join(home, '.claude'), CODEX_HOME: path.join(home, '.codex'),
    KIMI_DATA_DIR: path.join(home, '.kimi'), TEMP: home, TMP: home, TMPDIR: home };
  if (process.env.SystemRoot) env.SystemRoot = process.env.SystemRoot;
  const execute = () => refresh(opts, () => query(path.resolve(binary), opts.dataDir, env));
  assert.equal(execute().data.kpi.totalTokens, 0);
  const lines = (...events) => events.map(e => JSON.stringify(e)).join('\n') + '\n';
  const instant = new Date(boundary).toISOString();
  const id = '12345678-abcd-1234-1234-123456789abc';
  const counts = { input_tokens: 20, cached_input_tokens: 8, output_tokens: 7, reasoning_output_tokens: 2, total_tokens: 27 };
  put('.codex/sessions/2026/10/31/rollout-2026-10-31T16-00-00-' + id + '.jsonl', lines(
    { type: 'session_meta', timestamp: instant, payload: { id, timestamp: instant, cwd: home } },
    { type: 'turn_context', timestamp: instant, payload: { model: 'gpt-5.4' } },
    { type: 'event_msg', timestamp: instant, payload: { type: 'token_count', info: { total_token_usage: counts, last_token_usage: counts } } }
  ));
  put('.claude/projects/test/run.jsonl', lines({ timestamp: new Date(boundary - 1).toISOString(), type: 'assistant', requestId: 'r1',
    message: { id: 'm1', type: 'message', role: 'assistant', model: 'claude-haiku-4-5',
      usage: { input_tokens: 8, output_tokens: 3, cache_creation_input_tokens: 4, cache_read_input_tokens: 5 } } }));
  put('.kimi/sessions/work/session-new/agents/main/wire.jsonl', lines({ type: 'usage.record', agentId: 'main', model: 'kimi-code/k3',
    usage: { inputOther: 100, output: 5, inputCacheRead: 20, inputCacheCreation: 2 }, usageScope: 'turn', time: boundary }));
  session('copy-a', ['msg', boundary, 10]);
  session('copy-b', ['msg', boundary, 10]);
  const result = execute();
  assert.equal(result.status.state, 'success');
  assert.equal(result.data.kpi.totalTokens, 184);
  assert.deepEqual(result.data.daily, [
    { date: '2026-10-31', models: { 'claude-haiku-4-5': 20 } },
    { date: '2026-11-01', models: { 'gpt-5.4': 27, k3: 127, 'glm-5.3': 10 } }
  ]);
  assert.equal(fs.readdirSync(opts.dataDir).some(f => /^usage-empty-/.test(f)), false);
});
