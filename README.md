# Dragonfly vs Redis vs Valkey vs KiviDB vs Garnet — a fair, reproducible benchmark

A methodology-first throughput/latency/memory benchmark of **Redis**, **Valkey**, **Dragonfly**,
**KiviDB** and **Garnet** on **48 real bare-metal cores** — with the harness, pinned versions,
and raw data so you can rerun and challenge every number.

📖 **Full write-up (September versions):** https://two-techies.com/blog/dragonfly-vs-redis-valkey-benchmark
🔬 **Interactive explorer (September runs), filter them yourself:** https://two-techies.com/benchmarks/dragonfly-redis-valkey
➕ **KeyDB and Garnet, September:** https://two-techies.com/blog/keydb-vs-garnet-benchmark

![Throughput by server cores in two panels. Behind one client process, KiviDB and Garnet stop near 18M ops/s, Dragonfly reaches 15M and a Redis cluster never gets past 5.3M. Behind one client process per core, the Redis cluster reaches 44M, Garnet 42M, KiviDB 36M, or 43M without a memory limit, and Dragonfly 15M.](images/dec-scaling.png)

## The headline (48 cores, read-heavy, pipelined)

28 December 2026. 100-byte values, 10 reads per write, pipeline 16. Every engine had a memory limit of 32 GB, in
the clusters every shard.

