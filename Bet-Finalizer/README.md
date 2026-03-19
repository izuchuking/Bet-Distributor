# wager-settlement-engine

A trustless on-chain settlement and payout distribution engine for wagering events, written in Clarity for the Stacks blockchain. This contract handles the full lifecycle of a bet — from position registration and event finalization to automated fee deduction, winner resolution, and payout history tracking — with retry support for failed disbursements.

---

## Overview

The `wager-settlement-engine` contract enables a contract administrator to manage betting events on-chain. Bettors are registered by the administrator, events are created and resolved, and winnings are distributed automatically with a platform fee deducted at the time of settlement. All payout history is recorded on-chain per recipient and event.

---

## Constants

| Constant | Value | Description |
|---|---|---|
| `contract-administrator` | `tx-sender` | The deploying principal; has exclusive write access |
| `fee-rate-basis-points` | `250` | Platform fee rate (2.5%) applied to all gross payouts |

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| `u100` | `ERR-UNAUTHORIZED-ACCESS` | Caller is not the contract administrator |
| `u101` | `ERR-BET-NOT-FOUND` | No wager position exists for the given bet ID |
| `u102` | `ERR-EVENT-NOT-FOUND` | No wagering event exists for the given event ID |
| `u103` | `ERR-PAYOUT-ALREADY-COMPLETED` | The wager has already been paid out |
| `u105` | `ERR-PAYOUT-EXECUTION-FAILED` | An error occurred during the payout execution |
| `u106` | `ERR-EVENT-NOT-FINALIZED` | The event has not been settled yet |
| `u107` | `ERR-EMPTY-WINNER-LIST` | An empty list was passed to the batch payout function |
| `u108` | `ERR-INVALID-AMOUNT` | A zero or invalid amount was provided |
| `u109` | `ERR-INVALID-ODDS` | Odds value must be greater than zero |
| `u110` | `ERR-INVALID-PREDICTION` | Predicted outcome string must not be empty |
| `u111` | `ERR-INVALID-NAME` | Event name must not be empty |
| `u112` | `ERR-INVALID-EVENT-ID` | Event ID must be greater than zero |
| `u113` | `ERR-INVALID-BETTOR` | Bettor cannot be the contract administrator |
| `u114` | `ERR-INVALID-BET-ID` | Bet ID must be greater than zero |

---

## Data Structures

### `wager-positions` (map)

Stores individual bet records keyed by `bet-id`.

| Field | Type | Description |
|---|---|---|
| `bettor-address` | `principal` | The address of the bettor |
| `linked-event-id` | `uint` | The event this bet is associated with |
| `staked-amount` | `uint` | The amount staked on this bet |
| `payout-odds` | `uint` | The multiplier applied to the stake for gross return |
| `selected-outcome` | `string-ascii 50` | The outcome the bettor predicted |
| `settlement-status` | `string-ascii 20` | Current status: `pending`, `won`, or `paid` |
| `placement-block` | `uint` | Block height at which the bet was placed |

### `wagering-events` (map)

Stores event records keyed by `event-id`.

| Field | Type | Description |
|---|---|---|
| `event-label` | `string-ascii 100` | Human-readable name of the event |
| `resolved-outcome` | `optional (string-ascii 50)` | The final outcome, set upon resolution |
| `lifecycle-status` | `string-ascii 20` | Current status: `active` or `settled` |
| `accumulated-pool` | `uint` | Total amount staked across all positions on this event |
| `resolution-block` | `optional uint` | Block height at which the event was resolved |

### `winner-payout-summary` (map)

Tracks cumulative payout history per recipient per event, keyed by `{ recipient, event-id }`.

| Field | Type | Description |
|---|---|---|
| `cumulative-winnings` | `uint` | Total net amount paid to this recipient for this event |
| `total-payout-count` | `uint` | Number of payouts issued to this recipient for this event |
| `most-recent-payout-block` | `uint` | Block height of the most recent payout |

---

## State Variables

| Variable | Type | Initial Value | Description |
|---|---|---|---|
| `lifetime-payout-count` | `uint` | `0` | Total number of payout batches processed |
| `next-bet-id` | `uint` | `1` | Auto-incrementing ID for new wager positions |
| `next-event-id` | `uint` | `1` | Auto-incrementing ID for new wagering events |
| `next-payout-id` | `uint` | `1` | Auto-incrementing ID for individual disbursements |

---

## Public Functions

### `create-wagering-event`

```clarity
(create-wagering-event (event-name (string-ascii 100)))
```

Creates a new wagering event with a `active` lifecycle status. Returns the assigned event ID.

- Caller must be the contract administrator.
- Event name must be non-empty.

---

