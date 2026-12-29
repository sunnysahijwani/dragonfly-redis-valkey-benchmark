#!/usr/bin/env bash
# Drive ONE server process with many memtier processes at once: the same clients, thread for
# thread, that cluster-saturate.sh gives a cluster of <processes> shards. A single memtier is the
# limit long before a fast engine is: with 96 threads on a c7i.24xlarge it stops near 20M ops/s
# with its CPUs full and the server's not.
# Each process reads and writes its own slice of the keys that populate.sh loads.
# RUN ON THE CLIENT, with HOST_NET=1, against an already-up engine. Appends a "single-sat" row.
# The clients are not pinned (client_cpus says "all"); SERVER_CPUS and SERVER_THREADS only label it.
# Usage: single-saturate.sh <engine> <host> <port> <processes>
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

engine="${1:?engine}"; host="${2:?host}"; port="${3:?port}"; N="${4:?processes}"
: "${RUN_ID:=$(date +%Y%m%d-%H%M%S)}"
DATA="${DATA_SIZES:-100}"; DATA="${DATA%% *}"
RATIO="${RATIOS:-1:10}";   RATIO="${RATIO%% *}"
PIPE="${PIPELINES:-16}";   PIPE="${PIPE%% *}"
TSECS="${TEST_TIME:-15}"; PT="${SAT_T:-2}"; PC="${SAT_C:-15}"
mkdir -p "$RESULTS_DIR"
SATDIR=$(mktemp -d /tmp/sat.XXXXXX)   # new for each run, so a failed client can't leave old JSON behind
[ "$POPULATE" = "1" ] && bash "$HERE/populate.sh" "$host" "$port" 0 "$DATA"
log "single-saturate $engine: $N x memtier(t=$PT c=$PC pipe=$PIPE) r=$RATIO d=${DATA}B ${TSECS}s"
docker rm -f $(docker ps -aq --filter "name=^sat_") >/dev/null 2>&1 || true

# One container forks every memtier so they start together. The files are numbered from 7001 like
# a cluster's ports, so the same tools read both.
docker run --rm --name sat_all --network host -v "$SATDIR:/results" --entrypoint bash "$IMG_MEMTIER" -c '
  n=$1 keys=$2; shift 2
  for i in $(seq 0 $((n - 1))); do
    memtier_benchmark "$@" --key-minimum=$((i * keys / n + 1)) --key-maximum=$(((i + 1) * keys / n)) \
      --json-out-file="/results/sat_$((7001 + i)).json" </dev/null >/dev/null 2>&1 &
  done; wait' sat "$N" "$KEY_MAX" \
  -s "$host" -p "$port" -t "$PT" -c "$PC" --test-time="$TSECS" --pipeline="$PIPE" --ratio="$RATIO" \
  -d "$DATA" --key-pattern=R:R --distinct-client-seed --hide-histogram
log "bench done; aggregating $N results"

python3 "$ROOT/analysis/combine.py" "$SATDIR" "$N"

python3 "$ROOT/analysis/record.py" "$SATDIR/sat_combined.json" \
  run_id="$RUN_ID" note="$RUN_NOTE" engine="$engine" mode="single-sat" \
  shards=1 server_threads="$SERVER_THREADS" shard_io_threads="${SHARD_IO_THREADS:-1}" \
  cores_used="$SERVER_THREADS" server_cpus="$SERVER_CPUS" client_cpus=all \
  client_threads="$((PT*N))" client_conns="$PC" \
  pipeline="$PIPE" ratio="$RATIO" data_bytes="$DATA" key_max="$KEY_MAX" \
  test_time="$TSECS" populate="$POPULATE" rep="${REP:-1}"
