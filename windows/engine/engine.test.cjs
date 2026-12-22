'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
const { once } = require('node:events');
const { createEngine } = require('./engine.cjs');

const targets = { SG: 'Asia/Singapore', JP: 'Asia/Tokyo', KR: 'Asia/Seoul' };
const auto = { auto: true };
const before = 'Pacific Standard Time_dstoff';

function setup(t, nativeTunnel = false) {
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'tzsync-test-'));
  t.after(() => fs.rmSync(dataDir, { recursive: true, force: true }));
  const f = {
    time: 1_800_000_000_000, dataDir, backup: path.join(dataDir, 'original.json'),
    cc: 'SG', ip: '1.2.3.4', calls: [], system: before, writes: [], launches: [],
    os: {
      async read() { return f.system; },
      async write(id) { f.writes.push(id); f.system = id; },
      async launch(env) { f.launches.push(env); }
    },
    async query(url, port, timeout, signal) {
      f.calls.push({ url, port });
      assert.ok(timeout <= 7000);
      if (new URL(url).hostname === 'chatgpt.com') {
        if (f.trace) return f.trace(signal);
        return 'ip=' + f.ip + '\r\nloc=' + f.cc + '\r\n';
      }
      if (f.geo) return f.geo(url);
      return JSON.stringify({ ip: f.ip, country_code: f.cc, timezone: targets[f.cc] });
    },
    open() {
      return createEngine({ dataDir }, { now: () => f.time, os: f.os, request: nativeTunnel ? undefined : f.query });
    }
  };
  f.app = f.open();
  return f;
}

test('only loopback proxy CONNECT, no direct fallback on rejection', async t => {
  const f = setup(t, true);
  const s = http.createServer(), hits = [];
  s.on('connect', (req, socket) => {
    hits.push(req.url);
    socket.end('HTTP/1.1 403 Forbidden\r\n\r\n');
  });
  s.listen(0, '127.0.0.1');
  t.after(() => s.close());
  await once(s, 'listening');
  const port = s.address().port;
  for (let i = 0; i < 2; i++) {
    const result = await f.app.check({ auto: true, port });
    assert.match(result.error, new RegExp('127.0.0.1:' + port));
    assert.equal(result.verified, false);
  }
  assert.deepEqual(hits, ['chatgpt.com:443', 'chatgpt.com:443']);
  assert.equal(f.writes.length, 0);
});

test('rejects arbitrary host, command fragments, out-of-range port and interval', async t => {
  const f = setup(t);
  for (const port of [0, 65536, -1, 3.5, {}, null, '1082&dir', 'example.com:1082']) {
    await assert.rejects(f.app.check({ port }), /端口/);
  }
  for (const interval of [0, '60', 59, 3601, null]) await assert.rejects(f.app.check({ interval }), /间隔/);
  assert.equal(f.calls.length, 0);
});

test('all allowed exits, read-only by default, no IP in history', async t => {
  const f = setup(t);
  for (const [cc, zone] of Object.entries(targets)) {
    f.cc = cc;
    for (const options of [{}, { auto: 'true' }]) {
      const s = await f.app.check(options);
      assert.equal(s.zone, zone);
      assert.equal(s.country, cc);
      assert.equal(s.system, before);
      assert.equal(s.verified, true);
      assert.equal(s.error, '');
      assert.equal(s.canRestore, false);
    }
  }
  assert.equal(f.writes.length, 0);
  assert.equal(fs.existsSync(f.backup), false);
  assert.equal(f.calls.every(c => c.port === 1082), true);
  assert.equal(f.open().getState().zone, '');
  assert.equal(f.open().getState().history.length, 3);
  assert.equal(fs.readFileSync(path.join(f.dataDir, 'zone-history.json'), 'utf8').includes(f.ip), false);
});

