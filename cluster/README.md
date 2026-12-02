# Running n = 9 on Stanford's Sherlock cluster

This runs the two-phase pipeline in `kmec_cluster.c`:
1. **Partition:** every unlabeled DAG goes to a bucket file on `$SCRATCH`. The bucket is decided by a
   class invariant, so each class lands in exactly one bucket.
2. **Reduce:** each bucket counts its own classes exactly.
3. **Combine:** sums the buckets and checks everything.

Cost of the n = 9 run (2026-12-01, allocated time): 36 core-hours for the partition and about 780
for the reduce, k = 2..7 (record in `runs/n9_sherlock/`). Sherlock's shared partitions are free.

All work runs in Slurm batch jobs (`sbatch`). Once submitted, a job keeps running if you log out or
the connection drops. Do not use `srun`, `nohup` or `tmux` on a login node for this. Sherlock's rules
for automated tools are in `/etc/agents/AGENTS.md` on the cluster: read them at the start of each
session. They require at least 10 minutes of work per job (so tasks handle many buckets each) and at
least 60 seconds between status checks.

## 0. One-time setup (login node: download only)

```
cd $HOME && git clone https://github.com/koolkao/k-markov-equivalence-counts.git
export REPO=$HOME/k-markov-equivalence-counts
bash $REPO/cluster/setup_sherlock.sh fetch
mkdir -p $SCRATCH/kmec-run/logs && cd $SCRATCH/kmec-run
```

Submit every job from `$SCRATCH/kmec-run`, with `REPO` set: Slurm writes the logs to `logs/` there.

## 1. Build and validate on n = 7 and n = 8 (one job)

```
sbatch $REPO/cluster/validate.sbatch
```

The job compiles nauty and kmec_cluster into `~/kmec-bin` and runs the setup checks. Then it runs the
whole pipeline on n = 7 (k = 2..5, split buckets) and n = 8 (k = 2..6), and compares with
`results_exact.txt`. It uses the `normal` partition because `dev` does not accept batch jobs. The log must end with `VALIDATION PASSED`.
Its first line shows the open-file limit. A partition task needs P + 64 open files (576 for P = 512)
and stops at once if the node's hard limit is lower. In that case use a smaller P everywhere and
`MSUB` for large buckets. Also read its `all limits:` block: "max memory size", "virtual memory",
"data seg size" and "cpu time" should be unlimited. If one is not, an n = 9 bucket can stop with
`ERROR: out of memory` well below `--mem`; that is a limit problem, not a reason to use `MSUB`.

## 2. n = 9: partition

```
sbatch --array=0-7 --export=ALL,N=9,P=512,M=8,S=512 $REPO/cluster/partition.sbatch   # about 62 GB on $SCRATCH
```

The reduce step refuses to run until all 8 parts are done. If you submit it before the partition has
finished, always add `--dependency=afterok:<partition job id>`. If a partition task fails, that reduce
job stays pending for ever (`DependencyNeverSatisfied`) and must be cancelled with `scancel`. Each part is written in its own directory and then renamed into `parts/`, with a checksum for every
bucket file. A finished part is never changed, so rerunning its task does nothing. To redo the
partition, first move `$SCRATCH/kmec/n9_P512` away. Once all 8 parts are done and no partition job
is left, delete `parts.tmp/` (killed tasks can leave large files there).

## 3. n = 9: reduce

**Pilot first, on the largest buckets**, to set memory, time and the number of tasks:

```
big=$(bash $REPO/cluster/rank_buckets.sh 9 512 8) && echo $big       # e.g. 229:292:72:...
sbatch --output=logs/red_%j.log --mem=48G --export=ALL,TASKS=1,BUCKETS=$big,N=9,P=512,KMIN=7,KMAX=7 $REPO/cluster/reduce.sbatch
# afterwards: seff <jobid>, and the per-bucket memory and time in the log
```

Wait for the pilot to finish, then submit one array per k range. Memory grows with k; these are starting values:

| k range | `--mem` to start with |
|---|---|
| `KMIN=2,KMAX=3` | 16G |
| `KMIN=4,KMAX=4` | 32G |
| `KMIN=5,KMAX=5` | 48G |
| `KMIN=6,KMAX=6` | 48G |
| `KMIN=7,KMAX=7` | 48G |

