#!/usr/bin/env python3
"""Offline token refresh using the bundled, validated ccusage executable."""
import argparse
from collections import Counter, defaultdict
from contextlib import closing
from datetime import datetime, timezone
from copy import deepcopy
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
from zoneinfo import ZoneInfo

VERSION = "20.1.3"
DISPLAY_TIMEZONE = ZoneInfo("Asia/Shanghai")


def _day(date):
    return {'date': date, 'models': {}}


def build_data(report, *, antigravity=None):
    def integer(value):
        if type(value) is not int or value < 0:
            raise ValueError('invalid token count')
        return value
    if not isinstance(report, dict):
        raise ValueError('invalid report')
    if not isinstance(report.get('daily'), list) or not isinstance(report.get('monthly'), list):
        raise ValueError('ccusage report missing daily/monthly sections; previous data preserved')
    fields = ['inputTokens', 'outputTokens', 'cacheCreationTokens', 'cacheReadTokens']
    models = defaultdict(int)
    counts = dict.fromkeys(fields, 0)
    days = []
    dates = set()
    for day in report['daily']:
        row = _day(day['period'])
        if datetime.strptime(row['date'], '%Y-%m-%d').date().isoformat() != row['date']:
            raise ValueError('invalid daily date')
        if row['date'] in dates:
            raise ValueError('duplicate daily row')
        dates.add(row['date'])
        if not isinstance(day.get('modelBreakdowns'), list) or (day['totalTokens'] and not day['modelBreakdowns']):
            raise ValueError('ccusage model breakdown missing; previous data preserved')
        for b in day['modelBreakdowns']:
            name = b['modelName']
            if not isinstance(name, str) or not name or name == '未归属模型':
                raise ValueError('invalid model name')
            n = sum(integer(b.get(f, 0)) for f in fields)
            if not n:
                continue
            row['models'][name] = row['models'].get(name, 0) + n
            models[name] += n
            for f in fields: counts[f] += b.get(f, 0)
        residual = integer(day['totalTokens']) - sum(row['models'].values())
        if residual < 0: raise ValueError('model tokens exceed daily total')
        if residual and antigravity:
            # Some reports include reasoning only in the daily total.
            # Reassign only an exact reconciliation.
            local = antigravity.get(row['date'], {})
            rows = [b for b in day['modelBreakdowns'] if _antigravity_id(b['modelName'])]
            expected = {b['modelName']: [b.get(f, 0) for f in fields] for b in rows}
            observed = {m: [c['input'], c['output'], 0, c['cache']] for m, c in local.items()}
            if (observed == expected and len(rows) == len(expected) and observed.keys() <= row['models'].keys()
                    and sum(c['reasoning'] for c in local.values()) == residual):
                for model, c in local.items():
                    row['models'][model] += c['reasoning']
                    models[model] += c['reasoning']
                counts['outputTokens'] += residual
                residual = 0
        if residual:
            # Some agents expose total tokens beyond the model breakdown; never guess a model.
            name = '未归属模型'
            row['models'][name] = residual
            models[name] += residual
        days.append(row)
    total = sum(models.values())
    if total != integer(report['totals']['totalTokens']):
        raise ValueError('daily tokens do not match upstream total')
    months = [{'period': m['period'], 'totalTokens': m['totalTokens']}
              for m in report['monthly']]
    monthly = {m['period']: m for m in months}
    if len(monthly) != len(months):
        raise ValueError('duplicate monthly row')
    if set(monthly) != {day['date'][:7] for day in days}:
        raise ValueError('monthly periods do not match daily periods')
    for month, m in monthly.items():
        rows = [day for day in days if day['date'].startswith(month)]
        if sum(sum(day['models'].values()) for day in rows) != integer(m.get('totalTokens')):
            raise ValueError('monthly token mismatch')
    if sum(integer(m['totalTokens']) for m in months) != total:
        raise ValueError('monthly total mismatch')
    out = {'daily': sorted(days, key=lambda d:d['date']), 'monthly': months,
           'modelTotals': [{'model': m, 'tokens': n}
                           for m,n in sorted(models.items(), key=lambda x:-x[1])],
           'kpi': {'totalTokens': total, 'input': counts['inputTokens'], 'output': counts['outputTokens'],
                   'cacheCreate': counts['cacheCreationTokens'], 'cacheRead': counts['cacheReadTokens']},
           'metadata': {'source': 'ccusage', 'version': VERSION, 'timezone': 'Asia/Shanghai',
                        'refreshedAt': datetime.now(timezone.utc).isoformat()}}
    return out