test('IPv6 normalization, nested timezone, rate-limit cooldown and mapped IPv4', async t => {
  const f = setup(t);
  f.ip = '2606:4700:4700::1111';
  f.geo = url => {
    if (url.includes('api.ip.sb')) throw Error('HTTP 429');
    return JSON.stringify({ ip: '2606:4700:4700:0:0:0:0:1111', country_code: f.cc, timezone: { id: targets.SG } });
  };
  assert.equal((await f.app.check()).source, 'ipwho.is');
  assert.equal((await f.app.check()).source, 'ipwho.is');
  assert.equal(f.calls.filter(x => x.url.includes('api.ip.sb')).length, 1);
  f.ip = '::ffff:1.2.3.4';
  f.geo = () => JSON.stringify({ ip: '1.2.3.4', country: 'SG', timezone: targets.SG });
  assert.equal((await f.app.check()).ip, '1.2.3.4');
});

test('fails closed for wrong country, private, ambiguous or malformed trace', async t => {
  const f = setup(t);
  for (const [ip, cc] of [
    ['127.0.0.1', 'SG'], ['1.2.3.4', 'HK'], ['', 'JP'], ['::ffff:192.168.1.1', 'SG'],
    ['10.3.1.1', 'KR'], ['1.2.3.4\nip=1.2.3.4', 'SG'], ['fe80::2', 'JP'], ['198.18.0.5', 'SG']
  ]) {
    f.ip = ip;
    f.cc = cc;
    const s = await f.app.check(auto);
    assert.equal(s.verified, false);
    assert.equal(s.zone, '');
    assert.ok(s.error);
  }
  assert.ok(f.calls.every(c => c.url.includes('chatgpt.com')));
  assert.deepEqual(f.writes, []);
});

test('no agreement on invalid JSON, service errors, region conflict or different time zone', async t => {
  const f = setup(t);
  for (const override of [null, { success: false }, { error: true }, { country_code: 'KR' }, { timezone: targets.JP }]) {
    f.geo = () => override ? JSON.stringify({ ip: f.ip, country_code: 'SG', timezone: targets.SG, ...override }) : '??';
    const s = await f.app.check(auto);
    assert.equal(s.verified, false);
    assert.equal(s.zone, '');
    assert.ok(s.error);
  }
  assert.deepEqual(f.writes, []);
});

test('split route reference requires at least two sources agreeing on a single alternate IP', async t => {
  const f = setup(t);
  const geo = (ip, country = 'SG') => JSON.stringify({ ip, country_code: country, timezone: targets[country] });
  f.geo = url => url.includes('api.ip.sb') ? geo('1.2.3.5') : '{}';
  assert.equal((await f.app.check(auto)).zone, '');
  f.geo = url => geo(url.includes('api.ip.sb') ? '1.2.3.5' : '1.2.3.6');
  assert.equal((await f.app.check(auto)).zone, '');
  f.geo = url => geo('1.2.3.5', url.includes('api.ip.sb') ? 'JP' : 'SG');
  assert.equal((await f.app.check(auto)).zone, '');
  f.geo = () => geo('1.2.3.5');
  for (let i = 0; i < 2; i++) {
    const s = await f.app.check(auto);
    assert.equal(s.zone, targets.SG);
    assert.equal(s.verified, false);
    assert.match(s.error, /仅供参考/);
    assert.equal(s.ip, f.ip);
  }
  await assert.rejects(f.app.terminal(), /IP 不一致/);
  f.geo = undefined;
  assert.equal((await f.app.check(auto)).verified, true);
  assert.equal(f.writes.length, 0);
  assert.equal(f.launches.length, 0);
});

test('isolated terminal, stale and changed port guards', async t => {
  const f = setup(t);
  const env = { ...process.env };
  await assert.rejects(f.app.terminal());
  await f.app.check({ port: '7897' });
  await assert.rejects(f.app.terminal({ port: 1082 }));
  await f.app.terminal({ port: 7897 });
  const child = f.launches[0];
  assert.equal(child.TZ, targets.SG);
  for (const key of ['HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY']) {
    assert.equal(child[key], 'http://127.0.0.1:7897');
    assert.equal(Object.keys(child).filter(x => x.toUpperCase() === key).length, 1);
  }
  assert.deepEqual({ ...process.env }, env);
  f.time += 90000;
  await assert.rejects(f.app.terminal({ port: 7897 }));
  assert.equal(f.launches.length, 1);
});

