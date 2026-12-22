'use strict';

const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const https = require('node:https');
const tls = require('node:tls');
const net = require('node:net');
const { randomUUID } = require('node:crypto');
const execFile = require('node:util').promisify(require('node:child_process').execFile);

const destinations = new Map([
  ['SG', { zone: 'Asia/Singapore', system: 'Singapore Standard Time' }],
  ['JP', { zone: 'Asia/Tokyo', system: 'Tokyo Standard Time' }],
  ['KR', { zone: 'Asia/Seoul', system: 'Korea Standard Time' }]
]);
const traceURL = 'https://chatgpt.com/cdn-cgi/trace';
const sources = [
  'https://api.ip.sb/geoip', 'https://ipwho.is/', 'https://get.geojs.io/v1/ip/geo.json',
  'https://ipapi.co/json/', 'https://ipinfo.io/json'
];
const freshMs = 90_000;
const emptyExit = { verified: false, zone: '', country: '', ip: '', source: '', checkedAt: 0 };

function validatePort(port) {
  if (typeof port === 'string' && /^\d{1,5}$/.test(port)) port = Number(port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw Error('代理端口须为 1 到 65535 的整数。');
  return port;
}

function transient(message) {
  return Object.assign(Error(message), { transient: true });
}

// Every request gets a new CONNECT tunnel. The HTTPS agent can only wrap that socket.
function load(url, port, timeout, signal) {
  const { hostname, pathname } = new URL(url);
  const target = hostname + ':443';
  return new Promise((resolve, reject) => {
    let tunnel, secure, get, closed = false;
    const connect = http.request({
      host: '127.0.0.1', port, method: 'CONNECT', path: target, agent: false,
      headers: { Host: target }
    });
    const cancel = () => finish(Error('检测已取消'));
    const deadline = setTimeout(() => finish(transient('连接超时')), timeout);
    function finish(error, data) {
      if (closed) return;
      closed = true;
      clearTimeout(deadline);
      signal.removeEventListener('abort', cancel);
      get?.destroy();
      secure?.destroy();
      tunnel?.destroy();
      connect.destroy();
      if (error) reject(error);
      else resolve(data);
    }
    signal.addEventListener('abort', cancel, { once: true });
    connect.once('error', () => finish(Error('无法连接本地 HTTP 代理')));
    connect.once('connect', (response, socket, head) => {
      if (closed) return socket.destroy();
      tunnel = socket;
      tunnel.on('error', () => finish(transient('代理连接中断')));
      if (response.statusCode !== 200 || head.length) return finish(Error('代理拒绝连接'));
      const agent = new https.Agent({ keepAlive: false });
      agent.createConnection = () => {
        secure = tls.connect({
          socket, servername: hostname, rejectUnauthorized: true, minVersion: 'TLSv1.2',
          ALPNProtocols: ['http/1.1']
        });
        return secure;
      };
      get = https.get({
        hostname, path: pathname, agent,
        headers: { 'Cache-Control': 'no-cache', 'User-Agent': 'TZSync (Windows)', Connection: 'close' }
      }, res => {
        res.on('error', () => finish(transient('读取响应失败')));
        if (res.statusCode !== 200) return finish(Error('HTTP ' + res.statusCode));
        const chunks = [];
        let size = 0;
        res.on('data', chunk => {
          size += chunk.length;
          if (size > 65536) return finish(Error('响应过长'));
          chunks.push(chunk);
        });
        res.once('end', () => {
          if (res.complete) finish(null, Buffer.concat(chunks).toString('utf8'));
          else finish(transient('响应不完整'));
        });
      });
      get.on('error', () => finish(Error('HTTPS 连接失败')));
    });
    if (signal.aborted) return cancel();
    connect.end();
  });
}

function publicIP(ip) {
  if (typeof ip !== 'string' || ip.includes('%')) return '';
  if (net.isIPv6(ip)) {
    const v6 = new URL('https://[' + ip + ']').hostname.slice(1, -1);
    const mapped = /^::ffff:([a-f0-9]+):([a-f0-9]+)$/.exec(v6);
    if (!mapped) return /^[23][a-f0-9]{3}:/.test(v6) && !v6.startsWith('2001:db8:') ? v6 : '';
    ip = mapped.slice(1).flatMap(s => [parseInt(s, 16) >> 8, parseInt(s, 16) & 255]).join('.');
  }
  if (!net.isIPv4(ip)) return '';
  const [a, b, c] = ip.split('.').map(Number);
  if (!a || a === 10 || a === 127 || a >= 224 || (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b <= 31) || (a === 100 && b >= 64 && b <= 127) ||
      (a === 192 && (b === 168 || (b === 0 && [0, 2].includes(c)))) ||
      (a === 198 && (b === 18 || b === 19 || (b === 51 && c === 100))) ||
      (a === 203 && b === 0 && c === 113)) return '';
  return ip;
}

async function detect(port, signal, request, cooldown) {
  const deadline = Date.now() + 25_000;
  const read = url => request(url, port, Math.min(7000, Math.max(1, deadline - Date.now())), signal);
  let trace;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      trace = await read(traceURL);
      break;
    } catch (e) {
      if (attempt === 0 && e.transient && !signal.aborted && Date.now() < deadline) continue;
      throw Error('ChatGPT 检测失败（' + e.message + '），请核对 127.0.0.1:' + port + ' 和分流。');
    }
  }
  const fields = key => trace.split(/\r?\n/).filter(x => x.startsWith(key + '=')).map(x => x.slice(key.length + 1).trim());
  const ips = fields('ip'), countries = fields('loc');
  const ip = publicIP(ips[0]), country = countries[0], entry = destinations.get(country);
  if (ips.length !== 1 || countries.length !== 1 || !ip || !entry)
    throw Error('ChatGPT 出口未知或不在 SG / JP / KR 节点池中。');
  const agreement = new Map();
  let conflict = false;
  for (const url of sources) {
    if (signal.aborted || Date.now() >= deadline) break;
    if (cooldown.get(url) > Date.now()) continue;
    try {
      const data = JSON.parse(await read(url));
      if (!data || data.error || (data.success !== undefined && data.success !== true)) continue;
      const zone = typeof data.timezone === 'string' ? data.timezone : data.timezone?.id;
      const other = publicIP(data.ip);
      const code = data.country_code || data.country;
      if (!other || !zone || !code) continue;
      if (code !== country || zone !== entry.zone) {
        conflict = true;
        continue;
      }
      const source = new URL(url).hostname;
      if (other === ip) return { verified: true, ip, country, zone, source };
      if (!agreement.has(other)) agreement.set(other, []);
      agreement.get(other).push(source);
    } catch (e) {
      if (!signal.aborted && /^HTTP (403|429)$/.test(e.message)) cooldown.set(url, Date.now() + 900_000);
    }
  }
  // A single alternate IP confirmed by independent providers is useful for the clock only.
  if (!conflict && agreement.size === 1) {
    const matching = agreement.values().next().value;
    if (matching.length >= 2)
      return { verified: false, ip, country, zone: entry.zone, source: matching.join(' + ') };
  }
  throw Error('时区源未能同时确认 ChatGPT 的出口 IP、地区和时区，请核对代理分流。');
}

