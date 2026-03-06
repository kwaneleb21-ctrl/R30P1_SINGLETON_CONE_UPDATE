#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Honest (realizable) Rule-30 singleton-seed periodicity sweep
#   with: chunking, pause/resume, free-space guard,
#         and storage-saving (keep proof-grade UNSAT only).
# ============================================================
# This script encodes the *actual* Rule-30 evolution from singleton seed:
#   X(0,0)=1, X(0,i)=0 for i!=0, and Rule-30 update everywhere.
# No free boundary inputs, no time-wrapping.
#
# For each (p, T0) we add constraints that the center column repeats
# with period p for R consecutive periods starting at T0:
#   X(T0+t,0) == X(T0+t+p,0) for t=0..(R-1)*p-1
#
# SAT  => the true evolution exhibits such a repetition block.
# UNSAT=> it does not. (Proof-grade: CNF + DRAT + drat-trim log + hashes)
#
# STORAGE POLICY (default):
#   - keep CSV + STATE + ENV always
#   - keep full artifacts only for UNSAT/TIMEOUT/ERROR
#   - delete SAT artifacts (CNF/log/proof/verify)
#   - optionally compress UNSAT artifacts
#
# CHUNKING:
#   - stop after MAX_INSTANCES, or when Drive free space < MIN_FREE_GB
#   - write STATE.txt so you can resume exactly
# ============================================================

GEN_PY="${GEN_PY:-./gen_cone_block_dimacs.py}"
SEED_MODE="${SEED_MODE:-seed_singleton_cone}"  # or seed_singleton
OUTROOT="${OUTROOT:-/content/drive/MyDrive/rule30_singleton_runs}"
RUNNAME="${RUNNAME:-singleton_chunk_$(date +%Y%m%d_%H%M%S)}"
OUTDIR="${OUTDIR:-${OUTROOT}/${RUNNAME}}"

P_START="${P_START:-13}"
P_END="${P_END:-30}"
T0_START="${T0_START:-0}"
T0_END="${T0_END:-2000}"
REPEATS_R="${REPEATS_R:-3}"
MARGIN="${MARGIN:-2}"          # extra time beyond T0 + R*p

# Tools
KISSAT_BIN="${KISSAT_BIN:-/content/kissat/build/kissat}"
KISSAT_OPTS="${KISSAT_OPTS:---quiet}"
DRATTRIM_BIN="${DRATTRIM_BIN:-/content/drat-trim/drat-trim}"
TIMEOUT_SECS="${TIMEOUT_SECS:-}"   # optional GNU timeout

# Chunk controls
MAX_INSTANCES="${MAX_INSTANCES:-2000}"
MIN_FREE_GB="${MIN_FREE_GB:-1.0}"
RESUME_P="${RESUME_P:-$P_START}"
RESUME_T0="${RESUME_T0:-$T0_START}"

# Storage controls
KEEP_SAT_ARTIFACTS="${KEEP_SAT_ARTIFACTS:-0}"   # 0 deletes SAT artifacts
KEEP_LOG_ON_SAT="${KEEP_LOG_ON_SAT:-0}"         # if KEEP_SAT_ARTIFACTS=0, keep tiny logs only if 1
COMPRESS_UNSAT="${COMPRESS_UNSAT:-1}"           # 1 compress CNF/DRAT for UNSAT/TIMEOUT/ERROR

mkdir -p "${OUTDIR}/cnf" "${OUTDIR}/logs" "${OUTDIR}/proof" "${OUTDIR}/verify_logs"

CSV="${OUTDIR}/results_seed_periodicity.csv"
STATE="${OUTDIR}/STATE.txt"
ENVFILE="${OUTDIR}/ENV.txt"
HEART="${OUTDIR}/PROGRESS.txt"

# Environment snapshot (append-safe)
{
  echo "DATE=$(date -Is)"
  echo "GEN_PY=${GEN_PY}"
  echo "KISSAT_BIN=${KISSAT_BIN}"
  echo "DRATTRIM_BIN=${DRATTRIM_BIN}"
  echo "KISSAT_OPTS=${KISSAT_OPTS}"
  echo "TIMEOUT_SECS=${TIMEOUT_SECS}"
  echo "P_START=${P_START} P_END=${P_END}"
  echo "T0_START=${T0_START} T0_END=${T0_END}"
  echo "REPEATS_R=${REPEATS_R} MARGIN=${MARGIN}"
  echo "MAX_INSTANCES=${MAX_INSTANCES} MIN_FREE_GB=${MIN_FREE_GB}"
  echo "KEEP_SAT_ARTIFACTS=${KEEP_SAT_ARTIFACTS} KEEP_LOG_ON_SAT=${KEEP_LOG_ON_SAT} COMPRESS_UNSAT=${COMPRESS_UNSAT}"
  echo "RESUME_P=${RESUME_P} RESUME_T0=${RESUME_T0}"
} > "${ENVFILE}"

