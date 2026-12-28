#!/usr/bin/env bash
# The ceiling of a Redis or Valkey cluster: what its primaries can serve, rather
# than what one client can route to them.
#
#   scripts/cluster-saturate-native.sh <host> <port> <primaries>
#
# One memtier with --cluster-mode runs out of client long before the primaries run
# out of server. This starts one memtier per primary, connected straight to it on
# keys that hash to it, and adds up the rates. Publish both numbers: the first is
# what a single client gets, the second is what the cluster can do.
#
# Run it on the load generator, against a cluster that is up and EMPTY (it never
# deletes keys). Needs Linux, bash, python3, redis-cli and memtier_benchmark.
#
# Environment:
#   SIZES=100  PIPELINES=16  RATIOS="1:0 0:1"    ratios are set:get
#   DURATION=60                                  seconds a scenario, after the load
#   KEYS=10000000                                in total, split across the primaries
#   THREADS=2  CLIENTS=15                        memtier threads, and connections a thread, per primary
#   OUT=~/results/redis-cluster-ceiling          must not exist yet
#
# Writes to OUT:
#   d<size>_p<pipeline>_r<set>-<get>.json        totals, in memtier's JSON layout
#   summary.csv                                  one row a scenario
#   primaries/<scenario>/                        memtier's text and JSON for each primary
#   run.txt, memory-<size>.txt                   settings and results as printed, memory after the load
#
# p50 is the median of the primaries' p50s. p99 and p99.9 are the slowest primary's,
# so they can only read too high. Each primary's keys share one hash slot.
set -euo pipefail

HOST=${1:?usage: cluster-saturate-native.sh <host> <port> <primaries>}
PORT=${2:?port of any node}
PRIMARIES=${3:?number of primaries}
SIZES=${SIZES:-100}
PIPELINES=${PIPELINES:-16}
RATIOS=${RATIOS:-"1:0 0:1"}
DURATION=${DURATION:-60}
KEYS=${KEYS:-10000000}
THREADS=${THREADS:-2}
CLIENTS=${CLIENTS:-15}
OUT=${OUT:-$HOME/results/redis-cluster-ceiling}
EACH=$((KEYS / PRIMARIES))

die() { echo "cluster-saturate: $*" >&2; exit 1; }
[ ! -e "$OUT" ] || die "$OUT exists; set OUT to a new directory"