function validID(id) {
  return typeof id === 'string' && id.length <= 150 && /^[A-Za-z0-9][A-Za-z0-9 .()+_&-]*$/.test(id) && id.trim() === id;
}

function childEnvironment(zone, port) {
  const env = Object.fromEntries(Object.entries(process.env).filter(([key]) =>
    !/^(TZ|HTTP_PROXY|HTTPS_PROXY|ALL_PROXY|NO_PROXY)$/i.test(key)));
  const proxy = 'http://127.0.0.1:' + port;
  return { ...env, TZ: zone, HTTP_PROXY: proxy, HTTPS_PROXY: proxy, ALL_PROXY: proxy, NO_PROXY: 'localhost,127.0.0.1,::1' };
}

async function run(file, args, env) {
  const root = process.env.SystemRoot;
  if (process.platform !== 'win32' || !/^[a-z]:\\/i.test(root)) throw Error('此操作仅在 Windows 上可用。');
  const cwd = path.join(root, 'System32');
  try {
    const { stdout } = await execFile(path.join(cwd, file), args, {
      cwd, env, windowsHide: true, timeout: 6500, encoding: 'buffer'
    });
    // Windows IDs and the required registry name are ASCII even on Chinese installations.
    return stdout.toString('latin1').replace(/\x00/g, '').replace(/^\xFF\xFE/, '').trim();
  } catch { throw Error(path.basename(file) + ' 执行失败，请检查系统组件或权限。'); }
}

