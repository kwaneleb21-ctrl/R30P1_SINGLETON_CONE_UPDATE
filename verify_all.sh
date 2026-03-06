#!/usr/bin/env bash
set -euo pipefail

# verify_all.sh
# Verify a run directory produced by the Rule-30 SAT sweep tooling.
# - Checks SHA256 manifest (prefers *_with_proofs).
# - If CNF+proof folders exist, verifies UNSAT proofs with drat-trim.
#
# Usage:
#   ./verify_all.sh /path/to/run_dir

RUN_DIR="${1:-}"
if [[ -z "${RUN_DIR}" ]]; then
  echo "usage: $0 <run_dir>" >&2
  exit 2
fi
if [[ ! -d "${RUN_DIR}" ]]; then
  echo "ERROR: run_dir not found: ${RUN_DIR}" >&2
  exit 2
fi

cd "${RUN_DIR}"

MAN=""
if [[ -f sha256_manifest_full_with_proofs.txt ]]; then
  MAN="sha256_manifest_full_with_proofs.txt"
elif [[ -f sha256_manifest_full.txt ]]; then
  MAN="sha256_manifest_full.txt"
elif [[ -f sha256_manifest.txt ]]; then
  MAN="sha256_manifest.txt"
fi

if [[ -n "${MAN}" ]]; then
  echo "[1/3] Checking hashes via ${MAN} ..."
  sha256sum -c "${MAN}"
else
  echo "[1/3] No sha256 manifest found (skipping hash check)." >&2
fi

# Find/prepare drat-trim if we need to verify proofs
need_proof_verify=0
if [[ -d cnf && -d proof ]]; then
  if ls cnf/exists_p*.cnf >/dev/null 2>&1 && ls proof/exists_p*.drat >/dev/null 2>&1; then
    need_proof_verify=1
  fi
fi

if [[ "${need_proof_verify}" -eq 0 ]]; then
  echo "[2/3] No (cnf/exists_p*.cnf + proof/exists_p*.drat) pair found; skipping proof verification."
  echo "[3/3] DONE ✅"
  exit 0
fi

# Locate drat-trim
DT=""
if command -v drat-trim >/dev/null 2>&1; then
  DT="drat-trim"
elif [[ -x /content/drat-trim/drat-trim ]]; then
  DT="/content/drat-trim/drat-trim"
elif [[ -x ./drat-trim ]]; then
  DT="./drat-trim"
fi

if [[ -z "${DT}" ]]; then
  echo "[2/3] drat-trim not found; building locally..."
  tmp="$(mktemp -d)"
  trap 'rm -rf "${tmp}"' EXIT
  git clone https://github.com/marijnheule/drat-trim.git "${tmp}/drat-trim" >/dev/null
  make -C "${tmp}/drat-trim" -j"$(nproc)" >/dev/null
  DT="${tmp}/drat-trim/drat-trim"
fi

echo "[2/3] Verifying proofs with: ${DT}"

for cnf in cnf/exists_p*.cnf; do
  base="$(basename "${cnf}" .cnf)"
  proof="proof/${base}.drat"
  if [[ ! -f "${proof}" ]]; then
    echo "ERROR: missing proof for ${base}: ${proof}" >&2
    exit 3
  fi
  "${DT}" "${cnf}" "${proof}" >/dev/null
  echo "VERIFIED ${base}"
done

echo "[3/3] DONE ✅"
