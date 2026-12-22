'use strict';
const path = require('node:path');
const { shanghaiDay, count, sha, signature, entries, cache } = require('./common.cjs');

const placeholder = /^model_placeholder_m[0-9]{1,10}$/;
const gemini = /^gemini-[0-9][0-9.]*-[a-z0-9][a-z0-9._-]{0,82}$/;
const label = /^Gemini [0-9][a-zA-Z0-9 .()+_-]{0,88}$/;
function candidate(id) { return placeholder.test(id) || gemini.test(id); }

// Only read the protobuf fields needed for the model name and receipt totals.
function* fields(blob) {
  if (!(blob instanceof Uint8Array)) throw new Error('missing metadata');
  let pos = 0;
  function integer() {
    let value = 0;
    for (let i = 0; i < 10 && pos < blob.length; i++) {
      const byte = blob[pos++];
      value += (byte & 127) * 2 ** (7 * i);
      if (byte < 128) return value;
    }
    throw new Error('invalid varint');
  }
  while (pos < blob.length) {
    const tag = integer(), field = Math.floor(tag / 8), wire = tag % 8;
    if (!field || field >= 2 ** 29) throw new Error('invalid field');
    if (wire === 0) yield [field, integer()];
    else if (wire === 1 || wire === 5) pos += wire === 1 ? 8 : 4;
    else if (wire === 2) {
      const length = integer();
      if (length > blob.length - pos) throw new Error('truncated data');
      yield [field, blob.subarray(pos, pos + length)];
      pos += length;
    } else throw new Error('unsupported metadata');
    if (pos > blob.length) throw new Error('truncated data');
  }
}
function shortString(bytes) {
  return bytes instanceof Uint8Array && bytes.length <= 96 ? Buffer.from(bytes).toString('utf8') : '';
}
function modelPairs(blob, wanted) {
  const result = [];
  for (const [field, gen] of fields(blob)) {
    if (field !== 1 || typeof gen === 'number') continue;
    const ids = new Set(), names = new Set(), codes = new Set();
    for (const [key, value] of fields(gen)) {
      if (key === 3 && Number.isSafeInteger(value)) codes.add(value);
      if (key === 19) {
        const id = shortString(value).toLowerCase();
        if (gemini.test(id) && wanted.has(id)) ids.add(id);
      }
      if (key === 20 && typeof value !== 'number') {
        for (const [attr, raw] of fields(value)) {
          const id = shortString(raw).toLowerCase();
          if (attr === 2 && placeholder.test(id) && wanted.has(id)) ids.add(id);
        }
      }
      if (key === 21 && typeof value !== 'number') {
        const name = shortString(value);
        names.add(label.test(name) ? name : null);
      }
    }
    if (!names.size) continue;
    for (const id of ids) {
      result.push([id, ids.size === 1 && names.size === 1 ? [...names][0] : null,
                   codes.size === 1 ? [...codes][0] : null]);
    }
  }
  return result;
}
function merge(map, id, value) {
  map.set(id, map.has(id) && map.get(id) !== value ? null : value);
}
function stepRows(db, codes) {
  const rows = [];
  const statement = db.prepare("SELECT metadata FROM steps WHERE typeof(metadata)='blob'");
  for (const { metadata } of statement.iterate()) {
    const step = new Map(fields(metadata));
    if (!step.has(9)) continue;
    const receipt = new Map(fields(step.get(9)));
    const id = codes.get(receipt.get(1));
    if (!id) continue;
    const seconds = new Map(fields(step.get(8) ?? step.get(1))).get(1);
    const day = shanghaiDay(count(seconds) * 1000);
    const tokens = k => count(receipt.get(k) ?? 0);
    const values = [tokens(2), tokens(10), 0, tokens(5), tokens(9)];
    if (tokens(3) !== values[1] + values[4]) throw new Error('inconsistent output');
    let identity = null;
    for (const k of [11, 12, 7]) {
      const raw = receipt.get(k);
      if (raw instanceof Uint8Array && raw.length) {
        identity = sha(Buffer.concat([Buffer.from([k]), raw]));
        break;
      }
    }
    rows.push([identity, day, id, values]);
  }
  return rows;
}
function readDatabase(file, wanted) {
  const { DatabaseSync } = require('node:sqlite');
  const db = new DatabaseSync(file, { readOnly: true, allowExtension: false, timeout: 50 });
  try {
    db.exec('PRAGMA trusted_schema=OFF; PRAGMA query_only=ON;');
    const names = new Map(), codes = new Map();
    const statement = db.prepare("SELECT data FROM gen_metadata WHERE typeof(data)='blob'");
    for (const { data } of statement.iterate()) {
      try {
        for (const [id, name, code] of modelPairs(data, wanted)) {
          merge(names, id, name);
          if (code != null) merge(codes, code, name ? id : null);
        }
      } catch { /* Ignore incompatible generations. */ }
    }
    let rows = [];
    try { if (codes.size) rows = stepRows(db, codes); }
    catch { /* Labels can still be used if receipts cannot be reconciled. */ }
    return { names: [...names], rows };
  } finally {
    db.close();
  }
}

function antigravity(root, dataDir, models) {
  const wanted = new Set(models.filter(candidate).sort());
  const daily = new Map(), seen = new Map(), disputed = new Set(), names = new Map();
  if (!wanted.size) return { aliases: {}, daily };
  const memo = cache(path.join(dataDir, 'usage-antigravity-v1.json'));
  let files;
  try { files = entries(root); } catch { return { aliases: {}, daily }; }
  for (const entry of files) {
    if (!entry.isFile() || !entry.name.toLowerCase().endsWith('.db')) continue;
    const file = path.join(root, entry.name);
    const key = () => sha(JSON.stringify([[...wanted], file, ...['', '-wal', '-journal'].map(s => signature(file + s))]));
    try {
      const id = key();
      const contents = memo.read(id, () => readDatabase(file, wanted));
      if (key() !== id) continue;
      for (const [model, name] of contents.names) merge(names, model, name);
      for (const [identity, day, model, values] of contents.rows) {
        if (identity) {
          const previous = seen.get(identity);
          const record = [day, model, values];
          if (previous) {
            if (JSON.stringify(previous) !== JSON.stringify(record)) {
              disputed.add(previous[0]);
              disputed.add(day);
            }
            continue;
          }
          seen.set(identity, record);
        }
        if (!daily.has(day)) daily.set(day, new Map());
        const totals = daily.get(day), previous = totals.get(model);
        totals.set(model, values.map((value, i) => count(value + (previous?.[i] ?? 0))));
      }
    } catch { /* Optional metadata cannot invalidate a valid ccusage report. */ }
  }
  memo.commit();
  for (const [day, values] of daily) {
    if (disputed.has(day) || [...values.keys()].some(model => !names.get(model))) daily.delete(day);
  }
  return { aliases: Object.fromEntries([...names].filter(([, name]) => name)), daily };
}
module.exports = { antigravity, candidate };
