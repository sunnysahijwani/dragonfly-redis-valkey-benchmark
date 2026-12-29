# The December 2026 capture

266 runs, 28 December 2026. Server c7i.metal-24xl (48 physical cores), client c7i.24xlarge, us-east-1,
same placement group. Medians. Versions and settings: see the README.

**≥ means that the engine was not the limit:** its cores were less than 95% busy, so a client or a network
that can do more might get more out of it. — means not measured.
**One client** is one memtier process, 48 threads with 20 connections each. **Many clients** is one memtier
process per server core, 2 threads with 15 connections each; for a cluster, one per shard.

### One client: 100 B, 10 reads per write, pipeline 16 — millions of operations a second, by cores

| | 4 | 8 | 16 | 24 | 48 |
|---|---|---|---|---|---|
| Redis Cluster | 3.65 | ≥5.27 | ≥4.80 | ≥4.81 | ≥4.42 |
| Valkey Cluster | 3.50 | ≥5.11 | ≥5.02 | ≥5.03 | ≥4.48 |
| KiviDB | 4.97 | 9.55 | 17.13 | ≥17.70 | ≥17.80 |
| Garnet | ≥4.27 | ≥8.20 | ≥14.92 | ≥11.89 | ≥17.71 |
| Dragonfly | 2.17 | 3.86 | 6.62 | 9.14 | 15.32 |

### Many clients: 100 B, 10 reads per write, pipeline 16 — millions of operations a second, by cores

| | 4 | 8 | 16 | 24 | 48 |
|---|---|---|---|---|---|
| Redis Cluster | ≥5.17 | ≥9.25 | ≥16.36 | ≥23.56 | ≥44.03 |
| Valkey Cluster | ≥4.88 | ≥9.12 | ≥16.17 | ≥23.29 | ≥43.73 |
| KiviDB | 5.04 | 9.51 | 17.07 | 23.03 | 36.09 |
| Garnet | ≥4.03 | ≥7.87 | ≥14.56 | ≥24.21 | ≥41.87 |
| Dragonfly | 2.27 | 3.89 | 6.59 | 9.17 | 15.47 |

### One client: 100 B, 10 reads per write, no pipelining — millions of operations a second, by cores

| | 4 | 8 | 16 | 24 | 48 |
|---|---|---|---|---|---|
| Redis Cluster | — | — | — | — | ≥1.45 |
| Valkey Cluster | — | — | — | — | ≥1.39 |
| KiviDB | 0.95 | 1.77 | 2.70 | ≥2.71 | ≥2.75 |
| Garnet | ≥0.52 | ≥1.02 | ≥2.26 | ≥2.33 | ≥2.70 |
| Dragonfly | 0.60 | 1.16 | 2.15 | 2.78 | ≥2.76 |

### 48 cores, 100 B, 10 reads per write, pipeline 16: what stopped each one

| | clients | M ops/s | runs from–to | engine's cores busy | client's CPUs busy | Gbps sent | limit | p50 ms | p99 ms |
|---|---|---|---|---|---|---|---|---|---|
| Redis Cluster | one | ≥4.42 | 4.38–4.46 (2) | 18% | 57% | 4.0 | the client | 85.50 | 145.41 |
| Valkey Cluster | one | ≥4.48 | 4.40–4.56 (2) | 18% | 57% | 4.0 | the client | 84.99 | 138.75 |
| KiviDB | one | ≥17.80 | 17.61–17.92 (3) | 53% | 56% | 14.6 | the client | 0.81 | 1.46 |
| Garnet | one | ≥17.71 | 17.55–18.06 (3) | 60% | 56% | 14.6 | the client | 0.81 | 1.42 |
| Dragonfly | one | 15.32 | 15.26–15.32 (3) | 100% | 35% | 12.9 | the engine | 0.90 | 2.50 |
| Redis Cluster | many | ≥44.03 | 43.99–44.11 (3) | 91% | 85% | 36.2 | the client's network CPUs | 0.45 | 1.77 |
| Valkey Cluster | many | ≥43.73 | 43.57–43.75 (3) | 93% | 86% | 35.9 | the client's network CPUs | 0.45 | 1.74 |
| KiviDB | many | 36.09 | 35.81–36.12 (3) | 100% | 78% | 29.7 | the engine | 0.60 | 1.06 |
| Garnet | many | ≥41.87 | 41.87–42.12 (3) | 85% | 85% | 34.5 | the client's network CPUs | 0.43 | 2.13 |
| Dragonfly | many | 15.47 | 15.47–15.55 (3) | 100% | 32% | 12.8 | the engine | 1.37 | 3.94 |

### 48 cores, the other workloads — millions of commands a second

