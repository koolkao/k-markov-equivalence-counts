#!/bin/bash
# Phase 1: write every unlabeled DAG on N nodes to its bucket file. One array task per part m of M.
# Submit from a directory on $SCRATCH that contains logs/ (see cluster/README.md):
#   sbatch --array=0-7 --export=ALL,N=9,P=512,M=8,S=512 $REPO/cluster/partition.sbatch
# M = 8 gives each task about 20 minutes of work. M*S = 4096 slices, the same set as M=64, S=64.
# Output: $SCRATCH/kmec/n$N_P$P/parts/part<m>/b<b>.bin and part<m>/DONE
# Runs without any connection to Sherlock. Each attempt writes to its own directory under parts.tmp/,
# records the checksum of every bucket file (SHA256), and is renamed into parts/ when complete. A
# part that is already there is never changed, so two copies of a task (for example after a requeue
# while the old one still runs) cannot damage each other. A requeued part starts again from scratch.
# To redo a partition, first move parts/ and the old results away. Killed attempts can leave large
# directories in parts.tmp/; remove it once the partition is complete and no partition job is left.
#SBATCH --job-name=kmec-part
#SBATCH --partition=normal
#SBATCH --cpus-per-task=8
#SBATCH --mem=16G
#SBATCH --time=4:00:00
#SBATCH --requeue
#SBATCH --open-mode=append
#SBATCH --output=logs/part_%A_%a.log
set -euo pipefail
REPO=${REPO:-$HOME/k-markov-equivalence-counts}
[ -r "$REPO/cluster/lib.sh" ] || { echo "cluster scripts not found in REPO=$REPO"; exit 1; }
unset KMEC_LOCAL_BIN
. "$REPO/cluster/lib.sh"
TIME_CMD=${TIME_CMD-/usr/bin/time -v}
# Each task keeps P files open. Use the limit this node allows; stop early if it is too low.
hard=$(ulimit -Hn); need=$((P + 64))
if [ "$hard" != unlimited ] && [ "$hard" -lt "$need" ]; then
  echo "open-file limit on $(hostname) is $hard, but P=$P needs $need: use a smaller P"; exit 1
fi
soft=$(ulimit -Sn)
if [ "$soft" != unlimited ] && [ "$soft" -lt "$need" ]; then ulimit -Sn "$need"; fi
export BASE=${BASE:-$SCRATCH/kmec/n${N}_P${P}}
m=${SLURM_ARRAY_TASK_ID:?submit with --array}
[ "$m" -lt "$M" ] || { echo "array index $m is not below M=$M"; exit 1; }
LOCAL_BIN=; trap 'if [ -n "$LOCAL_BIN" ]; then rm -rf "$LOCAL_BIN"; fi' EXIT
private_programs kmec_cluster geng directg
prog=$(cd "$LOCAL_BIN" && sha256sum directg geng kmec_cluster)
final=$BASE/parts/part$m
# already: is this part published, with the same settings and programs?
already() {
  [ -s "$final/DONE" ] || return 1
  if [ -s "$final/SHA256" ] && [ -s "$final/PROGRAMS" ] && [[ "$(cat "$final/DONE")" == "n $N P $P M $M m $m slices $S generated "* ]] && [ "$(cat "$final/PROGRAMS")" = "$prog" ]; then
    echo "part $m is already complete; left unchanged"; return 0
  fi
  echo "FAIL: $final exists but is incomplete, or was made with other settings or programs. Move $BASE away to start over."; exit 1
}
echo "host $(hostname) part $m/$M n=$N P=$P S=$S BASE=$BASE start $(date)"
if already; then exit 0; fi
# Something there without DONE is not ours: stop now, not after the work. (An empty directory is fine.)
if [ -L "$final" ] || { [ -e "$final" ] && { [ ! -d "$final" ] || [ -n "$(ls -A "$final")" ]; }; }; then
  echo "FAIL: $final exists but has no DONE file. Find out what it is, then move it away."; exit 1
fi
mkdir -p "$BASE/parts" "$BASE/parts.tmp"
[ -w "$BASE/parts" ] || { echo "FAIL: cannot write to $BASE/parts"; exit 1; }
work=$(mktemp -d "$BASE/parts.tmp/part${m}_${SLURM_JOB_ID:-local}_${SLURM_RESTART_COUNT:-0}_XXXXXX")
$TIME_CMD kmec_cluster partition "$N" "$P" "$M" "$m" "$S" "${SLURM_CPUS_PER_TASK:-4}" "$work"
cd "$work/part$m"
echo "$prog" > PROGRAMS
for ((b=0; b<P; b++)); do echo "b$b.bin"; done | xargs sha256sum > SHA256.new
[ "$(wc -l < SHA256.new)" -eq "$P" ] || { echo "FAIL: incomplete checksum list"; exit 1; }
mv SHA256.new SHA256
bytes=$(wc -c b*.bin | awk 'END{print $1}'); gen=$(awk '{print $NF}' DONE)
[ "$bytes" -eq $((gen * 18)) ] || { echo "FAIL: bucket files hold $bytes bytes, expected $((gen * 18))"; exit 1; }
cd "$BASE"
# mv -T is a plain rename: it fails if another copy of this task has already published the part.
if mv_err=$(mv -T "$work/part$m" "$final" 2>&1); then echo "published $final"
elif already; then rm -rf "$work/part$m"
else echo "FAIL: cannot publish $final: $mv_err"; exit 1; fi
rmdir "$work" 2>/dev/null || true
echo "end $(date)"
