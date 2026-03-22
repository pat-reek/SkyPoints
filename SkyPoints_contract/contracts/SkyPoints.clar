;; SkyPoints - Loyalty and Frequent Flyer Point Ledger
;; Airline miles as transferable on-chain assets with expiry and redemption logic

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-INVALID-AMOUNT        (err u101))
(define-constant ERR-INSUFFICIENT-BALANCE  (err u102))
(define-constant ERR-BATCH-NOT-FOUND       (err u105))
(define-constant ERR-INVALID-EXPIRY        (err u106))
(define-constant ERR-AIRLINE-NOT-FOUND     (err u107))
(define-constant ERR-AIRLINE-EXISTS        (err u108))
(define-constant ERR-REDEMPTION-NOT-FOUND  (err u109))
(define-constant ERR-ALREADY-BURNED        (err u110))
(define-constant ERR-TRANSFER-DISABLED     (err u111))
(define-constant ERR-SELF-TRANSFER         (err u112))
(define-constant ERR-INVALID-RECIPIENT     (err u113))
(define-constant ERR-BATCH-LIMIT-EXCEEDED  (err u114))

;; Default expiry: ~2 years at 144 blocks/day
;; 2 * 365 * 144 = 105120 blocks
(define-constant DEFAULT-EXPIRY-BLOCKS u105120)

;; Maximum point batches tracked per account (caps the fold list size)
(define-constant MAX-BATCHES-PER-ACCOUNT u50)

;; Redemption category identifiers
(define-constant REDEMPTION-FLIGHT    u1)
(define-constant REDEMPTION-UPGRADE   u2)
(define-constant REDEMPTION-LOUNGE    u3)
(define-constant REDEMPTION-PARTNER   u4)
(define-constant REDEMPTION-CASH-BACK u5)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var total-points-issued    uint u0)
(define-data-var total-points-redeemed  uint u0)
(define-data-var total-points-expired   uint u0)
(define-data-var next-batch-id          uint u1)
(define-data-var next-redemption-id     uint u1)
(define-data-var transfers-enabled      bool true)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Airline partners that are authorized to issue and confirm redemptions
(define-map airlines
  { airline-id: principal }
  {
    name:            (string-ascii 64),
    active:          bool,
    points-issued:   uint,
    points-redeemed: uint,
    registered-at:   uint
  }
)

;; Aggregated account summary per member
(define-map accounts
  { owner: principal }
  {
    total-balance:     uint,
    lifetime-earned:   uint,
    lifetime-redeemed: uint,
    batch-count:       uint,
    tier:              (string-ascii 16)
  }
)

;; Individual point batches - one per issuance / transfer event
(define-map point-batches
  { batch-id: uint }
  {
    owner:      principal,
    amount:     uint,      ;; original amount issued in this batch
    remaining:  uint,      ;; points still available
    issued-by:  principal,
    issued-at:  uint,
    expires-at: uint,
    source:     (string-ascii 32),
    burned:     bool
  }
)

;; Ordered index of batch IDs per account (slot 0 is oldest)
(define-map account-batch-index
  { owner: principal, slot: uint }
  { batch-id: uint }
)

;; Redemption request records
(define-map redemptions
  { redemption-id: uint }
  {
    redeemer:     principal,
    points-used:  uint,
    category:     uint,
    description:  (string-ascii 128),
    redeemed-at:  uint,
    processed-by: principal,
    fulfilled:    bool
  }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-active-airline (caller principal))
  (match (map-get? airlines { airline-id: caller })
    airline (get active airline)
    false
  )
)

(define-private (min-uint (a uint) (b uint))
  (if (<= a b) a b)
)

;; Derive tier label from cumulative lifetime points earned
(define-private (compute-tier (pts uint))
  (if (>= pts u500000)
    "platinum"
    (if (>= pts u100000)
      "gold"
      (if (>= pts u25000)
        "silver"
        "standard"
      )
    )
  )
)