_HARNESS_FIELDS = ("inputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens", "totalTokens")
_HARNESS_CACHE = ".harness-usage-v1.json"


def _harness_key(path, root):
    st = path.stat()
    signature = [str(path.relative_to(root)), st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns]
    return hashlib.sha256(json.dumps(signature).encode()).hexdigest()


def _harness_checksum(key, rows):
    # Cover the file identity and the validated data, including empty sessions.
    return hashlib.sha256(key.encode() + json.dumps(rows, separators=(",", ":")).encode()).hexdigest()


def _harness_counts(values):
    if values is None:
        return None
    if (not isinstance(values, list) or len(values) != len(_HARNESS_FIELDS)
            or any(type(n) is not int or n < 0 for n in values)
            or sum(values[:-1]) != values[-1]):
        raise ValueError("invalid DeepSeek Harness token counts")
    return dict(zip(_HARNESS_FIELDS, values))


def _decode_harness_file(path, *, mask_provider):
    decoder = shutil.which("zstd")
    if not decoder:
        raise FileNotFoundError("zstd decoder required for DeepSeek Harness usage")
    completed = subprocess.run([decoder, "-dc", str(path)], check=True, capture_output=True, timeout=60)
    rows = []
    for raw in completed.stdout.splitlines():
        event = json.loads(raw)
        if event.get("type") != "assistant/message":
            continue
        data = event.get("data") or {}
        message = data.get("message") or {}
        source = message.get("source") or {}
        if source.get("kind") != "model":
            continue
        model, provider, message_id = source.get("model"), source.get("provider"), message.get("id")
        if not all(isinstance(x, str) and x for x in (model, provider, message_id)):
            raise ValueError("DeepSeek Harness response missing route or message ID")
        timestamp = event.get("time")
        if type(timestamp) is not int or timestamp <= 0:
            raise ValueError("invalid DeepSeek Harness response time")
        usage = data.get("usage")
        if usage is not None:
            if not isinstance(usage, dict):
                raise ValueError("invalid DeepSeek Harness usage")
            usage = [usage.get(field, 0) for field in _HARNESS_FIELDS]
            _harness_counts(usage)
            if not usage[-1]:
                continue
        # Dates and replay checks use the original millisecond timestamp. Never
        # persist message IDs, user-named routes, paths, session IDs or content.
        identity = hashlib.sha256(message_id.encode()).hexdigest()
        if mask_provider:
            provider = hashlib.sha256(provider.encode()).hexdigest()
        rows.append([identity, timestamp, model, provider, usage])
    return rows


def _cached_harness_rows(entry, key):
    try:
        if not isinstance(entry, list) or len(entry) != 2:
            return None
        checksum, rows = entry
        if not isinstance(rows, list) or checksum != _harness_checksum(key, rows):
            return None
        for identity, timestamp, model, provider, counts in rows:
            if (type(timestamp) is not int or timestamp <= 0 or not isinstance(model, str) or not model
                    or not all(re.fullmatch("[0-9a-f]{64}", x) for x in (identity, provider))):
                return None
            _harness_counts(counts)
        return rows
    except (TypeError, ValueError, RecursionError):
        return None


