#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Honest (realizable) Rule-30 singleton-seed periodicity sweep
# ============================================================
# Encodes the *actual* Rule-30 evolution from singleton seed:
#   X(0,0)=1, X(0,i)=0 for i!=0, and Rule-30 update everywhere.
# No free boundary inputs, no time-wrapping.
#
# For each (p, T0) we add constraints that the center column repeats
# with period p for R consecutive periods starting at T0:
#   X(T0+t,0) == X(T0+t+p,0) for t=0..(R-1)*p-1
#
# SAT  => the true evolution exhibits such a repetition block.
# UNSAT=> it does not.
#
# Proof-grade artifacts per instance:
#   cnf/, proof/, logs/, verify_logs/, CSV, sha256 manifest
# ============================================================

GEN_PY="${GEN_PY:-./gen_cone_block_dimacs.py}"
SEED_MODE="${SEED_MODE:-seed_singleton_cone}"  # or seed_singleton
OUTDIR="${OUTDIR:-seed_periodicity_outputs}"
P_START="${P_START:-1}"
P_END="${P_END:-50}"
T0_START="${T0_START:-0}"
T0_END="${T0_END:-2000}"
REPEATS_R="${REPEATS_R:-3}"
MARGIN="${MARGIN:-2}"          # extra time beyond T0 + R*p

KISSAT_BIN="${KISSAT_BIN:-kissat}"
KISSAT_OPTS="${KISSAT_OPTS:---quiet}"
DRATTRIM_BIN="${DRATTRIM_BIN:-drat-trim}"
TIMEOUT_SECS="${TIMEOUT_SECS:-}"   # optional GNU timeout

mkdir -p "${OUTDIR}/cnf" "${OUTDIR}/logs" "${OUTDIR}/proof" "${OUTDIR}/verify_logs"

CSV="${OUTDIR}/results_seed_periodicity.csv"
if [[ ! -f "${CSV}" ]]; then
  echo "p,T0,R,Tmax,cnf,cnf_hash,solver,solver_opts,status,timeout_secs,solver_seconds,log,proof,verify_log" > "${CSV}"
fi

now_ts() { python3 - <<'PY'
import time; print(time.time())
PY
}

for ((p=P_START; p<=P_END; p++)); do
  for ((T0=T0_START; T0<=T0_END; T0++)); do
    Tmax=$((T0 + REPEATS_R*p + MARGIN))

    base="seed_p${p}_T0${T0}_R${REPEATS_R}_Tmax${Tmax}"
    cnf="${OUTDIR}/cnf/${base}.cnf"
    log="${OUTDIR}/logs/${base}.log"
    proof="${OUTDIR}/proof/${base}.drat"
    vlog="${OUTDIR}/verify_logs/${base}.verify.log"

    python3 "${GEN_PY}" --p "${p}" --${SEED_MODE} --Tmax "${Tmax}" --T0 "${T0}" --repeats_R "${REPEATS_R}" --out "${cnf}"
    cnf_hash="$(sha256sum "${cnf}" | awk '{print $1}')"

    t0="$(now_ts)"

    status="UNKNOWN"
    if [[ -n "${TIMEOUT_SECS}" ]] && command -v timeout >/dev/null 2>&1; then
      set +e
      timeout "${TIMEOUT_SECS}" "${KISSAT_BIN}" ${KISSAT_OPTS} -f "${cnf}" "${proof}" >"${log}" 2>&1
      rc=$?
      set -e
      if [[ $rc -eq 124 ]]; then
        status="TIMEOUT"
      elif [[ $rc -eq 10 ]]; then
        status="SAT"
      elif [[ $rc -eq 20 ]]; then
        status="UNSAT"
      else
        status="ERROR_RC_${rc}"
      fi
    else
      set +e
      "${KISSAT_BIN}" ${KISSAT_OPTS} -f "${cnf}" "${proof}" >"${log}" 2>&1
      rc=$?
      set -e
      if [[ $rc -eq 10 ]]; then
        status="SAT"
      elif [[ $rc -eq 20 ]]; then
        status="UNSAT"
      else
        if grep -qi "s[[:space:]]\+SATISFIABLE" "${log}"; then
          status="SAT"
        elif grep -qi "s[[:space:]]\+UNSATISFIABLE" "${log}"; then
          status="UNSAT"
        else
          status="ERROR_RC_${rc}"
        fi
      fi
    fi

    t1="$(now_ts)"
    solver_seconds="$(python3 - <<PY
t0=float('${t0}'); t1=float('${t1}')
print(f"{(t1-t0):.6f}")
PY
)"

    if [[ "${status}" == "UNSAT" ]]; then
      set +e
      "${DRATTRIM_BIN}" "${cnf}" "${proof}" >"${vlog}" 2>&1
      vrc=$?
      set -e
      if [[ $vrc -ne 0 ]]; then
        status="UNSAT_PROOF_VERIFY_FAIL"
      fi
    else
      echo "SKIP verify (status=${status})" > "${vlog}"
    fi

    echo "${p},${T0},${REPEATS_R},${Tmax},${cnf},${cnf_hash},kissat,${KISSAT_OPTS},${status},${TIMEOUT_SECS},${solver_seconds},${log},${proof},${vlog}" >> "${CSV}"
    echo "p=${p} T0=${T0} status=${status} sec=${solver_seconds}"
  done
done

(
  cd "${OUTDIR}"
  sha256sum \
    results_seed_periodicity.csv \
    cnf/*.cnf logs/*.log proof/*.drat verify_logs/*.verify.log \
    > sha256_manifest_full_with_proofs.txt
)

echo "Done. Results: ${CSV}"