### `add-wager-position`

```clarity
(add-wager-position (bettor principal) (event-id uint) (stake-amount uint) (odds uint) (predicted-outcome (string-ascii 50)))
```

Registers a new bet for a given bettor on a specific event. Returns the assigned bet ID.

- Caller must be the contract administrator.
- Bettor cannot be the contract administrator.
- All numeric arguments must be greater than zero.
- Predicted outcome must be non-empty.

---

### `record-event-outcome`

```clarity
(record-event-outcome (event-id uint) (final-outcome (string-ascii 50)))
```

Finalizes an event by recording its outcome and setting its status to `settled`. Records the resolution block height.

- Caller must be the contract administrator.
- Event must currently be in `active` status.

---

### `trigger-event-payout-batch`

```clarity
(trigger-event-payout-batch (event-id uint))
```

Triggers the payout resolution process for a settled event. Increments the lifetime payout count.

- Event must exist and have a `settled` status with a resolved outcome.

---

### `distribute-winnings-batch`

```clarity
(distribute-winnings-batch (recipient-entries (list 1000 { winner: principal, bet-id: uint, amount: uint })))
```

Processes a batch of up to 1,000 winner disbursements. Deducts the platform fee from each entry and calls the internal disbursement function for each winner. Returns the count of successful disbursements.

- Caller must be the contract administrator.
- List must be non-empty.

---

### `reattempt-failed-disbursement`

```clarity
(reattempt-failed-disbursement (bet-id uint))
```

Retries a previously failed payout for a single bet. Recalculates the net return and re-executes the disbursement.

- Caller must be the contract administrator.
- Wager status must be `won` (not yet `paid`).
- Net return must be greater than zero.

---

## Read-Only Functions

### `calculate-wager-payout`

```clarity
(calculate-wager-payout (bet-id uint))
```

Returns a breakdown of the payout for a given bet, including staked amount, gross return, platform fee, and net return.

**Response fields:**

| Field | Description |
|---|---|
| `bet-id` | The bet ID |
| `staked-amount` | The original stake |
| `gross-return` | `stake * odds` |
| `platform-fee` | `gross-return * 250 / 10000` (2.5%) |
| `net-return` | `gross-return - platform-fee` |

---

### `fetch-wager-status`

```clarity
(fetch-wager-status (bet-id uint))
```

Returns the current settlement status, bettor address, and staked amount for a bet.

---

### `fetch-wager-position`

```clarity
(fetch-wager-position (bet-id uint))
```

Returns the full raw record from the `wager-positions` map for a given bet ID.

---

### `fetch-wagering-event`

```clarity
(fetch-wagering-event (event-id uint))
```

Returns the full raw record from the `wagering-events` map for a given event ID.

---

### `fetch-winner-payout-summary`

```clarity
(fetch-winner-payout-summary (recipient principal) (event-id uint))
```

Returns the cumulative payout summary for a given recipient and event combination.

---

### `fetch-lifetime-payout-count`

```clarity
(fetch-lifetime-payout-count)
```

Returns the total number of payout batches triggered since contract deployment.

---

### `fetch-fee-rate`

```clarity
(fetch-fee-rate)
```

Returns the platform fee rate in basis points (`250` = 2.5%).

---

## Fee Calculation

The platform fee is calculated as follows:

```
gross-return   = staked-amount * payout-odds
platform-fee   = gross-return * 250 / 10000
net-return     = gross-return - platform-fee
```

This fee is deducted both in `calculate-wager-payout` (for read-only preview) and in `execute-single-winner-disbursement` (at the time of actual payout).

---

## Lifecycle Flow

The typical lifecycle of a bet follows these stages:

```
1. create-wagering-event         --> Event status: "active"
2. add-wager-position            --> Wager status: "pending"
3. record-event-outcome          --> Event status: "settled"
4. trigger-event-payout-batch    --> Initiates resolution
5. distribute-winnings-batch     --> Wager status: "paid"
   └── reattempt-failed-disbursement (if step 5 fails for a bet)
```

---

## Access Control

All state-modifying functions are restricted to the `contract-administrator`, which is set to `tx-sender` at deployment time and cannot be changed. There is no mechanism to transfer administrator privileges after deployment.

---

## Notes

- The `resolve-winning-wagers` private function currently only increments the lifetime payout counter. Actual per-bet winner resolution is performed by `distribute-winnings-batch` and `send-winnings-to-recipient`.
- The `accumulated-pool` field on wagering events is initialized to `u0` and is not automatically updated when wager positions are added. Pool tracking would require additional logic if needed.
- Bet IDs, event IDs, and payout IDs are all auto-incremented starting from `u1` and are never reused.