;; TuneCourt - Decentralized Music Copyright Arbitration Platform
;; A DAO-based dispute resolution system for music copyright claims

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-voting-closed (err u105))
(define-constant err-voting-active (err u106))
(define-constant err-insufficient-stake (err u107))
(define-constant err-already-voted (err u108))
(define-constant err-invalid-vote (err u109))
(define-constant err-insufficient-funds (err u110))
(define-constant err-cooldown-active (err u111))
(define-constant err-quorum-not-met (err u112))
(define-constant err-dispute-resolved (err u113))

;; Dispute filing fee (in microSTX)
(define-constant filing-fee u1000000)

;; Minimum arbitrator stake (in microSTX)
(define-constant min-arbitrator-stake u5000000)

;; Voting period duration (blocks)
(define-constant voting-period-blocks u1440)

;; Cooldown period between votes (blocks)
(define-constant vote-cooldown-blocks u144)

;; Quorum percentage (30%)
(define-constant quorum-percentage u30)

;; Vote outcomes
(define-constant vote-favor-claimant u1)
(define-constant vote-favor-defendant u2)
(define-constant vote-dismiss u3)

;; Dispute status
(define-constant status-pending u1)
(define-constant status-voting u2)
(define-constant status-resolved-claimant u3)
(define-constant status-resolved-defendant u4)
(define-constant status-dismissed u5)

;; Data Variables
(define-data-var dispute-counter uint u0)
(define-data-var arbitrator-counter uint u0)
(define-data-var treasury-balance uint u0)
(define-data-var total-disputes-resolved uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
(define-map disputes
  { dispute-id: uint }
  {
    claimant: principal,
    defendant: principal,
    title: (string-ascii 100),
    description: (string-utf8 500),
    evidence-hash: (string-ascii 64),
    ipfs-link: (string-ascii 100),
    status: uint,
    filing-block: uint,
    voting-start-block: uint,
    voting-end-block: uint,
    total-votes: uint,
    votes-claimant: uint,
    votes-defendant: uint,
    votes-dismiss: uint,
    resolution-outcome: (optional uint),
    reward-pool: uint
  }
)

(define-map arbitrators
  { arbitrator: principal }
  {
    stake-amount: uint,
    reputation-score: uint,
    total-votes-cast: uint,
    correct-votes: uint,
    registration-block: uint,
    is-active: bool,
    last-vote-block: uint
  }
)

(define-map dispute-votes
  { dispute-id: uint, arbitrator: principal }
  {
    vote-choice: uint,
    vote-weight: uint,
    vote-block: uint
  }
)

(define-map arbitrator-dispute-participation
  { dispute-id: uint, arbitrator: principal }
  { participated: bool }
)

;; Read-only functions
(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (get-arbitrator (arbitrator principal))
  (map-get? arbitrators { arbitrator: arbitrator })
)

(define-read-only (get-vote (dispute-id uint) (arbitrator principal))
  (map-get? dispute-votes { dispute-id: dispute-id, arbitrator: arbitrator })
)

(define-read-only (get-treasury-balance)
  (ok (var-get treasury-balance))
)

(define-read-only (get-dispute-counter)
  (ok (var-get dispute-counter))
)

(define-read-only (get-total-resolved)
  (ok (var-get total-disputes-resolved))
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

(define-read-only (calculate-voting-power (arbitrator principal))
  (let
    (
      (arbitrator-data (unwrap! (map-get? arbitrators { arbitrator: arbitrator }) (err u0)))
      (stake (get stake-amount arbitrator-data))
      (reputation (get reputation-score arbitrator-data))
    )
    (ok (+ stake (* reputation u1000)))
  )
)

(define-read-only (check-quorum (dispute-id uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) (err u0)))
      (total-votes (get total-votes dispute))
      (active-arbitrators (var-get arbitrator-counter))
      (required-votes (/ (* active-arbitrators quorum-percentage) u100))
    )
    (ok (>= total-votes required-votes))
  )
)

(define-read-only (get-dispute-outcome (dispute-id uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) (err u0)))
      (votes-claimant (get votes-claimant dispute))
      (votes-defendant (get votes-defendant dispute))
      (votes-dismiss (get votes-dismiss dispute))
    )
    (ok
      (if (and (> votes-claimant votes-defendant) (> votes-claimant votes-dismiss))
        vote-favor-claimant
        (if (and (> votes-defendant votes-claimant) (> votes-defendant votes-dismiss))
          vote-favor-defendant
          vote-dismiss
        )
      )
    )
  )
)

;; Private functions
(define-private (update-treasury (amount uint))
  (begin
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    (ok true)
  )
)