```
sbatch --array=0-31 --mem=48G --export=ALL,TASKS=32,N=9,P=512,KMIN=7,KMAX=7 $REPO/cluster/reduce.sbatch
```

With `TASKS=32`, each task handles 16 buckets. The pilot only measures the slowest k, and the low
ranges are much faster, so start with `--array=0-7` and `TASKS=8` for k = 2..3 and k = 4. Check the
first timings before submitting the rest. Use fewer tasks if they would take less than 10 minutes
each, and more tasks or `--time` if one could exceed 12 hours. Each log's first lines show the
settings used: with `--export=ALL`, any `BASE`, `KEEP`, `MSUB`, `BUCKETS` or `TIME_CMD` exported in
your shell also reaches the job.
On 2026-12-01 the limits of the `normal` QOS were 2000 submitted jobs per user, 3000 per group
and 512 CPUs per user (64 of these tasks at a time).

**Interruptions.** Results are kept in `res_k<KMIN>-<KMAX>_<stamp>/`. The stamp is a fingerprint of the
contents of the program and the partition (no file times), so results from different programs or
partitions are never mixed. Each task runs its own copy of the program and checks every bucket's
files before using them.
Requeued or resubmitted tasks skip buckets that already have a result there (whole or a complete
split). Keep the same `TASKS` when you rerun some array indices. Rerunning `validate.sbatch` replaces
the program only if it changed. Don't change
the program or update the repository (`git pull`) while jobs are queued or running: tasks that start
later would use the new version and a new results directory, and neither directory would be complete.
Killed tasks can leave `*.tmp.*` files, which are never used.

**When a bucket fails**, the rest of its task normally still runs, but the task ends as failed. If it ran
out of memory, Slurm may stop the whole task. Find the cause in `res_k*/err/` and the job log first. If it was
memory, split only the failed buckets (colon-separated) into sub-buckets. Sub-buckets split by the
KMIN-signature, so even the largest bucket divides evenly:

```
sbatch --output=logs/red_%j.log --mem=48G --export=ALL,TASKS=1,BUCKETS=229,MSUB=8,N=9,P=512,KMIN=7,KMAX=7 $REPO/cluster/reduce.sbatch
```

If the task stopped early, rerun its array index after the split jobs finish. Finished buckets,
including split ones, are skipped. Rerunning it before the split jobs finish is safe but wastes an
out-of-memory attempt on the unsplit bucket.

## 4. Combine and check

This happens automatically: every task that finishes without a failure runs `combine.sh`, so the last
one checks the totals for that k range and copies `combined.txt` and `combine.log` to
`~/kmec-results/n9_P512_k<KMIN>-<KMAX>_<stamp>/`. If the last task to finish had a failure, rerunning its
failed buckets triggers the check. The commands below are the same checks by hand; run them in a
job (for example in an `sh_dev` session), not on a login node:

```
cd $REPO
bash cluster/combine.sh 9 512 2 3
bash cluster/combine.sh 9 512 4 4
bash cluster/combine.sh 9 512 5 5
bash cluster/combine.sh 9 512 6 6
bash cluster/combine.sh 9 512 7 7
```

Each run checks:
- that the partition is complete and its total is A003087(9);
- that every bucket has a complete result;
- that the result headers match and no ERROR lines occur;
- that the kept total is A003087(9).

The k = 7 run also checks T(9,7) = A007984(9) = 326266056291213.

k = 0..2 is computed on a single machine (`kmec_cluster direct 9 0 2 <threads> 512`). The cluster's
k = 2 result is an independent cross-check of it.

**When a count is final.** A k range is finished only when its `combined.txt` is in `~/kmec-results`.
Slurm showing every task as completed is not enough: if an array index was left out or cancelled, the
other tasks still succeed, and their logs say `NOT FINISHED`. Running `combine.sh` by hand does not
copy anything to `~/kmec-results`. Accept no k range until all five have finished with the **same stamp**
and k = 7 matches its known value. That is the main independent check of the partition's contents.

## Notes

- `$SCRATCH` files whose contents have not changed for 90 days are purged. **Never touch, rewrite or
  copy files to avoid the purge: the account is terminated on the first occurrence.** Final results go
  to `~/kmec-results` automatically. Copy them and the logs back to the repository, then delete the
  partition files.
- Each partition task opens P bucket files.
