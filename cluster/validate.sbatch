#!/bin/bash -l
# Setup and the full n = 8 check in one job: builds the binaries, runs the setup checks, then
# partition, reduce (k = 6) and combine, and compares k = 6 with results_exact.txt.
# First, on a login node:  bash cluster/setup_sherlock.sh fetch
# Then, from a directory on $SCRATCH that contains logs/:  sbatch $REPO/cluster/validate.sbatch
# Must end with "VALIDATION PASSED". Runs without any connection to Sherlock.
#SBATCH --job-name=kmec-validate
#SBATCH --partition=normal
#SBATCH --cpus-per-task=4
#SBATCH --mem=16G
#SBATCH --time=2:00:00
#SBATCH --output=logs/validate_%j.log
set -euo pipefail
export REPO=${REPO:-$HOME/k-markov-equivalence-counts}
echo "host $(hostname) start $(date); open files: soft $(ulimit -Sn), hard $(ulimit -Hn); bash $BASH_VERSION"
hard=$(ulimit -Hn)
if [ "$hard" != unlimited ] && [ "$hard" -lt 576 ]; then echo "WARNING: hard open-file limit $hard here; P=512 needs 576"; fi
unset BUCKETS MSUB TIME_CMD
set +u; module load devel gcc/12.4.0; set -u
bash "$REPO/cluster/setup_sherlock.sh"
# The n = 9 jobs run without the gcc module, so test without it too.
set +u; module unload gcc; set -u
export PATH=$HOME/kmec-bin:$PATH
for x in geng directg kmec_cluster; do
  if ldd "$HOME/kmec-bin/$x" | grep 'not found'; then echo "VALIDATION FAILED: $x needs a library from the gcc module"; exit 1; fi
done
# Inputs and results of these tests are disposable, so they stay on the node's local disk.
W=${L_SCRATCH_JOB:?}
export KEEP=$W/keep
check() {  # n kmin kmax P
  local got want
  got=$(cat "$KEEP/n$1_P$4_k$2-$3"_*/combined.txt) || { echo "VALIDATION FAILED: no combined result for n=$1"; exit 1; }
  want=$(awk -v n="$1" -v a="$2" -v b="$3" '!/^#/ && $1==n && $2>=a && $2<=b' "$REPO/results_exact.txt")
  [ -n "$want" ] && [ "$got" = "$want" ] || { echo "VALIDATION FAILED: n=$1 got '$got', expected '$want'"; exit 1; }
  echo "n=$1 k=$2..$3 matches results_exact.txt"
}
echo "--- n = 7, k = 2..5, every bucket split in 3"
export BASE=$W/n7_P16; mkdir -p "$BASE/parts"
for m in 0 1; do kmec_cluster partition 7 16 2 $m 32 "$SLURM_CPUS_PER_TASK" "$BASE/parts"; done
N=7 P=16 KMIN=2 KMAX=5 TASKS=1 MSUB=3 bash "$REPO/cluster/reduce.sbatch"
check 7 2 5 16
echo "--- n = 8, k = 6"
export BASE=$W/n8_P64; mkdir -p "$BASE/parts"
for m in 0 1 2 3; do kmec_cluster partition 8 64 4 $m 64 "$SLURM_CPUS_PER_TASK" "$BASE/parts"; done
N=8 P=64 KMIN=6 KMAX=6 TASKS=1 bash "$REPO/cluster/reduce.sbatch"
check 8 6 6 64
echo "VALIDATION PASSED $(date)"