| workload | clients | Redis Cluster | Valkey Cluster | KiviDB | Garnet | Dragonfly |
|---|---|---|---|---|---|---|
| 10 reads per write, no pipelining | many | ≥3.77 | ≥3.77 | ≥3.75 | ≥2.82 | ≥3.65 |
| half writes, pipeline 16 | one | ≥4.34 | ≥4.33 | ≥17.55 | ≥17.57 | 15.29 |
| half writes, pipeline 16 | many | ≥41.90 | ≥41.26 | 34.31 | ≥40.97 | 15.03 |
| half writes, no pipelining | one | ≥1.23 | ≥1.20 | — | — | — |
| 1 KB values, 10 reads per write, pipeline 16 | many | ≥4.87 | ≥4.87 | ≥4.87 | ≥5.13 | ≥4.94 |
| MGET of 10 keys, pipeline 16 | one | — | — | ≥4.23 | ≥4.23 | 2.36 |
| MSET of 10 keys, pipeline 16 | one | — | — | 3.11 | ≥3.53 | 1.08 |

A cluster refuses MGET and MSET when the keys belong to different shards (CROSSSLOT), so those cells are empty.

## The checks

### September's script next to the fixed one: Redis 8.2.8, 48 shards, pipeline 16

| values | script | sum of the clients' rates | rate while all ran | shared time | Gbps sent |
|---|---|---|---|---|---|
| 100 B | September's | 41.07M | 35.60M | 35% | 29.2 |
| 100 B | fixed | 36.32M | 36.31M | 100% | 29.8 |
| 100 B | fixed, without Docker's seccomp filter | 36.45M | 36.45M | 100% | 30.0 |
| 1 KB | September's | 7.61M | 4.92M | 37% | 39.6 |
| 1 KB | fixed | 4.87M | 4.87M | 100% | 37.6 |

### How far one client process gets (48 server cores, pipeline 16, one run each)

| threads x connections | KiviDB | Garnet | Dragonfly |
|---|---|---|---|
| 48x20 | ≥17.51M, client 56% busy | ≥18.69M, client 55% busy | 16.41M, client 34% busy |
| 96x5 | ≥20.08M, client 96% busy | ≥19.70M, client 96% busy | 14.85M, client 39% busy |
| 96x10 | ≥20.19M, client 99% busy | ≥20.28M, client 99% busy | 15.36M, client 41% busy |
| 96x20 | ≥20.15M, client 99% busy | ≥20.54M, client 100% busy | 15.29M, client 41% busy |

### KiviDB's builds (16 server cores, many clients, pipeline 16)

| build | M ops/s | runs from–to |
|---|---|---|
| Docker image | 16.96 | 16.71–17.02 (3) |
| release binary | 17.09 | 16.88–17.22 (3) |
| -full, with Lua and TLS | 16.27 | 16.23–16.30 (3) |

## With and without a memory limit

60 more runs on the same day, on a second pair of the same machine types: one client process per core, 100 B,
10 reads per write, pipeline 16, three runs a cell, medians. "32 GB" is `--maxmemory 32gb` as in all other runs,
"none" is `--maxmemory 0`. Dragonfly then sets its own limit, here 148 GiB. Garnet was not run: its memory
always has a fixed size. Compare these numbers with each other, not with the tables above: at 48 cores the
Redis Cluster got 4% less out of this client.

### Millions of operations a second, by cores

| | limit | 4 | 8 | 16 | 24 | 48 |
|---|---|---|---|---|---|---|
| KiviDB 1.3.0 | 32 GB | 4.94 | 9.36 | 16.91 | 22.89 | 35.47 |
| KiviDB 1.3.0 | none | 5.09 | 9.98 | 18.97 | 28.11 | ≥42.71 |
| KiviDB 1.3.1 | 32 GB | — | — | — | 24.58 | 37.73 |
| KiviDB 1.3.1 | none | — | — | — | 30.83 | ≥42.78 |
| Redis Cluster 8.12.2 | 32 GB | — | — | — | ≥23.60 | ≥42.16 |
| Redis Cluster 8.12.2 | none | — | — | — | ≥23.91 | ≥42.54 |
| Dragonfly 2.2.1 | 32 GB | — | — | — | — | 15.67 |
| Dragonfly 2.2.1 | none | — | — | — | — | 15.74 |

### Microseconds of CPU time per command, by cores (only an indication where the table above has a ≥)

| | limit | 4 | 8 | 16 | 24 | 48 |
|---|---|---|---|---|---|---|
| KiviDB 1.3.0 | 32 GB | 0.80 | 0.85 | 0.95 | 1.05 | 1.35 |
| KiviDB 1.3.0 | none | 0.79 | 0.80 | 0.84 | 0.85 | 1.01 |
| KiviDB 1.3.1 | 32 GB | — | — | — | 0.98 | 1.27 |
| KiviDB 1.3.1 | none | — | — | — | 0.78 | 0.94 |
| Redis Cluster 8.12.2 | 32 GB | — | — | — | 0.88 | 1.00 |
| Redis Cluster 8.12.2 | none | — | — | — | 0.87 | 0.99 |
| Dragonfly 2.2.1 | 32 GB | — | — | — | — | 3.06 |
| Dragonfly 2.2.1 | none | — | — | — | — | 3.05 |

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
48-core runs are like `spread`: all of the client's CPUs handled its network traffic.