;; Return an account record, using zeroed defaults for brand-new members
(define-private (get-or-create-account (owner principal))
  (default-to
    {
      total-balance:     u0,
      lifetime-earned:   u0,
      lifetime-redeemed: u0,
      batch-count:       u0,
      tier:              "standard"
    }
    (map-get? accounts { owner: owner })
  )
)

;; ============================================================
;; FIFO SPEND FOLD  (burns points oldest-first, skipping expired/burned batches)
;; ============================================================

(define-private (spend-from-slot
    (slot  uint)
    (state {
      owner:          principal,
      needed:         uint,
      spent:          uint,
      batch-count:    uint,
      current-height: uint
    })
  )
  (let (
    (owner         (get owner state))
    (needed        (get needed state))
    (spent         (get spent state))
    (batch-count   (get batch-count state))
    (cur-height    (get current-height state))
    (left-to-spend (if (>= spent needed) u0 (- needed spent)))
  )
    (if (or (>= slot batch-count) (is-eq left-to-spend u0))
      state
      (match (map-get? account-batch-index { owner: owner, slot: slot })
        idx
        (match (map-get? point-batches { batch-id: (get batch-id idx) })
          batch
          (if (or (get burned batch)
                  (>= cur-height (get expires-at batch))
                  (is-eq (get remaining batch) u0))
            state
            (let (
              (to-deduct     (min-uint (get remaining batch) left-to-spend))
              (new-remaining (- (get remaining batch) to-deduct))
            )
              (map-set point-batches { batch-id: (get batch-id idx) }
                (merge batch { remaining: new-remaining })
              )
              (merge state { spent: (+ spent to-deduct) })
            )
          )
          state
        )
        state
      )
    )
  )
)

(define-private (spend-points-fifo (owner principal) (needed uint) (batch-count uint))
  (let (
    (result
      (fold spend-from-slot
        (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9
              u10 u11 u12 u13 u14 u15 u16 u17 u18 u19
              u20 u21 u22 u23 u24 u25 u26 u27 u28 u29
              u30 u31 u32 u33 u34 u35 u36 u37 u38 u39
              u40 u41 u42 u43 u44 u45 u46 u47 u48 u49)
        {
          owner:          owner,
          needed:         needed,
          spent:          u0,
          batch-count:    batch-count,
          current-height: stacks-block-height
        }
      )
    )
  )
    (get spent result)
  )
)

;; ============================================================
;; EXPIRY SWEEP FOLD  (zeros remaining on expired batches, returns purged total)
;; ============================================================

(define-private (sweep-slot
    (slot  uint)
    (state {
      owner:          principal,
      batch-count:    uint,
      current-height: uint,
      expired-total:  uint
    })
  )
  (let (
    (owner       (get owner state))
    (batch-count (get batch-count state))
    (cur-height  (get current-height state))
  )
    (if (>= slot batch-count)
      state
      (match (map-get? account-batch-index { owner: owner, slot: slot })
        idx
        (match (map-get? point-batches { batch-id: (get batch-id idx) })
          batch
          (if (and (not (get burned batch))
                   (>= cur-height (get expires-at batch))
                   (> (get remaining batch) u0))
            (let ((expired-pts (get remaining batch)))
              (map-set point-batches { batch-id: (get batch-id idx) }
                (merge batch { remaining: u0, burned: true })
              )
              (merge state { expired-total: (+ (get expired-total state) expired-pts) })
            )
            state
          )
          state
        )
        state
      )
    )
  )
)

(define-private (sweep-expired-for-account (owner principal) (batch-count uint))
  (let (
    (result
      (fold sweep-slot
        (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9
              u10 u11 u12 u13 u14 u15 u16 u17 u18 u19
              u20 u21 u22 u23 u24 u25 u26 u27 u28 u29
              u30 u31 u32 u33 u34 u35 u36 u37 u38 u39
              u40 u41 u42 u43 u44 u45 u46 u47 u48 u49)
        {
          owner:          owner,
          batch-count:    batch-count,
          current-height: stacks-block-height,
          expired-total:  u0
        }
      )
    )
  )
    (get expired-total result)
  )
)

