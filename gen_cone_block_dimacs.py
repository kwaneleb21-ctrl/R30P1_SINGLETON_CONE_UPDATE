#!/usr/bin/env python3
"""
Generate DIMACS CNF for cone-block band periodicity test (exact)
===============================================================

Encodes existence of a time-periodic (period m=lcm(p,2)) band solution for Rule 30 on
i in [-m..m] with existential boundary bits at i=-m-1 and i=m+1 each step.

Constraints at each phase t mod m:
- center X(0,t) = w[t mod p]
- diagonal X(-t+3,t) = (t - diag_phase) mod 2  (alternating 01)
- right edge (optional) X(t,t)=1

Rule 30 dynamics:
X(i,t+1) = X(i-1,t) xor (X(i,t) or X(i+1,t))

All variables are boolean; output is DIMACS CNF.
Use any SAT solver (e.g., kissat, cadical) to decide satisfiable.

Usage:
  python3 gen_cone_block_dimacs.py --p 7 --w 0101010 --right_edge --out p7_w0101010.cnf
  python3 gen_cone_block_dimacs.py --p 7 --w 0101010 --right_edge | kissat

Exit codes:
  0: wrote CNF
"""

from __future__ import annotations
import argparse, math, itertools, sys
from typing import List, Tuple, Optional

def rule30_out(l,c,r): 
    return l ^ (c | r)


def build_seed_singleton_period_cnf(*,
    p: int,
    Tmax: int,
    T0: int,
    repeats_R: int,
) -> Tuple[List[List[int]], int, int, int]:
    """Deterministic Rule-30 evolution from singleton seed, with a finite periodicity check.

    Variables: X(t,i) for t=0..Tmax, i in [-Tmax..Tmax].
    Constraints:
      - singleton seed: X(0,0)=1 and X(0,i)=0 for i!=0 in window
      - boundary frozen: X(t,±Tmax)=0 for all t (valid for singleton seed lightcone)
      - Rule-30 update for interior i in (-Tmax, Tmax)
      - center periodicity check: X(T0+t,0) == X(T0+t+p,0) for t=0..(repeats_R-1)*p-1
        (equivalently: p-periodic for repeats_R consecutive periods)

    Returns (cnf, nvars, Tmax, W)
    """
    if repeats_R < 2:
        raise ValueError("repeats_R must be >= 2")
    if p <= 0:
        raise ValueError("p must be positive")
    if Tmax < 0:
        raise ValueError("Tmax must be nonnegative")
    need = T0 + repeats_R * p
    if Tmax < need:
        raise ValueError(f"Tmax too small: need Tmax >= T0 + R*p = {need}, got Tmax={Tmax}")
    if T0 < 0:
        raise ValueError("T0 must be nonnegative")

    W = 2 * Tmax + 1  # i in [-Tmax..Tmax] mapped to j=0..W-1 where i=j-Tmax

    # variable ids: X[t][j] for t=0..Tmax, j=0..W-1
    def xvar(t: int, j: int) -> int:
        return 1 + t * W + j

    nvars = (Tmax + 1) * W

    cnf: List[List[int]] = []
    def add_unit(v: int, val: bool) -> None:
        cnf.append([v if val else -v])

    # Seed: singleton at i=0
    for j in range(W):
        i = j - Tmax
        add_unit(xvar(0, j), i == 0)

    # Freeze spatial boundary i=±Tmax to 0 for all t
    for t in range(Tmax + 1):
        add_unit(xvar(t, 0), False)
        add_unit(xvar(t, W - 1), False)

    # Rule constraints for interior sites only: j=1..W-2
    for t in range(Tmax):
        tn = t + 1
        for j in range(1, W - 1):
            l = xvar(t, j - 1)
            c = xvar(t, j)
            r = xvar(t, j + 1)
            o = xvar(tn, j)
            # forbid inconsistent assignments: (l,c,r) -> o != f
            for lv, cv, rv in itertools.product([0, 1], [0, 1], [0, 1]):
                f = rule30_out(lv, cv, rv)
                ov = 1 - f
                clause = []
                clause.append(l if lv == 0 else -l)
                clause.append(c if cv == 0 else -c)
                clause.append(r if rv == 0 else -r)
                clause.append(o if ov == 0 else -o)
                cnf.append(clause)

    # Center periodicity constraints over repeats_R consecutive periods
    j_center = Tmax  # i=0
    horizon = (repeats_R - 1) * p
    for t in range(horizon):
        a = xvar(T0 + t, j_center)
        b = xvar(T0 + t + p, j_center)
        cnf.append([-a, b])
        cnf.append([a, -b])

    return cnf, nvars, Tmax, W


