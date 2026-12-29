#!/usr/bin/env python3
"""The December 2026 capture (results/runs-dec-aws.csv) as tables.
Read-only: prints markdown. results/FINDINGS-DEC.md is its output."""
import csv
import os
import statistics

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROWS = list(csv.DictReader(open(os.path.join(ROOT, "results", "runs-dec-aws.csv"))))
CORES = [4, 8, 16, 24, 48]
ENGINES = [("redis", "Redis Cluster"), ("valkey", "Valkey Cluster"), ("kividb", "KiviDB"),
           ("garnet", "Garnet"), ("dragonfly", "Dragonfly")]
WHY = {"client": "the client", "network-cpus": "the client's network CPUs", "link": "the network link",
       "none": "nothing was full", "engine": "the engine"}


def cell(engine, clients, cores, pipe=16, ratio="1:10", size=100):
    """The repeats of one cell. Seven of the 20 cells with many clients at 48 cores were measured twice.
    This takes the runs in which all of the client's CPUs handled its network traffic (note "spread"): in
    the others (notes "current" and "many-clients") eight full CPUs limited the clusters and Garnet."""
    rows = [r for r in ROWS if r["engine"] == engine and r["cores_used"] == str(cores) and r["ratio"] == ratio
            and r["pipeline"] == str(pipe) and r["data_bytes"] == str(size)
            and r["mode"].endswith("-sat") == (clients == "many")]
    return [r for r in rows if r["note"].startswith("spread")] or rows


def med(rows, column):
    return statistics.median(float(r[column]) for r in rows)


def why(rows):
    """What was full in most of the repeats. In a tie "the engine" loses, so that the cell gets its ≥."""
    limits = [r["limit"] for r in rows]
    return max(sorted(set(limits)), key=lambda x: (limits.count(x), x != "engine"))


def mops(rows):
    if not rows:
        return "—"
    return ("" if why(rows) == "engine" else "≥") + f"{med(rows, 'ops_per_sec') / 1e6:.2f}"


def table(title, clients, **workload):
    print(f"\n### {title} — millions of operations a second, by cores\n")
    print("| | " + " | ".join(map(str, CORES)) + " |\n|" + "---|" * (len(CORES) + 1))
    for engine, name in ENGINES:
        cells = [mops(cell(engine, clients, c, **workload)) for c in CORES]
        if set(cells) != {"—"}:
            print(f"| {name} | " + " | ".join(cells) + " |")


print("# The December 2026 capture")
print(f"""
{len(ROWS)} runs, 28 December 2026. Server c7i.metal-24xl (48 physical cores), client c7i.24xlarge, us-east-1,
same placement group. Medians. Versions and settings: see the README.

**≥ means that the engine was not the limit:** its cores were less than 95% busy, so a client or a network
that can do more might get more out of it. — means not measured.
**One client** is one memtier process, 48 threads with 20 connections each. **Many clients** is one memtier
process per server core, 2 threads with 15 connections each; for a cluster, one per shard.""")

table("One client: 100 B, 10 reads per write, pipeline 16", "one")
table("Many clients: 100 B, 10 reads per write, pipeline 16", "many")
table("One client: 100 B, 10 reads per write, no pipelining", "one", pipe=1)

print("\n### 48 cores, 100 B, 10 reads per write, pipeline 16: what stopped each one\n")
print("| | clients | M ops/s | runs from–to | engine's cores busy | client's CPUs busy | Gbps sent | limit | p50 ms | p99 ms |")
print("|" + "---|" * 10)
for clients in ("one", "many"):
    for engine, name in ENGINES:
        rows = cell(engine, clients, 48)
        if rows:
            low, high = (f(float(r["ops_per_sec"]) for r in rows) / 1e6 for f in (min, max))
            print(f"| {name} | {clients} | {mops(rows)} | {low:.2f}–{high:.2f} ({len(rows)}) | {med(rows, 'engine_busy'):.0f}% | "
                  f"{med(rows, 'client_busy'):.0f}% | {med(rows, 'server_gbps'):.1f} | {WHY[why(rows)]} | "
                  f"{med(rows, 'p50_ms'):.2f} | {med(rows, 'p99_ms'):.2f} |")