;; ============================================================
;; SPENDABLE BALANCE FOLD  (sums remaining across non-expired, non-burned batches)
;; ============================================================

(define-private (sum-spendable-slot
    (slot  uint)
    (state {
      owner:          principal,
      batch-count:    uint,
      current-height: uint,
      total:          uint
    })
  )
  (let (
    (owner       (get owner state))
    (batch-count (get batch-count state))
    (cur-height  (get current-height state))
  )
    (if (>= slot batch-count)
      state
      (match (map-get? account-batch-index { owner: owner, slot: slot })
        idx
        (match (map-get? point-batches { batch-id: (get batch-id idx) })
          batch
          (if (and (not (get burned batch))
                   (< cur-height (get expires-at batch))
                   (> (get remaining batch) u0))
            (merge state { total: (+ (get total state) (get remaining batch)) })
            state
          )
          state
        )
        state
      )
    )
  )
)

;; ============================================================
;; AIRLINE MANAGEMENT  (contract owner only)
;; ============================================================

;; Register a new airline partner
(define-public (register-airline (airline-principal principal) (name (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? airlines { airline-id: airline-principal })) ERR-AIRLINE-EXISTS)
    (map-set airlines
      { airline-id: airline-principal }
      {
        name:            name,
        active:          true,
        points-issued:   u0,
        points-redeemed: u0,
        registered-at:   stacks-block-height
      }
    )
    (ok true)
  )
)

;; Deactivate an airline (blocks further issuance / fulfillment)
(define-public (deactivate-airline (airline-principal principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? airlines { airline-id: airline-principal })
      airline
      (begin
        (map-set airlines { airline-id: airline-principal } (merge airline { active: false }))
        (ok true)
      )
      ERR-AIRLINE-NOT-FOUND
    )
  )
)

;; Reactivate a previously deactivated airline
(define-public (reactivate-airline (airline-principal principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? airlines { airline-id: airline-principal })
      airline
      (begin
        (map-set airlines { airline-id: airline-principal } (merge airline { active: true }))
        (ok true)
      )
      ERR-AIRLINE-NOT-FOUND
    )
  )
)

;; Toggle peer-to-peer transfers globally
(define-public (set-transfers-enabled (enabled bool))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (var-set transfers-enabled enabled)
    (ok true)
  )
)

;; ============================================================
;; POINT ISSUANCE  (active airline partners only)
;; ============================================================

