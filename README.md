# Reyes Felinos Certificates

On-chain certificates of authenticity for **Reyes Felinos**, a Bengal and British Shorthair cat breeder in Puebla, Mexico. Every cat that leaves the cattery gets a printed letter with a unique code and a QR. The record behind that letter lives in this ERC-721 contract on **Arbitrum One**, so nobody can alter it, not even the breeder.

- **Live verifier:** [reyesfelinos.com/certificados](https://reyesfelinos.com/certificados/) (no wallet, no account)
- **Contract:** [`0x9d420B739e1869A9D9aC99703B3Ff442Ab85bEC2`](https://arbiscan.io/address/0x9d420B739e1869A9D9aC99703B3Ff442Ab85bEC2) on Arbitrum One, verified on Arbiscan

## The problem

A paper certificate is easy to fake. A record kept only on the breeder's website depends on that site staying online and nobody editing it. This contract makes every certificate publicly verifiable while storing **no personal data** about the families who adopt.

## How it works

1. An admin issues a certificate. The browser generates a random 20-character code (`RF-XXXX-XXXX-XXXX-XXXX-XXXX`).
2. **The code is never stored or sent.** Only its `keccak256` hash goes on-chain. The code itself exists only on the printed letter.
3. The NFT is minted to a custody wallet with the cat's data (name, breed, sex, birth date, color, registry, sire, dam), the code hash and the photo hash.
4. Anyone with the letter types the code or scans the QR. Their browser hashes it and calls `verify(codeHash)` directly. A match shows the certificate.

## Design decisions

| Decision | Why |
|---|---|
| **Non-upgradeable** | For a certificate of authenticity, trust is the product. Nobody can change the rules after deployment. |
| **Equal admins, no single owner** | Losing one key doesn't lock the system. The contract refuses to remove the last admin. |
| **Custody wallet, transfers locked** | Families don't need a wallet. The NFT is the record, and the printed code is the proof of ownership. |
| **Only hashes on-chain** | The letter code is stored as a hash. The microchip is stored as `keccak256(code, chip)`, so a chip number alone can't be linked to a cat. |
| **Valid → Revoked → Burned** | Revocation carries a public reason. Only a revoked certificate can be burned, and its code hash stays reserved so it can never be reused. |
| **Self-contained metadata** | `tokenURI` is built on-chain as base64 JSON, with no external metadata server. Text fields are length-limited and reject characters that could break the JSON. |

## Testing

| Tool | Coverage |
|---|---|
| Foundry unit tests | 29 tests |
| Foundry invariants | 5 invariants (only admins act, one token per code hash, tokens move only through admins, revoked never becomes valid, admin count stays consistent) |
| Echidna | 6 properties, 50,000 runs |
| Slither | No findings |

Deployed and exercised on Arbitrum Sepolia before going to mainnet. The full deployment cost about 3.2M gas, under USD $0.20.

```bash
git clone --recurse-submodules https://github.com/MoraHernan07/reyes-felinos-certificates.git
cd reyes-felinos-certificates
forge build
forge test
echidna . --contract EchidnaRF --config echidna.yaml
```

## Deployment

The deploy script reads `ADMINS`, `CUSTODIAN` and `IMAGE_BASE` from the environment and signs with an encrypted Foundry keystore, so no private key is ever written to a file:

```bash
forge script script/Deploy.s.sol --rpc-url arbitrum_sepolia --account deployer --broadcast --verify
```

## Stack

Solidity 0.8.24 · OpenZeppelin 5 · Foundry · Echidna · Slither · Arbitrum One
