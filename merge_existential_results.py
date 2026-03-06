#!/usr/bin/env python3
"""Merge multiple proof-grade existential runs into one master CSV.

Searches under a Drive root (or any root) for results_existential.csv and
writes a merged CSV with one row per p, choosing the newest run per p
(by timestamp pattern YYYYMMDD_HHMMSS in the path).

Usage:
  python3 merge_existential_results.py --root /content/drive/MyDrive/rule30_existential_runs \
      --out /content/drive/MyDrive/rule30_existential_runs/MERGED/results_existential_merged.csv
"""
import argparse, csv, glob, os, re
from collections import Counter

TS_RE = re.compile(r"(\d{8})_(\d{6})")

def ts_key(path: str):
    m = TS_RE.findall(path)
    return max(m) if m else ("00000000","000000")

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="Root folder to search under")
    ap.add_argument("--out", required=True, help="Output merged CSV path")
    ap.add_argument("--summary", default=None, help="Optional summary.txt path")
    args = ap.parse_args()

    files = glob.glob(os.path.join(args.root, "**", "results_existential.csv"), recursive=True)
    best = {}  # p -> (ts_key, path, header, row)
    for f in files:
        try:
            with open(f, newline="") as fh:
                r = csv.reader(fh)
                header = next(r)
                h = [x.strip().lower() for x in header]
                if "p" not in h or "status" not in h:
                    continue
                ip = h.index("p")
                for row in r:
                    if not row:
                        continue
                    p = row[ip].strip()
                    if not p.isdigit():
                        continue
                    p_i = int(p)
                    key = (ts_key(f), f)
                    if (p_i not in best) or (key > best[p_i][0]):
                        best[p_i] = (key, f, header, row)
        except Exception:
            continue

    if not best:
        raise SystemExit("No results_existential.csv found under root")

    ps = sorted(best.keys())
    header = best[ps[0]][2]
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w", newline="") as out:
        w = csv.writer(out)
        w.writerow(header)
        for p in ps:
            w.writerow(best[p][3])

    if args.summary:
        h = [x.strip().lower() for x in header]
        ist = h.index("status")
        c = Counter(best[p][3][ist].strip() for p in ps)
        with open(args.summary, "w") as s:
            s.write(f"Merged: {args.out}\n")
            s.write(f"p range: {ps[0]}..{ps[-1]} (count {len(ps)})\n\n")
            s.write("Status counts:\n")
            for k,v in c.most_common():
                s.write(f"  {k}: {v}\n")
            s.write("\nChosen source per p:\n")
            for p in ps:
                s.write(f"  p={p}: {best[p][1]}\n")

if __name__ == "__main__":
    main()