;; Issue points to a member.
;;   recipient  - the member receiving the points
;;   amount     - number of points to issue (must be > 0)
;;   source     - short label for the earning event (e.g. "flight", "bonus")
;;   custom-expiry - absolute block height for expiry; pass u0 to use the default window
(define-public (issue-points
    (recipient     principal)
    (amount        uint)
    (source        (string-ascii 32))
    (custom-expiry uint)
  )
  (begin
    (asserts! (is-active-airline tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (let (
      (expiry     (if (is-eq custom-expiry u0)
                    (+ stacks-block-height DEFAULT-EXPIRY-BLOCKS)
                    custom-expiry))
      (batch-id   (var-get next-batch-id))
      (acct       (get-or-create-account recipient))
      (slot       (get batch-count acct))
      (new-earned (+ (get lifetime-earned acct) amount))
    )
      (asserts! (> expiry stacks-block-height) ERR-INVALID-EXPIRY)
      (asserts! (< slot MAX-BATCHES-PER-ACCOUNT) ERR-BATCH-LIMIT-EXCEEDED)

      ;; Store the new batch
      (map-set point-batches { batch-id: batch-id }
        {
          owner:      recipient,
          amount:     amount,
          remaining:  amount,
          issued-by:  tx-sender,
          issued-at:  stacks-block-height,
          expires-at: expiry,
          source:     source,
          burned:     false
        }
      )
      ;; Link batch to account slot
      (map-set account-batch-index { owner: recipient, slot: slot } { batch-id: batch-id })
      ;; Update account totals and tier
      (map-set accounts { owner: recipient }
        {
          total-balance:     (+ (get total-balance acct) amount),
          lifetime-earned:   new-earned,
          lifetime-redeemed: (get lifetime-redeemed acct),
          batch-count:       (+ slot u1),
          tier:              (compute-tier new-earned)
        }
      )
      ;; Update airline issuance stats
      (match (map-get? airlines { airline-id: tx-sender })
        airline
        (map-set airlines { airline-id: tx-sender }
          (merge airline { points-issued: (+ (get points-issued airline) amount) })
        )
        false
      )
      ;; Advance global counters
      (var-set next-batch-id (+ batch-id u1))
      (var-set total-points-issued (+ (var-get total-points-issued) amount))
      (ok batch-id)
    )
  )
)

;; ============================================================
;; POINT TRANSFERS  (member to member)
;; ============================================================

;; Transfer points from the caller to another member.
;; Deducts from the sender's batches FIFO; creates a new batch for the recipient
;; with a fresh default expiry window.
(define-public (transfer-points (recipient principal) (amount uint))
  (begin
    (asserts! (var-get transfers-enabled) ERR-TRANSFER-DISABLED)
    (asserts! (not (is-eq tx-sender recipient)) ERR-SELF-TRANSFER)
    (asserts! (not (is-eq recipient (as-contract tx-sender))) ERR-INVALID-RECIPIENT)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)

    (let (
      (sender-acct (get-or-create-account tx-sender))
    )
      (asserts! (>= (get total-balance sender-acct) amount) ERR-INSUFFICIENT-BALANCE)

      (let (
        (actually-spent (spend-points-fifo tx-sender amount (get batch-count sender-acct)))
      )
        (asserts! (is-eq actually-spent amount) ERR-INSUFFICIENT-BALANCE)

        ;; Deduct from sender record
        (map-set accounts { owner: tx-sender }
          (merge sender-acct {
            total-balance: (- (get total-balance sender-acct) amount)
          })
        )

        ;; Create a new batch for the recipient
        (let (
          (batch-id   (var-get next-batch-id))
          (expiry     (+ stacks-block-height DEFAULT-EXPIRY-BLOCKS))
          (recv-acct  (get-or-create-account recipient))
          (recv-slot  (get batch-count recv-acct))
          (new-earned (+ (get lifetime-earned recv-acct) amount))
        )
          (asserts! (< recv-slot MAX-BATCHES-PER-ACCOUNT) ERR-BATCH-LIMIT-EXCEEDED)

          (map-set point-batches { batch-id: batch-id }
            {
              owner:      recipient,
              amount:     amount,
              remaining:  amount,
              issued-by:  tx-sender,
              issued-at:  stacks-block-height,
              expires-at: expiry,
              source:     "transfer",
              burned:     false
            }
          )
          (map-set account-batch-index { owner: recipient, slot: recv-slot }
            { batch-id: batch-id }
          )
          (map-set accounts { owner: recipient }
            {
              total-balance:     (+ (get total-balance recv-acct) amount),
              lifetime-earned:   new-earned,
              lifetime-redeemed: (get lifetime-redeemed recv-acct),
              batch-count:       (+ recv-slot u1),
              tier:              (compute-tier new-earned)
            }
          )
          (var-set next-batch-id (+ batch-id u1))
          (ok batch-id)
        )
      )
    )
  )
)

;; ============================================================
;; REDEMPTIONS
;; ============================================================

;; Member submits a redemption request.
;;   amount      - points to spend
;;   category    - 1=flight 2=upgrade 3=lounge 4=partner 5=cash-back
;;   description - free-text description of what is being redeemed
;; Points are deducted immediately; an airline later calls fulfill-redemption.
(define-public (request-redemption
    (amount      uint)
    (category    uint)
    (description (string-ascii 128))
  )
  (begin
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (and (>= category u1) (<= category u5)) ERR-INVALID-AMOUNT)

    (let (
      (acct (get-or-create-account tx-sender))
    )
      (asserts! (>= (get total-balance acct) amount) ERR-INSUFFICIENT-BALANCE)

      (let (
        (actually-spent (spend-points-fifo tx-sender amount (get batch-count acct)))
      )
        (asserts! (is-eq actually-spent amount) ERR-INSUFFICIENT-BALANCE)

        (let (
          (new-redeemed  (+ (get lifetime-redeemed acct) amount))
          (redemption-id (var-get next-redemption-id))
        )
          ;; Update account
          (map-set accounts { owner: tx-sender }
            (merge acct {
              total-balance:     (- (get total-balance acct) amount),
              lifetime-redeemed: new-redeemed
            })
          )
          ;; Record redemption
          (map-set redemptions { redemption-id: redemption-id }
            {
              redeemer:     tx-sender,
              points-used:  amount,
              category:     category,
              description:  description,
              redeemed-at:  stacks-block-height,
              processed-by: tx-sender,
              fulfilled:    false
            }
          )
          (var-set next-redemption-id (+ redemption-id u1))
          (var-set total-points-redeemed (+ (var-get total-points-redeemed) amount))
          (ok redemption-id)
        )
      )
    )
  )
)