print("\n### 48 cores, the other workloads — millions of commands a second\n")
print("| workload | clients | " + " | ".join(name for _, name in ENGINES) + " |\n|" + "---|" * (len(ENGINES) + 2))
for label, clients, workload in [
        ("10 reads per write, no pipelining", "many", dict(pipe=1)),
        ("half writes, pipeline 16", "one", dict(ratio="1:1")),
        ("half writes, pipeline 16", "many", dict(ratio="1:1")),
        ("half writes, no pipelining", "one", dict(ratio="1:1", pipe=1)),
        ("1 KB values, 10 reads per write, pipeline 16", "many", dict(size=1024)),
        ("MGET of 10 keys, pipeline 16", "one", dict(ratio="mget10")),
        ("MSET of 10 keys, pipeline 16", "one", dict(ratio="mset10"))]:
    cells = [mops(cell(engine, clients, 48, **workload)) for engine, _ in ENGINES]
    if set(cells) != {"—"}:
        print(f"| {label} | {clients} | " + " | ".join(cells) + " |")
print("\nA cluster refuses MGET and MSET when the keys belong to different shards (CROSSSLOT), so those cells are empty.")

# ---- the checks: runs-dec-aws-checks.csv ----
CHECKS = list(csv.DictReader(open(os.path.join(ROOT, "results", "runs-dec-aws-checks.csv"))))


def check(note, size="100", cores="48", engine=None, pipe="16"):
    return [r for r in CHECKS if r["note"] == note and r["data_bytes"] == size and r["cores_used"] == cores
            and r["pipeline"] == pipe and engine in (None, r["engine"])]


print("\n## The checks\n\n### September's script next to the fixed one: Redis 8.2.8, 48 shards, pipeline 16\n")
print("| values | script | sum of the clients' rates | rate while all ran | shared time | Gbps sent |\n|" + "---|" * 6)
for size, label in (("100", "100 B"), ("1024", "1 KB")):
    for note, script in (("sept-image-sept-script", "September's"), ("sept-image-fixed-script", "fixed"),
                         ("sept-image-no-filter", "fixed, without Docker's seccomp filter")):
        rows = check(note, size)
        if rows:
            print(f"| {label} | {script} | {med(rows, 'sum_of_rates') / 1e6:.2f}M | {med(rows, 'ops_per_sec') / 1e6:.2f}M | "
                  f"{med(rows, 'clients_together'):.0f}% | {med(rows, 'server_gbps'):.1f} |")

print("\n### How far one client process gets (48 server cores, pipeline 16, one run each)\n")
print("| threads x connections | KiviDB | Garnet | Dragonfly |\n|---|---|---|---|")
for setting in ("48x20", "96x5", "96x10", "96x20"):
    cells = [check(f"ramp-{setting}", engine=e) for e in ("kividb", "garnet", "dragonfly")]
    print(f"| {setting} | " + " | ".join(f"{mops(x)}M, client {med(x, 'client_busy'):.0f}% busy" for x in cells) + " |")

print("\n### KiviDB's builds (16 server cores, many clients, pipeline 16)\n")
print("| build | M ops/s | runs from–to |\n|---|---|---|")
for build, label in (("image", "Docker image"), ("release", "release binary"), ("full", "-full, with Lua and TLS")):
    rows = check(f"build-{build}", cores="16")
    low, high = (f(float(r["ops_per_sec"]) for r in rows) / 1e6 for f in (min, max))
    print(f"| {label} | {mops(rows)} | {low:.2f}–{high:.2f} ({len(rows)}) |")

# ---- with and without a memory limit: runs-dec-aws-maxmemory.csv ----
MAXMEMORY = list(csv.DictReader(open(os.path.join(ROOT, "results", "runs-dec-aws-maxmemory.csv"))))
SETTINGS = [("kividb", "1.3.0-", "KiviDB 1.3.0"), ("kividb", "1.3.1-", "KiviDB 1.3.1"), ("redis", "", "Redis Cluster 8.12.2"),
            ("dragonfly", "", "Dragonfly 2.2.1")]