(define-private (deduct-from-treasury (amount uint))
  (let
    (
      (current-balance (var-get treasury-balance))
    )
    (asserts! (>= current-balance amount) err-insufficient-funds)
    (var-set treasury-balance (- current-balance amount))
    (ok true)
  )
)

;; Public functions

;; File a new dispute
(define-public (file-dispute
    (defendant principal)
    (title (string-ascii 100))
    (description (string-utf8 500))
    (evidence-hash (string-ascii 64))
    (ipfs-link (string-ascii 100))
  )
  (let
    (
      (dispute-id (+ (var-get dispute-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (not (is-eq tx-sender defendant)) err-unauthorized)
    
    ;; Transfer filing fee to contract
    (try! (stx-transfer? filing-fee tx-sender (as-contract tx-sender)))
    (unwrap! (update-treasury filing-fee) err-unauthorized)
    
    ;; Create dispute
    (map-set disputes
      { dispute-id: dispute-id }
      {
        claimant: tx-sender,
        defendant: defendant,
        title: title,
        description: description,
        evidence-hash: evidence-hash,
        ipfs-link: ipfs-link,
        status: status-pending,
        filing-block: current-block,
        voting-start-block: u0,
        voting-end-block: u0,
        total-votes: u0,
        votes-claimant: u0,
        votes-defendant: u0,
        votes-dismiss: u0,
        resolution-outcome: none,
        reward-pool: u0
      }
    )
    
    (var-set dispute-counter dispute-id)
    (ok dispute-id)
  )
)

;; Register as an arbitrator
(define-public (register-arbitrator (stake-amount uint))
  (begin
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (>= stake-amount min-arbitrator-stake) err-insufficient-stake)
    (asserts! (is-none (map-get? arbitrators { arbitrator: tx-sender })) err-already-exists)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    
    ;; Register arbitrator
    (map-set arbitrators
      { arbitrator: tx-sender }
      {
        stake-amount: stake-amount,
        reputation-score: u10,
        total-votes-cast: u0,
        correct-votes: u0,
        registration-block: stacks-block-height,
        is-active: true,
        last-vote-block: u0
      }
    )
    
    (var-set arbitrator-counter (+ (var-get arbitrator-counter) u1))
    (ok true)
  )
)

;; Increase arbitrator stake
(define-public (increase-stake (additional-stake uint))
  (let
    (
      (arbitrator-data (unwrap! (map-get? arbitrators { arbitrator: tx-sender }) err-not-found))
      (current-stake (get stake-amount arbitrator-data))
    )
    (asserts! (get is-active arbitrator-data) err-unauthorized)
    
    ;; Transfer additional stake
    (try! (stx-transfer? additional-stake tx-sender (as-contract tx-sender)))
    
    ;; Update stake
    (map-set arbitrators
      { arbitrator: tx-sender }
      (merge arbitrator-data { stake-amount: (+ current-stake additional-stake) })
    )
    
    (ok true)
  )
)

;; Start voting period for a dispute
(define-public (start-voting (dispute-id uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (current-block stacks-block-height)
      (voting-end (+ current-block voting-period-blocks))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status dispute) status-pending) err-invalid-status)
    
    ;; Update dispute to voting status
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute {
        status: status-voting,
        voting-start-block: current-block,
        voting-end-block: voting-end,
        reward-pool: (/ filing-fee u2)
      })
    )
    
    (ok true)
  )
)

;; Cast vote on a dispute
(define-public (cast-vote (dispute-id uint) (vote-choice uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (arbitrator-data (unwrap! (map-get? arbitrators { arbitrator: tx-sender }) err-not-found))
      (voting-power (unwrap! (calculate-voting-power tx-sender) err-unauthorized))
      (current-block stacks-block-height)
    )
    (asserts! (get is-active arbitrator-data) err-unauthorized)
    (asserts! (is-eq (get status dispute) status-voting) err-invalid-status)
    (asserts! (<= current-block (get voting-end-block dispute)) err-voting-closed)
    (asserts! (>= (- current-block (get last-vote-block arbitrator-data)) vote-cooldown-blocks) err-cooldown-active)
    (asserts! (is-none (map-get? dispute-votes { dispute-id: dispute-id, arbitrator: tx-sender })) err-already-voted)
    (asserts! (or (is-eq vote-choice vote-favor-claimant) (or (is-eq vote-choice vote-favor-defendant) (is-eq vote-choice vote-dismiss))) err-invalid-vote)
    
    ;; Record vote
    (map-set dispute-votes
      { dispute-id: dispute-id, arbitrator: tx-sender }
      {
        vote-choice: vote-choice,
        vote-weight: voting-power,
        vote-block: current-block
      }
    )
    
    ;; Update participation
    (map-set arbitrator-dispute-participation
      { dispute-id: dispute-id, arbitrator: tx-sender }
      { participated: true }
    )
    
    ;; Update arbitrator stats
    (map-set arbitrators
      { arbitrator: tx-sender }
      (merge arbitrator-data {
        total-votes-cast: (+ (get total-votes-cast arbitrator-data) u1),
        last-vote-block: current-block
      })
    )
    
    ;; Update dispute vote tallies
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute {
        total-votes: (+ (get total-votes dispute) u1),
        votes-claimant: (if (is-eq vote-choice vote-favor-claimant) (+ (get votes-claimant dispute) voting-power) (get votes-claimant dispute)),
        votes-defendant: (if (is-eq vote-choice vote-favor-defendant) (+ (get votes-defendant dispute) voting-power) (get votes-defendant dispute)),
        votes-dismiss: (if (is-eq vote-choice vote-dismiss) (+ (get votes-dismiss dispute) voting-power) (get votes-dismiss dispute))
      })
    )
    
    (ok true)
  )
)

