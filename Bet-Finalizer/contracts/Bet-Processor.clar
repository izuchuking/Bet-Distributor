;; wager-settlement-engine
;; A trustless on-chain settlement and payout distribution engine for wagering events.
;; Handles the full lifecycle of a bet - from position registration and event finalization
;; to automated fee deduction, winner resolution, and payout history tracking -
;; with retry support for failed disbursements.

(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-BET-NOT-FOUND (err u101))
(define-constant ERR-EVENT-NOT-FOUND (err u102))
(define-constant ERR-PAYOUT-ALREADY-COMPLETED (err u103))
(define-constant ERR-PAYOUT-EXECUTION-FAILED (err u105))
(define-constant ERR-EVENT-NOT-FINALIZED (err u106))
(define-constant ERR-EMPTY-WINNER-LIST (err u107))
(define-constant ERR-INVALID-AMOUNT (err u108))
(define-constant ERR-INVALID-ODDS (err u109))
(define-constant ERR-INVALID-PREDICTION (err u110))
(define-constant ERR-INVALID-NAME (err u111))
(define-constant ERR-INVALID-EVENT-ID (err u112))
(define-constant ERR-INVALID-BETTOR (err u113))
(define-constant ERR-INVALID-BET-ID (err u114))

(define-constant contract-administrator tx-sender)
(define-constant fee-rate-basis-points u250)

(define-data-var lifetime-payout-count uint u0)
(define-data-var next-bet-id uint u1)
(define-data-var next-event-id uint u1)
(define-data-var next-payout-id uint u1)

(define-map wager-positions
  { bet-id: uint }
  {
    bettor-address: principal,
    linked-event-id: uint,
    staked-amount: uint,
    payout-odds: uint,
    selected-outcome: (string-ascii 50),
    settlement-status: (string-ascii 20),
    placement-block: uint
  }
)

(define-map wagering-events
  { event-id: uint }
  {
    event-label: (string-ascii 100),
    resolved-outcome: (optional (string-ascii 50)),
    lifecycle-status: (string-ascii 20),
    accumulated-pool: uint,
    resolution-block: (optional uint)
  }
)

(define-map winner-payout-summary
  { recipient: principal, event-id: uint }
  {
    cumulative-winnings: uint,
    total-payout-count: uint,
    most-recent-payout-block: uint
  }
)