def with_limit(engine, version, limit, cores):
    return [r for r in MAXMEMORY if r["engine"] == engine and r["note"] == f"{version}limit-{limit}"
            and r["cores_used"] == str(cores)]


def cpu_time(rows):
    """Cores x busy / throughput, in microseconds. An engine that isn't full may work less efficiently."""
    return f"{int(rows[0]['cores_used']) * med(rows, 'engine_busy') / 100 / med(rows, 'ops_per_sec') * 1e6:.2f}" if rows else "—"


print(f"""
## With and without a memory limit

{len(MAXMEMORY)} more runs on the same day, on a second pair of the same machine types: one client process per core, 100 B,
10 reads per write, pipeline 16, three runs a cell, medians. "32 GB" is `--maxmemory 32gb` as in all other runs,
"none" is `--maxmemory 0`. Dragonfly then sets its own limit, here 148 GiB. Garnet was not run: its memory
always has a fixed size. Compare these numbers with each other, not with the tables above: at 48 cores the
Redis Cluster got 4% less out of this client.""")
for title, show in (("Millions of operations a second, by cores", mops),
                    ("Microseconds of CPU time per command, by cores (only an indication where the table above has a ≥)", cpu_time)):
    print(f"\n### {title}\n\n| | limit | " + " | ".join(map(str, CORES)) + " |\n|" + "---|" * (len(CORES) + 2))
    for engine, version, name in SETTINGS:
        for limit, label in (("32gb", "32 GB"), ("0", "none")):
            print(f"| {name} | {label} | " + " | ".join(show(with_limit(engine, version, limit, c)) for c in CORES) + " |")

print("""
## The columns that only the December files have

The harness does not write the last nine. They were calculated after the capture from one-second samples of
both machines (/proc/stat and /proc/net/dev) and from each client's JSON file, for the time in which every
client was running (sum_of_rates: each client's whole run).

| column | meaning |
|---|---|
| ops_per_sec | with many clients: the rate while all of them ran, from memtier's per-second counts |
| p50_ms, p99_ms, p999_ms | with many clients: the median of the clients' p50s; the slowest client's p99 and p99.9 |
| sum_of_rates | the clients' own rates added up. Too high when they did not run at the same time |
| clients_together | the share of the run in which every client was running, in percent |
| engine_busy, engine_cores_full | average load of the engine's cores in percent; how many were at least 95% busy |
| client_busy, client_cpus_full | the same for the client's 96 CPUs |
| server_gbps, client_gbps | what each machine sent over the network |
| limit | what was full, the first that applies: |
| | `engine`: its cores, at least 95% busy on average |
| | `client`: its CPUs, or all of memtier's threads |
| | `link`: one of the two machines sent at least 37 Gbps |
| | `network-cpus`: at least 6 of the 8 CPUs that serve the client's network card |
| | `none`: nothing |

Both machines are rated at 37.5 Gbps. Most runs that reached it ended at 37.6 Gbps, some at 38.9 to 39.6. Garnet's
1 KB run is one of those, hence its lead in that row.

19 of the 320 runs were refused on the day, because their clients shared less than 95% of the run: all 11 of
Garnet's with many clients at 48 cores and 8 of Dragonfly's. So were all 6 of Dragonfly's in the runs on the memory
limit. Their rows were calculated from the same files.
The scripts now count only the shared time and refuse less than 80%.

The column `note` says what a run was for: `current` and `many-clients` are the normal runs with many clients,
`spread` the ones in which all of the client's CPUs handled its network traffic (scripts/spread-network.sh),
`one-client`, `scale-…` and `matrix` the ones with one client. `-p1` stands for no pipelining. In
runs-dec-aws-maxmemory.csv it is the memory limit, `limit-32gb` or `limit-0`, with KiviDB's version in front. Its
48-core runs are like `spread`: all of the client's CPUs handled its network traffic.""")
