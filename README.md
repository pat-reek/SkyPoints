# SkyPoints — Loyalty and Frequent Flyer Point Ledger

SkyPoints is a Clarity smart contract deployed on the Stacks blockchain that implements a fully on-chain airline loyalty program. Airline miles are represented as transferable on-chain assets organized into discrete point batches, each carrying its own expiry height and source metadata. The contract handles the complete lifecycle of loyalty points: issuance by authorized airline partners, peer-to-peer member transfers, redemption against a set of predefined reward categories, and automated expiry enforcement.

---

## Table of Contents

- [Features](#features)
- [Architecture Overview](#architecture-overview)
  - [Tier System](#tier-system)
  - [Redemption Categories](#redemption-categories)
  - [Batch Model and FIFO Spending](#batch-model-and-fifo-spending)
  - [Expiry Mechanics](#expiry-mechanics)
- [Error Codes](#error-codes)
- [Contract Functions](#contract-functions)
  - [Airline Management](#airline-management)
  - [Point Issuance](#point-issuance)
  - [Point Transfers](#point-transfers)
  - [Redemptions](#redemptions)
  - [Expiry Management](#expiry-management)
  - [Read-Only Queries](#read-only-queries)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)

---

## Features

- Airline partner registry with per-partner activation controls managed by the contract owner.
- Points issued as discrete batches, each with an individual expiry block height and a source label.
- First-in, first-out (FIFO) spend ordering ensures the oldest points are consumed before newer ones.
- Automatic expiry sweep: any caller can trigger expiry enforcement on any account, zeroing out stale batches and reconciling the account balance.
- Member-to-member point transfers with a global enable/disable toggle.
- Five redemption categories: flight, upgrade, lounge access, partner rewards, and cash back.
- Two-step redemption flow: a member locks points immediately on request, and an active airline partner later confirms fulfillment.
- Four membership tiers computed from cumulative lifetime earnings: Standard, Silver, Gold, and Platinum.
- Admin burn capability allowing the contract owner to forcibly invalidate any batch for compliance or fraud response.
- Global protocol statistics exposed via a single read-only call.
- Per-account cap of 50 active point batches to bound on-chain computation costs.

---

## Architecture Overview

### Tier System

Member tiers are derived from lifetime points earned and are recalculated automatically on every issuance or transfer received.

| Tier     | Minimum Lifetime Points |
|----------|------------------------|
| Standard | 0                      |
| Silver   | 25,000                 |
| Gold     | 100,000                |
| Platinum | 500,000                |

### Redemption Categories

| ID | Category  |
|----|-----------|
| 1  | Flight    |
| 2  | Upgrade   |
| 3  | Lounge    |
| 4  | Partner   |
| 5  | Cash Back |

### Batch Model and FIFO Spending

Each issuance or transfer in creates a new point batch stored in `point-batches`. The batch tracks:

- `owner` — the member who holds the batch.
- `amount` — original points issued.
- `remaining` — points not yet spent or expired.
- `issued-by` — the airline or member principal that created the batch.
- `issued-at` — block height at time of creation.
- `expires-at` — absolute block height after which the batch is invalid.
- `source` — short label such as `"flight"`, `"bonus"`, or `"transfer"`.
- `burned` — set to `true` when the batch is fully spent, expired, or admin-burned.

Batches are indexed per account in slot order (`account-batch-index`). When points must be spent, the contract folds over slot indices 0 through 49 and deducts from the oldest valid batch first, skipping any batch that is already burned, expired, or empty.

Each account may hold at most 50 batches (`MAX-BATCHES-PER-ACCOUNT`). Because slots are append-only, members who accumulate many small issuances over time should periodically sweep expired batches to keep their active slot count low.

### Expiry Mechanics

The default expiry window is approximately two years, calculated as `2 * 365 * 144 = 105,120 blocks` added to the current block height at time of issuance. Issuers may supply a custom absolute block height instead by passing a non-zero value in the `custom-expiry` parameter; that value must be strictly greater than the current block height.

Expiry is enforced lazily: batches are not automatically marked invalid until a `sweep-expired` call is made. Any principal may call `sweep-expired` on any account at any time. The sweep zeros `remaining` on all past-expiry batches, marks them `burned`, and deducts the purged total from the account's `total-balance`.

---

## Error Codes

| Constant                  | Code  | Meaning                                                              |
|---------------------------|-------|----------------------------------------------------------------------|
| `ERR-NOT-AUTHORIZED`      | u100  | Caller does not have permission for this action.                     |
| `ERR-INVALID-AMOUNT`      | u101  | Amount is zero, or category identifier is out of the valid range.   |
| `ERR-INSUFFICIENT-BALANCE`| u102  | Account balance or spendable batch total is too low.                 |
| `ERR-BATCH-NOT-FOUND`     | u105  | No batch exists for the supplied batch ID.                           |
| `ERR-INVALID-EXPIRY`      | u106  | Supplied expiry block is not in the future.                          |
| `ERR-AIRLINE-NOT-FOUND`   | u107  | No airline is registered under the supplied principal.               |
| `ERR-AIRLINE-EXISTS`      | u108  | An airline is already registered under the supplied principal.       |
| `ERR-REDEMPTION-NOT-FOUND`| u109  | No redemption record exists for the supplied redemption ID.          |
| `ERR-ALREADY-BURNED`      | u110  | Batch is already burned, or redemption is already fulfilled.         |
| `ERR-TRANSFER-DISABLED`   | u111  | Peer-to-peer transfers have been globally disabled.                  |
| `ERR-SELF-TRANSFER`       | u112  | Sender and recipient are the same principal.                         |
| `ERR-INVALID-RECIPIENT`   | u113  | Recipient is the contract itself.                                    |
| `ERR-BATCH-LIMIT-EXCEEDED`| u114  | Recipient account has reached the 50-batch maximum.                  |

---

## Contract Functions

### Airline Management

All airline management functions are restricted to the contract owner (the principal that deployed the contract).

---

#### `register-airline`

```
(register-airline (airline-principal principal) (name (string-ascii 64)))
  => (response bool uint)
```

Registers a new airline partner. The airline is immediately active and authorized to issue points and fulfill redemptions.

| Parameter           | Type                  | Description                                    |
|---------------------|-----------------------|------------------------------------------------|
| `airline-principal` | `principal`           | The on-chain identity of the airline operator. |
| `name`              | `(string-ascii 64)`   | Human-readable name for the airline.           |

Returns `(ok true)` on success. Fails with `ERR-AIRLINE-EXISTS` if the principal is already registered.

---

#### `deactivate-airline`

```
(deactivate-airline (airline-principal principal))
  => (response bool uint)
```

Marks an existing airline as inactive. Inactive airlines cannot issue points or fulfill redemptions.

| Parameter           | Type        | Description                         |
|---------------------|-------------|-------------------------------------|
| `airline-principal` | `principal` | The principal of the airline to deactivate. |

Returns `(ok true)` on success. Fails with `ERR-AIRLINE-NOT-FOUND` if the airline does not exist.

---

#### `reactivate-airline`

```
(reactivate-airline (airline-principal principal))
  => (response bool uint)
```

Restores an inactive airline to active status.

| Parameter           | Type        | Description                                   |
|---------------------|-------------|-----------------------------------------------|
| `airline-principal` | `principal` | The principal of the airline to reactivate. |

Returns `(ok true)` on success. Fails with `ERR-AIRLINE-NOT-FOUND` if the airline does not exist.

---

#### `set-transfers-enabled`

```
(set-transfers-enabled (enabled bool))
  => (response bool uint)
```

Globally enables or disables peer-to-peer point transfers between members.

| Parameter | Type   | Description                                        |
|-----------|--------|----------------------------------------------------|
| `enabled` | `bool` | `true` to allow transfers; `false` to block them. |

Returns `(ok true)`.

---

### Point Issuance

#### `issue-points`

```
(issue-points (recipient principal) (amount uint) (source (string-ascii 32)) (custom-expiry uint))
  => (response uint uint)
```

Issues a new batch of points to a member. Must be called by an active airline partner. The function creates a new entry in `point-batches`, links it to the recipient's account slot index, updates the account's balance and tier, and advances global counters.

| Parameter       | Type                  | Description                                                                                             |
|-----------------|-----------------------|---------------------------------------------------------------------------------------------------------|
| `recipient`     | `principal`           | The member receiving the points.                                                                        |
| `amount`        | `uint`                | Number of points to issue. Must be greater than zero.                                                   |
| `source`        | `(string-ascii 32)`   | Short label describing the earning event, e.g. `"flight"`, `"bonus"`, `"signup"`.                      |
| `custom-expiry` | `uint`                | Absolute block height at which the batch expires. Pass `u0` to use the default two-year window.        |

Returns `(ok batch-id)` where `batch-id` is the globally unique identifier of the newly created batch.

Possible errors: `ERR-NOT-AUTHORIZED`, `ERR-INVALID-AMOUNT`, `ERR-INVALID-EXPIRY`, `ERR-BATCH-LIMIT-EXCEEDED`.

---

### Point Transfers

#### `transfer-points`

```
(transfer-points (recipient principal) (amount uint))
  => (response uint uint)
```

Transfers points from the calling member to another member. Points are deducted from the sender's batches in FIFO order. A new batch is created for the recipient with a fresh default expiry window and the source label `"transfer"`. Lifetime earned statistics for the recipient are updated and their tier is recalculated.

| Parameter   | Type        | Description                                    |
|-------------|-------------|------------------------------------------------|
| `recipient` | `principal` | The member who will receive the points.        |
| `amount`    | `uint`      | Number of points to transfer. Must be greater than zero. |

Returns `(ok batch-id)` for the newly created recipient batch.

Possible errors: `ERR-TRANSFER-DISABLED`, `ERR-SELF-TRANSFER`, `ERR-INVALID-RECIPIENT`, `ERR-INVALID-AMOUNT`, `ERR-INSUFFICIENT-BALANCE`, `ERR-BATCH-LIMIT-EXCEEDED`.

---

### Redemptions

#### `request-redemption`

```
(request-redemption (amount uint) (category uint) (description (string-ascii 128)))
  => (response uint uint)
```

Submits a redemption request on behalf of the calling member. Points are deducted immediately from the member's spendable balance in FIFO order. The redemption record is stored with `fulfilled: false` and awaits confirmation by an airline partner.

| Parameter     | Type                   | Description                                                                    |
|---------------|------------------------|--------------------------------------------------------------------------------|
| `amount`      | `uint`                 | Number of points to spend. Must be greater than zero.                          |
| `category`    | `uint`                 | Redemption category: `1` flight, `2` upgrade, `3` lounge, `4` partner, `5` cash back. |
| `description` | `(string-ascii 128)`   | Free-text description of the reward being claimed.                             |

Returns `(ok redemption-id)` where `redemption-id` is the unique identifier of the redemption record.

Possible errors: `ERR-INVALID-AMOUNT`, `ERR-INSUFFICIENT-BALANCE`.

---

#### `fulfill-redemption`

```
(fulfill-redemption (redemption-id uint))
  => (response bool uint)
```

Marks an existing redemption as fulfilled, indicating the airline has delivered the promised service or benefit. Must be called by an active airline partner. Updates the airline's `points-redeemed` counter.

| Parameter      | Type   | Description                                           |
|----------------|--------|-------------------------------------------------------|
| `redemption-id`| `uint` | The ID returned by the original `request-redemption` call. |

Returns `(ok true)` on success.

Possible errors: `ERR-NOT-AUTHORIZED`, `ERR-REDEMPTION-NOT-FOUND`, `ERR-ALREADY-BURNED`.

---

### Expiry Management

#### `sweep-expired`

```
(sweep-expired (account principal))
  => (response uint uint)
```

Scans all batch slots for the given account and zeros out any batches that have passed their `expires-at` block height. The account's `total-balance` is reduced by the total purged points. The global `total-points-expired` counter is incremented. Any principal may call this function for any account.

| Parameter | Type        | Description                              |
|-----------|-------------|------------------------------------------|
| `account` | `principal` | The member account to sweep.             |

Returns `(ok expired-points)` where `expired-points` is the total number of points removed. Returns `(ok u0)` if no expiry was found.

---

#### `admin-burn-batch`

```
(admin-burn-batch (batch-id uint))
  => (response uint uint)
```

Forcibly burns a specific point batch regardless of expiry status. Intended for compliance actions or fraud remediation. Restricted to the contract owner. The owning account's balance is reduced by the batch's remaining points, and the global `total-points-expired` counter is incremented.

| Parameter  | Type   | Description                                     |
|------------|--------|-------------------------------------------------|
| `batch-id` | `uint` | The unique identifier of the batch to burn.     |

Returns `(ok remaining-points)` indicating how many points were removed.

Possible errors: `ERR-NOT-AUTHORIZED`, `ERR-BATCH-NOT-FOUND`, `ERR-ALREADY-BURNED`.

---

### Read-Only Queries

All read-only functions are free to call and do not require any authorization.

---

#### `get-account`

```
(get-account (owner principal))
  => (response { total-balance: uint, lifetime-earned: uint, lifetime-redeemed: uint, batch-count: uint, tier: (string-ascii 16) } uint)
```

Returns the full account summary for a member. New accounts are returned with zeroed fields and the `"standard"` tier.

---

#### `get-spendable-balance`

```
(get-spendable-balance (owner principal))
  => (response uint uint)
```

Returns the sum of `remaining` across all non-expired, non-burned batches for the account. This is the balance actually available for spending or transfer, and may differ from `total-balance` if expired batches have not yet been swept.

---

#### `get-batch`

```
(get-batch (batch-id uint))
  => (response { owner: principal, amount: uint, remaining: uint, issued-by: principal, issued-at: uint, expires-at: uint, source: (string-ascii 32), burned: bool } uint)
```

Returns the full record for a single point batch. Fails with `ERR-BATCH-NOT-FOUND` if the batch does not exist.

---

#### `get-account-batch-at-slot`

```
(get-account-batch-at-slot (owner principal) (slot uint))
  => (response uint uint)
```

Returns the batch ID stored at a specific slot index for the given account. Useful for iterating an account's batch history off-chain. Fails with `ERR-BATCH-NOT-FOUND` if no entry exists at that slot.

---

#### `is-batch-valid`

```
(is-batch-valid (batch-id uint))
  => (response bool uint)
```

Returns `(ok true)` if the batch exists, is not burned, has not yet reached its expiry block, and has a non-zero `remaining` balance. Returns `(ok false)` otherwise.

---

#### `blocks-until-expiry`

```
(blocks-until-expiry (batch-id uint))
  => (response uint uint)
```

Returns the number of blocks remaining until the batch expires. Returns `(ok u0)` if the batch has already expired or its expiry block equals the current height.

---

#### `get-redemption`

```
(get-redemption (redemption-id uint))
  => (response { redeemer: principal, points-used: uint, category: uint, description: (string-ascii 128), redeemed-at: uint, processed-by: principal, fulfilled: bool } uint)
```

Returns the full record for a single redemption. Fails with `ERR-REDEMPTION-NOT-FOUND` if no record exists.

---

#### `get-airline`

```
(get-airline (airline-principal principal))
  => (response { name: (string-ascii 64), active: bool, points-issued: uint, points-redeemed: uint, registered-at: uint } uint)
```

Returns airline partner information. Fails with `ERR-AIRLINE-NOT-FOUND` if the principal is not registered.

---

#### `get-tier`

```
(get-tier (owner principal))
  => (response (string-ascii 16) uint)
```

Returns the current tier label for a member: `"standard"`, `"silver"`, `"gold"`, or `"platinum"`.

---

#### `get-transfers-enabled`

```
(get-transfers-enabled)
  => (response bool uint)
```

Returns `(ok true)` if peer-to-peer transfers are currently enabled globally.

---

#### `get-stats`

```
(get-stats)
  => (response { total-points-issued: uint, total-points-redeemed: uint, total-points-expired: uint, next-batch-id: uint, next-redemption-id: uint, transfers-enabled: bool, current-block-height: uint } uint)
```

Returns a snapshot of global protocol statistics.

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) version 2.0 or later
- [Node.js](https://nodejs.org/) 18 or later (for the Vitest-based test suite, if used)
- [Git](https://git-scm.com/)

### Install Clarinet

The recommended installation method is via the Hiro installer:

```sh
curl -sL https://install.hiro.so/clarinet | bash
```

Verify the installation:

```sh
clarinet --version
```

### Clone the Repository

```sh
git clone https://github.com/your-org/skypoints.git
cd skypoints
```

### Project Structure

```
skypoints/
  Clarinet.toml               # Project manifest
  contracts/
    skypoints.clar            # Main contract
  tests/
    skypoints.test.ts         # Test suite
  settings/
    Devnet.toml               # Local devnet configuration
    Testnet.toml              # Testnet deployment configuration
    Mainnet.toml              # Mainnet deployment configuration
```

### Check Contract Syntax

```sh
clarinet check
```

---

## Running Tests

Clarinet ships with an integrated test runner backed by Deno and a simulated chain environment.

```sh
clarinet test
```

To run tests with verbose output:

```sh
clarinet test --reporter verbose
```

To run a specific test file:

```sh
clarinet test tests/skypoints.test.ts
```

You can also open the interactive REPL to call functions manually against a local simulated chain:

```sh
clarinet console
```

Example REPL session:

```clarity
;; Register an airline (called as the deployer / contract owner)
(contract-call? .skypoints register-airline 'ST1AIRLINE000000000000000000000 "Horizon Air")

;; Issue points to a member
(contract-call? .skypoints issue-points 'ST1MEMBER000000000000000000000 u5000 "flight" u0)

;; Check the member's account
(contract-call? .skypoints get-account 'ST1MEMBER000000000000000000000)

;; Check spendable balance
(contract-call? .skypoints get-spendable-balance 'ST1MEMBER000000000000000000000)

;; Request a redemption (as the member)
::set_tx_sender ST1MEMBER000000000000000000000
(contract-call? .skypoints request-redemption u2000 u1 "Round trip to NYC")

;; Fulfill the redemption (as the airline)
::set_tx_sender ST1AIRLINE000000000000000000000
(contract-call? .skypoints fulfill-redemption u1)
```

---

## Deployment

### 1. Configure Network Settings

Edit `settings/Devnet.toml` for local testing or `settings/Testnet.toml` / `settings/Mainnet.toml` for live deployments. Set the deployer mnemonic and fee configuration in the relevant file.

### 2. Deploy to Local Devnet

Start a local Stacks devnet:

```sh
clarinet devnet start
```

In a separate terminal, deploy the contract:

```sh
clarinet deployments apply --devnet
```

### 3. Deploy to Testnet

Generate a deployment plan targeting testnet:

```sh
clarinet deployments generate --testnet
```

Review the generated plan in `deployments/`, then apply it:

```sh
clarinet deployments apply --testnet
```

### 4. Deploy to Mainnet

Generate a deployment plan targeting mainnet:

```sh
clarinet deployments generate --mainnet
```

Review the generated plan carefully, verify all fee settings and deployer balances, then apply:

```sh
clarinet deployments apply --mainnet
```

### 5. Post-Deployment Setup

After deployment, the contract owner must register at least one airline partner before any points can be issued. Use the Hiro Platform, a Stacks wallet that supports contract calls, or the Stacks CLI:

```sh
stacks-cli call-contract \
  --contract-address <DEPLOYER_ADDRESS>.skypoints \
  --function-name register-airline \
  --args <AIRLINE_PRINCIPAL> '"Horizon Air"' \
  --sender-key <OWNER_PRIVATE_KEY> \
  --network mainnet
```

Confirm the airline is active:

```sh
stacks-cli call-read-only \
  --contract-address <DEPLOYER_ADDRESS>.skypoints \
  --function-name get-airline \
  --args <AIRLINE_PRINCIPAL> \
  --network mainnet
```

---

## Security Considerations

**Contract owner key custody.** The deployer address is permanently set as the contract owner at deploy time. Compromise of this key allows an attacker to register malicious airline partners, deactivate legitimate ones, burn arbitrary point batches, and toggle transfers. Protect the owner private key with hardware wallet storage and a multi-sig scheme if possible.

**Airline partner key custody.** Active airline principals can issue unlimited points to any recipient and mark any redemption as fulfilled. Issuance without corresponding flight activity inflates the point supply. Airline keys should be held in secure, audited key management systems.

**Batch slot exhaustion.** Each account is capped at 50 batch slots. A member who receives many small issuances can approach this limit, after which further issuances or incoming transfers targeting that account will fail with `ERR-BATCH-LIMIT-EXCEEDED`. Applications should monitor batch counts and encourage members to sweep expired batches regularly.

**Lazy expiry.** The `total-balance` stored on an account may overstate spendable points if expired batches have not been swept. Downstream applications that need an accurate current balance should call `get-spendable-balance` rather than reading `total-balance` directly from the account record.

**FIFO fold cost.** The spend, sweep, and spendable-balance folds always iterate all 50 slots regardless of actual batch count. This is a fixed, bounded computation cost per call and does not grow with on-chain state, but callers should be aware of the associated fee floor for transactions that trigger these folds.

**No upgrade mechanism.** The contract is not upgradeable. Any bug fixes or feature additions require redeployment of a new contract and migration of account state. Plan accordingly and conduct thorough audits before mainnet deployment.