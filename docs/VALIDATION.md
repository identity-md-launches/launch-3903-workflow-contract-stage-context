# Local validation record

These are implementation checks, not independent review or launch-service attestation.

| Check | Result |
| --- | --- |
| `forge build --sizes` | Passed with Solidity 0.8.26, optimizer 200 runs, IR compilation, Cancun, metadata hash disabled |
| Seeded `forge test --summary` | 66 passing test results, zero failed or skipped; includes 64 ordinary/fuzz tests and the two properties of the stateful invariant campaign |
| Polygon differential campaign | The three fuzzed validator-versus-reference comparisons also passed 20,000 runs each with the seed below |
| Stateful campaign | Both accounting and ownership/escrow properties passed: 128 runs, 8192 randomized calls, zero unexpected reverts |
| `forge fmt --check` | Passed |
| `python3 scripts/export_abi.py --check` | All five committed ABI exports match the current build |
| `python3 scripts/check_metadata.py` | 13 actual tokenURI outputs parsed as JSON/SVG, covering all six theme blend modes |
| `node --test test/codec.test.mjs` | Four codec tests passed |
| Dependency inventory | All 43 vendored Solidity source hashes match `dependency-files.json` |
| Bytecode linkage | No unresolved library references in any of the five deployable contracts |

Fuzz seed: `0xe58e6b5e206c18c23633836bf5ccc902e016d5fcc2c62826f470313cba86a65d`.

| Contract | Runtime bytes | Initcode bytes |
| --- | ---: | ---: |
| LaunchToken | 1503 | 2459 |
| PlaneLevelCascade | 8833 | 9774 |
| PlaneThemeNFT | 13342 | 14283 |
| PlaneArtNFT | 20865 | 22023 |
| PlaneSpotlight | 2196 | 2712 |

The maximum-payload tests include a 128-vertex ring, 128 poses, heavily overlapping edge bounds, and a fully populated Theme. Each tested mint and metadata render stays below the conservative 15-million-gas test budget. The dense-edge mint is approximately 3.9 million gas and the combined maximum metadata render approximately 10.4 million; these are simulation measurements, not fixed transaction estimates.

Mints are transactions and must fit under Ethereum's 16,777,216 per-transaction gas cap (EIP-7825). `test/Polygon.t.sol` mints the costliest accepted 128-vertex outlines found for the pairwise edge check and holds each under half that cap:

| 128-vertex outline | Level mint gas | Art mint gas (128 poses, Level, Theme and broker) |
| --- | ---: | ---: |
| Tangent fan: every edge straddles every other edge's line | 4,872,523 | 5,907,241 |
| One side cut into 126 collinear edges | 6,142,824 | 7,064,851 |

The first accepted validator needed about 17.0 million gas for the fan, which could not be mined; the same file keeps that pairwise test as a reference and requires the current validator to accept and reject exactly the same rings. Clients must estimate their actual input and account for calldata and their wallet's execution overhead.

The independent source/manifest review, launch manifest generation, production deployment, explorer verification and frontend implementation remain the responsibilities of the subsequent assignments/services. Slither and Mythril were not run in this assignment.