;; Resolve a dispute after voting period
(define-public (resolve-dispute (dispute-id uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (current-block stacks-block-height)
      (outcome (unwrap! (get-dispute-outcome dispute-id) err-not-found))
      (quorum-met (unwrap! (check-quorum dispute-id) err-not-found))
    )
    (asserts! (is-eq (get status dispute) status-voting) err-invalid-status)
    (asserts! (> current-block (get voting-end-block dispute)) err-voting-active)
    (asserts! quorum-met err-quorum-not-met)
    
    ;; Determine final status based on outcome
    (let
      (
        (final-status
          (if (is-eq outcome vote-favor-claimant)
            status-resolved-claimant
            (if (is-eq outcome vote-favor-defendant)
              status-resolved-defendant
              status-dismissed
            )
          )
        )
      )
      ;; Update dispute with resolution
      (map-set disputes
        { dispute-id: dispute-id }
        (merge dispute {
          status: final-status,
          resolution-outcome: (some outcome)
        })
      )
      
      (var-set total-disputes-resolved (+ (var-get total-disputes-resolved) u1))
      (ok final-status)
    )
  )
)

;; Claim reward for participating in resolved dispute
(define-public (claim-arbitrator-reward (dispute-id uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (vote-record (unwrap! (map-get? dispute-votes { dispute-id: dispute-id, arbitrator: tx-sender }) err-not-found))
      (arbitrator-data (unwrap! (map-get? arbitrators { arbitrator: tx-sender }) err-not-found))
      (resolution (unwrap! (get resolution-outcome dispute) err-invalid-status))
      (vote-choice (get vote-choice vote-record))
    )
    (asserts! (>= (get status dispute) status-resolved-claimant) err-invalid-status)
    
    ;; Check if voted with majority
    (if (is-eq vote-choice resolution)
      (let
        (
          (reward-amount (/ (get reward-pool dispute) (get total-votes dispute)))
        )
        ;; Transfer reward
        (unwrap! (deduct-from-treasury reward-amount) err-insufficient-funds)
        (try! (as-contract (stx-transfer? reward-amount tx-sender tx-sender)))
        
        ;; Update reputation
        (map-set arbitrators
          { arbitrator: tx-sender }
          (merge arbitrator-data {
            correct-votes: (+ (get correct-votes arbitrator-data) u1),
            reputation-score: (+ (get reputation-score arbitrator-data) u5)
          })
        )
        
        (ok reward-amount)
      )
      (ok u0)
    )
  )
)

;; Withdraw arbitrator stake
(define-public (withdraw-stake)
  (let
    (
      (arbitrator-data (unwrap! (map-get? arbitrators { arbitrator: tx-sender }) err-not-found))
      (stake-amount (get stake-amount arbitrator-data))
    )
    (asserts! (get is-active arbitrator-data) err-unauthorized)
    (asserts! (>= (- stacks-block-height (get last-vote-block arbitrator-data)) vote-cooldown-blocks) err-cooldown-active)
    
    ;; Deactivate arbitrator
    (map-set arbitrators
      { arbitrator: tx-sender }
      (merge arbitrator-data { is-active: false })
    )
    
    ;; Return stake
    (try! (as-contract (stx-transfer? stake-amount tx-sender tx-sender)))
    (ok stake-amount)
  )
)

;; Admin: Pause contract
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

;; Admin: Unpause contract
(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Admin: Emergency withdraw (only when paused)
(define-public (emergency-withdraw (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (var-get contract-paused) err-unauthorized)
    (unwrap! (deduct-from-treasury amount) err-insufficient-funds)
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (ok true)
  )
)

;; title: tunecourt-arbitration
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