def collect_harness_usage(root=None, *, cache_path=None):
    """Read each response once across copied sessions, even on a cache hit."""
    root = Path(root) if root is not None else Path.home() / ".dsh" / "sessions"
    cache = {}
    if cache_path is not None:
        cache_path = Path(cache_path)
        try:
            saved = json.loads(cache_path.read_text())
            if isinstance(saved, dict):
                cache = saved
        except (OSError, ValueError, RecursionError):
            pass
    current, records = {}, {}
    for path in sorted(root.glob("**/session.v4.jsonl.zstd")):
        key = _harness_key(path, root)
        rows = _cached_harness_rows(cache.get(key), key)
        if rows is None:
            rows = _decode_harness_file(path, mask_provider=cache_path is not None)
            if _harness_key(path, root) != key:
                raise ValueError("DeepSeek Harness source changed during scan")
            if cache_path is not None:
                current[key] = [_harness_checksum(key, rows), rows]
        else:
            current[key] = cache[key]
        # The cache retains per-file candidates, not global winners. Deleting
        # the first copy must not silently erase a replay in a remaining file.
        for identity, timestamp, model, provider, values in rows:
            counts = _harness_counts(values)
            previous = records.get(identity)
            if previous is not None and previous["usage"] is not None:
                if counts is not None and (timestamp, model, provider, counts) != (
                        previous["time"], previous["model"], previous["provider"], previous["usage"]):
                    raise ValueError("conflicting DeepSeek Harness response replay")
                continue
            if previous is None or counts is not None:
                day = datetime.fromtimestamp(timestamp / 1000, DISPLAY_TIMEZONE).date().isoformat()
                records[identity] = {"date": day, "time": timestamp, "model": model, "provider": provider,
                                     "session": path.parent.name, "usage": counts}
    if cache_path is not None and current != cache:
        try:
            atomic_json(cache_path, current)
        except OSError:
            pass  # Cache failure must not block a validated fresh snapshot.
    return list(records.values())


def merge_harness_usage(data, records):
    """Add separately sourced Harness usage to a validated ccusage report."""
    result = deepcopy(data)
    counted = [record for record in records if record["usage"] is not None]
    harness_total = sum(record["usage"]["totalTokens"] for record in counted)
    metadata = result["metadata"]
    metadata["sources"] = [
        {"id": "ccusage", "tokens": result["kpi"]["totalTokens"]},
        {"id": "deepseek-harness-local", "tokens": harness_total,
         "responses": len(counted), "unquantifiedResponses": len(records) - len(counted),
         "sessions": len({r["session"] for r in records})},
    ]
    metadata["source"] = "ccusage+deepseek-harness-local" if records else "ccusage"
    if not counted:
        return result
    daily = {row["date"]: row for row in result["daily"]}
    monthly = {row["period"]: row for row in result["monthly"]}
    totals = {row["model"]: row for row in result["modelTotals"]}
    for record in counted:
        date, model, usage = record["date"], record["model"], record["usage"]
        count = usage["totalTokens"]
        day = daily.setdefault(date, _day(date))
        day["models"][model] = day["models"].get(model, 0) + count
        month = monthly.setdefault(date[:7], {"period": date[:7], "totalTokens": 0})
        month["totalTokens"] += count
        item = totals.setdefault(model, {"model": model, "tokens": 0})
        item["tokens"] += count
        result["kpi"]["totalTokens"] += count
        result["kpi"]["input"] += usage["inputTokens"]
        result["kpi"]["output"] += usage["outputTokens"]
        result["kpi"]["cacheRead"] += usage["cacheReadTokens"]
        result["kpi"]["cacheCreate"] += usage["cacheWriteTokens"]
    result["daily"] = sorted(daily.values(), key=lambda row: row["date"])
    result["monthly"] = sorted(monthly.values(), key=lambda row: row["period"])
    result["modelTotals"] = sorted(totals.values(), key=lambda row: -row["tokens"])
    return result


def atomic_json(path, data, *, javascript=False):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(dir=path.parent, prefix=".token-data-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w") as stream:
            text = json.dumps(data, ensure_ascii=False, allow_nan=False)
            stream.write("window.TOKEN_DATA=" + text + ";" if javascript else text)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


_PLACEHOLDER = re.compile(r"model_placeholder_m[0-9]{1,10}")
_GEMINI_ID = re.compile(r"gemini-[0-9][0-9.]*-[a-z0-9][a-z0-9._-]{0,82}")
_GEMINI_NAME = re.compile(r"Gemini [0-9][a-zA-Z0-9 .()+_-]{0,88}")


def _antigravity_id(model):
    return _PLACEHOLDER.fullmatch(model) or _GEMINI_ID.fullmatch(model)


