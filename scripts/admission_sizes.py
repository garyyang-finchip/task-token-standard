#!/usr/bin/env python3
# SPDX-License-Identifier: CC0-1.0
"""Production-only, same-settings size comparison. Author: Ted (@haot3x).

Run with --solc pointing to native solc 0.8.24. Only contracts/ enters the compiler;
test policies and test contracts cannot contribute to the measured runtime.
Ablations are diagnostic compiler inputs only; no source file is changed.
"""
import argparse
import copy
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
BASE = "a2c2ea040f4729bb0499a709cf937d1ffa58345f"
TARGET = "contracts/TaskToken.sol"
LIMIT = 24_576


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True)


def sources_at(ref):
    paths = git("ls-tree", "-r", "--name-only", ref, "contracts/").splitlines()
    return {p: {"content": git("show", f"{ref}:{p}")} for p in paths if p.endswith(".sol")}


def remove_between(sources, start, end):
    result = copy.deepcopy(sources)
    source = result[TARGET]["content"]
    assert source.count(start) == 1 and source.count(end) == 1
    lo, hi = source.index(start), source.index(end)
    assert lo < hi
    result[TARGET]["content"] = source[:lo] + source[hi:]
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--solc", required=True)
    args = parser.parse_args()
    version = subprocess.check_output([args.solc, "--version"], text=True).strip()
    if "0.8.24+" not in version:
        raise SystemExit("Use the pinned Solidity 0.8.24 compiler")
    head = git("rev-parse", "HEAD").strip()
    # Read the working production tree too, so a future local change is measured.
    current = {p.relative_to(ROOT).as_posix(): {"content": p.read_text()}
               for p in (ROOT / "contracts").rglob("*.sol")}
    base = sources_at(BASE)
    single_mint = remove_between(current, "    function mintTask(\n        address to,\n",
                                "    /// @notice v2 prototype:")
    variants = [("v1 baseline, legacy pipeline", base, False),
                ("v1 baseline, via-IR", base, True),
                ("v2 prototype, via-IR", current, True),
                ("v2 without convenience mint overload, via-IR", single_mint, True)]
    rows = []
    for label, sources, via_ir in variants:
        settings = {"optimizer": {"enabled": True, "runs": 1}, "viaIR": via_ir,
                    "evmVersion": "cancun", "remappings": ["forge-std/=lib/forge-std/src/"],
                    "metadata": {"bytecodeHash": "ipfs", "appendCBOR": True},
                    "outputSelection": {TARGET: {"TaskToken": ["evm.deployedBytecode.object", "metadata"]}}}
        payload = {"language": "Solidity", "sources": sources, "settings": settings}
        process = subprocess.run([args.solc, "--standard-json"], input=json.dumps(payload),
                                 capture_output=True, text=True, check=True)
        output = json.loads(process.stdout)
        errors = [e for e in output.get("errors", []) if e["severity"] == "error"]
        if errors:
            raise SystemExit(json.dumps(errors, indent=2))
        artifact = output["contracts"][TARGET]["TaskToken"]
        metadata = json.loads(artifact["metadata"])
        if any(not p.startswith("contracts/") for p in metadata["sources"]):
            raise SystemExit("Unexpected non-production source in TaskToken metadata")
        size = len(artifact["evm"]["deployedBytecode"]["object"]) // 2
        rows.append({"variant": label, "runtimeBytes": size, "eip170Headroom": LIMIT - size,
                     "productionSourceCount": len(metadata["sources"])})
    print(json.dumps({"compiler": version, "baseCommit": BASE, "workingTreeHead": head,
                      "optimizerRuns": 1, "evmVersion": "cancun", "testSourcesCompiled": 0,
                      "results": rows}, indent=2))


if __name__ == "__main__":
    main()