const windows = {
  async read() {
    const id = await run('tzutil.exe', ['/g']);
    if (!validID(id)) throw Error('无法获取 Windows 时区 ID。');
    // tzutil /g can omit disabled DST. A missing value is valid, a failed key read is not.
    const key = await run('reg.exe', ['query', 'HKLM\\SYSTEM\\CurrentControlSet\\Control\\TimeZoneInformation']);
    const line = key.split(/\r?\n/).find(s => /^\s*DynamicDaylightTimeDisabled\s/i.test(s));
    if (!line) return id;
    const flag = /\bREG_DWORD\s+(0x[0-9a-f]+|\d+)\s*$/i.exec(line);
    if (!flag) throw Error('无法核实 Windows 夏令时设置。');
    return Number(flag[1]) && !id.endsWith('_dstoff') ? id + '_dstoff' : id;
  },
  write(id) { return run('tzutil.exe', ['/s', id]); },
  async launch(env) {
    // Start-Process gives the interactive child its own console and real standard handles.
    await run('WindowsPowerShell\\v1.0\\powershell.exe', [
      '-NoLogo', '-NoProfile', '-NonInteractive', '-Command',
      "Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\\cmd.exe') " +
      "-ArgumentList '/D /K echo TZSync  TZ=%TZ%  HTTPS_PROXY=%HTTPS_PROXY%' " +
      "-WorkingDirectory ([Environment]::GetFolderPath('UserProfile')) -ErrorAction Stop"
    ], env);
  }
};

function save(file, value) {
  const temp = file + '.' + randomUUID() + '.tmp';
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  try {
    fs.writeFileSync(temp, JSON.stringify(value), { encoding: 'utf8', mode: 0o600, flag: 'wx', flush: true });
    fs.renameSync(temp, file);
  } finally { fs.rmSync(temp, { force: true }); }
}

function loadBackup(file) {
  try {
    const b = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (validID(b?.Original) && validID(b.Previous) &&
        Array.from(destinations.values()).some(x => x.system === b.Intended)) return b;
  } catch (e) { if (e.code === 'ENOENT') return null; }
  throw Error('还原点无效，已禁止修改系统时区，请检查 original.json。');
}

function loadHistory(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'))
      .filter(x => x && Number.isFinite(x.at) && typeof x.text === 'string' && x.text.length <= 512)
      .slice(0, 60).map(({ at, text }) => ({ at, text }));
  } catch { return []; }
}