echo "START $(date -Is)" > "${HEART}"
echo "OUTDIR=${OUTDIR}" >> "${HEART}"

if [[ ! -f "${CSV}" ]]; then
  echo "p,T0,R,Tmax,cnf,cnf_hash,solver,solver_opts,status,timeout_secs,solver_seconds,log,proof,verify_log" > "${CSV}"
fi

now_ts() { python3 - <<'PY'
import time; print(time.time())
PY
}

free_gb() {
  python3 - <<'PY'
import shutil
_,_,free = shutil.disk_usage('/content/drive/MyDrive')
print(free/(1024**3))
PY
}

low_space() {
  python3 - <<PY
import shutil
min_free=float("${MIN_FREE_GB}")
_,_,free = shutil.disk_usage('/content/drive/MyDrive')
print(1 if free/(1024**3) < min_free else 0)
PY
}

# Choose compressor
compress_file() {
  local f="$1"
  if [[ ! -f "$f" ]]; then return 0; fi
  if [[ "$COMPRESS_UNSAT" != "1" ]]; then return 0; fi

  if command -v zstd >/dev/null 2>&1; then
    zstd -q -f -19 "$f" -o "${f}.zst" && rm -f "$f" && echo "${f}.zst" && return 0
  fi
  if command -v xz >/dev/null 2>&1; then
    xz -q -f -9 "$f" && echo "${f}.xz" && return 0
  fi
  gzip -f -9 "$f" && echo "${f}.gz" && return 0
}

hash_of() {
  local f="$1"
  if [[ -f "$f" ]]; then sha256sum "$f" | awk '{print $1}'; else echo ""; fi
}

count=0
stop_reason=""

for ((p=P_START; p<=P_END; p++)); do
  for ((T0=T0_START; T0<=T0_END; T0++)); do

    # resume skip
    if (( p < RESUME_P )); then continue; fi
    if (( p == RESUME_P && T0 < RESUME_T0 )); then continue; fi

    count=$((count+1))

    Tmax=$((T0 + REPEATS_R*p + MARGIN))
    base="seed_p${p}_T0${T0}_R${REPEATS_R}_Tmax${Tmax}"

    cnf_raw="${OUTDIR}/cnf/${base}.cnf"
    log_raw="${OUTDIR}/logs/${base}.log"
    proof_raw="${OUTDIR}/proof/${base}.drat"
    vlog_raw="${OUTDIR}/verify_logs/${base}.verify.log"

    echo "[${count}/${MAX_INSTANCES}] p=${p} T0=${T0} (free_gb=$(free_gb))"

    # Generate CNF
    python3 "${GEN_PY}" --p "${p}" --${SEED_MODE} --Tmax "${Tmax}" --T0 "${T0}" --repeats_R "${REPEATS_R}" --out "${cnf_raw}"
    cnf_hash="$(sha256sum "${cnf_raw}" | awk '{print $1}')"

    t0="$(now_ts)"

    # Solve
    status="UNKNOWN"
    if [[ -n "${TIMEOUT_SECS}" ]] && command -v timeout >/dev/null 2>&1; then
      set +e
      timeout "${TIMEOUT_SECS}" "${KISSAT_BIN}" ${KISSAT_OPTS} -f "${cnf_raw}" "${proof_raw}" >"${log_raw}" 2>&1
      rc=$?
      set -e
      if [[ $rc -eq 124 ]]; then status="TIMEOUT";
      elif [[ $rc -eq 10 ]]; then status="SAT";
      elif [[ $rc -eq 20 ]]; then status="UNSAT";
      else status="ERROR_RC_${rc}"; fi
    else
      set +e
      "${KISSAT_BIN}" ${KISSAT_OPTS} -f "${cnf_raw}" "${proof_raw}" >"${log_raw}" 2>&1
      rc=$?
      set -e
      if [[ $rc -eq 10 ]]; then status="SAT";
      elif [[ $rc -eq 20 ]]; then status="UNSAT";
      else
        if grep -qi "s[[:space:]]\+SATISFIABLE" "${log_raw}"; then status="SAT";
        elif grep -qi "s[[:space:]]\+UNSATISFIABLE" "${log_raw}"; then status="UNSAT";
        else status="ERROR_RC_${rc}"; fi
      fi
    fi

    t1="$(now_ts)"
    solver_seconds="$(python3 - <<PY
