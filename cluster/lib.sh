# Shared by reduce.sbatch and combine.sh (sourced). Needs N, P, KMIN, KMAX and BASE. Sets RES.
# Results live in a directory named after STAMP, a fingerprint of the program's contents and of the
# partition (each DONE file's name, contents and modification time). If the program or the partition
# changes, results go to a new directory, so old and new results can never be mixed. Times are only
# tested for equality on one file system, never ordered, so clock skew between file systems and
# one-second timestamps do not matter.
export PATH=$HOME/kmec-bin:$PATH
BINARY=$(command -v kmec_cluster) || { echo "FAIL: kmec_cluster not found" >&2; exit 1; }
mtime() { stat -c %y "$1" 2>/dev/null || stat -f %Fm "$1"; }   # GNU, or BSD/macOS
make_stamp() (   # prints the fingerprint; fails if anything cannot be read
  set -o pipefail   # explicit checks: bash ignores set -e where this is called
  h=$(sha256sum < "$BINARY") && [ -n "$h" ] || exit 1
  cd "$BASE/parts" || exit 1
  list=$(for f in part*/DONE; do t=$(mtime "$f") && c=$(cat "$f") && [ -n "$t" ] && [ -n "$c" ] || exit 1; echo "$f $t $c"; done) || exit 1
  printf '%s\n%s\n' "$h" "$list" | sha256sum | cut -c1-16
)
_done=("$BASE"/parts/part*/DONE)
[ -e "${_done[0]:-}" ] || { echo "FAIL: no partition DONE files in $BASE/parts" >&2; exit 1; }
_m=$(awk 'NR==1{print $6}' "${_done[0]}")
[ "${#_done[@]}" = "$_m" ] || { echo "FAIL: partition: ${#_done[@]} of $_m parts done" >&2; exit 1; }
STAMP=$(make_stamp) && [ "${#STAMP}" = 16 ] || { echo "FAIL: cannot fingerprint the program and partition" >&2; exit 1; }
RES=$BASE/res_k${KMIN}-${KMAX}_$STAMP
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
