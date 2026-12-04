# Sealed-bid admission measurement

Author: Ted (@haot3x). November 22, 2026. Follow-up to
https://ethereum-magicians.org/t/29597/43.

This experiment connects the v2 admission slot to the real ERC-8469 reference
`SealedBidTender`, pinned at `0d615b2e310cdd85d453c8935c1e3bf7a0a41079`.
Nine integration cases run commit, reveal, finalize, TaskToken submission and
HashlockVerifier settlement. Six additional cases measure the admission frame.
The kernel and its deployment inputs are unchanged.

## Integration choice

TaskToken fixes the reward at mint, so the adapter uses **allocation-only with
`PostedPriceAward`**, as required by the ERC-8469 integration profile. Two bidders
commit at the posted price and reveal in reverse order; the first committer wins
one completion. The task reward stays in its real vault. Bidder bonds are zero
for this experiment; no bond or refund gas claim is made.

The publisher opens the tender through the adapter. Opening pins the chain,
TaskToken address, token ID, task root and binding version. On admission, the
adapter checks the live awarded phase, single winner and live task binding;
it does not cache a publisher-selected winner. An unopened, unawarded or void
tender cannot reserve a reward. Neither can the losing bidder or a stale award,
including when an old root is restored at a newer version. An admitted v1
delivery still settles after an update, with the original acceptance proof.

The adapter lives under `test/fixtures/`. It supports one tender and one
completion per token, with no reopen or multi-winner flow. It is an integration
experiment, not a new standard interface or an audited policy.

## Policy-frame gas

Foundry 1.7.1, Solidity 0.8.24, Cancun, optimizer runs 1, via-IR.
All three contracts' accounts and storage are cooled before the first sample;
the immediate repeat is warm. Each call uses STATICCALL with the actual
TaskToken address as caller and the full 100,000-gas prototype budget.
`vm.lastCallGas` verifies that the measured frame is the admission policy,
including its nested tender and task reads.

| Path | Cold gas | Warm gas | Cold budget headroom |
| --- | ---: | ---: | ---: |
| Awarded winner | 32,879 | 8,879 | 67,121 |
| Wrong winner | 21,882 | 5,882 | 78,118 |
| Before award | 12,519 | 2,519 | 87,481 |
| Void tender | 12,519 | 2,519 | 87,481 |
| Stale award after v2 update | 7,168 | 1,168 | 92,832 |
| Old root restored at v3 | 7,168 | 1,168 | 92,832 |

These are **admission costs**, excluding bid commitment, revelation, award
selection, caller-side overhead and reward settlement. The nine integration
tests have setup-warmed reads (their largest observed admission frame is 8,879),
so the isolated cold sample is the conservative comparison with the budget.
The measurements support this single-award adapter under this toolchain; they
do not establish a universal cap for ACDF, multi-winner auctions or other
policies. EIP-150 still limits forwarding from an underfunded outer transaction.

## Reproduce

```sh
forge test --match-path test/SealedBidAdmission.t.sol -vv
python3 scripts/admission_gas.py --forge forge
forge test -vv
(cd test/vendor/erc8469 && shasum -a 256 -c SHA256SUMS)
```

The [gas JSON](../evidence/v2-sealed-bid-admission-gas.json) retains the original
fixed-award comparison and adds all six cold/warm paths and the nine integration
traces. The [full suite](../evidence/v2-sealed-bid-full-suite.txt) has 125 cases.
Source pins and the upstream CC0 license are in `test/vendor/erc8469/`.

The [stale-version negative control](../evidence/v2-sealed-bid-negative-version.txt)
removes the two version comparisons only from this test adapter. The restored-root
regression then fails because the old award can reserve a reward again. Restoring
the adapter makes the regression pass. This separates version enforcement from
the root comparison.

This remains part of draft PR #6 for v2. It does not change the v1 filing, ABI,
deployment, fixed reward or choice to retain both mint overloads. ACDF admission
measurements remain open.
