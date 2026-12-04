# Admission gas and deployed size

Author: Ted (@haot3x). November 15, 2026. Follow-up to
https://ethereum-magicians.org/t/29597/40.

> Update, December 2026: the adopted kernel keeps a single `mintTask`, as the
> diagnostic row below anticipated. `scripts/admission_sizes.py` now compares v1 and
> v2 under both pipelines; v2 is 20,212 bytes via-IR and 24,556 bytes without it.

The kernel and fixed-award policy are unchanged from `e0138f2`; this adds a
measurement harness and production-only compiler comparisons. Toolchain:
Foundry 1.7.1, Solidity 0.8.24, Cancun, optimizer runs 1, via-IR unless stated.

## Policy gas

The largest `VersionLockedAwardFixture.admit` frame in the **six existing
version-lock tests is 14,028 gas**, including its nested `TaskToken.taskOf` read.
Wrong-winner rejection takes 2,765; stale-version rejection takes 4,983 when cold
and 983 after its slots are warm. Old admitted work settles without calling
admission again. These are policy-frame costs, not transaction or test totals.

The separate harness invokes that same policy using STATICCALL, the actual task
address as caller, and the full 100,000 budget. It checks the measured frame limit
and remaining gas, clears account/storage warmth with `vm.cool`, then repeats the
call without clearing it:

| Path | Cold policy gas | Warm policy gas | Cold budget headroom |
| --- | ---: | ---: | ---: |
| V1 winner admitted | 18,028 | 4,028 | 81,972 |
| Wrong winner refused | 2,765 | 765 | 97,235 |
| V1 award refused after V2 | 4,983 | 983 | 95,017 |
| Original root restored at V3, old award refused | 4,983 | 983 | 95,017 |

The isolated cold call is deliberately conservative: the real kernel reads some
task slots before entering the policy, explaining its lower observed maximum.
Caller-side CALL overhead, calldata preparation and kernel reservation costs are
outside the callee's 100,000 budget. The limit is a ceiling, not a guarantee that
an underfunded transaction can forward the full amount through EIP-150.

This supports the cap for the **fixed-award fixture only**. It does not measure
award selection or a sealed-bid/ACDF policy. Those integrations need their own
cold-state measurements before treating 100,000 as sufficient for them.

November 22 follow-up: [the real sealed-bid integration](v2-sealed-bid-admission.md)
now measures a posted-price, single-award policy at 32,879 gas cold / 8,879 warm.
ACDF and other award profiles remain unmeasured; the fixed-award figures above
are preserved as their own baseline.

## Runtime size

The comparison compiles only `contracts/`. No test or test-support source enters
the compiler, and the emitted TaskToken metadata is checked for production-only
dependencies. All sizes include compiler metadata.

| Production input | Runtime bytes | EIP-170 headroom |
| --- | ---: | ---: |
| V1 at a2c2ea0, legacy pipeline | 23,766 | 810 |
| V1 at a2c2ea0, via-IR | 19,550 | 5,026 |
| Current V2 prototype, via-IR | 22,919 | 1,657 |
| Diagnostic V2 without the old convenience mint overload, via-IR | 20,225 | 4,351 |

The comparable increase is **3,369 bytes**. Removing only the original
seven-argument convenience overload from an in-memory compiler input saves
**2,694 bytes**; the resulting prototype is **675 bytes** above the via-IR V1
baseline. The large increase is therefore associated with the two mint entry
points and compiler code generation, not with the test contracts. Compiler
optimizations interact: these are measured whole-contract differences, not an
additive byte cost assigned to each source function.

The ablation is diagnostic only. It is never written to the working contracts,
and the public PR retains both mint overloads pending review of the V2 API choice.
The 23,766-byte non-IR V1 figure is included to prevent comparing different
compiler pipelines as if they represented feature growth.

## Reproduce

```sh
python3 scripts/admission_gas.py --forge forge
python3 scripts/admission_sizes.py --solc /path/to/solc-0.8.24
forge test -vv
```

The size script needs the git object for baseline `a2c2ea0`; it fails rather than
substituting another revision. Use a full checkout, or fetch that commit first.
`lib/forge-std` remains pinned as described in [the prototype notes](v2-admission-prototype.md).

Recorded outputs: [gas](../evidence/v2-admission-gas.json),
[sizes](../evidence/v2-admission-size-breakdown.json), and
[full suite](../evidence/v2-admission-measurement-check.txt).
The full suite now contains 110 tests, including the four new gas cases.
