#!/usr/bin/env python3
# SPDX-License-Identifier: CC0-1.0
"""Record policy-frame gas, not whole-test gas. Author: Ted (@haot3x)."""
import argparse
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--forge", default="forge")
    args = parser.parse_args()

    def run(*argv):
        return subprocess.check_output([args.forge, *argv], cwd=ROOT, text=True)

    config = json.loads(run("config", "--json"))
    bench = run("test", "--match-contract", "AdmissionGasTest", "-vv")
    traces = run("test", "--match-contract", "VersionLockedSettlementTest", "-vvvv")
    isolated = dict(re.findall(r"^  (.+(?:policy gas|headroom)): (\d+)$", bench, re.M))
    actual, test = {}, None
    for line in traces.splitlines():
        match = re.match(r"\[PASS\] (test_\w+)\(", line)
        if match:
            test = match.group(1)
            actual[test] = []
        call = re.search(r"\[(\d+)\] VersionLockedAwardFixture::admit\(", line)
        if call:
            if test is None:
                raise SystemExit("Policy call outside a recognized test trace")
            actual[test].append(int(call.group(1)))
    if len(isolated) != 12 or len(actual) != 6 or any(not v for v in actual.values()):
        raise SystemExit("Unexpected Forge output; refusing an incomplete measurement")
    print(json.dumps({"forge": run("--version").strip(),
                      "config": {k: config[k] for k in ("solc", "evm_version", "optimizer_runs", "via_ir")},
                      "policy": "VersionLockedAwardFixture (fixed award, real TaskToken read)",
                      "isolatedPolicyFrame": {k: int(v) for k, v in isolated.items()},
                      "sixExistingCasesPolicyFrameGas": actual,
                      "largestFrameInExistingCases": max(g for v in actual.values() for g in v)}, indent=2))


if __name__ == "__main__":
    main()
