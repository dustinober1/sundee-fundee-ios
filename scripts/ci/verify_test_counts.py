#!/usr/bin/env python3
"""Fail closed on missing/truncated test logs and below-floor test counts."""

import argparse
import re
from pathlib import Path
import sys


def counts(text):
    # Only accept XCTest's aggregate footer, never a large individual suite.
    xctest = re.findall(
        r"Test Suite '(?:All tests|Selected tests)' (?:passed|failed)[^\n]*\n"
        r"\s*Executed (\d+) tests?,([^\n]*)", text)
    swift = re.findall(r"Test run with (\d+) tests? (?:in \d+ suites? )?passed", text)
    executed = 0
    for total, detail in xctest:
        skipped = re.search(r"with (\d+) tests? skipped", detail)
        # A scheme can finish its large unit bundle before a small UI bundle.
        # Keep the largest completed aggregate, without summing potentially
        # duplicated runner footers or counting individual suites.
        executed = max(executed, int(total) - (int(skipped.group(1)) if skipped else 0))
    return executed, int(swift[-1]) if swift else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("--min-xctest", type=int, required=True)
    parser.add_argument("--min-swift-testing", type=int, default=0)
    args = parser.parse_args()
    if args.min_xctest < 1 or args.min_swift_testing < 0:
        parser.error("XCTest floor must be positive; Swift Testing floor must be nonnegative.")
    try:
        xctest, swift = counts(args.log.read_text())
    except OSError as error:
        print(f"::error::No readable test log: {error}", file=sys.stderr)
        return 1
    print(f"XCTest non-skipped aggregate: {xctest} (floor {args.min_xctest})")
    print(f"Swift Testing reported count: {swift} (floor {args.min_swift_testing})")
    if xctest < args.min_xctest or swift < args.min_swift_testing:
        print("::error::Missing aggregate test footer or below-floor test execution. "
              "Inspect build/test logs and project parity; a build success is not a test pass.",
              file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