def _protobuf_fields(blob):
    """Yield varints and length-delimited fields, skipping fixed-width values."""
    data = memoryview(blob)
    pos = 0

    def varint():
        nonlocal pos
        value = 0
        for shift in range(0, 70, 7):
            if pos >= len(data):
                break
            byte = data[pos]
            pos += 1
            value |= (byte & 127) << shift
            if byte < 128:
                return value
        raise ValueError("invalid protobuf varint")

    while pos < len(data):
        tag = varint()
        field, wire = tag >> 3, tag & 7
        if not 0 < field < 2**29:
            raise ValueError("invalid protobuf tag")
        if wire == 0:
            yield field, varint()
        elif wire in (1, 5):
            pos += 8 if wire == 1 else 4
        elif wire == 2:
            length = varint()
            if length > len(data) - pos:
                raise ValueError("truncated protobuf string")
            yield field, data[pos:pos+length]
            pos += length
        else:
            raise ValueError("unsupported protobuf wire type")
        if pos > len(data):
            raise ValueError("truncated protobuf value")


def _model_pairs(blob, wanted):
    # Use the ID present in this report: native (1,19) or legacy (1,20,2).
    # Pair only with the same generation's label (1,21), including effort.
    for field, generation in _protobuf_fields(blob):
        if field != 1 or isinstance(generation, int):
            continue
        ids, names, codes = set(), set(), set()
        for key, value in _protobuf_fields(generation):
            if key == 3 and isinstance(value, int):
                codes.add(value)
            elif key == 19 and not isinstance(value, int) and len(value) <= 96:
                model = bytes(value).lower().decode("ascii", "replace")
                if _GEMINI_ID.fullmatch(model):
                    ids.add(model)
            elif key == 20 and not isinstance(value, int):
                for attr, raw in _protobuf_fields(value):
                    if attr == 2 and not isinstance(raw, int) and 20 <= len(raw) <= 29:
                        model = bytes(raw).lower().decode("ascii", "replace")
                        if _PLACEHOLDER.fullmatch(model):
                            ids.add(model)
            elif key == 21 and not isinstance(value, int):
                name = bytes(value).decode("ascii", "replace") if len(value) <= 96 else ""
                names.add(name if _GEMINI_NAME.fullmatch(name) else None)
        if names:
            ids.intersection_update(wanted)
            for model in ids:
                yield model, next(iter(names)) if len(ids) == len(names) == 1 else None, (
                    next(iter(codes)) if len(codes) == 1 else None)


def _record_alias(mapping, model, name):
    # A conflicting label permanently disqualifies this ID for this snapshot.
    mapping[model] = name if mapping.get(model, name) == name else None


def _read_step_counts(db, codes):
    # gen_metadata identifies the model only. Never sum both tables.
    rows = []
    for (blob,) in db.execute("SELECT metadata FROM steps WHERE typeof(metadata)='blob'"):
        step = dict(_protobuf_fields(blob))
        if 9 not in step:
            continue
        receipt = dict(_protobuf_fields(step[9]))
        model = codes.get(receipt.get(1))
        if not model:
            continue
        # Match ccusage's parse_step_metadata: field 8 takes precedence over 1
        # when generation spans midnight. A step can have only one of them.
        seconds = dict(_protobuf_fields(step[8] if 8 in step else step[1]))[1]
        day = datetime.fromtimestamp(seconds, DISPLAY_TIMEZONE).date().isoformat()
        inputs, outputs, cache, reasoning = (receipt.get(i, 0) for i in (2, 10, 5, 9))
        if receipt.get(3, 0) != outputs + reasoning:
            raise ValueError('inconsistent Antigravity output')
        # Forks can replay the same receipt in different databases. Prefer
        # response ID, then provider message ID, then message ID. Never cache
        # raw IDs or coalesce anonymous events solely because counts match.
        fingerprint = None
        for field in (11, 12, 7):
            identity = receipt.get(field)
            if isinstance(identity, memoryview) and identity:
                fingerprint = hashlib.sha256(bytes([field]) + identity).hexdigest()
                break
        counts = dict(input=inputs, output=outputs, cache=cache, reasoning=reasoning)
        if not all(type(n) is int for n in counts.values()):
            raise ValueError('invalid Antigravity token count')
        rows.append([fingerprint, day, model, counts])
    return rows