;; Active airline marks a redemption as fulfilled (service delivered)
(define-public (fulfill-redemption (redemption-id uint))
  (begin
    (asserts! (is-active-airline tx-sender) ERR-NOT-AUTHORIZED)
    (match (map-get? redemptions { redemption-id: redemption-id })
      r
      (begin
        (asserts! (not (get fulfilled r)) ERR-ALREADY-BURNED)
        (map-set redemptions { redemption-id: redemption-id }
          (merge r { fulfilled: true, processed-by: tx-sender })
        )
        ;; Update airline redemption stats
        (match (map-get? airlines { airline-id: tx-sender })
          airline
          (map-set airlines { airline-id: tx-sender }
            (merge airline {
              points-redeemed: (+ (get points-redeemed airline) (get points-used r))
            })
          )
          false
        )
        (ok true)
      )
      ERR-REDEMPTION-NOT-FOUND
    )
  )
)

;; ============================================================
;; EXPIRY MANAGEMENT
;; ============================================================

;; Anyone can trigger an expiry sweep for any account.
;; Expired batch remainders are zeroed and the account balance is adjusted.
;; Returns the total number of points that were purged.
(define-public (sweep-expired (account principal))
  (let (
    (acct        (get-or-create-account account))
    (expired-pts (sweep-expired-for-account account (get batch-count acct)))
  )
    (if (> expired-pts u0)
      (let (
        (current-balance (get total-balance acct))
        (new-balance     (if (>= current-balance expired-pts)
                            (- current-balance expired-pts)
                            u0))
      )
        (map-set accounts { owner: account }
          (merge acct { total-balance: new-balance })
        )
        (var-set total-points-expired (+ (var-get total-points-expired) expired-pts))
        (ok expired-pts)
      )
      (ok u0)
    )
  )
)

;; Contract owner can forcibly burn a specific batch (compliance / fraud response).
;; Returns the number of points removed.
(define-public (admin-burn-batch (batch-id uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? point-batches { batch-id: batch-id })
      batch
      (begin
        (asserts! (not (get burned batch)) ERR-ALREADY-BURNED)
        (let (
          (remaining-pts (get remaining batch))
          (owner         (get owner batch))
          (acct          (get-or-create-account owner))
          (new-balance   (if (>= (get total-balance acct) remaining-pts)
                            (- (get total-balance acct) remaining-pts)
                            u0))
        )
          (map-set point-batches { batch-id: batch-id }
            (merge batch { remaining: u0, burned: true })
          )
          (map-set accounts { owner: owner }
            (merge acct { total-balance: new-balance })
          )
          (var-set total-points-expired (+ (var-get total-points-expired) remaining-pts))
          (ok remaining-pts)
        )
      )
      ERR-BATCH-NOT-FOUND
    )
  )
)

