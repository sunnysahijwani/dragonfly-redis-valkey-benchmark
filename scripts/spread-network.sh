#!/usr/bin/env bash
# Let every CPU of this machine process incoming packets (Linux receive packet steering), or only
# the CPUs that serve the network card's queues, which is the default. RUN ON THE CLIENT.
# A c7i.24xlarge has 8 queues. In the December 2026 capture the 8 CPUs behind them were full at
# 48 server cores while the client's other CPUs had room. They limited the clusters and Garnet.
# Usage: spread-network.sh on|off [interface]     default: the one the default route uses
set -euo pipefail
case "${1:-}" in on|off) ;; *) echo "usage: spread-network.sh on|off [interface]" >&2; exit 1;; esac
dev="${2:-$(ip -o route show default | sed 's/.* dev \([^ ]*\).*/\1/;q')}"

mask=0
if [ "$1" = on ]; then   # one bit per CPU, in groups of 32: ffffffff,ffffffff,ffffffff for 96 CPUs
  mask=""
  for ((n = $(nproc --all); n > 0; n -= 32)); do
    part=ffffffff; [ "$n" -ge 32 ] || printf -v part %x $(((1 << n) - 1))
    mask="$part${mask:+,$mask}"
  done
fi
for q in "/sys/class/net/$dev/queues/rx-"*/rps_cpus; do echo "$mask" | sudo tee "$q" >/dev/null; done
echo "$dev: $(sort "/sys/class/net/$dev/queues/rx-"*/rps_cpus | uniq -c | sed 's/^ *//;s/ / queues spread over CPUs /')"