def _read_model_names(path, wanted):
    names, codes = {}, {}
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=0.05)) as db:
        db.execute("PRAGMA trusted_schema=OFF")
        for (blob,) in db.execute("SELECT data FROM gen_metadata WHERE typeof(data)='blob'"):
            try:
                pairs = list(_model_pairs(blob, wanted))
            except ValueError:
                continue
            for model, label, code in pairs:
                _record_alias(names, model, label)
                if code is not None:
                    _record_alias(codes, code, model if label else None)
        try:
            steps = _read_step_counts(db, codes) if codes else []
        except (sqlite3.Error, KeyError, ValueError, TypeError, OverflowError, OSError):
            steps = []  # Missing or incompatible steps must not break model labels.
    return {'names': names, 'steps': steps}


def _alias_cache_key(path, wanted):
    # Cache no conversation paths or IDs. WAL changes can precede DB writes.
    signature = ["v4", sorted(wanted)]
    for suffix in ("", "-wal", "-journal"):
        try:
            st = Path(str(path) + suffix).stat()
            signature.append((st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns))
        except FileNotFoundError:
            signature.append(None)
    return hashlib.sha256(json.dumps(signature).encode()).hexdigest()


def antigravity_metadata(models, cache_path, root=None):
    """Look up model labels and per-day receipts for ccusage reconciliation."""
    wanted = {m for m in models if _antigravity_id(m)}
    if not wanted:
        return {}, {}
    root = Path(root) if root is not None else Path.home() / ".gemini/antigravity/conversations"
    try:
        cache = json.loads(cache_path.read_text())
        if not isinstance(cache, dict):
            cache = {}
    except (OSError, ValueError, RecursionError):
        cache = {}
    current, combined = {}, {}
    seen, disputed_days = {}, set()
    daily = defaultdict(lambda: defaultdict(Counter))
    for path in root.glob("*.db"):
        try:
            key = _alias_cache_key(path, wanted)
            entry = cache.get(key)
            if not _valid_entry(entry, wanted):
                entry = _read_model_names(path, wanted)
            if key == _alias_cache_key(path, wanted):
                current[key] = entry
            for model, name in entry['names'].items():
                _record_alias(combined, model, name)
            for fingerprint, day, model, counts in entry['steps']:
                if fingerprint:
                    if fingerprint in seen:
                        previous = seen[fingerprint]
                        if previous != (day, model, counts):
                            disputed_days.update([previous[0], day])
                        continue
                    seen[fingerprint] = (day, model, counts)
                daily[day][model].update(counts)
        except (OSError, sqlite3.Error, ValueError):
            continue
    if current != cache:
        try:
            atomic_json(cache_path, current)
        except OSError:
            pass  # The cache is optional.
    aliases = {model: name for model, name in combined.items() if name}
    return aliases, {day: counts for day, counts in daily.items()
                     if day not in disputed_days and counts.keys() <= aliases.keys()}


def _valid_entry(entry, wanted):
    if not isinstance(entry, dict) or not isinstance(entry.get('names'), dict) or not isinstance(entry.get('steps'), list):
        return False
    for model, name in entry['names'].items():
        if model not in wanted or not (name is None or isinstance(name, str) and _GEMINI_NAME.fullmatch(name)):
            return False
    for row in entry['steps']:
        if not isinstance(row, list) or len(row) != 4:
            return False
        fingerprint, day, model, counts = row
        if fingerprint is not None and not (isinstance(fingerprint, str) and re.fullmatch('[0-9a-f]{64}', fingerprint)):
            return False
        if not isinstance(day, str) or not isinstance(model, str) or model not in entry['names']:
            return False
        if not isinstance(counts, dict) or counts.keys() != {'input', 'output', 'cache', 'reasoning'}:
            return False
        if not all(type(n) is int and n >= 0 for n in counts.values()):
            return False
    return True


def resolve_binary(directory):
    override = os.environ.get("TOKENMENU_CCUSAGE_BIN")
    if override:
        return Path(override)
    candidates = [directory / "ccusage", Path(__file__).resolve().parent.parent / "ccusage"]
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    raise FileNotFoundError("bundled_ccusage_missing")