def build_seed_singleton_cone_period_cnf(*,
    p: int,
    Tmax: int,
    T0: int,
    repeats_R: int,
) -> Tuple[List[List[int]], int, int]:
    """Deterministic Rule-30 evolution from singleton seed using *dependency cone* allocation.

    Variables: X(t,i) only for 0<=t<=Tmax and |i|<=t (lightcone).
    Outside the cone, X is treated as the constant 0 (valid for singleton seed).

    Constraints:
      - seed: X(0,0)=1
      - Rule-30 update for all (t,i) where 0<=t<Tmax and |i|<=t+1, with missing inputs treated as 0
      - center periodicity check: X(T0+t,0) == X(T0+t+p,0) for t=0..(repeats_R-1)*p-1

    CNF encoding:
      - Uses direct 8-clause truth-table encoding for Rule-30 per updated cell, with constant simplification.
      - No auxiliary variables.

    Returns (cnf, nvars, Tmax)
    """
    if repeats_R < 2:
        raise ValueError("repeats_R must be >= 2")
    if p <= 0:
        raise ValueError("p must be positive")
    if Tmax < 0:
        raise ValueError("Tmax must be nonnegative")
    if T0 < 0:
        raise ValueError("T0 must be nonnegative")
    need_last = T0 + repeats_R * p - 1
    if Tmax < need_last:
        raise ValueError(f"Tmax too small: need Tmax >= T0 + R*p - 1 = {need_last}, got Tmax={Tmax}")

    def xvar(t: int, i: int) -> int:
        # base(t)=1+t^2, i+t in [0,2t]
        return 1 + t*t + (i + t)

    nvars = (Tmax + 1) * (Tmax + 1)
    cnf: List[List[int]] = []

    def add_clause_simplified(lits_raw, sat_true: bool) -> None:
        if sat_true:
            return
        lits = [lit for lit in lits_raw if lit is not None]
        if len(lits) == 0:
            cnf.append([])
        else:
            cnf.append(lits)

    def lit_x(t: int, i: int, positive: bool):
        # returns (literal_or_None, clause_satisfied)
        if abs(i) > t:
            if positive:
                return None, False
            else:
                return None, True
        v = xvar(t, i)
        return (v if positive else -v), False

    # Seed: X(0,0)=1
    cnf.append([xvar(0, 0)])

    # Rule-30 updates over the cone
    for t in range(Tmax):
        tn = t + 1
        for i in range(-(t + 1), (t + 1) + 1):
            o = xvar(tn, i)
            for lv in (0,1):
                for cv in (0,1):
                    for rv in (0,1):
                        f = rule30_out(lv, cv, rv)
                        sat_true = False
                        lits = []
                        lit, tr = lit_x(t, i - 1, positive=(lv == 0))
                        sat_true |= tr
                        lits.append(lit)
                        lit, tr = lit_x(t, i, positive=(cv == 0))
                        sat_true |= tr
                        lits.append(lit)
                        lit, tr = lit_x(t, i + 1, positive=(rv == 0))
                        sat_true |= tr
                        lits.append(lit)
                        lits.append(o if f == 1 else -o)
                        add_clause_simplified(lits, sat_true)

    # Center periodicity constraints
    horizon = (repeats_R - 1) * p
    for dt in range(horizon):
        a = xvar(T0 + dt, 0)
        b = xvar(T0 + dt + p, 0)
        cnf.append([-a, b])
        cnf.append([a, -b])

    return cnf, nvars, Tmax