test('needs independent auto confirmations and resets on failure, sleep or port change', async t => {
  const f = setup(t);
  await f.app.check();
  await Promise.all([f.app.check(auto), f.app.check(auto)]);
  assert.equal(f.calls.length, 4);
  f.time += 90001;
  await f.app.check(auto);
  f.cc = 'JP';
  await f.app.check(auto);
  f.trace = () => { throw Error('offline'); };
  assert.equal((await f.app.check(auto)).zone, '');
  f.trace = undefined;
  await f.app.check(auto);
  await f.app.check({ auto: true, port: 7897, interval: 3600 });
  assert.equal(f.writes.length, 0);
  f.time += 3600000;
  await f.app.check({ auto: true, port: 7897, interval: 3600 });
  assert.deepEqual(f.writes, ['Tokyo Standard Time']);
});

test('cancels old probe on disable instead of applying stale results', async t => {
  const f = setup(t);
  await f.app.check(auto);
  const { promise, resolve } = Promise.withResolvers();
  f.trace = signal => new Promise((_, reject) => {
    signal.addEventListener('abort', () => reject(Error('cancelled')), { once: true });
    resolve();
  });
  const old = f.app.check(auto);
  await promise;
  f.app.invalidate();
  await old;
  assert.equal(f.app.getState().zone, '');
  assert.equal(f.writes.length, 0);
});

test('backup exists before writes, survives switches and restart, restores original DST flag', async t => {
  const f = setup(t);
  const write = f.os.write;
  f.os.write = async id => {
    assert.equal(JSON.parse(fs.readFileSync(f.backup)).Original, before);
    await write(id);
  };
  for (const cc of ['SG', 'SG', 'SG', 'JP', 'JP', 'KR', 'KR']) {
    f.cc = cc;
    const s = await f.app.check(auto);
    assert.equal(s.error, '');
  }
  assert.deepEqual(f.writes, ['Singapore Standard Time', 'Tokyo Standard Time', 'Korea Standard Time']);
  const app = f.open();
  assert.equal(app.getState().canRestore, true);
  assert.equal(app.getState().original, before);
  assert.equal((await app.restore()).system, before);
  assert.equal(fs.existsSync(f.backup), false);
  await assert.rejects(app.restore());
});

test('external change blocks auto and restore even if reverting to a previous node', async t => {
  const f = setup(t);
  for (const cc of ['SG', 'SG', 'JP', 'JP']) {
    f.cc = cc;
    await f.app.check(auto);
  }
  f.system = 'Singapore Standard Time';
  for (let i = 0; i < 2; i++) assert.match((await f.app.check(auto)).error, /外部变更/);
  await assert.rejects(f.app.restore(), /其他程序/);
  assert.equal(f.writes.length, 2);
  assert.equal(f.app.getState().canRestore, true);
});

test('corrupt backup blocks writes, including restore', async t => {
  const f = setup(t);
  for (const raw of ['{', JSON.stringify({ Original: 'bad/id', Previous: 'UTC', Intended: 'Tokyo Standard Time' })]) {
    fs.writeFileSync(f.backup, raw);
    for (let i = 0; i < 2; i++) assert.match((await f.app.check(auto)).error, /还原点无效/);
    await assert.rejects(f.app.restore(), /还原点无效/);
  }
  assert.equal(f.writes.length, 0);
});

test('permission failure and failed readback both leave a recoverable journal', async t => {
  const f = setup(t);
  for (const write of [async () => { throw Error('denied'); }, async () => {}]) {
    f.os.write = write;
    await f.app.check(auto);
    const s = await f.app.check(auto);
    assert.match(s.error, /denied|复核不一致/);
    assert.equal(s.canRestore, true);
    assert.equal((await f.app.restore()).system, before);
    assert.equal(fs.existsSync(f.backup), false);
  }
});

