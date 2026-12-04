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
    def measure(gas_suite, integration_suite, policy, scenarios, cases, no_call_cases=()):
        bench = run("test", "--match-contract", f"^{gas_suite}$", "-vv")
        traces = run("test", "--match-contract", f"^{integration_suite}$", "-vvvv")
        isolated = dict(re.findall(r"^  (.+(?:policy gas|headroom)): (\d+)$", bench, re.M))
        actual, test = {}, None
        for line in traces.splitlines():
            match = re.match(r"\[PASS\] (test_\w+)\(", line)
            if match:
                test = match.group(1)
                actual[test] = []
            call = re.search(r"\[(\d+)\] " + re.escape(policy) + r"::admit\(", line)
            if call:
                if test is None:
                    raise SystemExit("Policy call outside a recognized test trace")
                actual[test].append(int(call.group(1)))
        if (len(isolated) != scenarios * 3 or len(actual) != cases
                or {k for k, v in actual.items() if not v} != set(no_call_cases)):
            raise SystemExit("Unexpected Forge output; refusing an incomplete measurement")
        return {"isolatedPolicyFrame": {k: int(v) for k, v in isolated.items()},
                "integrationCasesPolicyFrameGas": actual,
                "largestFrameInIntegrationCases": max(g for v in actual.values() for g in v)}

    fixed = measure("AdmissionGasTest", "VersionLockedSettlementTest", "VersionLockedAwardFixture", 4, 6)
    sealed = measure("SealedBidAdmissionGasTest", "SealedBidAdmissionTest", "SealedBidAdmission", 6, 9,
                     ("test_onlyPublisherCanOpenOnce",))
    print(json.dumps({"forge": run("--version").strip(),
                      "config": {k: config[k] for k in ("solc", "evm_version", "optimizer_runs", "via_ir")},
                      "policy": "VersionLockedAwardFixture (fixed award, real TaskToken read)",
                      "isolatedPolicyFrame": fixed["isolatedPolicyFrame"],
                      "sixExistingCasesPolicyFrameGas": fixed["integrationCasesPolicyFrameGas"],
                      "largestFrameInExistingCases": fixed["largestFrameInIntegrationCases"],
                      "sealedBid": {"policy": "SealedBidAdmission (real ERC-8469 posted-price award)",
                                    "upstreamRevision": "0d615b2e310cdd85d453c8935c1e3bf7a0a41079",
                                    **sealed}}, indent=2))


if __name__ == "__main__":
    main()
