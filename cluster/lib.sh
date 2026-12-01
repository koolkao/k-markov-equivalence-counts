# Shared by partition.sbatch, reduce.sbatch and combine.sh (sourced).
# A task's private copies (KMEC_LOCAL_BIN, see private_programs) come before the installed programs,
# also when a task starts combine.sh, which sources this file again.
export PATH=${KMEC_LOCAL_BIN:+$KMEC_LOCAL_BIN:}$HOME/kmec-bin:$PATH LC_ALL=C
unset CDPATH

# private_programs name...: copy the programs to a new directory on the node's local disk and
# put it first in PATH. A task then runs exactly the bytes it fingerprints, whatever happens to
# ~/kmec-bin meanwhile, and does not reread $HOME. Sets LOCAL_BIN; the caller removes it on exit.
private_programs() {
  local x src
  LOCAL_BIN=$(mktemp -d "${L_SCRATCH_JOB:-${TMPDIR:-/tmp}}/kmec-bin.XXXXXX") || return 1
  for x in "$@"; do
    src=$(command -v "$x") && cp "$src" "$LOCAL_BIN/$x" || { echo "FAIL: cannot copy $x" >&2; return 1; }
  done
  export KMEC_LOCAL_BIN=$LOCAL_BIN PATH=$LOCAL_BIN:$PATH
  hash -r
}

# make_stamp: prints a fingerprint of the contents of the program and the partition (each part's
# DONE, SHA256 and PROGRAMS files; SHA256 lists the checksum of every bucket file, PROGRAMS those of the
# programs that made the part). No file times are used. Needs BINARY, BASE. Fails unless all M
# parts, and only those, are there and were made by the same programs. Every step is
# checked explicitly, because bash ignores set -e where this is called.
make_stamp() (
  set -o pipefail; shopt -s nullglob
  h=$(sha256sum < "$BINARY") && [ -n "$h" ] || exit 1
  cd "$BASE/parts" || exit 1
  M=$(awk 'NR==1{print $6}' part0/DONE) || exit 1
  case $M in ''|*[!0-9]*|0*) exit 1;; esac
  found=(part*/DONE); [ "${#found[@]}" = "$M" ] || exit 1
  found=(part*); [ "${#found[@]}" = "$M" ] || exit 1
  S=$(awk 'NR==1{print $10}' part0/DONE) || exit 1
  list=$(for ((m=0; m<M; m++)); do
    [ -s "part$m/DONE" ] && [ -s "part$m/SHA256" ] && [ -s "part$m/PROGRAMS" ] || exit 1
    awk -v i="$m" -v s="$S" 'NR==1 && NF==12 && $7=="m" && $8==i && $10==s {ok=1} END{exit !(ok && NR==1)}' "part$m/DONE" 2>/dev/null || exit 1
    cmp -s part0/PROGRAMS "part$m/PROGRAMS" || exit 1
    a=$(sha256sum < "part$m/DONE") && b=$(sha256sum < "part$m/SHA256") && c=$(sha256sum < "part$m/PROGRAMS") \
      && [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] || exit 1
    echo "$m $a $b $c"
  done) || exit 1
  printf '%s\n%s\n' "$h" "$list" | sha256sum | cut -c1-16
)

# load_run: for reduce.sbatch and combine.sh. Needs BASE, KMIN, KMAX. Sets BINARY, NPARTS, STAMP and RES.
# Result directories are named after STAMP, so results from different programs or partitions are
# never mixed.
load_run() {
  local dones=("$BASE"/parts/part*/DONE) m i s
  BINARY=$(command -v kmec_cluster) || { echo "FAIL: kmec_cluster not found" >&2; return 1; }
  [ -e "${dones[0]:-}" ] || { echo "FAIL: no partition DONE files in $BASE/parts" >&2; return 1; }
  m=$(awk 'NR==1{print $6}' "${dones[0]}")
  [ "${#dones[@]}" = "$m" ] || { echo "FAIL: partition: ${#dones[@]} of $m parts done" >&2; return 1; }
  [ -s "$BASE/parts/part0/PROGRAMS" ] || { echo "FAIL: partition part 0 has no PROGRAMS file" >&2; return 1; }
  s=$(awk 'NR==1{print $10}' "$BASE/parts/part0/DONE" 2>/dev/null)
  for ((i=0; i<m; i++)); do
    awk -v i="$i" -v s="$s" 'NR==1 && NF==12 && $7=="m" && $8==i && $10==s {ok=1} END{exit !(ok && NR==1)}' \
      "$BASE/parts/part$i/DONE" 2>/dev/null \
      || { echo "FAIL: partition part$i/DONE does not say part $i with the $s slices of part 0" >&2; return 1; }
  done
  for ((i=1; i<m; i++)); do
    [ -s "$BASE/parts/part$i/PROGRAMS" ] && cmp -s "$BASE/parts/part0/PROGRAMS" "$BASE/parts/part$i/PROGRAMS" \
      || { echo "FAIL: partition parts 0 and $i were not made by the same programs (PROGRAMS)" >&2; return 1; }
  done
  NPARTS=$m
  STAMP=$(make_stamp) && [ "${#STAMP}" = 16 ] || { echo "FAIL: cannot fingerprint the program and partition (missing or extra files in $BASE/parts?)" >&2; return 1; }
  RES=$BASE/res_k${KMIN}-${KMAX}_$STAMP
}

# check_bucket b: are bucket b's files in every part still what the partition wrote?
check_bucket() {
  local d line i
  for ((i=0; i<NPARTS; i++)); do
    d=$BASE/parts/part$i/
    line=$(awk -v f="b$1.bin" '$2==f' "${d}SHA256") && [ -n "$line" ] || { echo "ERROR: no checksum for b$1.bin in $d"; return 1; }
    (cd "$d" && echo "$line" | sha256sum -c - > /dev/null 2>&1) || { echo "ERROR: checksum mismatch: ${d}b$1.bin"; return 1; }
  done
}

# valid_result FILE b msub j: header matches, exactly one complete row per k, ends with a newline.
# (A full disk can cut a result short.)
valid_result() {
  [ -s "$1" ] && [ "$(tail -c 1 "$1" | wc -l)" -eq 1 ] || return 1
  case $(sed -n 1p "$1") in "# n $N kmin $KMIN kmax $KMAX P $P b $2 msub $3 j $4 "*) ;; *) return 1;; esac
  awk -v n="$N" -v k0="$KMIN" -v nk="$((KMAX-KMIN+1))" '
    NR==1 { if (NF!=19 || $16!="read" || $17!~/^[0-9]+$/ || $18!="kept" || $19!~/^[0-9]+$/) bad=1; next }
    { if (NF!=4 || $1!=n || $2!=k0+c || $3!~/^[0-9]+$/ || $4!~/^[0-9]+$/) bad=1; c++ }
    END { exit (bad || c!=nk) }' "$1"
}

# complete_set RES b: prints the number of sub-buckets m of a complete result set for bucket b
# (1 = not split). Returns 1 if there is none.
complete_set() {
  local res=$1 b=$2 f m j ok
  if [ -s "$res/b${b}_s0of1.txt" ]; then echo 1; return 0; fi
  for f in "$res/b${b}"_s0of*.txt; do
    m=${f##*of}; m=${m%.txt}
    case $m in ''|*[!0-9]*|0*|1) continue;; esac
    ok=1
    for ((j=0; j<m; j++)); do if [ ! -s "$res/b${b}_s${j}of${m}.txt" ]; then ok=0; break; fi; done
    if [ $ok = 1 ]; then echo "$m"; return 0; fi
  done
  return 1
}
