#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Rule 30 cone-block band SAT (existential word) — per-p run
# ============================================================
# Generates ONE CNF per p that encodes:
#   ∃ word W[0..p-1] such that the band constraints are satisfiable.
#
# This is stronger than sweeping each fixed word w, because UNSAT at p
# means "no word works at this p" (relative to the encoding).
#
# Resumable: skips p already present in results_existential.csv.
#
# Requirements:
#   python3, sha256sum, kissat
# Optional:
#   timeout (GNU coreutils) if TIMEOUT_SECS is set
# ============================================================

GEN_PY="${GEN_PY:-./gen_cone_block_dimacs.py}"
OUTDIR="${OUTDIR:-sat_existential_outputs}"
P_START="${P_START:-13}"
P_END="${P_END:-20}"
DIAG_PHASE="${DIAG_PHASE:-0}"
RIGHT_EDGE_FLAG="${RIGHT_EDGE_FLAG:---right_edge}"   # set empty to disable
EMIT_W_MAP="${EMIT_W_MAP:-0}"                        # 1 to include W[k] mapping comments in CNF
KISSAT_BIN="${KISSAT_BIN:-kissat}"
KISSAT_OPTS="${KISSAT_OPTS:-}"
TIMEOUT_SECS="${TIMEOUT_SECS:-}"                     # e.g. 30

mkdir -p "${OUTDIR}/cnf" "${OUTDIR}/logs"

CSV="${OUTDIR}/results_existential.csv"
if [[ ! -f "${CSV}" ]]; then
  echo "p,diag_phase,right_edge,cnf,cnf_hash,solver,solver_opts,status,timeout_secs,solver_seconds,log" > "${CSV}"
fi

# Build set of completed p values
declare -A DONEP
# shellcheck disable=SC2013
for p in $(tail -n +2 "${CSV}" | cut -d, -f1 | sort -u); do
  [[ -n "${p}" ]] && DONEP["${p}"]=1
done

right_edge_bool="false"
gen_right_edge_args=()
if [[ -n "${RIGHT_EDGE_FLAG}" ]]; then
  right_edge_bool="true"
  gen_right_edge_args+=( "--right_edge" )
fi

emit_w_args=()
if [[ "${EMIT_W_MAP}" == "1" ]]; then
  emit_w_args+=( "--emit_w_map" )
fi

for ((p=P_START; p<=P_END; p++)); do
  if [[ -n "${DONEP[${p}]:-}" ]]; then
    echo "SKIP p=${p} (already in ${CSV})"
    continue
  fi

  cnf="${OUTDIR}/cnf/exists_p${p}.cnf"
  log="${OUTDIR}/logs/exists_p${p}.log"

  # Generate CNF (existential word)
  python3 "${GEN_PY}" --p "${p}" --existential_word "${emit_w_args[@]}" --diag_phase "${DIAG_PHASE}" "${gen_right_edge_args[@]}" --out "${cnf}"

  cnf_hash="$(sha256sum "${cnf}" | awk '{print $1}')"

  t0="$(python3 - <<'PY'
import time; print(time.time())
PY
)"

  status="UNKNOWN"
  elapsed=""

  if [[ -n "${TIMEOUT_SECS}" ]] && command -v timeout >/dev/null 2>&1; then
    set +e
    timeout "${TIMEOUT_SECS}" "${KISSAT_BIN}" ${KISSAT_OPTS} "${cnf}" > "${log}" 2>&1
    rc=$?
    set -e

    if [[ $rc -eq 124 ]]; then
      status="TIMEOUT"
      elapsed="${TIMEOUT_SECS}"
    elif [[ $rc -eq 10 ]]; then
      status="SAT"
    elif [[ $rc -eq 20 ]]; then
      status="UNSAT"
    else
      status="ERROR_RC_${rc}"
    fi
  else
    set +e
    "${KISSAT_BIN}" ${KISSAT_OPTS} "${cnf}" > "${log}" 2>&1
    rc=$?
    set -e
    if [[ $rc -eq 10 ]]; then
      status="SAT"
    elif [[ $rc -eq 20 ]]; then
      status="UNSAT"
    else
      # fallback parse (some wrappers may alter rc)
      if grep -qi "s[[:space:]]\+SATISFIABLE" "${log}"; then
        status="SAT"
      elif grep -qi "s[[:space:]]\+UNSATISFIABLE" "${log}"; then
        status="UNSAT"
      else
        status="ERROR_RC_${rc}"
      fi
    fi
  fi

  t1="$(python3 - <<'PY'
import time; print(time.time())
PY
)"
  # solver_seconds measured wall-clock around the solver call
  solver_seconds="$(python3 - <<PY
t0=float("${t0}"); t1=float("${t1}")
print(f"{(t1-t0):.6f}")
PY
)"

  echo "${p},${DIAG_PHASE},${right_edge_bool},${cnf},${cnf_hash},kissat,${KISSAT_OPTS},${status},${TIMEOUT_SECS},${solver_seconds},${log}" >> "${CSV}"
  DONEP["${p}"]=1

  echo "p=${p} status=${status} sec=${solver_seconds}"
done

echo "Done. Results: ${CSV}"