t0=float('${t0}'); t1=float('${t1}')
print(f"{(t1-t0):.6f}")
PY
)"

    # Verify if UNSAT
    if [[ "${status}" == "UNSAT" ]]; then
      set +e
      "${DRATTRIM_BIN}" "${cnf_raw}" "${proof_raw}" >"${vlog_raw}" 2>&1
      vrc=$?
      set -e
      if [[ $vrc -ne 0 ]]; then
        status="UNSAT_PROOF_VERIFY_FAIL"
      fi
    else
      echo "SKIP verify (status=${status})" > "${vlog_raw}"
    fi

    # Decide what to keep
    keep_full=0
    if [[ "${KEEP_SAT_ARTIFACTS}" == "1" ]]; then keep_full=1; fi
    if [[ "${status}" != "SAT" ]]; then keep_full=1; fi

    # Optionally compress kept artifacts
    cnf_file="${cnf_raw}"
    proof_file="${proof_raw}"
    log_file="${log_raw}"
    vlog_file="${vlog_raw}"

    if [[ $keep_full -eq 1 ]]; then
      # compress CNF + proof (and optionally logs) for UNSAT/TIMEOUT/ERROR
      cnf_comp="$(compress_file "${cnf_raw}" || true)"; if [[ -n "$cnf_comp" ]]; then cnf_file="$cnf_comp"; fi
      proof_comp="$(compress_file "${proof_raw}" || true)"; if [[ -n "$proof_comp" ]]; then proof_file="$proof_comp"; fi
    else
      # SAT and we are deleting artifacts
      rm -f "${proof_raw}" "${vlog_raw}" "${cnf_raw}" || true
      if [[ "${KEEP_LOG_ON_SAT}" != "1" ]]; then rm -f "${log_raw}" || true; fi
      # create tiny placeholders for csv paths
      cnf_file=""
      proof_file=""
      if [[ -f "${log_raw}" ]]; then log_file="${log_raw}"; else log_file=""; fi
      vlog_file=""
    fi

    # Update heartbeat + state (resume point = next T0)
    echo "$(date -Is) p=${p} T0=${T0} status=${status} sec=${solver_seconds} free_gb=$(free_gb)" > "${HEART}"
    echo "${p} ${T0}" > "${STATE}"

    # Record row
    # Note: cnf_hash is of the *raw* cnf before compression/deletion.
    echo "${p},${T0},${REPEATS_R},${Tmax},${cnf_file},${cnf_hash},kissat,${KISSAT_OPTS},${status},${TIMEOUT_SECS},${solver_seconds},${log_file},${proof_file},${vlog_file}" >> "${CSV}"

    echo "p=${p} T0=${T0} status=${status} sec=${solver_seconds}"

    # Stop conditions
    if (( count >= MAX_INSTANCES )); then
      stop_reason="MAX_INSTANCES"
      break 2
    fi
    if [[ "$(low_space)" == "1" ]]; then
      stop_reason="LOW_SPACE"
      break 2
    fi

  done
done

# Write manifest for retained files only
(
  cd "${OUTDIR}"
  # Build list of existing files safely
  {
    echo "results_seed_periodicity.csv";
    echo "STATE.txt";
    echo "ENV.txt";
    echo "PROGRESS.txt";
    find cnf logs proof verify_logs -type f -maxdepth 1 2>/dev/null | sed 's#^./##';
  } | awk 'NF' | while read -r f; do
    if [[ -f "$f" ]]; then sha256sum "$f"; fi
  done > sha256_manifest_retained.txt
)

# Create a compressed chunk archive (easy to download / upload elsewhere)
# This does NOT delete anything automatically.
cd "${OUTROOT}"
ARCHIVE_NAME="${RUNNAME}.tar.gz"
rm -f "${ARCHIVE_NAME}" || true
# tar the run directory
 tar -czf "${ARCHIVE_NAME}" "${RUNNAME}"

echo "STOP_REASON=${stop_reason}" >> "${ENVFILE}"
echo "DONE. OUTDIR=${OUTDIR}"
echo "ARCHIVE=${OUTROOT}/${ARCHIVE_NAME}"
if [[ -f "${STATE}" ]]; then echo "STATE=$(cat "${STATE}")"; fi