| 48 server cores | One client process | One client process per core | What was full there |
|---|---|---|---|
| **Redis Cluster** 8.12.2, 48 shards | ≥4.4M | **≥44.0M ops/s** | the client's network CPUs, and nearly the 37.5 Gbps link |
| **Valkey Cluster** 9.2.2, 48 shards | ≥4.5M | **≥43.7M** | the same |
| **Garnet** 2.2.15, one process | ≥17.7M | **≥41.9M** | the same |
| **KiviDB** 1.3.0, one process | ≥17.8M | **36.1M** | its own 48 cores |
| **KiviDB** 1.3.1, one process | not measured | **37.7M** | its own 48 cores ([second session](#kividb-is-slower-with-a-memory-limit)) |
| **KiviDB** 1.3.0 without a memory limit | not measured | **≥42.7M** | the client's network CPUs ([second session](#kividb-is-slower-with-a-memory-limit)) |
| **Dragonfly** 2.2.1, one process | 15.3M | **15.5M** | its own 48 cores |

**≥** means that the engine still had room: a faster client or network would get more out of it.

- **Behind one ordinary client, each single process is 3.4 to 4.0 times as fast as the 48-shard
  clusters.** That client is the limit for all of them except Dragonfly.
- **Behind one client process per core, the clusters and Garnet still had room** when the client's network
  CPUs were full. KiviDB stops at 36M with all its cores full, although the same client carried 44M for
  Redis. Dragonfly stops at 15.5M: more clients don't help it.
- **On 48 cores KiviDB's memory limit holds it back.** Without one it gets at least 42.7M, and then the client is
  full for KiviDB too. On 24 cores the limit costs it 19% of its throughput, on 4 cores 3%.
- **Up to 24 cores, one KiviDB process is within 5% of a Redis cluster with as many shards**, behind the
  same clients. KiviDB's cores were full there, the cluster's 86 to 92% busy. KiviDB can still run commands
  that touch keys all over the keyspace.
- To get its number, a cluster needs clients that send each request straight to the shard that owns
  the key. Here every client talks to one shard only. That is a cluster's best case, because no pipeline gets
  split. A single process takes any key from any client.

## ⚠️ Correction: 40.6M was wrong

Until December this page said that a fully driven 48-shard Redis cluster does 40.6M ops/s. The script
started one client per shard in a loop and added up their rates, although only part of their runs
overlapped. In December the same script and the same Redis version ran again, next to the fixed one:

| Redis 8.2, 48 shards, pipeline 16 | The old script's sum | What those clients did while all 48 ran | The fixed script |
|---|---|---|---|
| 100 B | 41.1M | 35.6M | **36.3M** |
| 1 KB | 7.6M | 4.9M | **4.9M** |

The server's network traffic agrees: with 100 B it was 29 to 30 Gbps under both scripts, which is 36M
replies a second and not 41M.

36.3M was the client's limit in turn. A `c7i.24xlarge` receives through 8 queues, one CPU empties each,
and those 8 CPUs were full. With their work spread over all 96 CPUs
([`spread-network.sh`](scripts/spread-network.sh)), Redis 8.12.2 reaches the 44M above. Redis 8.2 was not
measured that way. Its cores were already 91% busy at 36.3M, so whether it gets past 40M is open.

## 🔬 Explore the raw runs in your browser

Don't take the tables on trust: `explorer.html` filters the recorded runs by engine, core count,
workload, value size and pipeline depth. Medians are computed live from the CSVs in this repo, a health
panel shows each series' lowest hit rate and its connection errors, and in the December runs every point
says what was full.

- Serve the repo root (`python3 -m http.server 8765`) and open `http://localhost:8765/explorer.html`.
  To see your own runs, open the file directly in a browser and pick your `results/runs.csv`. The chart
  library loads from a CDN.
- Online, with September's runs: [Redis, Valkey and Dragonfly](https://two-techies.com/benchmarks/dragonfly-redis-valkey),
  [KeyDB and Garnet](https://two-techies.com/benchmarks/keydb-garnet-benchmark)

## Findings

**Scaling, one client process per core** (million ops/s, 100 B, 10 reads per write, pipeline 16):

| Server cores | 4 | 8 | 16 | 24 | 48 |
|---|---|---|---|---|---|
| Redis Cluster | ≥5.2 | ≥9.3 | ≥16.4 | ≥23.6 | ≥44.0 |
| Valkey Cluster | ≥4.9 | ≥9.1 | ≥16.2 | ≥23.3 | ≥43.7 |
| KiviDB | 5.0 | 9.5 | 17.1 | 23.0 | 36.1 |
| Garnet | ≥4.0 | ≥7.9 | ≥14.6 | ≥24.2 | ≥41.9 |
| Dragonfly | 2.3 | 3.9 | 6.6 | 9.2 | 15.5 |

**Scaling, one client process**, same workload. The cluster's client runs in cluster mode:

| Server cores | 4 | 8 | 16 | 24 | 48 |
|---|---|---|---|---|---|
| Redis Cluster | 3.6 | ≥5.3 | ≥4.8 | ≥4.8 | ≥4.4 |
| Valkey Cluster | 3.5 | ≥5.1 | ≥5.0 | ≥5.0 | ≥4.5 |
| KiviDB | 5.0 | 9.6 | 17.1 | ≥17.7 | ≥17.8 |
| Garnet | ≥4.3 | ≥8.2 | ≥14.9 | ≥11.9 | ≥17.7 |
| Dragonfly | 2.2 | 3.9 | 6.6 | 9.1 | 15.3 |

### KiviDB is slower with a memory limit

The numbers above are with a limit of 32 GB. I repeated the runs without one, on two new machines of the same
types, on the same day. One client process per core, million ops/s:

| | Memory limit | 4 | 8 | 16 | 24 | 48 |
|---|---|---|---|---|---|---|
| KiviDB 1.3.0 | 32 GB | 4.9 | 9.4 | 16.9 | 22.9 | 35.5 |
| KiviDB 1.3.0 | none | 5.1 | 10.0 | 19.0 | 28.1 | ≥42.7 |
| KiviDB 1.3.1 | 32 GB | | | | 24.6 | 37.7 |
| KiviDB 1.3.1 | none | | | | 30.8 | ≥42.8 |
| Redis Cluster 8.12.2 | 32 GB per shard | | | | ≥23.6 | ≥42.2 |
| Redis Cluster 8.12.2 | none | | | | ≥23.9 | ≥42.5 |
| Dragonfly 2.2.1 | 32 GB | | | | | 15.7 |
| Dragonfly 2.2.1 | its own, 148 GiB | | | | | 15.7 |

- **The limit costs KiviDB 1.3.0 3% of its throughput on 4 cores, 6% on 8, 11% on 16 and 19% on 24.** On 48 it is
  at least 17%: without the limit the client was full. The Redis Cluster loses about 1%, Dragonfly nothing.
- **Why:** KiviDB checks the limit on every command, reads too, and on every 32nd command of a thread it adds up
  one counter per thread. On 48 cores the two functions that do this take 16% of the CPU time. Without the limit
  neither is among the top 22 ([profile](results/profile-dec-kividb-maxmemory.txt)).
- **A fix was merged on 28 December**, after these runs ([pull request 1259](https://github.com/kividbio/kividb/pull/1259)),
  for version 1.4. It was not tested here. KiviDB's developers measured 1.3.1 on the same server type with 10 million keys: 21.9M on 24
  cores with the limit, 25.5M with the fix and 25.5M without a limit.
- **Against the Redis Cluster:** without a limit KiviDB got more out of the same clients on 24 cores, 28.1M against
  at least 23.9M. The cluster's cores were 87% busy, so more load might bring it closer. On 48 the client was full
  for both, so their order there means nothing.
- **1.3.1 is 6 to 10% faster than 1.3.0.** The limit costs it 20% on 24 cores.
- Like Redis and Valkey, KiviDB sets no limit by default. The other tables keep the 32 GB, because every engine had
  them and a cache needs a limit. Garnet always has a fixed size, so it has no row here.
- **The two sessions agree:** with the limit KiviDB was within 2% of the first one, the Redis Cluster on 24 cores and
  Dragonfly within 1.5%. Only the Redis Cluster on 48 cores got 4% less, where the client was full both times.

### More findings

- **The client decides.** One client process gets no more out of a 48-shard Redis cluster (4.4M ops/s)
  than out of 8 shards (5.3M). KiviDB and Garnet stop near 18M behind it, with their cores 53 and 60% busy.
- **One number has no explanation yet:** behind one client, Garnet is slower on 24 cores (11.9M) than on
  16 (14.9M), in every run. Behind many clients it isn't.
- **Without pipelining nobody is fast.** At 48 cores with many clients every engine but Garnet ends at 3.7
  to 3.8M ops/s, with neither its cores nor the link full: 1,440 connections, one request each, about
  0.37 ms a round trip. Garnet (2.8M) has the same median latency but a longer tail.
- **Half writes change little:** Redis Cluster ≥41.9M ops/s, Garnet ≥41.0M, KiviDB 34.3M,
  Dragonfly 15.0M at 48 cores with many clients.
- **1 KB values are the link's test:** 4.9 to 5.1M ops/s for every engine at 48 cores.
- **Latency** at the headline load with many clients, p50 / p99 (of the slowest client): Redis Cluster 0.45
  / 1.77 ms, Garnet 0.43 / 2.13, KiviDB 0.60 / 1.06, Dragonfly 1.37 / 3.94. One cluster-mode client waits 86
  ms at the median, nearly all of it queuing: memtier opens a connection to every shard for each of its 960
  clients, 46,080 in all.
- **Multi-key** (MGET and MSET of 10 keys anywhere in the keyspace, 48 cores, one client, pipeline 16):
  KiviDB ≥4.2M and 3.1M commands a second, Garnet ≥4.2M and ≥3.5M, Dragonfly 2.4M and 1.1M. The link was
  full for KiviDB's MGET and for both of Garnet's. A cluster refuses these commands (CROSSSLOT) unless a
  hash tag puts the keys on one shard.
- **KiviDB's three builds:** the Docker image and the release binary are equally fast, the `-full` build
  (Lua and TLS) is 4 to 5% slower at 16 cores.

**Memory** (bytes per key, 1M keys of 100 B):

| Values | Dragonfly | KiviDB | Redis | Valkey | KeyDB 6.3.4 |
|---|---|---|---|---|---|
| one repeated letter | 146.1 | 146.9 | 165.3 | 167.1 | 200.3 |
| random bytes | 162.1 | 146.9 | 165.3 | 167.1 | 200.3 |

Dragonfly packs ASCII text, so its lead over Redis nearly disappears with random bytes. KiviDB needs 11%
less than Redis either way. Garnet's memory was not measured.

## Also measured in September: KeyDB

On 9 September the same harness ran KeyDB 6.3.4 and Garnet 2.1.6 from a different client machine
(`c7a.24xlarge`, AMD, no placement group), so those numbers are only comparable to each other. KeyDB
reached **636K ops/s** on 16 cores and refuses to start with more threads (`Invalid number of threads
specified`). Garnet reached 21.4M at 48 cores behind one client process, which was the limit.
Write-up: https://two-techies.com/blog/keydb-vs-garnet-benchmark

## What makes it fair

- **Who asked for it:** KiviDB's founder, who also suggested the runs without a memory limit and saw the settings
  and the main numbers before publication. I did this in my own time and wasn't paid for it. I have no financial
  ties to any of these databases. The conclusions are my own, and the scripts and raw data are here so you can
  check them.
- **Every engine gets both kinds of client**: one memtier process with 48 threads, and one small memtier
  process per server core. A cluster and a single process of the same size face the same clients, thread
  for thread.
- **Every December run says what was full**: how busy the engine's cores and the client's CPUs were and
  what both network cards sent, in the last columns of `runs-dec-aws.csv`. They were calculated afterwards
  from one-second samples of both machines; the harness itself does not record them
  ([how](results/FINDINGS-DEC.md#the-columns-that-only-the-december-files-have)). Only where the engine's
  cores were full does a number say what the engine can do.
- One process of Dragonfly, KiviDB or Garnet against a Redis or Valkey **cluster** with one shard per
  core, because a single Redis runs its commands on one thread.
- The client is a **separate box** with the same CPU. The keyspace is **loaded first**, and every read
  in the December runs found its key.
- Each engine on its **native I/O path**: Dragonfly and KiviDB `io_uring`, Redis and Valkey `epoll`,
  Garnet .NET sockets. Docker's seccomp filter, which blocks `io_uring`, is off for all of them.
- Images **pinned by digest** in `config.env`.
- More on the method, including a bias caught in our own setup: see the blog series.

## Known limits — stated, not buried

- **At 48 cores the clusters, Garnet and KiviDB without a memory limit show the client machine, not the engine.**
  Their numbers there are floors, and the order between them means nothing. A stronger client alone would not get
  much further: with 1 KB values the server's network bandwidth stopped most engines at 37.6 Gbps, which is about
  45M ops/s of the headline workload.
- **At 4 to 24 cores the clusters' and Garnet's cores were 82 to 93% busy** behind many clients, and nothing
  else was full: probably requests were still on their way. More connections might get a little more.
- **"4 cores" is the engine's share.** 16 CPUs of the server serve its network card, at small sizes mostly
  outside the engine's cores. Their work took 1 to 2 more CPUs at 4 cores and 3 to 7 at 48. The rule was
  the same for every engine.
- **Late clients.** At 48 cores 1,440 connections arrive at once. Garnet's queue for new connections holds
  512 and Dragonfly's 256, so some clients got in a second late and only 92 to 93% of those runs overlapped.
  The rate counts only the time in which every client was running, from memtier's per-second counts
  ([`combine.py`](analysis/combine.py)).
- **The one-client number depends on the client.** On 9 September the same cluster and the same memtier
  settings gave 6.9M ops/s from an AMD client, instead of the 4.6M of 1 September.
- **One cluster layout:** one shard per core and one I/O thread per shard. Others, such as fewer shards
  with more I/O threads, were not compared, so this may not be the best Redis or Valkey can do.
- **Packet steering was on for many clients at 48 cores:** in the runs with the note `spread`, and in every 48-core
  run of `runs-dec-aws-maxmemory.csv`. The headline runs without it are in the first CSV as well
  (notes `current` and `many-clients`). The clusters' 1 KB runs had it off; the link was full anyway.
- **Single node.** No failover, replication, or multi-node Dragonfly/Garnet cluster mode. Durability is
  off on every engine, identically — this is a cache comparison.
- **memtier is synthetic.** Uniform-random keys, values of one repeated letter, no application
  serialisation. The workload knobs are in `config.env` if you have a more representative one.
- **`key_max` differs with many clients:** 1,000,000 keys in all for a single process, 100,000 *per shard*
  for a cluster, so 4.8M in all at 48 shards but only 0.4M at 4. The effect was not measured.
- **September's files keep their errors, so that the correction can be checked.** Against December's runs with
  newer versions, the `cluster-sat` rows of `runs-aws.csv` are 11 to 12% too high at 48 shards, and with 1 KB
  12% at 16 shards, 20 to 23% at 24 and 56 to 57% at 48. The other 20 differ by 7% or less. The one of
  9 September in `runs-session2-aws.csv` (31.5M) comes from the same script and was not checked. The rows
  with one client are not affected. Docker's filter was on for every engine but Dragonfly; it cost Redis
  nothing measurable (36.4M without it, 36.3M with it, its cores 91% busy both times). And `server_cpus`
  says `0-3` on the rows with one client and on that of 9 September, whatever the core count was: a wrong
  label, the engines had the right cores.

## Setup

- **Server:** AWS `c7i.metal-24xl` — bare metal, Intel Xeon 8488C (Sapphire Rapids), 48 physical cores,
  one NUMA node, 192 GB. **Client:** `c7i.24xlarge`, 96 vCPUs. us-east-1, same AZ and placement group.
  Amazon Linux 2023, kernel 6.18, Docker 25.0.18. The engines ran on physical cores 0 to n-1, never on
  their hyperthread siblings. Both boxes in detail: `results/system-dec-aws.txt`.
- **December versions (`config.env`):** Redis 8.12.2 · Valkey 9.2.2 · Dragonfly v2.2.1 · KiviDB 1.3.0 ·
  Garnet 2.2.15 · memtier_benchmark 2.5.1. KiviDB 1.3.1 came out the day before the run and was
  only measured with and without a memory limit.
- **December settings:** `MAXMEMORY=32gb`, 15 s a run. One client: 48 memtier threads × 20 connections, 1M
  keys. Many clients: 2 threads × 15 connections per core. The headline workload ran three times (a cluster
  behind one client: twice), the others one to three times. The tables show medians.
- **September versions:** Redis 8.2.8 · Valkey 8.1.9 · Dragonfly v1.40.1 · KeyDB 6.3.4 · Garnet 2.1.6 ·
  memtier_benchmark 2.5.1; `git checkout 59ce078 -- config.env` brings them back. 20 s a run, median
  of 2 (the `cluster-sat` rows: one run of 15 s each).

## Reproduce it

```bash
# 1. edit config.env (versions, cores, workload matrix)
# 2. single-box run (Docker, 8+ CPUs, about 25 minutes; TEST_TIME=2 for a quick look):
bash scripts/run-phase-a.sh
# 3. two-box run (server + client, bare metal): see PHASE-B-RUNBOOK.md
# 4. one client process per core, on the client. Start the engines one at a time on the server
#    (up-cluster.sh redis 48, down.sh, up.sh kividb), with the settings in PHASE-B-RUNBOOK.md:
export HOST_NET=1 PIPELINES=16 TEST_TIME=15 SERVER_CPUS=0-47 SERVER_THREADS=48
bash scripts/spread-network.sh on      # let all of the client's CPUs handle its network traffic
bash scripts/cluster-saturate.sh redis  <server-private-ip> 7001 48   # a 48-shard cluster
bash scripts/single-saturate.sh  kividb <server-private-ip> 6379 48   # one process
#    (run-clustersat-sweep.sh does every core count for clusters; cluster-saturate-native.sh needs no Docker;
#    MAXMEMORY=0 on up.sh or up-cluster.sh starts an engine without a memory limit)
# 5. regenerate the analysis tables from the raw data:
python3 analysis/analyze-dec.py > results/FINDINGS-DEC.md    # December
python3 analysis/analyze-aws.py > results/FINDINGS.md        # September
#    (the charts in images/ are pre-rendered)
```

## Repo layout

```
config.env             all knobs (pinned image digests, cores, workload matrix)
scripts/               the harness (up / bench / cluster-saturate / single-saturate / run-2box …)
analysis/              add up parallel clients, record runs, print the tables
explorer.html          the interactive explorer
results/
  runs-dec-aws.csv          the December capture, 28 December 2026, with what was full in each run
  runs-dec-aws-checks.csv   its checks: client ramp, KiviDB's builds, September's script next to the fixed one
  runs-dec-aws-maxmemory.csv        KiviDB, Redis Cluster and Dragonfly with and without a memory limit, same day
  profile-dec-kividb-maxmemory.txt  where KiviDB's CPU time goes with the limit and without
  FINDINGS-DEC.md           analysis tables of the December files
  memory-dec-aws.txt        bytes/key with text and with random values
  system-dec-aws.txt        both boxes: kernel, CPUs, network card, image digests
  runs-aws.csv              the September capture, 1 September 2026 (350 runs)
  runs-session2-aws.csv     KeyDB and Garnet, 9 September: rows with run_id 20260909-*
                            (the other 143 are earlier laptop tests, not results)
  runs-aws-diagnostics.csv  7 check runs from before the September capture
  FINDINGS.md               analysis tables of runs-aws.csv
  memory-aws.txt            bytes/key in September: Dragonfly, Redis, Valkey
  memory-check.txt          bytes/key with text and with random values, plus KeyDB (laptop)
  crossslot-aws.txt         the cross-slot operational demo
PHASE-B-RUNBOOK.md     the two-box AWS setup, step by step
images/                charts (PNG): dec-* from December, the others from September
```

## Credits & license

Benchmarking notes from **the DragonflyDB team** helped shape the approach. Harness released under the **MIT License**.
Rerun it, break it, tell me where I'm wrong — that's the point.
