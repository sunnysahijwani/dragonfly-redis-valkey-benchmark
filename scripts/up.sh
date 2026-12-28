#!/usr/bin/env bash
# Start ONE engine in single-node mode, pinned + persistence off.
# Usage: up.sh <redis|valkey|dragonfly|keydb|garnet|kividb>
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

engine="${1:?usage: up.sh <redis|valkey|dragonfly|keydb|garnet|kividb>}"
ensure_net
rm_container "eng"

# The same for every engine: cores, network, unlimited memlock, and no seccomp filter.
# Since v25, Docker's default seccomp profile blocks the io_uring syscalls. Dragonfly
# and KiviDB then fall back to epoll, so their filter has to go, and leaving it on the
# others only would not be fair. (In the September 2026 capture only Dragonfly ran
# without it.)
# NET_RUN = host stack (bare metal) or bridge; set in lib.sh from HOST_NET.
common_pin=(--cpuset-cpus="$SERVER_CPUS" "${NET_RUN[@]}" --name eng --ulimit memlock=-1
            --security-opt seccomp=unconfined)
[ "$HOST_NET" = "1" ] && readyhost="127.0.0.1" || readyhost="eng"

case "$engine" in
  redis)
    docker run -d "${common_pin[@]}" "$IMG_REDIS" \
      redis-server --save '' --appendonly no \
        --maxmemory "$MAXMEMORY" --maxmemory-policy noeviction \
        --io-threads "$SERVER_THREADS" --protected-mode no
    ;;
  valkey)
    docker run -d "${common_pin[@]}" "$IMG_VALKEY" \
      valkey-server --save '' --appendonly no \
        --maxmemory "$MAXMEMORY" --maxmemory-policy noeviction \
        --io-threads "$SERVER_THREADS" --protected-mode no
    ;;
  dragonfly)
    # ⚠️ NOTE: single-node DF (proactor_threads=N does I/O AND execution) is NOT
    # equal to single-node Redis (io-threads=N does I/O only, 1 exec thread).
    # For Redis/Valkey, single-node is only a baseline. For DF it is the real
    # configuration: compare it with a cluster on the same cores (up-cluster.sh).
    # Parity made EXPLICIT (verified from `dragonfly --help`, not assumed):
    #   cache_mode=false  == Redis noeviction (OOM when full, no eviction)
    #   snapshot_cron=''  == persistence off
    # DF's native I/O is io_uring; Redis/Valkey use epoll. multiplexing_api,
    #   printed below, shows what each engine got.
    # DF needs maxmemory >= 256 MB * proactor_threads (12 GB at 48).
    docker run -d "${common_pin[@]}" "$IMG_DRAGONFLY" \
      dragonfly --logtostderr --proactor_threads="$SERVER_THREADS" \
        --maxmemory="$MAXMEMORY" --dbnum=1 \
        --cache_mode=false --snapshot_cron='' --dbfilename=''
    ;;
  keydb)
    # KeyDB = multithreaded Redis 6 fork. Each --server-threads thread runs commands
    # (Redis --io-threads only do I/O), but commands take a global lock. KeyDB
    # recommends 4 threads and refuses more than 16. Same parity flags as Redis:
    # persistence off, noeviction.
    docker run -d "${common_pin[@]}" "$IMG_KEYDB" \
      keydb-server --save '' --appendonly no \
        --maxmemory "$MAXMEMORY" --maxmemory-policy noeviction \
        --server-threads "$SERVER_THREADS" --protected-mode no
    ;;
  garnet)
    # Garnet (Microsoft, .NET). Checked against `GarnetServer --help`:
    #   persistence OFF by default (no AOF/checkpoint unless enabled) — parity.
    #   -m takes sizes like "4g", so strip the trailing 'b' of "4gb".
    #   SERVER_THREADS is NOT passed: --minthreads/--maxthreads default to 0,
    #   which leaves the count to the .NET thread pool, so the cpuset pin is the
    #   only core limit. Scaling here is by cores, not threads.
    #   Binds any address and needs no password by default.
    docker run -d "${common_pin[@]}" "$IMG_GARNET" \
      --port 6379 -m "${MAXMEMORY%b}" -i 256m
    ;;
  kividb)
    # KiviDB (Rust, AGPL-3.0). Flags checked in the v1.3.0 source and on a
    # running container:
    #   --threads: execution threads, the peer of DF's proactor_threads. The
    #     default is CPUs-2, so pass it to give both engines the same count.
    #   --protected-mode no: required. Our arguments replace the image's CMD,
    #     which carries it, and remote clients are then refused (DENIED).
    #   Persistence: AOF off by default, `save` has no effect (never scheduled).
    docker run -d "${common_pin[@]}" "$IMG_KIVIDB" \
      --port 6379 --threads "$SERVER_THREADS" --appendonly no \
        --maxmemory "$MAXMEMORY" --maxmemory-policy noeviction \
        --protected-mode no --update-check no
    ;;
  *) die "unknown engine: $engine" ;;
esac

wait_ready "$readyhost" 6379
log "$engine up (single-node), server cpus=$SERVER_CPUS threads=$SERVER_THREADS host_net=$HOST_NET"
rcli "$readyhost" 6379 info server 2>/dev/null | grep -iE 'redis_version|dragonfly_version|kividb_version|kividb_variant|multiplexing_api|os:' || true
