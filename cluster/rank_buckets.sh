#!/usr/bin/env bash
# List the largest buckets after the partition, for piloting the reduce on the hardest cases.
#   bash cluster/rank_buckets.sh N P [count]
# Prints "bucket DAGs" for the largest buckets, to stderr, then a colon-separated list for BUCKETS= to stdout.
# Fails if there are no bucket files.
set -euo pipefail
N=$1; P=$2; C=${3:-8}
BASE=${BASE:-$SCRATCH/kmec/n${N}_P${P}}
[ -s "$BASE/parts/part0/DONE" ] || { echo "partition not complete: no $BASE/parts/part0/DONE" >&2; exit 1; }
M=$(awk 'NR==1{print $6}' "$BASE/parts/part0/DONE"); dones=("$BASE"/parts/part*/DONE)
[ "${#dones[@]}" = "$M" ] || { echo "partition not complete: ${#dones[@]} of $M parts" >&2; exit 1; }
# Sizes come from file metadata (no reading of the ~62 GB of data). awk reads all input, so no SIGPIPE.
dirs=(); for ((m=0; m<M; m++)); do dirs+=("$BASE/parts/part$m"); done
find "${dirs[@]}" -name 'b*.bin' -printf '%f %s\n' \
  | awk '{b=$1; sub(/^b/,"",b); sub(/\.bin$/,"",b); s[b]+=$2} END{for (b in s) printf "%s %.0f\n", b, s[b]/18}' \
  | sort -k2nr \
  | awk -v c="$C" 'NR<=c {print > "/dev/stderr"; l = l (NR>1?":":"") $1} END{if (l=="") exit 1; print l}'
