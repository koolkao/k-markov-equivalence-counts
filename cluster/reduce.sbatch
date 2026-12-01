#!/bin/bash
# Phase 2: count classes, many buckets per task (Sherlock wants >= 10 minutes of work per job).
# Submit from a directory on $SCRATCH that contains logs/ (see cluster/README.md):
#   sbatch --array=0-31 --mem=48G --export=ALL,TASKS=32,N=9,P=512,KMIN=7,KMAX=7 $REPO/cluster/reduce.sbatch
# Task i of TASKS takes work items i, i+TASKS, ... The items are, by default, all P buckets.
#   BUCKETS=229:292:72   only these buckets (colon-separated)
#   MSUB=8               split each bucket into 8 sub-buckets (for buckets that ran out of memory)
# TASKS must stay the same when rerunning some array indices. Without --array, use TASKS=1.
#
# Runs without any connection to Sherlock. Safe to requeue or rerun: an item is skipped if its
# result, or a complete split of its bucket, exists for this exact program and partition (lib.sh). A failed
# item normally does not stop the others, but the task then exits non-zero. Find the cause in
# res_k*/err/ before rerunning. Each task runs its own copy
# of the program, and checks a bucket's files against the partition's checksums before using them.
# Each task without failures ends by trying combine.sh, so the last
# one to finish checks the totals and copies the results to $HOME.
#SBATCH --job-name=kmec-red
#SBATCH --partition=normal
#SBATCH --cpus-per-task=8
#SBATCH --mem=32G
#SBATCH --time=12:00:00
#SBATCH --requeue
#SBATCH --open-mode=append
#SBATCH --output=logs/red_%A_%a.log
set -euo pipefail
REPO=${REPO:-$HOME/k-markov-equivalence-counts}
[ -r "$REPO/cluster/lib.sh" ] && [ -r "$REPO/cluster/combine.sh" ] || { echo "cluster scripts not found in REPO=$REPO"; exit 1; }
TIME_CMD=${TIME_CMD-/usr/bin/time -v}
: "${TASKS:?set TASKS to the number of array tasks (1 without --array)}"
id=${SLURM_ARRAY_TASK_ID:-0}; MSUB=${MSUB:-1}
case $MSUB in *[!0-9]*|0*) echo "bad MSUB=$MSUB"; exit 1;; esac
case $TASKS in *[!0-9]*|0*) echo "bad TASKS=$TASKS"; exit 1;; esac
[ "$id" -lt "$TASKS" ] || { echo "array index $id is not below TASKS=$TASKS"; exit 1; }
export BASE=${BASE:-$SCRATCH/kmec/n${N}_P${P}}
unset KMEC_LOCAL_BIN
. "$REPO/cluster/lib.sh"
LOCAL_BIN=; trap 'if [ -n "$LOCAL_BIN" ]; then rm -rf "$LOCAL_BIN"; fi' EXIT
private_programs kmec_cluster   # combine.sh, started below, also uses this copy
load_run                        # sets BINARY, STAMP and RES
KEEP=${KEEP:-$HOME/kmec-results}/n${N}_P${P}_k${KMIN}-${KMAX}_$STAMP
mkdir -p "$RES/err"
tag=${SLURM_JOB_ID:-local}_${id}_${SLURM_RESTART_COUNT:-0}_$$   # temporary names unique across jobs and nodes

