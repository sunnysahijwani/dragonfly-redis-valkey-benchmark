# Dragonfly vs Redis vs Valkey — a fair, reproducible benchmark

A methodology-first throughput/latency/memory benchmark of **Dragonfly**, **Redis**,
and **Valkey** on **48 real bare-metal cores** — with the harness, pinned versions,
and raw data so you can rerun and challenge every number.

📖 **Full write-up:** https://two-techies.com/blog/dragonfly-vs-redis-valkey-benchmark
🔬 **Interactive explorer — filter the raw runs yourself:** https://two-techies.com/benchmarks/dragonfly-redis-valkey
➕ **KeyDB and Garnet on the same harness:** https://two-techies.com/blog/keydb-vs-garnet-benchmark

![Throughput by server cores: Dragonfly climbs to 15.5M ops/s at 48 cores, a Redis cluster behind one memtier stays near 5M, and the two dashed ceiling lines, which are too high, reach 40M](images/02-scaling.png)

*The two dashed "ceiling" lines are too high and are being re-measured: see [Known limits](#known-limits--stated-not-buried).*

## The headline (48 cores, read-heavy, pipelined)

| Configuration | Throughput |
|---|---|
| Redis Cluster — **fully driven** (one memtier per shard) | **40.6M ops/s** — [too high, being re-measured](#known-limits--stated-not-buried) |
| **Dragonfly** — single process | **15.5M ops/s** |
| Redis Cluster — **realistic** (one cluster-mode memtier) | **4.6M ops/s** |

The cluster's *raw* ceiling stays above Dragonfly's number even after that
correction, but reaching it took 48 memtier processes, each sending only the keys
its shard owns. Behind one ordinary client, Dragonfly's single process did
**3.4× the 48-shard cluster**. It's a trade-off between **raw throughput and
operational simplicity** — quantified.

## 🔬 Explore the raw runs in your browser

Don't take the tables on trust — **[open the interactive explorer](https://two-techies.com/benchmarks/dragonfly-redis-valkey)**
and filter the recorded runs by engine, core count, workload, value size and
pipeline depth. Medians are computed live from the CSVs in this repo, and a health
panel shows each series' lowest hit rate and its connection errors.

- Main capture (Redis / Valkey / Dragonfly): https://two-techies.com/benchmarks/dragonfly-redis-valkey
- KeyDB + Garnet session: https://two-techies.com/benchmarks/keydb-garnet-benchmark

The page also ships here as `explorer.html`. Serve the repo root
(`python3 -m http.server 8765`) and open `http://localhost:8765/explorer.html`. To
see your own runs, open the file directly in a browser and pick your
`results/runs.csv`. The chart library loads from a CDN.

## Also measured: KeyDB and Garnet

A second session, on 9 September, pointed the same harness at KeyDB and Garnet.
**The client was a different machine** (`c7a.24xlarge`, AMD, no placement group), so
these numbers are not comparable to the table above — only to each other.

| Engine (single process) | Throughput | p50 | bytes/key |
|---|---|---|---|
| **Garnet** 2.1.6 (Microsoft, .NET), 48 cores | **≥21.4M ops/s** — a floor: the client ran out first | 0.68 ms | not measured |
| **KeyDB** 6.3.4, 16 cores | **636K ops/s** — *refuses to start with more threads* | 22.85 ms | 200.3 |

Garnet scaled almost linearly to 16 cores (15.8M) and was still climbing at 48,
where the client's threads were saturated and the server's cores were not. KeyDB
accepts at most 16 server threads: with more it doesn't slow down, it fails to start
(`Invalid number of threads specified`).
Write-up: https://two-techies.com/blog/keydb-vs-garnet-benchmark

**KiviDB** is in the harness too (`scripts/up.sh kividb`), with no results published yet.

## TL;DR findings

- **Scaling:** Dragonfly climbs from 2M ops/s on 4 cores to 15.5M on 48. Behind one
  cluster-mode memtier, the cluster peaks at 5M with 8 shards and is at 4.6M with 48:
  more shards don't help that client. The *ceiling* rises with every step in shards
  (its exact figures are too high, see Known limits).
- **The cluster-driving problem:** one cluster-mode memtier leaves 48 shards mostly
  idle (16–36% busy in the checks before the capture), so its number is the client's
  limit, not the cluster's — so we report the cluster **two ways**.
- **Latency (p50):** Dragonfly 0.9 ms, a well-driven cluster 0.6 ms (p99: 2.4 and
  1.5 ms). Behind one cluster-mode memtier it is 84 ms, nearly all of it queuing:
  memtier opens a connection to every shard for each of its 960 clients, 46,080 in
  all, so far more requests are waiting at once.
- **Multi-key** (MGET/MSET across the keyspace): Dragonfly does it; clusters can't
  (CROSSSLOT) without hash-tag co-location.
- **Memory:** with 100-byte text values Dragonfly uses 12% less than Redis and 13%
  less than Valkey (146 vs 165 and 169 bytes/key). It packs ASCII text: with random
  bytes it needs 162 and the others don't change, so most of the gap closes.

## What makes it fair

- **Three configurations, not two:** one Dragonfly process against a Redis/Valkey
  **cluster**, because a single Redis runs its commands on one thread. The cluster is
  reported both **realistic** and **fully driven**.
- Client on a **separate box** of the same size (96 vCPUs each). Dragonfly's 48-core
  setup was checked to be **server-bound** (server at 100% CPU, client at 22%). Not
  every row is: 1 KB values at pipeline 16 reach the 37.5 Gbps link, and the realistic
  cluster rows show the client's limit by design.
- Keyspace **pre-populated**, so reads hit real data (hit rate at least 0.9996).
- Each engine on its **native I/O path** (Dragonfly `io_uring`, Redis/Valkey `epoll`).
- Images **pinned by digest**. Every row records its workload, client settings and
  core count; versions and `maxmemory` are not in the rows, they are under Setup.
- More on the method, including a bias caught in our own setup: see the blog series.

## Known limits — stated, not buried

- **⚠️ The fully driven "ceiling" rows (`cluster-sat`) are too high.** The script
  started one client per shard in a loop and added up their rates, but the clients
  only partly overlapped. The 1 KB rows prove it: at 16, 24 and 48 shards they add
  up to 41–57 Gbps of values on a 37.5 Gbps link. All ten 1 KB rows fit clients
  starting about 0.22 s apart; with that gap, the 100 B ceiling at 48 shards would
  be near 37M ops/s, not 40.6M. That is an estimate until it is re-measured, and the
  latencies in those rows come from the same runs. `cluster-saturate.sh` now starts
  every client together and won't record a run that didn't overlap. The rows with a
  single client (`single`, `cluster`) are not affected. The ceiling is also one run
  per point; the others are the median of two.
- **The realistic number depends on the client.** On 9 September the same cluster and
  the same memtier settings gave 6.9M ops/s from the AMD client, not 4.6M. Dragonfly
  was not rerun that day, so 3.4× holds for the September 1 client only.
- **One cluster layout.** Every published cluster has one shard per core and one I/O
  thread per shard. Others, such as fewer shards with more I/O threads, were not
  compared, so this may not be the best Redis or Valkey can do.
- **Docker's seccomp filter was off for Dragonfly only.** Docker's default profile
  blocks `io_uring`, so in September Dragonfly ran without it; Redis, Valkey, KeyDB
  and Garnet ran with it. What the filter costs them was not measured. The scripts now
  turn it off for every engine.
- **Garnet's number is a floor, not a ceiling.** The client saturated before the
  server did, so the real figure is higher and unmeasured here.
- **Single node.** No failover, replication, or multi-node Dragonfly/Garnet
  cluster mode. Durability is off on every engine, identically — this is a cache
  comparison.
- **memtier is synthetic.** Uniform-random keys, values of one repeated letter, no
  application serialisation. The workload knobs are in `config.env` if you have a more
  representative one.
- **⚠️ `server_cpus` is wrong on some rows.** In `runs-aws.csv` the `single` and
  `cluster` rows say `0-3` at every core count: the script recorded a default instead
  of the real value. So do the AWS rows of `runs-session2-aws.csv`. The `cluster-sat`
  rows in `runs-aws.csv` are right. Only the label was wrong: at n cores the engine
  was pinned to physical cores 0 to n-1, and never to their hyperthread siblings
  (48-95). `cores_used` and `shards` are correct throughout, and `run-2box.sh` now
  records the real value.
- **`key_max` means different things in the two cluster modes.** For `cluster` it is
  the whole keyspace: 1,000,000 keys. For `cluster-sat` it is the keys *per shard*:
  100,000 each, so 4.8M in all at 48 shards but only 0.4M at 4. The effect on the
  rates was not measured.

## Setup

- **Server:** AWS `c7i.metal-24xl` — bare metal, Intel Xeon 8488C (Sapphire Rapids),
  48 physical cores, single NUMA, 192 GB. **Client:** `c7i.24xlarge`. us-east-1, same AZ + placement group.
- **Published versions:** Redis 8.2.8 · Valkey 8.1.9 · Dragonfly v1.40.1 · KeyDB 6.3.4 ·
  Garnet 2.1.6 · memtier_benchmark 2.5.1. `config.env` now pins newer engines for the next
  capture; `git checkout 59ce078 -- config.env` brings the published ones back.
- **September's settings:** `MAXMEMORY=32gb`, 48 memtier threads × 20 connections, 1M keys, 20 s
  a run, median of 2. Ceiling: 2 threads × 15 connections and 100k keys per shard, 15 s, one run.

## Reproduce it

```bash
# 1. edit config.env (versions, cores, workload matrix)
# 2. single-box run (Docker, 8+ CPUs, about 25 minutes; TEST_TIME=2 for a quick look):
bash scripts/run-phase-a.sh
# 3. two-box run (server + client, bare metal): see PHASE-B-RUNBOOK.md
# 4. the cluster ceiling, on the client, with a 48-shard cluster up on the server:
HOST_NET=1 PIPELINES=16 TEST_TIME=15 SERVER_CPUS=0-47 \
  bash scripts/cluster-saturate.sh redis <server-private-ip> 7001 48
#    (run-clustersat-sweep.sh does every core count; cluster-saturate-native.sh needs no Docker)
# 5. regenerate the analysis tables from the raw data:
python3 analysis/analyze-aws.py > results/FINDINGS.md
#    (the charts in images/ are pre-rendered)
```

## Repo layout

```
config.env             all knobs (pinned image digests, cores, workload matrix)
scripts/               the harness (up / bench / cluster-saturate / ramp / run-2box …)
analysis/              parse + report tables from the CSVs
explorer.html          the interactive explorer
results/
  runs-aws.csv              the main capture, 1 September 2026 (350 runs)
  runs-session2-aws.csv     KeyDB and Garnet, 9 September: rows with run_id 20260909-*
                            (the other 143 are earlier laptop tests, not results)
  runs-aws-diagnostics.csv  7 check runs from before the main capture
  FINDINGS.md               analysis tables of runs-aws.csv
  memory-aws.txt            bytes/key: Dragonfly, Redis, Valkey
  memory-check.txt          bytes/key with text and with random values, plus KeyDB (laptop)
  crossslot-aws.txt         the cross-slot operational demo
PHASE-B-RUNBOOK.md     the two-box AWS setup, step by step
images/                the result charts (PNG)
```

## Credits & license

Benchmarking notes from **the DragonflyDB team** helped shape the approach. Harness released under the **MIT License**.
Rerun it, break it, tell me where I'm wrong — that's the point.
