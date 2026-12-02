# Run record: n = 9, k = 2..7 on Sherlock (2026-12-01)

Row n = 9 for k = 3..7 (and k = 2 again) was computed on Stanford's Sherlock cluster with
`kmec_cluster` in `partition` / `reduce` mode and the scripts in `cluster/` at commit a163b72.
`kmec_cluster.c` is the same file as in v1.2.0 (SHA-256
`c3c7859884e5b588fb586147ebb2b74ae301e43a1b94ff101a049447dbc0cf33`).

## Result

| n | k | labeled T(9,k) | unlabeled U(9,k) |
|---|---|---|---|
| 9 | 2 | 2812354404747 | 9420143 |
| 9 | 3 | 44292191218995 | 133553328 |
| 9 | 4 | 172484703213465 | 506979090 |
| 9 | 5 | 286147426247409 | 837814895 |
| 9 | 6 | 322454556480321 | 944864700 |
| 9 | 7 | 326266056291213 | 956383654 |

## Checks

- **Partition.** 8 parts, 512 buckets each. The parts generated 435400643, 425573387,
  431193753, 420893634, 416087392, 422259601, 436607602 and 436921998 unlabeled DAGs, a total of
  3424938010 = A003087(9) (`partition_record.txt`).
- **Coverage.** In each k range, every bucket 0..511 appears exactly once, either whole (`s0of1`) or
  as all 8 sub-buckets, never both; `combine.sh` itself uses exactly one complete set per bucket. The
  `kept` totals add up to 3424938010 in every range, so every DAG was counted exactly once.
- **One fingerprint.** All five ranges carry the same stamp, `6b3621e3ce4f71a5`, which fingerprints the
  programs (`kmec_cluster`, `geng`, `directg`) and the partition. Program SHA-256s are in
  `partition_record.txt`; every bucket file's SHA-256 is in `partition_sha256.txt`.
- **combine.sh** passed all its checks for every range (`n9_P512_k*/combine.log`).
- **Independent re-sum.** Adding up the per-bucket lines in `buckets_k*.txt` on another machine gives
  the same totals as `combined.txt` for every k.
- **Known values.** T(9,7) = A007984(9) = 326266056291213 (labeled Markov equivalence classes).
  T(9,2) and U(9,2) equal the earlier single-machine run (`results_n9_k0-2.txt`, `direct` mode).
- **What is not independently checked.** Each k range was computed once. T(9,3..6) and U(9,3..7)
  have no outside value to compare with; they rest on the checks above and on the same code
  reproducing every n <= 8 value. U(9,7) comes from the same canonical forms whose n!/|Aut| sum
  gives the verified T(9,7).

## Files

| file | contents |
|---|---|
| `n9_P512_k<range>_6b3621e3ce4f71a5/combined.txt` | combined counts: n, k, labeled, unlabeled |
| `n9_P512_k<range>_6b3621e3ce4f71a5/combine.log` | the checks combine.sh ran (the user's scratch path in line 1 is shown as `$SCRATCH`) |
| `buckets_k<range>.txt` | every bucket result. Header line: n, k range, P, bucket b, split msub, sub-bucket j, DAGs read and kept. Then one line per k: n, k, **unlabeled, labeled** (the program's column order) |
| `partition_record.txt` | the 8 `DONE` lines of the partition, the first SHA-256 lines of part 0's bucket files, and the program SHA-256s |
| `partition_sha256.txt` | the `SHA256` file of each of the 8 parts (one line per bucket file) |
| `bucket_resources.txt` | wall-clock time, peak memory (kB), CPU time and outcome of every bucket run, from `/usr/bin/time`, including the 3 runs killed for memory |
| `sacct.txt` | Slurm accounting for all jobs (start, end, CPUs, requested memory, peak memory, node, exit code) |

Bucket files named `b<B>_s<J>of8.txt` come from buckets that were split 8 ways (see below).

## Jobs

All jobs ran from one clone at a163b72. Every task had 8 CPUs and 48 GB, except the partition and
the k = 2..3 array (16 GB).

| job | what |
|---|---|
| 54349377 | partition, 8 array tasks (36 core-hours) |
| 54353842 | pilot: the 8 largest buckets at k = 7 |
| 54370029, 54373351, 54373359, 54373361 | bucket 365 split 8 ways, for k = 7, 4, 5, 6 |
| 54382059, 54382060 | bucket 139 split 8 ways, for k = 7, 6 |
| 54370039 | k = 2..3 array (8 tasks) |
| 54373352 | k = 4 array (8 tasks) |
| 54373360, 54373362, 54370030 | k = 5, 6, 7 arrays (32 tasks each) |

Allocated time for all jobs together: about 816 core-hours (`sacct.txt`).

Memory follows the number of classes in a bucket, not its number of DAGs. Three unsplit runs were
killed at the 48 GB limit (`bucket_resources.txt`): bucket 365 at k = 7 (the pilot), and bucket 139
at k = 7 and at k = 6 (at k = 5 it ran unsplit in 43.6 GB). These buckets were counted as 8
sub-buckets each, split by k-signature: bucket 365 for k = 4..7 (split in advance for k = 4..6) and
bucket 139 for k = 6, 7. A killed run writes no result file. The largest unsplit bucket (43.2 million
DAGs) took 22 minutes and 28.8 GB at k = 7.