if [ "${BUCKETS+set}" = set ]; then
  [ -n "$BUCKETS" ] || { echo "BUCKETS is set but empty"; exit 1; }
  list=${BUCKETS//:/ }
else
  list=$(seq 0 $((P-1)))
fi
echo "host $(hostname) task $id/$TASKS n=$N P=$P k=$KMIN..$KMAX msub=$MSUB buckets=${BUCKETS:-all} start $(date)"
echo "REPO=$REPO BASE=$BASE KEEP=$KEEP stamp=$STAMP program: $(sha256sum < "$BINARY")"
echo "scripts (lib.sh + combine.sh): $(cat "$REPO/cluster/lib.sh" "$REPO/cluster/combine.sh" | sha256sum | cut -c1-16)"
if [ "${SLURM_ARRAY_TASK_COUNT:-$TASKS}" -ne "$TASKS" ]; then
  echo "WARNING: this array has $SLURM_ARRAY_TASK_COUNT tasks but TASKS=$TASKS (only right when rerunning some indices)"
fi
for d in "$BASE/res_k${KMIN}-${KMAX}_"*; do
  if [ -d "$d" ] && [ "$d" != "$RES" ]; then echo "WARNING: results from another program or partition exist: $d"; fi
done

i=0; ran=0; skipped=0; failed=""
for b in $list; do
  for ((j=0; j<MSUB; j++)); do
    if [ $((i++ % TASKS)) -ne "$id" ]; then continue; fi
    name=b${b}_s${j}of${MSUB}
    if [ -s "$RES/$name.txt" ] || complete_set "$RES" "$b" > /dev/null; then skipped=$((skipped+1)); continue; fi
    tmp=$RES/$name.tmp.$tag; err=$RES/err/$name.err.$tag
    if ! check_bucket "$b" > "$err"; then
      failed="$failed $name(checksum)"; echo "$name FAILED: $(cat "$err")"; continue
    fi
    if $TIME_CMD "$BINARY" reduce "$N" "$KMIN" "$KMAX" "$P" "$b" "$MSUB" "$j" "${SLURM_CPUS_PER_TASK:-4}" "$BASE/parts" > "$tmp" 2> "$err" && valid_result "$tmp" "$b" "$MSUB" "$j"; then
      if [ "$(make_stamp || true)" != "$STAMP" ]; then
        rm -f "$tmp"; echo "STOPPED: the partition changed while $name was running"; exit 1
      fi
      mv -f "$err" "$RES/err/$name.err"; mv -f "$tmp" "$RES/$name.txt"; ran=$((ran+1))
      echo "$name ok: $(grep -E 'Maximum resident|Elapsed' "$RES/err/$name.err" | tr -s '\t\n' ' ' || true)"
    else
      rc=$?; rm -f "$tmp"; failed="$failed $name(rc=$rc)"
      echo "$name FAILED rc=$rc; see $err"
    fi
  done
done
echo "ran $ran, skipped $skipped, failed:${failed:- none}; end $(date)"
[ -z "$failed" ] || exit 1

# Other tasks may still be running; then combine.sh reports a missing bucket, which is expected.
# A single task that ran every bucket has no such excuse, so there it is an error.
log=$RES/err/combine.$tag.log
rc=0; bash "$REPO/cluster/combine.sh" "$N" "$P" "$KMIN" "$KMAX" > "$log" 2>&1 || rc=$?
# combine.sh works out the stamp again. Unless it used the same results as this task, nothing it
# says (including "a bucket is missing") applies here.
grep -qxF "results: $RES" "$log" || { echo "COMBINE FAILED: it stopped before using $RES (its own message follows)"; cat "$log"; exit 1; }
if [ $rc = 0 ]; then
  { echo "# stamp $STAMP"; echo "# program sha256: $(sha256sum < "$BINARY")"; } >> "$log" 2>/dev/null || true
  mkdir -p "$KEEP"
  # Copy, then rename, so that tasks finishing together cannot mix their files.
  cp "$RES/combined.txt" "$KEEP/.combined.$tag"; mv -f "$KEEP/.combined.$tag" "$KEEP/combined.txt"
  cp "$log" "$KEEP/.log.$tag"; mv -f "$KEEP/.log.$tag" "$KEEP/combine.log"
  cat "$log"; echo "results copied to $KEEP"
elif { [ "$TASKS" -gt 1 ] || [ "${BUCKETS+set}" = set ]; } && grep -q '^FAIL: bucket .* has no complete result' "$log"; then
  echo "NOT FINISHED: not all buckets are done yet: $(tail -n 1 "$log")"
  echo "This k range is finished only when $KEEP/combined.txt exists."
else
  echo "COMBINE FAILED:"; cat "$log"; exit 1
fi