def build_cnf(p:int, w: 'Optional[str]', diag_phase:int, right_edge:bool, existential_word: bool=False):
    m = math.lcm(p,2)
    W = 2*m + 1  # sites i in [-m..m] mapped to j=0..W-1 where i=j-m
    # variable ids:
    # X[t][j] for t=0..m-1, j=0..W-1
    def xvar(t,j): 
        return 1 + t*W + j
    base = 1 + m*W
    def bLvar(t): return base + 2*t
    def bRvar(t): return base + 2*t + 1
    nvars = base + 2*m - 1

    # Optional existential word variables W[0..p-1]
    if existential_word:
        wbase = nvars + 1
        def wvar(k:int):
            return wbase + k
        nvars = nvars + p
    else:
        wbase = None
        def wvar(k:int):
            raise RuntimeError('wvar called but existential_word is False')

    cnf: List[List[int]] = []
    def add_unit(v, val):
        cnf.append([v if val else -v])

    # phase constraints
    for t in range(m):
        # center i=0 -> j=m
        if existential_word:
            # Link center bit to word variable: X(t,0) <-> W[t mod p]
            a = xvar(t, m)
            b = wvar(t % p)
            cnf.append([-a,  b])
            cnf.append([ a, -b])
        else:
            assert w is not None
            add_unit(xvar(t, m), w[t%p]=='1')
        # diagonal i=-t+3 -> j = (-t+3)+m
        i_diag = -t + 3
        if -m <= i_diag <= m:
            j = i_diag + m
            val = ((t - diag_phase) & 1)==1
            add_unit(xvar(t,j), val)
        if right_edge:
            i_edge = t
            if -m <= i_edge <= m:
                add_unit(xvar(t, i_edge + m), True)

    # Rule constraints: for each time t and site j, link to next time tn=(t+1)%m
    for t in range(m):
        tn = (t+1) % m
        for j in range(W):
            l = bLvar(t) if j==0 else xvar(t, j-1)
            c = xvar(t, j)
            r = bRvar(t) if j==W-1 else xvar(t, j+1)
            o = xvar(tn, j)
            # forbid inconsistent assignments: (l,c,r) -> o != f
            for lv,cv,rv in itertools.product([0,1],[0,1],[0,1]):
                f = rule30_out(lv,cv,rv)
                ov = 1 - f
                clause = []
                clause.append(l if lv==0 else -l)
                clause.append(c if cv==0 else -c)
                clause.append(r if rv==0 else -r)
                clause.append(o if ov==0 else -o)
                cnf.append(clause)

    return cnf, nvars, m, W

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("--p", type=int, required=True)

    # --- band/wrapped-time mode (legacy/existential) ---
    ap.add_argument("--w", type=str, default=None)
    ap.add_argument("--existential_word", action="store_true", help="Treat the word bits as existential variables W[0..p-1] instead of a fixed string.")
    ap.add_argument("--emit_w_map", action="store_true", help="Emit comment lines mapping W[k] to DIMACS variable ids (only meaningful with --existential_word).")
    ap.add_argument("--diag_phase", type=int, default=0)
    ap.add_argument("--right_edge", action="store_true")

    # --- honest/realizable mode: deterministic singleton seed ---
    ap.add_argument("--seed_singleton", action="store_true",
                    help="Deterministic singleton seed evolution mode (legacy rectangle allocation; no free boundaries).")
    ap.add_argument("--seed_singleton_cone", action="store_true",
                    help="Deterministic singleton seed evolution mode using dependency-cone allocation (recommended).")
    ap.add_argument("--Tmax", type=int, default=0,
                    help="Max time for seed_singleton mode (t=0..Tmax).")
    ap.add_argument("--T0", type=int, default=0,
                    help="Onset time for the periodicity check in seed_singleton mode.")
    ap.add_argument("--repeats_R", type=int, default=3,
                    help="Number of consecutive periods required in seed_singleton mode (default 3).")
    ap.add_argument("--out", type=str, default=None)
    args=ap.parse_args()
    lines=[]


