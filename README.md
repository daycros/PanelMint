# PanelMint

Stacks smart contract for minting batch-level tokens for solar panels. PanelMint provides on-chain manufacturing-efficiency attestations and origin verification for clean-energy supply chains, enabling transparent provenance tracking from factory floor to end-of-life decommission.

---

## Features

- Batch minting of up to 500 individual panel tokens per transaction
- On-chain efficiency attestation in basis points (0.01% resolution)
- Geographic origin registry with ISO country/region codes
- Authorized manufacturer registry controlled by the contract owner
- O(1) token ownership enumeration using a reverse-slot index
- Panel transfer with full block-height audit trail
- Irreversible panel retirement for end-of-life decommissioning
- Full provenance lookup combining token, batch, and origin data in a single read

---

## Contract Functions

### Owner Admin Functions

#### `register-manufacturer`
| Parameter | Type | Description |
|-----------|------|-------------|
| `who` | `principal` | Address to authorize as a manufacturer |

Grants a principal the ability to mint batches and submit attestations. Only the contract owner may call this function.

---

#### `revoke-manufacturer`
| Parameter | Type | Description |
|-----------|------|-------------|
| `who` | `principal` | Address to deauthorize |

Removes minting and attestation privileges from a previously registered manufacturer.

---

#### `add-origin`
| Parameter | Type | Description |
|-----------|------|-------------|
| `name` | `string-ascii 64` | Human-readable region or country name |
| `iso-code` | `string-ascii 8` | ISO country or region code |

Registers a new geographic origin in the on-chain registry. Returns the assigned `origin-id`.

---

#### `deactivate-origin`
| Parameter | Type | Description |
|-----------|------|-------------|
| `origin-id` | `uint` | ID of the origin entry to deactivate |

Marks an origin as inactive so it can no longer be assigned to new batches.

---

#### `set-manufacturer-origin`
| Parameter | Type | Description |
|-----------|------|-------------|
| `who` | `principal` | Manufacturer principal |
| `origin-id` | `uint` | Origin ID to associate with the manufacturer |

Associates a registered manufacturer with a specific geographic origin. This origin is embedded in every batch the manufacturer mints.

---

### Batch Minting

#### `mint-batch`
| Parameter | Type | Description |
|-----------|------|-------------|
| `model-ref` | `string-ascii 64` | Alphanumeric model or product reference |
| `efficiency-bp` | `uint` | Rated efficiency in basis points (1–10000, where 10000 = 100.00%) |
| `watt-peak` | `uint` | Rated peak power per panel in Watts |
| `quantity` | `uint` | Number of panel tokens to mint (1–500) |

Creates a new batch record and mints individual panel tokens to the calling manufacturer. Returns the new `batch-id`. The caller must be a registered manufacturer.

---

### Efficiency Attestation

#### `attest-efficiency`
| Parameter | Type | Description |
|-----------|------|-------------|
| `batch-id` | `uint` | ID of the batch to attest |
| `verified-efficiency-bp` | `uint` | Verified efficiency in basis points (1–10000) |

Submits a third-party efficiency attestation for a batch. Any authorized manufacturer may attest; only one attestation is accepted per batch. The attested value replaces the originally declared efficiency.

---

### Token Transfer

#### `transfer`
| Parameter | Type | Description |
|-----------|------|-------------|
| `token-id` | `uint` | ID of the panel token to transfer |
| `recipient` | `principal` | Address of the new owner |

Transfers ownership of a panel token. The caller must be the current owner. Retired panels cannot be transferred.

---

### Panel Retirement

#### `retire-panel`
| Parameter | Type | Description |
|-----------|------|-------------|
| `token-id` | `uint` | ID of the panel token to retire |

Permanently marks a panel as retired (end-of-life or decommissioned). Only the current owner may retire a panel. Retirement is irreversible.

---

### Read-Only Queries

| Function | Parameters | Returns |
|----------|-----------|---------|
| `get-batch` | `batch-id: uint` | Full batch record or `none` |
| `get-panel-token` | `token-id: uint` | Full token record or `none` |
| `get-origin` | `origin-id: uint` | Origin record or `none` |
| `get-manufacturer-origin` | `who: principal` | Associated `origin-id` or `none` |
| `is-authorized-manufacturer` | `who: principal` | `bool` |
| `get-batch-token-count` | `batch-id: uint` | Number of tokens minted in the batch |
| `get-batch-token-at-index` | `batch-id: uint`, `index: uint` | `token-id` at that index or `none` |
| `get-owner-token-count` | `owner: principal` | Number of tokens owned |
| `get-owner-token-at-index` | `owner: principal`, `index: uint` | `token-id` at that index or `none` |
| `get-total-panels` | — | Total panels ever minted |
| `get-total-retired` | — | Total panels retired |
| `get-last-batch-id` | — | Most recently assigned batch ID |
| `get-last-token-id` | — | Most recently assigned token ID |
| `get-batch-efficiency-bp` | `batch-id: uint` | Current efficiency value (post-attestation if attested) |
| `is-batch-attested` | `batch-id: uint` | `bool` |
| `get-panel-provenance` | `token-id: uint` | Combined token, batch, and origin record or `none` |

