#!/usr/bin/env bash
# One-time setup: build nauty (geng, directg) and kmec_cluster, then run quick checks.
# Sherlock does not allow compiling or computing on login nodes, so this has two steps:
#   bash cluster/setup_sherlock.sh fetch     login node: only downloads the nauty source
#   sbatch $REPO/cluster/validate.sbatch     job: runs this script, then the n = 8 check
# Puts binaries in $HOME/kmec-bin. Compute nodes mix Intel and AMD CPUs, so everything is built for
# x86-64-v2, not -march=native. That needs GCC >= 11 (validate.sbatch loads a module).
# Exits non-zero if any check fails.
set -euo pipefail
unset CDPATH
REPO=$(cd "$(dirname "$0")/.." && pwd)
BIN=$HOME/kmec-bin; SRC=$HOME/kmec-src
TARBALL=$SRC/nauty2_9_3.tar.gz
mkdir -p "$BIN" "$SRC"
# Same checksum as Homebrew's nauty 2.9.3
check_tarball() { echo "9fc4edae04f88a0f5883985be3b39cf7f898fd6cc96e96b9ee25452743cc1b5b  $1" | sha256sum -c -; }
if [ "${1:-}" = fetch ]; then
  if [ ! -s "$TARBALL" ]; then
    curl -fL -o "$TARBALL.part" https://pallini.di.uniroma1.it/nauty2_9_3.tar.gz || { echo "download failed"; exit 1; }
    mv "$TARBALL.part" "$TARBALL"
  fi
  check_tarball "$TARBALL" || { echo "checksum mismatch: delete $TARBALL and fetch it again"; exit 1; }
  echo "Fetch done. Next, from a directory on \$SCRATCH that contains logs/: sbatch $REPO/cluster/validate.sbatch"; exit 0
fi
[ -n "${SLURM_JOB_ID:-}" ] || { echo "Run this in a job (sbatch $REPO/cluster/validate.sbatch), not on a login node"; exit 1; }
gcc --version | sed -n 1p
[ -x /usr/bin/time ] || { echo "/usr/bin/time not found (the sbatch scripts use it)"; exit 1; }
if [ ! -x "$BIN/directg" ] || [ ! -x "$BIN/geng" ]; then
  [ -s "$TARBALL" ] || { echo "$TARBALL not found; run 'bash $REPO/cluster/setup_sherlock.sh fetch' on a login node first"; exit 1; }
  check_tarball "$TARBALL" || { echo "checksum mismatch: $TARBALL"; exit 1; }
  BUILD=${L_SCRATCH_JOB:-$SRC}   # compile on the node's local disk
  ( cd "$BUILD"
    tar xzf "$TARBALL"
    cd nauty2_9_3
    ./configure --enable-generic CFLAGS="-O3 -march=x86-64-v2" > configure.log 2>&1 || { echo "nauty configure failed:"; tail -n 80 configure.log; exit 1; }
    make -j"${SLURM_CPUS_PER_TASK:-1}" geng directg > make.log 2>&1 || { echo "nauty build failed:"; tail -n 80 make.log; exit 1; }
    for x in geng directg; do cp $x "$BIN/.$x.new.$$"; mv -f "$BIN/.$x.new.$$" "$BIN/$x"; done )
fi
OUT=$(mktemp -d "${L_SCRATCH_JOB:-$SRC}/build.XXXXXX")
(cd "$OUT" && cp "$REPO/kmec_cluster.c" . && gcc -O3 -march=x86-64-v2 -pthread -Wall -o kmec_cluster kmec_cluster.c)
# Replace the program only if it changed. Results are tied to its contents (see lib.sh).
if cmp -s "$OUT/kmec_cluster" "$BIN/kmec_cluster"; then echo "kmec_cluster unchanged"
else cp "$OUT/kmec_cluster" "$BIN/.kmec_cluster.new.$$"; mv -f "$BIN/.kmec_cluster.new.$$" "$BIN/kmec_cluster"; echo "kmec_cluster installed"; fi
rm -rf "$OUT"
export PATH=$BIN:$PATH
fail() { echo "SETUP CHECK FAILED: $*" >&2; exit 1; }
# nauty reproduces A003087 (unlabeled DAG counts)
expect=( [5]=302 [6]=5984 [7]=243668 )
for n in 5 6 7; do
  got=$(geng -q "$n" | directg -a -u 2>&1 | sed -n 's/.* \([0-9]*\) digraphs generated.*/\1/p')
  [ "$got" = "${expect[$n]}" ] || fail "nauty n=$n gave '$got', expected ${expect[$n]}"
  echo "nauty n=$n: $got unlabeled DAGs (A003087) OK"
done
# kmec_cluster reproduces the exact counts
for n in 6 7; do
  out=$(kmec_cluster direct "$n" 0 $((n-2)) 4 64) || fail "kmec_cluster direct n=$n exited with an error"
  diff <(echo "$out" | awk '!/^#/{print $1,$2,$4,$3}') \
       <(awk -v n="$n" '!/^#/ && $1==n' "$REPO/results_exact.txt") > /dev/null || fail "kmec_cluster n=$n differs from results_exact.txt"
  echo "kmec_cluster n=$n matches results_exact.txt"
done
echo "Setup done."
