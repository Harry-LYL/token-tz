'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { zstdDecompressSync } = require('node:zlib');
const { shanghaiDay, count, modelName, sha, signature, entries, cache } = require('./common.cjs');

function* sessions(root) {
  for (const entry of entries(root)) {
    const file = path.join(root, entry.name);
    if (entry.isDirectory()) yield* sessions(file);
    else if (entry.isFile() && entry.name === 'session.v4.jsonl.zstd') yield file;
  }
}

function decode(file) {
  // A session can contain concatenated zstd frames. Some Node versions stop
  // after the first frame, so also check how many input bytes were consumed.
  let bytes = fs.readFileSync(file);
  const parts = [];
  while (bytes.length) {
    const { buffer, engine } = zstdDecompressSync(bytes, { info: true });
    if (!engine.bytesWritten) throw new Error('invalid frame');
    parts.push(buffer);
    bytes = bytes.subarray(engine.bytesWritten);
  }
  const rows = [];
  const text = (parts.length === 1 ? parts[0] : Buffer.concat(parts)).toString('utf8');
  for (const line of text.split('\n')) {
    if (!line.trim()) continue;
    const event = JSON.parse(line);
    const message = event.data?.message;
    const source = message?.source;
    if (event.type !== 'assistant/message' || source?.kind !== 'model') continue;
    if (!message.id || !source.provider || typeof message.id !== 'string' ||
        typeof source.provider !== 'string') throw new Error('missing identity');
    const model = modelName(source.model);
    const day = shanghaiDay(event.time);
    const usage = event.data.usage;
    let counts = null;
    if (usage != null) {
      if (Array.isArray(usage) || typeof usage !== 'object') throw new Error('invalid receipt');
      const fields = ['inputTokens', 'outputTokens', 'cacheWriteTokens', 'cacheReadTokens'];
      counts = fields.map(key => count(usage[key] === undefined ? 0 : usage[key]));
      const total = count(usage.totalTokens === undefined ? 0 : usage.totalTokens);
      if (counts.reduce((sum, n) => sum + n, 0) !== total) throw new Error('mismatched receipt');
      if (total === 0) continue;
    }
    rows.push([sha(message.id), event.time, day, model, sha(source.provider), counts]);
  }
  return rows;
}

function harness(root, dataDir) {
  const records = new Map();
  const memo = cache(path.join(dataDir, 'usage-harness-v1.json'));
  for (const file of sessions(root)) {
    const before = signature(file);
    const key = sha(file + '\0' + before);
    const rows = memo.read(key, () => decode(file));
    if (signature(file) !== before) throw new Error('session changed during scan');
    for (const row of rows) {
      const [identity, , date, model, , counts] = row;
      const prev = records.get(identity);
      if (prev?.counts) {
        if (counts && JSON.stringify(prev.row) !== JSON.stringify(row)) {
          throw new Error('conflicting replay');
        }
      } else if (!prev || counts) {
        records.set(identity, { row, date, model, counts, file });
      }
    }
  }
  memo.commit();
  return [...records.values()];
}

module.exports = { harness };
