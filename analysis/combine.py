#!/usr/bin/env python3
"""Add up memtier processes that ran side by side.

    combine.py <dir> <processes>     reads <dir>/sat_*.json, writes <dir>/sat_combined.json

The rate counts only the time in which every process was running, from memtier's per-second
counts. The sum of the processes' own rates is too high when they don't start together,
because each of them then also counts time in which others were idle. September's script did
that: run again in December 2026, it made a 48-shard cluster look 13% faster than it was, and
56% with 1 KB values.
Fails if a process is missing or if they shared less than 80% of the run.
p50 is the median of the processes' p50s, p99 and p99.9 are the slowest one's.
"""
import glob
import json
import statistics
import sys

folder, wanted = sys.argv[1], int(sys.argv[2])
runs = [json.load(open(p))["ALL STATS"] for p in sorted(glob.glob(f"{folder}/sat_[0-9]*.json"))]
if len(runs) != wanted:
    sys.exit(f"[err] {len(runs)} of {wanted} memtier processes left a result: not recorded")

times = [(r["Runtime"]["Start time"], r["Runtime"]["Finish time"]) for r in runs]  # in milliseconds
begin, end = max(s for s, _ in times), min(f for _, f in times)
shared = (end - begin) / max(f - s for s, f in times)
print(f"clients ran together for {shared:.0%} of the run")
if shared < 0.8:
    sys.exit("[err] that is too little to say what they do together: not recorded")

done = 0.0
for (start, finish), run in zip(times, runs):
    for second, cell in run["Totals"]["Time-Serie"].items():
        a = start + int(second) * 1000
        b = min(a + 1000, finish)
        if b > a:
            done += cell["Count"] * max(0, min(b, end) - max(a, begin)) / (b - a)
rate = done / (end - begin) * 1000


def add(key):
    return sum(float(r["Totals"].get(key) or 0) for r in runs)


def tail(p, pick):
    return round(pick(float(r["Totals"]["Percentile Latencies"][p]) for r in runs), 3)


scale = rate / add("Ops/sec")  # hits, misses and bytes follow the operations
totals = {key: round(add(key) * scale, 2) for key in ("Hits/sec", "Misses/sec", "KB/sec")}
totals.update({
    "Ops/sec": round(rate, 2),
    "Connection Errors": int(add("Connection Errors")),
    "Percentile Latencies": {"p50.00": tail("p50.00", statistics.median),
                             "p99.00": tail("p99.00", max), "p99.90": tail("p99.90", max)},
})
json.dump({"ALL STATS": {"Totals": totals}}, open(f"{folder}/sat_combined.json", "w"))