test('stale probe across sleep and wall-clock reversal is rejected', async t => {
  const f = setup(t);
  for (const delta of [-2000, 91000]) {
    f.trace = () => { f.time += delta; return 'ip=1.2.3.4\nloc=SG'; };
    assert.equal((await f.app.check(auto)).zone, '');
  }
  assert.equal(f.writes.length, 0);
});

test('Windows command adapter uses absolute system paths, preserves DST, isolates the cmd environment', async t => {
  // Execute the actual CJS adapter with a fake child_process. No system tool is ever invoked.
  const vm = require('node:vm');
  const f = setup(t);
  const root = 'C:\\Windows', dir = root + '\\System32';
  const commands = [];
  function execFile(file, args, options, callback) {
    commands.push({ file, args, options });
    let output = '';
    if (file === dir + '\\reg.exe') {
      const flag = Number(f.system.endsWith('_dstoff'));
      output = '  DynamicDaylightTimeDisabled    REG_DWORD    0x' + flag + '\r\n';
    } else if (file === dir + '\\tzutil.exe') {
      if (args[0] === '/g') output = '\uFEFF' + f.system.replace(/_dstoff$/, '') + '\r\n';
      else if (args[0] === '/s') f.system = args[1];
      else throw Error('invalid tzutil arguments');
    } else if (file !== dir + '\\WindowsPowerShell\\v1.0\\powershell.exe') {
      throw Error('unexpected child process');
    }
    callback(null, { stdout: Buffer.from(output, 'utf16le') });
  }
  const fake = { exports: {} };
  const env = { SystemRoot: root, TZ: 'old', hTtPs_pRoXy: 'old', PATH: 'ignored' };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, 'engine.cjs'), 'utf8'), {
    module: fake, process: { env, platform: 'win32' }, AbortController, URL,
    require(name) {
      if (name === 'node:child_process') return { execFile };
      if (name === 'node:path') return { ...path, join(base, ...parts) {
        return base.startsWith(root) ? path.win32.join(base, ...parts) : path.join(base, ...parts);
      }};
      return require(name);
    }
  });
  const app = fake.exports.createEngine({ dataDir: f.dataDir }, { request: f.query });
  assert.equal((await app.check(auto)).system, before);
  const result = await app.check(auto);
  assert.equal(result.original, before);
  assert.equal(result.system, 'Singapore Standard Time');
  await app.terminal();
  const terminal = commands.at(-1);
  assert.match(terminal.file, /powershell\.exe$/);
  assert.equal(terminal.options.env.TZ, 'Asia/Singapore');
  assert.equal(terminal.options.env.hTtPs_pRoXy, undefined);
  assert.equal(terminal.options.env.HTTPS_PROXY, 'http://127.0.0.1:1082');
  assert.equal(env.TZ, 'old');
  assert.equal((await app.restore()).system, before);
  assert.ok(commands.every(c => c.options.cwd === dir && c.options.windowsHide && !c.options.shell));
  assert.deepEqual(commands.filter(c => c.args[0] === '/s').map(c => c.args[1]), ['Singapore Standard Time', before]);
});

test('a transient trace timeout may retry once but cannot count as a second observation', async t => {
  const f = setup(t);
  let count = 0;
  f.trace = () => {
    if (++count === 1) throw Object.assign(Error('timeout'), { transient: true });
    return 'ip=1.2.3.4\nloc=SG';
  };
  assert.equal((await f.app.check(auto)).verified, true);
  assert.equal(count, 2);
  assert.equal(f.writes.length, 0);
  f.trace = () => { ++count; throw Object.assign(Error('timeout'), { transient: true }); };
  assert.equal((await f.app.check(auto)).verified, false);
  assert.equal(count, 4);
  assert.equal(f.writes.length, 0);
});