function createEngine({ dataDir }, { request = load, os = windows, now = Date.now } = {}) {
  if (!path.isAbsolute(dataDir)) throw Error('需要本机数据目录的绝对路径。');
  const backupFile = path.join(dataDir, 'original.json');
  const historyFile = path.join(dataDir, 'zone-history.json');
  const state = {
    ...emptyExit, port: 1082, system: '', original: '', canRestore: false, error: '',
    detail: '等待检测出口。', history: loadHistory(historyFile)
  };
  let last, pending, config, generation = 0;
  const cooldown = new Map();
  let serial = Promise.resolve();

  function getState() { return { ...state, history: state.history.map(item => ({ ...item })) }; }

  function enqueue(job) {
    const work = serial.then(job);
    serial = work.catch(() => {});
    return work;
  }

  function invalidate() {
    generation++;
    pending?.controller.abort();
    pending = last = config = undefined;
    Object.assign(state, emptyExit, { error: '', detail: '等待重新检测出口。' });
    return getState();
  }

  function refreshBackup() {
    state.original = '';
    state.canRestore = false;
    const b = loadBackup(backupFile);
    if (b) {
      state.original = b.Original;
      state.canRestore = true;
    }
    return b;
  }
  try { refreshBackup(); } catch (e) { state.error = e.message; }

  function persist(b) {
    try { save(backupFile, b); }
    catch { throw Error('无法保存还原点，请检查数据目录的写入权限。'); }
    state.original = b.Original;
    state.canRestore = true;
  }

  function log(text) {
    const at = now();
    const recent = state.history[0];
    if (recent?.text === text && at >= recent.at && at - recent.at < 30 * 60_000) return;
    state.history = [{ at, text }, ...state.history.slice(0, 59)];
    try { save(historyFile, state.history); }
    catch { state.detail += ' 本次记录只保留到退出。'; }
  }

  async function current() {
    const id = await os.read();
    if (!validID(id)) throw Error('无法核实当前系统时区。');
    state.system = id;
    return id;
  }

  async function writeAndCheck(id) {
    if (!validID(id)) throw Error('时区 ID 无效。');
    await os.write(id);
    if (await current() !== id) throw Error('Windows 时区写入后复核不一致，已保留还原点。');
  }

  async function follow(snapshot, checkedAt, target, currentGeneration) {
    const actual = await current();
    if (generation !== currentGeneration || now() < checkedAt || now() - checkedAt >= freshMs)
      throw Error('本次检测已过期，请重新检测。');
    const backup = refreshBackup();
    if (actual !== snapshot || (backup && actual !== backup.Intended))
      throw Error('系统时区发生外部变更，已暂停写入，请检查时区设置和还原点。');
    if (actual === target && backup?.Intended === target) return;
    const b = { Original: backup?.Original ?? actual, Previous: actual, Intended: target };
    // Journal before the write, then narrow the allowed restore target on success.
    persist(b);
    if (actual === target) return;
    await writeAndCheck(target);
    persist({ ...b, Previous: target });
  }

  async function inspect({ port, auto, interval, controller, epoch }) {
    if (epoch !== generation) return getState();
    let observed, system = '', readError = '';
    const start = now();
    try {
      if (os !== windows || process.platform === 'win32') {
        try { system = await current(); }
        catch (e) { readError = e.message; state.system = ''; }
      }
      if (epoch !== generation) return getState();
      observed = await detect(port, controller.signal, request, cooldown);
      if (epoch !== generation) return getState();
      const checkedAt = now();
      if (checkedAt < start || checkedAt - start >= freshMs) {
        observed = undefined;
        throw Error('检测时间过长，请重新检测。');
      }
      Object.assign(state, observed, { checkedAt, port, error: '' });
      const backup = refreshBackup();
      if (!observed.verified) {
        last = undefined;
        state.error = '出口 IP 不一致，仅供参考。';
        state.detail = '多个来源与 ChatGPT 地区一致，但出口 IP 不同。已暂停跟随和命令行，请核对代理分流。';
      } else if (!auto) {
        last = undefined;
        state.detail = '已与 ' + observed.source + ' 核对出口。只读模式。' + readError;
      } else {
        if (!system) throw Error(readError || '无法读取 Windows 系统时区，未执行跟随。');
        if (backup && backup.Intended !== system)
          throw Error('系统时区发生外部变更，已暂停写入，请核对后还原。');
        const confirmed = last && last.country === observed.country && last.system === system &&
          checkedAt >= last.at && checkedAt - last.at <= (interval + 30) * 1000;
        last = { at: checkedAt, country: observed.country, system };
        if (confirmed) {
          const target = destinations.get(observed.country).system;
          await follow(system, checkedAt, target, epoch);
          if (epoch !== generation) return getState();
          last.system = target;
          state.detail = '已连续核验，Windows 系统时区与出口一致。';
        } else {
          state.detail = '首次核验通过，等待下一次确认后跟随。';
        }
      }
      log(observed.country + ' · ' + observed.zone + ' · ' + state.detail);
    } catch (e) {
      if (epoch !== generation) return getState();
      last = undefined;
      if (!observed) Object.assign(state, emptyExit, { checkedAt: now(), port });
      state.error = e.message;
      state.detail = observed?.verified ? '出口已核验，系统时区操作未完成。' : '本次未确认出口，未更改系统时区。';
      log(state.error);
    }
    return getState();
  }

  async function check({ port = 1082, auto = false, interval = 60 } = {}) {
    port = validatePort(port);
    auto = auto === true;
    if (!Number.isInteger(interval) || interval < 60 || interval > 3600) throw Error('检测间隔须为 60 到 3600 秒。');
    const key = [port, auto, interval].join('/');
    if (key !== config) {
      if (port !== state.port) cooldown.clear();
      invalidate();
      config = key;
      state.port = port;
    }
    if (pending) return pending.result;
    const job = { port, auto, interval, epoch: generation, controller: new AbortController() };
    pending = job;
    job.result = enqueue(() => inspect(job)).finally(() => {
      if (pending === job) pending = undefined;
    });
    return job.result;
  }

  function restore() {
    invalidate();
    return enqueue(async () => {
      try {
        const b = refreshBackup();
        if (!b) throw Error('尚无可用的时区还原点。');
        const system = await current();
        if (system !== b.Original) {
          if (system !== b.Intended && system !== b.Previous)
            throw Error('系统时区已被其他程序修改，请手动恢复为 ' + b.Original + ' 后再还原。');
          await writeAndCheck(b.Original);
        }
        try { fs.unlinkSync(backupFile); }
        catch { throw Error('系统时区已还原，但无法清除还原点。'); }
        refreshBackup();
        state.detail = '已还原系统时区 ' + state.system + '。';
        state.error = '';
        log(state.detail);
        return getState();
      } catch (e) {
        state.error = e.message;
        log(state.error);
        throw e;
      }
    });
  }

  function terminal({ port = 1082 } = {}) {
    return enqueue(async () => {
      const age = now() - state.checkedAt;
      if (state.zone && !state.verified) throw Error('出口 IP 不一致，请检查分流后重新检测。');
      if (validatePort(port) !== state.port || age < 0 || age >= freshMs ||
          !state.zone || destinations.get(state.country)?.zone !== state.zone)
        throw Error('请先重新检测当前端口的出口，再打开命令行。');
      await os.launch(childEnvironment(state.zone, state.port));
      log('已打开独立命令行 · ' + state.zone);
      return getState();
    });
  }

  return { getState, invalidate, check, restore, terminal };
}

module.exports = { createEngine };
