# Phase B Runbook — AWS bare-metal capture

Phase A (`run-phase-a.sh`, one box) checks that the harness works. Phase B produces the
**publishable throughput, latency, and core-scaling numbers** on real hardware. Follow this
top to bottom; every step is ordered and mostly copy-paste. Run every command from the
repo root.

---

## 0. Topology & why two instances

```
  ┌─────────────────────────┐         private VPC network         ┌──────────────────────────┐
  │  SERVER (engine)         │  <──────  same AZ, 37.5 Gbps ─────> │  CLIENT (load generator) │
  │  c7i.metal-24xl          │                                     │  c7i.24xlarge            │
  │  48 REAL cores, no HV     │                                     │  96 vCPU (drives memtier)│
  └─────────────────────────┘                                     └──────────────────────────┘
```

**Why two boxes, not one:** at the top of the scaling sweep the engine uses **all
48 cores**, so there are none left to run the client on the same box. Two
instances also give full CPU + memory-bandwidth separation, so the client can
never steal the server's resources. Step 6 checks that the client isn't the
bottleneck.

- **Server:** `c7i.metal-24xl` — 48 physical cores, bare metal (the thing under test).
- **Client:** `c7i.24xlarge` — 96 vCPU, virtualized is fine (client doesn't need bare metal).
- Both in the **same AZ**, same **cluster placement group**, ENA enabled.
- **Estimated cost:** ~$4.3/hr each ≈ **$8.6/hr**; a thorough 4–6 hr session ≈ **$35–50**, then terminate.

---

## 1. Pre-flight (do this a DAY before — quota approval takes hours)

0. **Credits.** If the account has promotional credits, check the balance in Billing first. On a
   new account choose the **Paid plan**: the Free plan closes the account when its credits run
   out, which could strand a run half-way.
1. **vCPU quota.** New accounts cap at ~5–32 vCPU. You need **96 (server) + 96 (client) ≈ 192 vCPU**.
   Service Quotas console → EC2 → *"Running On-Demand Standard (A, C, D, H, I, M, R, T, Z) instances"*
   → Request quota increase → **224** (us-east-1). Also search **metal**-specific quotas and request
   whatever `c7i.metal-24xl` needs. Approval can take hours–a day → do this FIRST.
2. **Budget alarm** at ~$50 (Billing → Budgets → cost budget = your credit/spend cap, email alert).
   Use **On-Demand**, never Spot (Spot can be reclaimed mid-run).
3. **SSH keypair** created and downloaded.

---

## 2. Provision

1. **Placement group:** EC2 → Placement Groups → create, strategy **cluster**.
2. **Security group** (call it `bench-sg`):
   - Inbound SSH (22) from **your IP only**.
   - Inbound **All traffic** where source = `bench-sg` itself (lets the two instances talk on every port: 6379 + 7001–70xx).
3. **Launch SERVER:** `c7i.metal-24xl`, Amazon Linux 2023 (or Ubuntu 24.04), **100 GB gp3** EBS,
   the cluster placement group, `bench-sg`, your keypair. Enable ENA (default on c7i).
4. **Launch CLIENT:** `c7i.24xlarge`, same AMI/AZ/placement group/SG/key.
5. Note both **private IPv4** addresses:
   ```
   SERVER_PRIVATE_IP=10.x.x.x
   CLIENT_PRIVATE_IP=10.x.x.y
   ```

---

## 3. Setup — run on BOTH boxes

```bash
# Amazon Linux 2023:
sudo dnf -y install docker git python3 && sudo systemctl enable --now docker
sudo usermod -aG docker $USER && newgrp docker      # re-login if needed
# (Ubuntu: sudo apt-get update && sudo apt-get -y install docker.io git python3)

# Get the harness:
git clone https://github.com/sunnysahijwani/dragonfly-redis-valkey-benchmark.git dragonfly-benchmark
cd dragonfly-benchmark
```

**Host tuning on the SERVER box** (consistent, representative perf):
```bash
# transparent hugepages off (Redis warns about them at startup)
echo never | sudo tee /sys/kernel/mm/transparent_hugepage/enabled
sudo sysctl -w vm.overcommit_memory=1
```
(Leave `net.core.somaxconn` at its default, 4096. The December capture still lowered it to 1024.)

**Pre-pull the pinned images by digest** (server needs the engines; client needs memtier):
```bash
# on SERVER:
source config.env; for i in "$IMG_REDIS" "$IMG_VALKEY" "$IMG_DRAGONFLY" "$IMG_KEYDB" "$IMG_GARNET" "$IMG_KIVIDB"; do docker pull "$i"; done
# on CLIENT (redis for its redis-cli):
source config.env; for i in "$IMG_MEMTIER" "$IMG_REDIS"; do docker pull "$i"; done
```

---

## 4. ✅ Two-box mode (`HOST_NET`) — already built

`HOST_NET=1` puts engines and memtier on the host's network:
- **`up.sh` / `up-cluster.sh`** use `--network host`; clusters advertise
  `--cluster-announce-ip $ANNOUNCE_IP` so a remote client reaches every shard,
  and wait until every node reports `cluster_state:ok`. Keys sent to a node that is
  still starting are lost, and show up later as misses.
- **`bench.sh` / `ramp.sh` / `populate.sh`** run memtier on the host stack, targeting a given IP.

**One engine by hand = two SSH sessions (engine on SERVER, load from CLIENT):**
```bash
# --- SERVER session: bring the engine up (stays running) ---
HOST_NET=1 ANNOUNCE_IP=$SERVER_PRIVATE_IP SERVER_CPUS=0-47 SERVER_THREADS=48 MAXMEMORY=32gb \
  bash scripts/up.sh dragonfly              # or: up-cluster.sh redis 48

# --- CLIENT session: drive load against the server's private IP ---
# (SERVER_CPUS and SERVER_THREADS, or SHARDS for a cluster, only label the rows here)
HOST_NET=1 SERVER_CPUS=0-47 SERVER_THREADS=48 CLIENT_CPUS=0-95 CLIENT_THREADS=48 CLIENT_CONNS=20 \
  bash scripts/bench.sh dragonfly single $SERVER_PRIVATE_IP 6379 0
# for a cluster: SHARDS=48 ... bash scripts/bench.sh redis cluster $SERVER_PRIVATE_IP 7001 1

# --- SERVER session: tear down before the next engine/level ---
bash scripts/down.sh
```
- `MAXMEMORY`: Dragonfly won't start with less than 256 MB a thread, so the 4 GB default stops
  it above 16 threads. `MAXMEMORY=0` means no limit (Dragonfly then sets its own, Garnet has no such setting).
  It makes KiviDB 1.3 up to 25% faster, so say in your results which one you used.
- `CLIENT_*`: the defaults (4 threads on CPUs 4-7) suit a laptop. On these boxes they measure
  the client, not the engine.
- `run-phase-a.sh` runs up + bench + down on ONE box: use it only for the single-box fallback
  (Appendix).

---

## 5. Identify physical cores (SERVER box)

```bash
lscpu -e            # shows CPU <-> CORE <-> NODE, and hyperthread siblings
lscpu | grep -i numa
```
- Use **physical cores on ONE NUMA node**, not hyperthread siblings, and the same ones for every
  engine. On `c7i.metal-24xl` there is one node, with physical cores 0-47 and siblings 48-95:
  ```bash
  export SERVER_CPUS="0-47"
  ```
- The **client** cores live on the client box, so `CLIENT_CPUS` there just spans its vCPUs.

---

## 6. Check that the client is NOT the bottleneck (ramp) — DO THIS FIRST

```bash
# SERVER: bring up one engine at full cores, then watch its CPU while the client ramps
HOST_NET=1 SERVER_CPUS="$SERVER_CPUS" SERVER_THREADS=48 MAXMEMORY=32gb bash scripts/up.sh dragonfly
docker stats eng            # 4800% = all 48 cores busy

# CLIENT: ramp the load
HOST_NET=1 CLIENT_CPUS=0-95 RAMP_THREADS=48 CONNS_LADDER="5 10 20 40" RAMP_TIME=15 \
  bash scripts/ramp.sh $SERVER_PRIVATE_IP 6379 0
```
- `ramp.sh` only sees CPU on the box it runs on. With two boxes it shows the client's; read the
  server's from `docker stats`.
- The number is the engine's own if, at the plateau, the server's cores are ~100% busy and the
  client's are not.
- If the server has CPU to spare, something else is the limit: too few client threads, too small a
  client, or the network. For the network, compare ops/s × value bytes × 8 with the instance's Gbps.
- This holds for the setting you tested, not for every row. In September, 1 KB values at pipeline 16
  hit the 37.5 Gbps link, and one cluster-mode client could not keep 48 shards busy.

---

## 7. Find the fair cluster layout (shard-sweep, optional)

`shard-sweep.sh` starts the cluster and drives it from the SAME box, so run it on one box and
leave cores for the client:
```bash
HOST_NET=1 SERVER_CPUS=0-23 CLIENT_CPUS=24-47 CLIENT_THREADS=24 SHARD_LADDER="8 12 16 24" \
  bash scripts/shard-sweep.sh redis        # then: valkey
```
- With too few client threads every layout looks the same: `results/runs-aws-diagnostics.csv` has
  2.65M ops/s at both 24 and 48 shards, driven by 4 threads.
- The September capture used one shard per core at every level.

---

## 8. Core-scaling sweep (the headline capture)

Run it **on the CLIENT**. `run-2box.sh` SSHes to the server to start and stop each engine, and
drives the load locally:
```bash
# one-time: passwordless SSH client->server (ssh-keygen; copy .pub to server authorized_keys)
SERVER_SSH=ec2-user@$SERVER_PRIVATE_IP SERVER_PRIVATE_IP=$SERVER_PRIVATE_IP \
  SCALE="4 8 16 24 48" MAXMEMORY=32gb CLIENT_CPUS=0-95 CLIENT_THREADS=48 CLIENT_CONNS=20 \
  REPS=2 MULTIKEY=1 TEST_TIME=20 KEY_MAX=1000000 \
  RATIOS="1:10 1:1" DATA_SIZES="100 1024" PIPELINES="1 16" \
  bash scripts/run-2box.sh sweep
```
- These are the settings of the September capture; December's has the same client and `TEST_TIME=15`.
  48 client threads are too few for KiviDB from 24 cores on and for Garnet at 48: use many clients, below.
- `ENGINES` picks what runs (default `dragonfly:single redis:cluster valkey:cluster`); add
  `garnet:single`, `kividb:single` or `keydb:single` (which stops at 16 threads).
- Preview first with `DRY_RUN=1` to see every server/client command without executing.
- ⚠️ `SERVER_CPUS` is derived as `0-(n-1)`; if `lscpu -e` shows non-contiguous physical cores, run
  levels individually with an explicit `SERVER_CPUS`.
- Everything appends to the CLIENT's `results/runs.csv`, tagged `note=scale-Nc`.

Then the cluster ceiling, one memtier per shard, into the same run id (the sweep prints it):
```bash
SERVER_SSH=ec2-user@$SERVER_PRIVATE_IP SERVER_PRIVATE_IP=$SERVER_PRIVATE_IP \
  RUN_ID=<run_id> bash scripts/run-clustersat-sweep.sh
```

And the same clients for a single process. One memtier process is the limit long before a fast engine
is: with 96 threads it stopped near 20M ops/s, with the client's CPUs full and the server's not.
```bash
# SERVER:
HOST_NET=1 SERVER_CPUS=0-47 SERVER_THREADS=48 MAXMEMORY=32gb bash scripts/up.sh kividb
# CLIENT: 48 memtier processes, 2 threads x 15 connections each, like the 48-shard cluster gets
HOST_NET=1 SERVER_CPUS=0-47 SERVER_THREADS=48 PIPELINES=16 TEST_TIME=15 \
  bash scripts/single-saturate.sh kividb $SERVER_PRIVATE_IP 6379 48
```

⚠️ **Check the client's CPUs one by one, not their average** (`mpstat -P ALL 1`, package sysstat). A c7i.24xlarge
receives through 8 queues and one CPU empties each. At 48 server cores those 8 were full at 34 to 36M
ops/s with pipeline 16, and at about 2.7M without pipelining, while the others had room. Before the runs
at full size, let all CPUs share that work:
```bash
# CLIENT:
bash scripts/spread-network.sh on    # off puts it back
```
That took the Redis cluster from 36M to 44M ops/s. There the same 8 CPUs were full again and the 37.5 Gbps
link nearly.

---

## 9. Cross-slot demo and memory (SERVER box alone)

```bash
HOST_NET=1 bash scripts/crossslot.sh
HOST_NET=1 bash scripts/memory.sh 1000000 100  # bytes/key, as published
```

---

## 10. Collect & report

```bash
python3 analysis/report.py <run_id>          # engines side by side, per core count and workload
python3 analysis/report_sweep.py <sweep_id>  # shard-sweep table
# from your laptop, pull the results off the CLIENT before you terminate it:
scp -i <key> ec2-user@<CLIENT_PUBLIC_IP>:~/dragonfly-benchmark/results/runs.csv ./results/
```
- Every row in `runs.csv` has its workload, client settings and core count. It does not have the
  image versions, `maxmemory` or the machine types: keep `config.env` and your notes with it.
- Charts for the blog: plot ops/sec vs cores per engine from `runs.csv` (add a small matplotlib step, or import into a sheet).

---

## 11. Teardown (don't skip — this is where money leaks)

```bash
# from your laptop, or the console:
aws ec2 terminate-instances --instance-ids <server-id> <client-id>
```
- Confirm both **terminated**, delete the **placement group**, check no orphaned **EBS volumes / Elastic IPs**.
- Verify the **billing dashboard** shows the run and nothing lingering.

---

## 12. One-glance checklist

- [ ] vCPU quota approved (~224) + credits confirmed + billing alarm set
- [ ] Two instances up, same AZ/placement group, SG allows intra-group traffic
- [ ] Docker + harness + pinned images on both boxes; THP off on server
- [ ] two-box path smoke-tested (one single-process engine, then a cluster)
- [ ] `lscpu -e` → SERVER_CPUS = real physical cores, the same for every engine
- [ ] ramp: server cores ~100% busy at the plateau, client not (no single client CPU full either)
- [ ] core-scaling sweep 4→48 captured, then many clients, with `spread-network.sh on` at full size
- [ ] cross-slot + memory captured on the server
- [ ] `runs.csv` pulled back from the client
- [ ] **instances terminated + billing verified**

---

## Appendix — single-box fallback (cheaper, one instance)

If you'd rather run one box: engine + memtier on the same `c7i.metal-24xl`, pinned
to **disjoint physical cores** (`--network host`, memtier → `127.0.0.1`):
`HOST_NET=1 SERVER_CPUS=0-23 SERVER_THREADS=24 CLIENT_CPUS=24-47 CLIENT_THREADS=24 MAXMEMORY=8gb bash scripts/run-phase-a.sh`.
On bare
metal, pinning is real, so CPU separation holds. Caveats to disclose honestly:
loopback (no real NIC path) and shared memory bandwidth. Works only where you can
spare cores for the client — so it can't do the *top* of the scaling sweep (48
server cores leaves none for the client). Fine for a cheaper first pass; two boxes
is the headline.
