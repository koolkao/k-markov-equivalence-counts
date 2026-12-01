#!/bin/bash
# Phase 1: write every unlabeled DAG on N nodes to its bucket file. One array task per part m of M.
# Submit from a directory on $SCRATCH that contains logs/ (see cluster/README.md):
#   sbatch --array=0-7 --export=ALL,N=9,P=512,M=8,S=512 $REPO/cluster/partition.sbatch
# M = 8 gives each task about 20 minutes of work. M*S = 4096 slices, the same set as M=64, S=64.
# Output: $SCRATCH/kmec/n$N_P$P/parts/part<m>/b<b>.bin and part<m>/DONE
# Runs without any connection to Sherlock. A requeued part starts again from scratch.
#SBATCH --job-name=kmec-part
#SBATCH --partition=normal
#SBATCH --cpus-per-task=8
#SBATCH --mem=16G
#SBATCH --time=4:00:00
#SBATCH --requeue
#SBATCH --open-mode=append
#SBATCH --output=logs/part_%A_%a.log
set -euo pipefail
export PATH=$HOME/kmec-bin:$PATH
# Each task keeps P files open. Use the limit this node allows; stop early if it is too low.
hard=$(ulimit -Hn); need=$((P + 64))
if [ "$hard" != unlimited ] && [ "$hard" -lt "$need" ]; then
  echo "open-file limit on $(hostname) is $hard, but P=$P needs $need: use a smaller P"; exit 1
fi
soft=$(ulimit -Sn)
if [ "$soft" != unlimited ] && [ "$soft" -lt "$need" ]; then ulimit -Sn "$need"; fi
BASE=$SCRATCH/kmec/n${N}_P${P}
mkdir -p "$BASE/parts"
m=$SLURM_ARRAY_TASK_ID
echo "host $(hostname) start $(date)"
/usr/bin/time -v kmec_cluster partition "$N" "$P" "$M" "$m" "$S" "$SLURM_CPUS_PER_TASK" "$BASE/parts"
echo "end $(date)"
