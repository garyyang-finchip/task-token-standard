# ERC-8469 test dependency

Unmodified CC0-1.0 reference sources from
https://github.com/shentonyan/sealed-bid-award-erc/tree/0d615b2e310cdd85d453c8935c1e3bf7a0a41079
(the upstream main revision checked on 2026-11-22).

Only the tender, posted-price mechanism and their dependencies are included.
The integration uses allocation-only awards because TaskToken fixes the reward.
These files are test dependencies, not part of the TaskToken deployment.
`SHA256SUMS` pins every included upstream source and license file.

```sh
cd test/vendor/erc8469
shasum -a 256 -c SHA256SUMS
```