def _ccusage_report(binary, timeout):
    # ccusage 20.1.3 also scans Harness by default. Keep that source exclusively
    # in collect_harness_usage(), which deduplicates across copied sessions.
    with tempfile.TemporaryDirectory(prefix="tokenmenu-dsh-") as empty_home:
        (Path(empty_home) / "sessions").mkdir()
        env = {**os.environ, "CCUSAGE_TELEMETRY_DISABLED": "1",
               "DO_NOT_TRACK": "1", "DSH_HOME": empty_home}
        options = dict(env=env, check=True, capture_output=True, text=True)
        version = subprocess.run([str(binary), "--version"], timeout=10, **options).stdout.strip()
        if version != "ccusage " + VERSION:
            raise ValueError("unexpected_ccusage_version")
        completed = subprocess.run([str(binary), "daily", "--json", "--timezone", DISPLAY_TIMEZONE.key,
            "--sections", "daily,monthly", "--offline"], timeout=timeout, **options)
    return json.loads(completed.stdout)


def _guard_sources(path, data):
    # A missing directory can look like a successful empty scan. Reject a lost
    # source without imposing monotonic totals on legitimate history revisions.
    current = {s["id"]: s["tokens"] for s in data["metadata"]["sources"]}
    if not data["kpi"]["totalTokens"] or sum(current.values()) != data["kpi"]["totalTokens"]:
        raise ValueError("empty or inconsistent usage")
    if all(current.values()):
        return
    try:
        old = json.loads(path.read_text().strip().removeprefix("window.TOKEN_DATA=").removesuffix(";"))
    except (FileNotFoundError, ValueError):
        return
    if not isinstance(old, dict) or not isinstance(old.get("metadata"), dict):
        return
    for source in old["metadata"].get("sources", []):
        if source["tokens"] and current.get(source["id"]) == 0:
            raise ValueError("previously populated usage source is empty")


def refresh(directory, *, timeout=180):
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    status_path = directory / "usage-refresh-status.json"
    with (directory / ".usage-refresh.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Token usage refresh already running")
            return 0
        started = time.time()
        atomic_json(status_path, {"state": "refreshing", "startedAt": started, "version": VERSION})
        try:
            report = _ccusage_report(resolve_binary(directory), timeout)
            aliases, receipts = antigravity_metadata(
                (b['modelName'] for day in report['daily'] for b in day['modelBreakdowns']),
                directory / ".antigravity-model-aliases.json")
            data = build_data(report, antigravity=receipts)
            data["metadata"]["modelAliases"] = aliases
            data = merge_harness_usage(data, collect_harness_usage(cache_path=directory / _HARNESS_CACHE))
            _guard_sources(directory / "data.js", data)
            data["metadata"]["refreshedAt"] = datetime.now(timezone.utc).isoformat()
            atomic_json(directory / "data.js", data, javascript=True)
            atomic_json(status_path, {"state": "success", "startedAt": started, "finishedAt": time.time(),
                "version": VERSION, "latestDate": data["daily"][-1]["date"] if data["daily"] else "",
                "totalTokens": data["kpi"]["totalTokens"]})
            print(f"done: {len(data['daily'])} days, {data['kpi']['totalTokens']:,} tokens ({VERSION})")
            return 0
        except Exception as error:
            # No log/conversation bodies are placed in the UI diagnostic.
            atomic_json(status_path, {"state": "failed", "startedAt": started, "finishedAt": time.time(),
                "version": VERSION, "errorCode": type(error).__name__, "message": "用量更新失败，保留上次数据并稍后重试"})
            print("Token usage refresh failed: " + type(error).__name__, file=sys.stderr)
            return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state-dir", default=os.environ.get("TOKENMENU_DATA_DIR", str(Path.home() / "Library/Application Support/TokenMenu")))
    parser.add_argument("--export", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.export:
        if not args.output:
            parser.error("--export requires --output")
        data = build_data(json.loads(args.export.read_text()))
        atomic_json(args.output, data, javascript=True)
        return 0
    return refresh(args.state_dir)


if __name__ == "__main__":
    raise SystemExit(main())