# "<address> <port> <tag>" for each primary, read from the live topology. The tag's
# hash slot belongs to that primary, so every key prefixed with {tag} does too.
MAP=$(redis-cli -h "$HOST" -p "$PORT" cluster nodes | python3 -c '
import binascii, itertools, sys

covered = 0
for line in sys.stdin:
    field = line.split()
    if len(field) < 9 or "master" not in field[2] or "fail" in field[2]:
        continue
    slots = set()
    for part in field[8:]:
        if not part.startswith("["):  # a slot being migrated
            first, _, last = part.partition("-")
            slots.update(range(int(first), int(last or first) + 1))
    if not slots:
        continue
    covered += len(slots)
    address, port = field[1].split("@")[0].rsplit(":", 1)
    if address in ("", "127.0.0.1"):
        address = sys.argv[1]
    # crc_hqx is the CRC16 that Redis hashes keys with.
    tag = next(t for t in map("s{}".format, itertools.count())
               if binascii.crc_hqx(t.encode(), 0) % 16384 in slots)
    print(address, port, tag)
if covered != 16384:
    sys.exit(f"cluster-saturate: live primaries serve {covered} of 16384 slots")
' "$HOST")
found=$(wc -l <<< "$MAP")
[ "$found" -eq "$PRIMARIES" ] || die "found $found primaries, expected $PRIMARIES"

cli() { redis-cli -h "$1" -p "$2" "${@:3}" < /dev/null | tr -d '\r'; }

# Start one memtier per primary, all at once, and wait: drive <scenario> <memtier options>
drive() {
  local dir="$OUT/primaries/$1" pids=() failed=0 address port tag pid
  shift
  mkdir -p "$dir"
  while read -r address port tag; do
    memtier_benchmark -s "$address" -p "$port" --key-prefix "{$tag}:" \
      --key-minimum=1 --key-maximum="$EACH" -t "$THREADS" -c "$CLIENTS" "$@" \
      --hide-histogram --json-out-file "$dir/${address}_$port.json" \
      > "$dir/${address}_$port.txt" 2>&1 < /dev/null &
    pids+=($!)
  done <<< "$MAP"
  for pid in "${pids[@]}"; do wait "$pid" || failed=$((failed + 1)); done
  [ "$failed" -eq 0 ] || die "$failed of $PRIMARIES memtier runs failed, see $dir"
}

# Busy and idle CPU time of this machine so far.
cpu() { awk '/^cpu /{print $2+$3+$4+$7+$8+$9, $5+$6}' /proc/stat; }

# Add up one scenario: total <scenario> <size> <pipeline> <ratio> <client CPU busy, %>
total() {
  python3 - "$OUT" "$@" <<'EOF'
import glob, json, os, statistics, sys

out, name, size, pipeline, ratio, busy = sys.argv[1:]
runs = [json.load(open(path))["ALL STATS"] for path in glob.glob(f"{out}/primaries/{name}/*.json")]
totals = [run["Totals"] for run in runs]
begin = [run["Runtime"]["Start time"] for run in runs]
end = [run["Runtime"]["Finish time"] for run in runs]

together = (min(end) - max(begin)) / max(e - b for b, e in zip(begin, end))
if together < 0.95:
    sys.exit(f"cluster-saturate: {name}: the clients ran together for only {together:.0%} "
             "of the run, so their rates do not add up")
hits, misses = (sum(t.get(key, 0) for t in totals) for key in ("Hits/sec", "Misses/sec"))
if not ratio.endswith(":0") and (not hits or hits < 0.999 * (hits + misses)):
    sys.exit(f"cluster-saturate: {name}: {hits:.0f} hits/s against {misses:.0f} misses/s; every key was loaded")

rates = [t["Ops/sec"] for t in totals]
ops = sum(rates)
latency = [t.get("Average Latency", t.get("Latency", 0)) for t in totals]


def percentile(p, pick):
    return pick(t["Percentile Latencies"][p] for t in totals)


result = {
    "Ops/sec": ops, "Hits/sec": hits, "Misses/sec": misses,
    "KB/sec": sum(t["KB/sec"] for t in totals),
    "Average Latency": sum(l * r for l, r in zip(latency, rates)) / ops,
    "Percentile Latencies": {
        "p50.00": percentile("p50.00", statistics.median),
        "p99.00": percentile("p99.00", max),
        "p99.90": percentile("p99.90", max),
    },
}
json.dump({"ALL STATS": {"Totals": result}}, open(f"{out}/{name}.json", "w"), indent=1)

memory = dict(line.strip().split(":") for line in open(f"{out}/memory-{size}.txt"))
used, keys = int(memory["used_memory"]), int(memory["keys"])
p = result["Percentile Latencies"]
summary = f"{out}/summary.csv"
new = not os.path.exists(summary)
with open(summary, "a") as f:
    if new:
        f.write("label,value_bytes,pipeline,workload,ops_per_sec,avg_latency_ms,p50_ms,p99_ms,p99_9_ms,"
                "used_memory_bytes,keys,bytes_per_key\n")
    f.write(f"{os.path.basename(out)},{size},{pipeline},{ratio},{ops:.0f},{result['Average Latency']:.3f},"
            f"{p['p50.00']:.3f},{p['p99.00']:.3f},{p['p99.90']:.3f},{used},{keys},{used / keys:.1f}\n")

note = " (client-bound: a floor, not the ceiling)" if float(busy) >= 90 else ""
print(f"{name}: {ops:,.0f} ops/s, p50 {p['p50.00']:.3f} ms, p99 {p['p99.00']:.3f} ms, "
      f"{min(rates):,.0f} to {max(rates):,.0f} a primary, client CPU {busy}% busy{note}")
EOF
}

held=0
while read -r address port _; do held=$((held + $(cli "$address" "$port" dbsize))); done <<< "$MAP"
[ "$held" -eq 0 ] || die "the cluster holds $held keys; empty it first"

mkdir -p "$OUT"
{
  echo "host=$HOST port=$PORT primaries=$PRIMARIES keys=$KEYS duration=$DURATION"
  echo "sizes=$SIZES pipelines=$PIPELINES ratios=$RATIOS threads=$THREADS clients=$CLIENTS (per primary)"
  memtier_benchmark --version 2>&1 | head -1
  date -u +%FT%TZ
} | tee "$OUT/run.txt"

for size in $SIZES; do
  echo "== load: $EACH keys of $size bytes on each of $PRIMARIES primaries"
  drive "load-$size" --ratio 1:0 --key-pattern P:P -n allkeys --pipeline 16 -d "$size"
  used=0 keys=0
  while read -r address port _; do
    n=$(cli "$address" "$port" dbsize)
    [ "$n" -eq "$EACH" ] || die "$address:$port holds $n keys after the load, expected $EACH"
    keys=$((keys + n))
    used=$((used + $(cli "$address" "$port" info memory | awk -F: '/^used_memory:/{print $2}')))
  done <<< "$MAP"
  printf 'used_memory:%s\nkeys:%s\n' "$used" "$keys" > "$OUT/memory-$size.txt"

  for pipeline in $PIPELINES; do
    for ratio in $RATIOS; do
      name="d${size}_p${pipeline}_r${ratio/:/-}"
      read -r busy0 idle0 < <(cpu)
      drive "$name" --ratio "$ratio" --key-pattern R:R --distinct-client-seed \
        "--test-time=$DURATION" --pipeline "$pipeline" -d "$size"
      read -r busy1 idle1 < <(cpu)
      busy=$(awk -v b=$((busy1 - busy0)) -v i=$((idle1 - idle0)) 'BEGIN{printf "%.0f", 100*b/(b+i)}')
      total "$name" "$size" "$pipeline" "$ratio" "$busy" | tee -a "$OUT/run.txt"
    done
  done
done
echo "results in $OUT"
