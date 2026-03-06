# Colab recipes (single-block)

## A) Per-word sweep (chunked)
Use your repo's `run_kissat_sweep.sh`. Example chunk (p=20, words 0..1023):
```bash
%%bash
set -euo pipefail
# build kissat first, then:
cd /content/sweep
KISSAT_BIN=/content/kissat/build/kissat \
OUTDIR=p20_w0_1023 P_START=20 P_END=20 WORD_START=0 WORD_END=1023 \
DIAG_PHASE=0 RIGHT_EDGE_FLAG="--right_edge" TIMEOUT_SECS=30 KISSAT_OPTS="--quiet" \
./run_kissat_sweep.sh
```

## B) Existential-by-p (one CNF per p)
```bash
%%bash
set -euo pipefail
cd /content/sweep
KISSAT_BIN=/content/kissat/build/kissat \
OUTDIR=existential_run P_START=13 P_END=30 DIAG_PHASE=0 RIGHT_EDGE_FLAG="--right_edge" \
TIMEOUT_SECS=120 KISSAT_OPTS="--quiet" \
./run_existential_by_p.sh
```

## C) Proof generation + verification (DRAT + drat-trim)
Kissat writes a proof trace when a second positional `<proof>` file is provided:
```bash
kissat cnf/exists_p20.cnf proof/exists_p20.drat
drat-trim cnf/exists_p20.cnf proof/exists_p20.drat
```

## Storage-safe singleton sweep (recommended)

Use `run_seed_periodicity_chunked.sh` to avoid filling Drive.

```bash
cd /content/R30P1_SINGLETON_MODE
chmod +x run_seed_periodicity_chunked.sh

export OUTROOT=/content/drive/MyDrive/rule30_singleton_runs
export RUNNAME=singleton_chunk_$(date +%Y%m%d_%H%M%S)

export P_START=13 P_END=30
export T0_START=0 T0_END=2000
export REPEATS_R=3
export TIMEOUT_SECS=60

export MAX_INSTANCES=1500
export MIN_FREE_GB=1.0

export KEEP_SAT_ARTIFACTS=0
export COMPRESS_UNSAT=1

export KISSAT_BIN=/content/kissat/build/kissat
export DRATTRIM_BIN=/content/drat-trim/drat-trim

./run_seed_periodicity_chunked.sh
```

Watch progress:

```bash
tail -f $OUTROOT/$RUNNAME/PROGRESS.txt
```