(define-public (trigger-event-payout-batch (event-id uint))
  (let (
    (event-data (unwrap! (map-get? wagering-events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (> event-id u0) ERR-INVALID-EVENT-ID)
    (asserts! (is-eq (get lifecycle-status event-data) "settled") ERR-EVENT-NOT-FINALIZED)
    (asserts! (is-some (get resolved-outcome event-data)) ERR-EVENT-NOT-FINALIZED)
    (ok (resolve-winning-wagers))
  )
)

(define-read-only (calculate-wager-payout (bet-id uint))
  (let (
    (wager-data (unwrap! (map-get? wager-positions { bet-id: bet-id }) ERR-BET-NOT-FOUND))
    (stake (get staked-amount wager-data))
    (odds (get payout-odds wager-data))
    (gross-return (* stake odds))
    (fee-amount (/ (* gross-return fee-rate-basis-points) u10000))
  )
    (ok {
      bet-id: bet-id,
      staked-amount: stake,
      gross-return: gross-return,
      platform-fee: fee-amount,
      net-return: (- gross-return fee-amount)
    })
  )
)

(define-public (distribute-winnings-batch (recipient-entries (list 1000 { winner: principal, bet-id: uint, amount: uint })))
  (begin
    (asserts! (is-eq tx-sender contract-administrator) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (> (len recipient-entries) u0) ERR-EMPTY-WINNER-LIST)
    (ok (fold execute-single-winner-disbursement recipient-entries u0))
  )
)

(define-public (reattempt-failed-disbursement (bet-id uint))
  (let (
    (wager-data (unwrap! (map-get? wager-positions { bet-id: bet-id }) ERR-BET-NOT-FOUND))
    (payout-breakdown (unwrap! (calculate-wager-payout bet-id) ERR-PAYOUT-EXECUTION-FAILED))
    (validated-bet-id (get bet-id payout-breakdown))
    (validated-net-return (get net-return payout-breakdown))
  )
    (asserts! (is-eq tx-sender contract-administrator) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (> bet-id u0) ERR-INVALID-BET-ID)
    (asserts! (is-eq (get settlement-status wager-data) "won") ERR-PAYOUT-ALREADY-COMPLETED)
    (asserts! (is-eq validated-bet-id bet-id) ERR-INVALID-BET-ID)
    (asserts! (> validated-net-return u0) ERR-INVALID-AMOUNT)
    (unwrap! (send-winnings-to-recipient
      validated-bet-id
      (get bettor-address wager-data)
      validated-net-return
    ) ERR-PAYOUT-EXECUTION-FAILED)
    (ok true)
  )
)

(define-public (add-wager-position (bettor principal) (event-id uint) (stake-amount uint) (odds uint) (predicted-outcome (string-ascii 50)))
  (let (
    (assigned-bet-id (var-get next-bet-id))
  )
    (asserts! (is-eq tx-sender contract-administrator) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (not (is-eq bettor contract-administrator)) ERR-INVALID-BETTOR)
    (asserts! (> event-id u0) ERR-INVALID-EVENT-ID)
    (asserts! (> stake-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (> odds u0) ERR-INVALID-ODDS)
    (asserts! (> (len predicted-outcome) u0) ERR-INVALID-PREDICTION)
    (map-set wager-positions
      { bet-id: assigned-bet-id }
      {
        bettor-address: bettor,
        linked-event-id: event-id,
        staked-amount: stake-amount,
        payout-odds: odds,
        selected-outcome: predicted-outcome,
        settlement-status: "pending",
        placement-block: stacks-block-height
      }
    )
    (var-set next-bet-id (+ assigned-bet-id u1))
    (ok assigned-bet-id)
  )
)

(define-public (create-wagering-event (event-name (string-ascii 100)))
  (let (
    (assigned-event-id (var-get next-event-id))
  )
    (asserts! (is-eq tx-sender contract-administrator) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (> (len event-name) u0) ERR-INVALID-NAME)
    (map-set wagering-events
      { event-id: assigned-event-id }
      {
        event-label: event-name,
        resolved-outcome: none,
        lifecycle-status: "active",
        accumulated-pool: u0,
        resolution-block: none
      }
    )
    (var-set next-event-id (+ assigned-event-id u1))
    (ok assigned-event-id)
  )
)

(define-public (record-event-outcome (event-id uint) (final-outcome (string-ascii 50)))
  (let (
    (event-data (unwrap! (map-get? wagering-events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender contract-administrator) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (> event-id u0) ERR-INVALID-EVENT-ID)
    (asserts! (is-eq (get lifecycle-status event-data) "active") ERR-EVENT-NOT-FOUND)
    (map-set wagering-events
      { event-id: event-id }
      (merge event-data {
        resolved-outcome: (some final-outcome),
        lifecycle-status: "settled",
        resolution-block: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

(define-read-only (fetch-wager-status (bet-id uint))
  (let (
    (wager-data (map-get? wager-positions { bet-id: bet-id }))
  )
    (match wager-data
      position (ok {
        bet-id: bet-id,
        settlement-status: (get settlement-status position),
        bettor-address: (get bettor-address position),
        staked-amount: (get staked-amount position)
      })
      (err ERR-BET-NOT-FOUND)
    )
  )
)

(define-read-only (fetch-winner-payout-summary (recipient principal) (event-id uint))
  (map-get? winner-payout-summary { recipient: recipient, event-id: event-id })
)

(define-read-only (fetch-lifetime-payout-count)
  (var-get lifetime-payout-count)
)

(define-read-only (fetch-fee-rate)
  fee-rate-basis-points
)

(define-read-only (fetch-wager-position (bet-id uint))
  (map-get? wager-positions { bet-id: bet-id })
)

(define-read-only (fetch-wagering-event (event-id uint))
  (map-get? wagering-events { event-id: event-id })
)

(define-private (resolve-winning-wagers)
  (begin
    (var-set lifetime-payout-count (+ (var-get lifetime-payout-count) u1))
    true
  )
)

(define-private (update-wager-settlement-status (bet-id uint) (updated-status (string-ascii 20)))
  (match (map-get? wager-positions { bet-id: bet-id })
    position-data (begin
      (map-set wager-positions
        { bet-id: bet-id }
        (merge position-data { settlement-status: updated-status })
      )
      true
    )
    false
  )
)

(define-private (execute-single-winner-disbursement (entry { winner: principal, bet-id: uint, amount: uint }) (running-total uint))
  (let (
    (assigned-payout-id (var-get next-payout-id))
    (calculated-fee (/ (* (get amount entry) fee-rate-basis-points) u10000))
    (net-disbursement-amount (- (get amount entry) calculated-fee))
  )
    (var-set next-payout-id (+ assigned-payout-id u1))
    (if (is-ok (send-winnings-to-recipient (get bet-id entry) (get winner entry) net-disbursement-amount))
      (+ running-total u1)
      running-total
    )
  )
)

(define-private (send-winnings-to-recipient (bet-id uint) (recipient principal) (net-amount uint))
  (match (map-get? wager-positions { bet-id: bet-id })
    position-data (begin
      (update-wager-settlement-status bet-id "paid")
      (match (map-get? winner-payout-summary { recipient: recipient, event-id: (get linked-event-id position-data) })
        prior-summary (begin
          (map-set winner-payout-summary
            { recipient: recipient, event-id: (get linked-event-id position-data) }
            {
              cumulative-winnings: (+ (get cumulative-winnings prior-summary) net-amount),
              total-payout-count: (+ (get total-payout-count prior-summary) u1),
              most-recent-payout-block: stacks-block-height
            }
          )
          (ok true)
        )
        (begin
          (map-set winner-payout-summary
            { recipient: recipient, event-id: (get linked-event-id position-data) }
            {
              cumulative-winnings: net-amount,
              total-payout-count: u1,
              most-recent-payout-block: stacks-block-height
            }
          )
          (ok true)
        )
      )
    )
    (err ERR-BET-NOT-FOUND)
  )
)