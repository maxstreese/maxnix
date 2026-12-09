#!/usr/bin/env python3
"""Sum order totals per customer from a CSV export."""
import argparse
import csv
import sys


def load_rows(path):
    with open(path, newline="") as f:
        return list(csv.DictReader(f))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", help="orders export, columns: date,customer,amount")
    parser.add_argument("--until", help="only count orders up to this date (YYYY-MM-DD)")
    args = parser.parse_args(argv)

    totals = {}
    for row in load_rows(args.csv):
        if args.until and row["date"] > args.until:
            continue
        totals[row["customer"]] = totals.get(row["customer"], 0) + float(row["amount"])

    for customer in sorted(totals):
        print(f"{customer}\t{totals[customer]:.2f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