;; ============================================================
;; READ-ONLY QUERIES
;; ============================================================

;; Full account summary for a member
(define-read-only (get-account (owner principal))
  (ok (get-or-create-account owner))
)

;; Spendable (non-expired, non-burned) balance for a member
(define-read-only (get-spendable-balance (owner principal))
  (let (
    (acct   (get-or-create-account owner))
    (result (fold sum-spendable-slot
              (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9
                    u10 u11 u12 u13 u14 u15 u16 u17 u18 u19
                    u20 u21 u22 u23 u24 u25 u26 u27 u28 u29
                    u30 u31 u32 u33 u34 u35 u36 u37 u38 u39
                    u40 u41 u42 u43 u44 u45 u46 u47 u48 u49)
              {
                owner:          owner,
                batch-count:    (get batch-count acct),
                current-height: stacks-block-height,
                total:          u0
              }
            ))
  )
    (ok (get total result))
  )
)

;; Details of a single point batch
(define-read-only (get-batch (batch-id uint))
  (match (map-get? point-batches { batch-id: batch-id })
    batch (ok batch)
    ERR-BATCH-NOT-FOUND
  )
)

;; Batch ID stored at a specific account slot
(define-read-only (get-account-batch-at-slot (owner principal) (slot uint))
  (match (map-get? account-batch-index { owner: owner, slot: slot })
    idx (ok (get batch-id idx))
    ERR-BATCH-NOT-FOUND
  )
)

;; Whether a batch is still valid (not expired, not burned, has remaining points)
(define-read-only (is-batch-valid (batch-id uint))
  (match (map-get? point-batches { batch-id: batch-id })
    batch
    (ok (and
          (not (get burned batch))
          (< stacks-block-height (get expires-at batch))
          (> (get remaining batch) u0)
        ))
    ERR-BATCH-NOT-FOUND
  )
)

;; Blocks remaining before a batch expires (0 if already past expiry)
(define-read-only (blocks-until-expiry (batch-id uint))
  (match (map-get? point-batches { batch-id: batch-id })
    batch
    (ok (if (>= stacks-block-height (get expires-at batch))
          u0
          (- (get expires-at batch) stacks-block-height)
        ))
    ERR-BATCH-NOT-FOUND
  )
)

;; Details of a single redemption record
(define-read-only (get-redemption (redemption-id uint))
  (match (map-get? redemptions { redemption-id: redemption-id })
    r (ok r)
    ERR-REDEMPTION-NOT-FOUND
  )
)

;; Airline partner info
(define-read-only (get-airline (airline-principal principal))
  (match (map-get? airlines { airline-id: airline-principal })
    airline (ok airline)
    ERR-AIRLINE-NOT-FOUND
  )
)

;; Current tier label for a member
(define-read-only (get-tier (owner principal))
  (ok (get tier (get-or-create-account owner)))
)

;; Whether peer-to-peer transfers are currently enabled
(define-read-only (get-transfers-enabled)
  (ok (var-get transfers-enabled))
)

;; Global protocol statistics
(define-read-only (get-stats)
  (ok {
    total-points-issued:   (var-get total-points-issued),
    total-points-redeemed: (var-get total-points-redeemed),
    total-points-expired:  (var-get total-points-expired),
    next-batch-id:         (var-get next-batch-id),
    next-redemption-id:    (var-get next-redemption-id),
    transfers-enabled:     (var-get transfers-enabled),
    current-block-height:  stacks-block-height
  })
)