if args.seed_singleton and args.seed_singleton_cone:
    raise SystemExit("Choose at most one of --seed_singleton or --seed_singleton_cone")

if args.seed_singleton_cone:
    cnf, nvars, Tmax = build_seed_singleton_cone_period_cnf(
        p=args.p,
        Tmax=args.Tmax,
        T0=args.T0,
        repeats_R=args.repeats_R,
    )
    nclauses = len(cnf)
    lines.append(
        f"c mode=seed_singleton_cone p={args.p} Tmax={Tmax} T0={args.T0} repeats_R={args.repeats_R}"
    )
    lines.append("c seed: singleton (X(0,0)=1); outside cone treated as 0")
    lines.append("c update: cone allocation |i|<=t with direct 8-clause Rule-30 encoding per cell")
    lines.append("c periodicity check: X(T0+t,0) == X(T0+t+p,0) for t=0..(R-1)*p-1")
    lines.append(f"p cnf {nvars} {nclauses}")
    for cl in cnf:
        lines.append(" ".join(map(str, cl)) + " 0")
    text_out = "\n".join(lines) + "\n"

elif args.seed_singleton:
    cnf, nvars, Tmax, W = build_seed_singleton_period_cnf(
        p=args.p,
        Tmax=args.Tmax,
        T0=args.T0,
        repeats_R=args.repeats_R,
    )
    nclauses = len(cnf)
    lines.append(
        f"c mode=seed_singleton p={args.p} Tmax={Tmax} W={W} T0={args.T0} repeats_R={args.repeats_R}"
    )
    lines.append("c seed: singleton (X(0,0)=1, others 0); boundaries i=±Tmax frozen to 0")
    lines.append("c periodicity check: X(T0+t,0) == X(T0+t+p,0) for t=0..(R-1)*p-1")
    lines.append(f"p cnf {nvars} {nclauses}")
    for cl in cnf:
        lines.append(" ".join(map(str, cl)) + " 0")
    text_out = "\n".join(lines) + "\n"

else:
    if not args.existential_word:
        if args.w is None or len(args.w) != args.p or any(ch not in "01" for ch in args.w):
            raise SystemExit("w must be binary length p (unless --existential_word)")

    w_fixed = None if args.existential_word else args.w
    cnf, nvars, m, W = build_cnf(
        args.p, w_fixed, args.diag_phase, args.right_edge, existential_word=args.existential_word
    )
    nclauses = len(cnf)

    lines.append(
        f"c mode=wrapped_band p={args.p} m={m} W={W} diag_phase={args.diag_phase} right_edge={args.right_edge} existential_word={args.existential_word}"
    )
    if args.existential_word:
        wbase = (m * W + 2 * m) + 1  # first DIMACS var id for W[0]
        lines.append(f"c W_vars: {wbase}..{wbase + args.p - 1} (W[0..p-1])")
        if args.emit_w_map:
            for k in range(args.p):
                lines.append(f"c W[{k}] = {wbase + k}")
    lines.append(f"p cnf {nvars} {nclauses}")
    for cl in cnf:
        lines.append(" ".join(map(str, cl)) + " 0")
    text_out = "\n".join(lines) + "\n"

    if args.out:
        with open(args.out,"w",encoding="utf-8") as f:
            f.write(text_out)
    else:
        sys.stdout.write(text_out)

if __name__=="__main__":
    main()
