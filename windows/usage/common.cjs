'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { createHash, randomUUID } = require('node:crypto');

const zone = 'Asia/Shanghai';
const calendar = new Intl.DateTimeFormat('sv-SE', {
  timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit'
});
function shanghaiDay(ms) {
  if (!Number.isSafeInteger(ms) || ms <= 0) throw new Error('invalid timestamp');
  return calendar.format(ms);
}
function count(value) {
  if (!Number.isSafeInteger(value) || value < 0) throw new Error('invalid usage');
  return value;
}
function modelName(value) {
  if (typeof value !== 'string' || !value.trim() || value.length > 512 ||
      /[<>\u0000-\u001f]/u.test(value) ||
      ['未归属模型', '__proto__', 'constructor', 'prototype'].includes(value)) {
    throw new Error('invalid model');
  }
  return value;
}
function sha(value) {
  return createHash('sha256').update(value).digest('hex');
}
function load(file) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')); }
  catch { return null; }
}
function save(file, data) {
  const temporary = path.join(path.dirname(file), '.usage-' + randomUUID() + '.tmp');
  try {
    fs.writeFileSync(temporary, JSON.stringify(data), { flag: 'wx', mode: 0o600 });
    fs.renameSync(temporary, file);
  } finally {
    fs.rmSync(temporary, { force: true });
  }
}
function signature(file) {
  const st = fs.statSync(file, { bigint: true, throwIfNoEntry: false });
  return st ? [st.dev, st.ino, st.size, st.mtimeNs, st.ctimeNs].join(':') : '';
}
function entries(directory) {
  try { return fs.readdirSync(directory, { withFileTypes: true }); }
  catch (error) {
    if (error.code === 'ENOENT') return [];
    throw error;
  }
}

// Only file signatures, labels, numeric counts and hashed identities enter this cache.
// Deleting a file removes its contribution on the next successful scan.
function cache(file) {
  const old = load(file) || {};
  const next = Object.create(null);
  let modified = false;
  return {
    read(key, scan) {
      const item = old[key];
      if (Array.isArray(item) && item[0] === sha(key + JSON.stringify(item[1]))) {
        next[key] = item;
        return item[1];
      }
      const value = scan();
      next[key] = [sha(key + JSON.stringify(value)), value];
      modified = true;
      return value;
    },
    commit() {
      if (!modified && Object.keys(old).length === Object.keys(next).length) return;
      try { save(file, next); } catch { /* An unavailable cache can always be rebuilt. */ }
    }
  };
}
module.exports = { zone, shanghaiDay, count, modelName, sha, load, save, signature, entries, cache };
