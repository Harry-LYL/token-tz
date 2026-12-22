'use strict';
const { zone, count, modelName } = require('./common.cjs');
const { candidate } = require('./antigravity.cjs');

const version = '20.1.3';
const fields = ['inputTokens', 'outputTokens', 'cacheCreationTokens', 'cacheReadTokens'];
const kpiFields = ['input', 'output', 'cacheCreate', 'cacheRead'];
const unallocated = '未归属模型';

function empty() {
  return {
    daily: [], monthly: [], modelTotals: [],
    kpi: { totalTokens: 0, input: 0, output: 0, cacheCreate: 0, cacheRead: 0 },
    metadata: { source: 'ccusage', version, timezone: zone, modelAliases: {}, sources: [], refreshedAt: '' }
  };
}

function reconcile(rows, observed, difference) {
  if (!difference || !observed?.size) return false;
  const relevant = rows.filter(row => candidate(row.name));
  if (new Set(relevant.map(row => row.name)).size !== relevant.length ||
      relevant.length !== observed.size) return false;
  let reasoning = 0;
  for (const { name, counts } of relevant) {
    const local = observed.get(name);
    if (!local || !counts.some(Boolean) || counts.some((n, i) => n !== local[i])) return false;
    reasoning += local[4];
  }
  return reasoning === difference;
}

function build(report, gravity, receipts) {
  const data = empty(), days = new Map(), months = new Map(), totals = new Map();
  function add(day, model, amount) {
    if (!amount) return;
    const row = days.get(day);
    row[model] = count((row[model] ?? 0) + amount);
    totals.set(model, count((totals.get(model) ?? 0) + amount));
    data.kpi.totalTokens = count(data.kpi.totalTokens + amount);
  }
  function accumulate(day, model, values) {
    values.forEach((n, i) => { data.kpi[kpiFields[i]] += n; });
    add(day, model, count(values.reduce((sum, n) => sum + n, 0)));
  }
  if (!Array.isArray(report.daily) || !Array.isArray(report.monthly)) throw new Error('missing sections');
  for (const row of report.daily) {
    const day = row.period, total = count(row.totalTokens);
    if (typeof day !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(day) ||
        new Date(day).toISOString().slice(0, 10) !== day || days.has(day) ||
        !Array.isArray(row.modelBreakdowns) || (total && !row.modelBreakdowns.length)) {
      throw new Error('invalid daily report');
    }
    days.set(day, Object.create(null));
    const rows = [];
    for (const b of row.modelBreakdowns) {
      const counts = fields.map(key => count(b[key] === undefined ? 0 : b[key]));
      // Local CLI notices can have a synthetic model and no token receipt.
      if (counts.some(Boolean)) rows.push({ name: modelName(b.modelName), counts });
    }
    const before = data.kpi.totalTokens;
    for (const { name, counts } of rows) accumulate(day, name, counts);
    const difference = count(total - (data.kpi.totalTokens - before));
    const observed = gravity.daily.get(day);
    // Do not add reasoning onto the upstream total. Reassign an existing
    // residual only for an exact match of all four per-model receipt fields.
    if (reconcile(rows, observed, difference)) {
      for (const [model, values] of observed) add(day, model, values[4]);
      data.kpi.output += difference;
    } else add(day, unallocated, difference);
    const period = day.slice(0, 7);
    months.set(period, (months.get(period) ?? 0) + total);
  }
  const upstream = count(report.totals.totalTokens);
  if (data.kpi.totalTokens !== upstream) throw new Error('daily total mismatch');
  const checked = new Set();
  for (const { period, totalTokens } of report.monthly) {
    if (checked.has(period) || months.get(period) !== count(totalTokens)) throw new Error('monthly mismatch');
    checked.add(period);
  }
  if (checked.size !== months.size) throw new Error('missing month');

  let responses = 0;
  const sessions = new Set();
  for (const { date, model, counts, file } of receipts) {
    sessions.add(file);
    if (!counts) continue;
    responses++;
    if (!days.has(date)) days.set(date, Object.create(null));
    const before = data.kpi.totalTokens;
    accumulate(date, modelName(model), counts.map(count));
    const period = date.slice(0, 7);
    months.set(period, (months.get(period) ?? 0) + (data.kpi.totalTokens - before));
  }
  data.daily = [...days.keys()].sort().map(date => ({ date, models: { ...days.get(date) } }));
  data.monthly = [...months.keys()].sort().map(period => ({ period, totalTokens: months.get(period) }));
  data.modelTotals = [...totals].map(([model, tokens]) => ({ model, tokens })).sort((a,b) => b.tokens - a.tokens);
  const sources = [
    { id: 'ccusage', tokens: upstream },
    { id: 'deepseek-harness-local', tokens: data.kpi.totalTokens - upstream,
      responses, unquantifiedResponses: receipts.length - responses, sessions: sessions.size }
  ];
  data.metadata.sources = sources;
  data.metadata.modelAliases = gravity.aliases;
  if (receipts.length) data.metadata.source += '+deepseek-harness-local';
  data.metadata.refreshedAt = new Date().toISOString();
  return data;
}

module.exports = { version, empty, build };