---

## Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| `u100` | `ERR-NOT-OWNER` | Caller is not the contract owner |
| `u101` | `ERR-NOT-AUTHORIZED` | Caller is not an authorized manufacturer |
| `u102` | `ERR-BATCH-NOT-FOUND` | Batch ID does not exist |
| `u103` | `ERR-TOKEN-NOT-FOUND` | Token ID does not exist |
| `u104` | `ERR-ALREADY-ATTESTED` | Batch has already been attested |
| `u105` | `ERR-INVALID-EFFICIENCY` | Efficiency value out of range (1–10000) |
| `u106` | `ERR-INVALID-QUANTITY` | Quantity out of range (1–500) |
| `u107` | `ERR-BATCH-CLOSED` | Batch is no longer open |
| `u108` | `ERR-NOT-TOKEN-OWNER` | Caller does not own the token |
| `u109` | `ERR-ALREADY-REGISTERED` | Principal is already a registered manufacturer |
| `u110` | `ERR-ORIGIN-NOT-FOUND` | Origin ID does not exist |
| `u111` | `ERR-TRANSFER-FAILED` | Token transfer failed |
| `u112` | `ERR-INVALID-STRING` | String parameter is invalid |
| `u113` | `ERR-PANEL-RETIRED` | Panel has been retired and cannot be modified or transferred |

---

## Efficiency Basis Points

Efficiency is stored as basis points to avoid floating-point arithmetic. One basis point equals 0.01%.

| Basis Points | Efficiency |
|-------------|-----------|
| `1` | 0.01% |
| `2250` | 22.50% |
| `10000` | 100.00% |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) 2.x or later
- [Stacks CLI](https://docs.hiro.so/stacks-cli) (for mainnet/testnet deployment)
- Node.js 18+ (optional, for scripted deployments)

### Setup

1. Clone the repository.

```bash
git clone https://github.com/your-org/panelmint.git
cd panelmint
```

2. Install Clarinet if not already installed.

```bash
brew install clarinet
```

Or download the binary from the [Clarinet releases page](https://github.com/hirosystems/clarinet/releases).

3. Verify the setup.

```bash
clarinet check
```

---

## Running Tests

```bash
clarinet test
```

To run tests with verbose output:

```bash
clarinet test --watch
```

---

## Local Development

Start a local Clarinet console to interact with the contract:

```bash
clarinet console
```

Example session — register a manufacturer, add an origin, and mint a batch:

```clarity
;; Register a manufacturer (called as CONTRACT-OWNER)
(contract-call? .panelmint register-manufacturer 'ST1MANUFACTURER000000000000000000000)

;; Add a geographic origin
(contract-call? .panelmint add-origin "Germany" "DE")

;; Associate the manufacturer with origin-id 1
(contract-call? .panelmint set-manufacturer-origin 'ST1MANUFACTURER000000000000000000000 u1)

;; Mint a batch of 10 panels (called as the manufacturer)
(contract-call? .panelmint mint-batch "SunPro-X400" u2250 u400 u10)

;; Attest efficiency for batch 1
(contract-call? .panelmint attest-efficiency u1 u2280)

;; Query full provenance for token 1
(contract-call? .panelmint get-panel-provenance u1)
```

---

## Deployment

### Testnet

1. Configure your testnet account in `settings/Testnet.toml`.

2. Deploy using Clarinet:

```bash
clarinet deployments apply --testnet
```

Or deploy directly with the Stacks CLI:

```bash
stacks-cli deploy \
  --network testnet \
  --contract-name panelmint \
  --contract-file contracts/panelmint.clar \
  --fee 1000000
```

### Mainnet

1. Configure your mainnet account in `settings/Mainnet.toml`. Ensure the deploying address holds sufficient STX for transaction fees.

2. Review and audit the contract thoroughly before mainnet deployment.

3. Deploy:

```bash
clarinet deployments apply --mainnet
```

Or with the Stacks CLI:

```bash
stacks-cli deploy \
  --network mainnet \
  --contract-name panelmint \
  --contract-file contracts/panelmint.clar \
  --fee 1000000
```

4. After deployment, call `register-manufacturer` and `add-origin` to initialize the registry before any batches can be minted.

---

## Post-Deployment Initialization Checklist

- [ ] Call `add-origin` for each manufacturing region
- [ ] Call `register-manufacturer` for each authorized manufacturer principal
- [ ] Call `set-manufacturer-origin` to associate each manufacturer with their origin
- [ ] Verify setup with `is-authorized-manufacturer` and `get-origin` read-only calls

---

## License

MIT