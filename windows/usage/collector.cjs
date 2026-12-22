'use strict';
// The portable runtime supplies Node, SQLite and zstd. Scans always run off
// the Electron UI thread. No command, executable or path comes from the DOM.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { Worker, parentPort, workerData, isMainThread } = require('node:worker_threads');
const { zone, sha, load, save } = require('./common.cjs');
const { version, empty, build } = require('./report.cjs');
const { harness } = require('./harness.cjs');
const { antigravity } = require('./antigravity.cjs');

const digest = '4815865722e54f72699c9111ff7312633e41f47b0f2f849a7487a03b09d164fd';
const active = new Map();
const snapshot = dir => path.join(dir, 'usage.json');
const now = () => Date.now() / 1000;
function readCached({ dataDir }) {
  const data = load(snapshot(dataDir));
  if (!Array.isArray(data?.daily) || !Array.isArray(data?.modelTotals) ||
      !Array.isArray(data?.metadata?.sources) || !Number.isSafeInteger(data?.kpi?.totalTokens)) {
    return { data: empty(), status: { state: 'idle', version } };
  }
  return { data, status: success(data) };
}
function success(data, startedAt) {
  return { state: 'success', version, startedAt, finishedAt: Date.parse(data.metadata.refreshedAt) / 1000,
           latestDate: data.daily.at(-1)?.date || '', totalTokens: data.kpi.totalTokens };
}
function failure(dataDir, startedAt, errorCode) {
  const { data } = readCached({ dataDir });
  const message = errorCode === 'missingRuntime'
    ? '缺少用量采集依赖，请安装微软 Visual C++ x64 运行库后重试。'
    : data.metadata.refreshedAt ? '用量更新失败，已保留上次数据。' : '无法读取本机用量，稍后将自动重试。';
  return { data, status: { state: 'failed', version, startedAt, finishedAt: now(), errorCode, message } };
}

function query(binary, dataDir, env) {
  if (process.platform === 'win32') {
    // Unlike process.env on the main thread, worker environment keys on
    // Windows are case-sensitive. Only probe local drive paths.
    const winEnv = Object.fromEntries(Object.entries(env).map(([k, v]) => [k.toUpperCase(), v]));
    const roots = [path.dirname(binary), path.join(winEnv.SYSTEMROOT || 'C:\\Windows', 'System32'),
                   ...(winEnv.PATH || '').split(';').filter(dir => /^[a-z]:[\\/]/i.test(dir))];
    if (!roots.some(dir => fs.existsSync(path.join(dir, 'vcruntime140.dll')))) {
      throw Object.assign(new Error('missing runtime'), { status: 0xc0000135 });
    }
    env = winEnv;
  }
  // Never let ccusage count the Harness receipts a second time.
  // Keep one empty directory. Windows can retain a just-exited child's
  // working directory handle after wait returns, preventing immediate removal.
  const isolated = path.join(dataDir, 'usage-empty');
  const sessions = path.join(isolated, 'sessions');
  fs.mkdirSync(sessions, { recursive: true });
  if (fs.lstatSync(isolated).isSymbolicLink() || fs.lstatSync(sessions).isSymbolicLink() ||
      fs.readdirSync(sessions).length) throw Error('usage isolation unavailable');
  const run = (args, timeout) => execFileSync(binary, args, {
    cwd: isolated, windowsHide: true, shell: false, timeout, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024,
    stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...env, CCUSAGE_TELEMETRY_DISABLED: '1', DO_NOT_TRACK: '1', DSH_HOME: isolated }
  });
  if (run(['--version'], 10000).trim() !== 'ccusage ' + version) throw new Error('unexpected version');
  return JSON.parse(run(['daily', '--json', '--timezone', zone, '--sections', 'daily,monthly',
                         '--offline', '--no-cost'], 180000));
}

function refresh({ dataDir, home, dshHome }, readReport) {
  const startedAt = now();
  let stage = 'storage';
  try {
    fs.mkdirSync(dataDir, { recursive: true });
    stage = 'ccusage';
    const report = readReport();
    stage = 'report';
    const models = report.daily.flatMap(day => day.modelBreakdowns.map(b => b.modelName));
    const gravity = antigravity(path.join(home, '.gemini', 'antigravity', 'conversations'), dataDir, models);
    stage = 'harness';
    const records = harness(path.join(dshHome || path.join(home, '.dsh'), 'sessions'), dataDir);
    stage = 'validation';
    const data = build(report, gravity, records);
    const old = readCached({ dataDir }).data;
    // A blank first run is valid. A disappeared source must not zero a populated snapshot.
    for (const prior of old.metadata.sources) {
      if (prior.tokens && !data.metadata.sources.find(s => s.id === prior.id)?.tokens) {
        return failure(dataDir, startedAt, 'sourceMissing');
      }
    }
    stage = 'storage';
    save(snapshot(dataDir), data);
    return { data, status: success(data, startedAt) };
  } catch (error) {
    // Never forward errors, stdout or paths containing user content.
    if (stage === 'ccusage' && (error?.status >>> 0) === 0xc0000135) stage = 'missingRuntime';
    return failure(dataDir, startedAt, stage);
  }
}

function collect({ dataDir }) {
  const absolute = path.resolve(dataDir);
  if (active.has(absolute)) return active.get(absolute);
  const startedAt = now();
  const task = new Promise(resolve => {
    let delivered = false;
    const fail = () => {
      if (!delivered) resolve(failure(absolute, startedAt, 'worker'));
      delivered = true;
    };
    try {
      const worker = new Worker(__filename, { workerData: {
        job: 'tzsync-usage', dataDir: absolute, home: os.homedir(), dshHome: process.env.DSH_HOME
      } });
      worker.once('message', result => { delivered = true; resolve(result); });
      worker.once('error', fail);
      worker.once('exit', fail);
    } catch { fail(); }
  }).finally(() => active.delete(absolute));
  active.set(absolute, task);
  return task;
}

if (!isMainThread && workerData?.job === 'tzsync-usage') {
  parentPort.postMessage(refresh(workerData, () => {
    const binary = path.join(__dirname, 'ccusage.exe');
    if (sha(fs.readFileSync(binary)) !== digest) throw new Error('unexpected executable');
    return query(binary, workerData.dataDir, process.env);
  }));
}
module.exports = { collect, readCached, refresh, query };
