;; DAO Governance Contract - Optimized and Secure
;; Supports proposal creation, voting, and execution

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_OWNER_ONLY (err u300))
(define-constant ERR_NOT_AUTHORIZED (err u301))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u302))
(define-constant ERR_ALREADY_VOTED (err u303))
(define-constant ERR_VOTING_ENDED (err u304))
(define-constant ERR_INSUFFICIENT_TOKENS (err u305))
(define-constant ERR_PROPOSAL_NOT_PASSED (err u306))
(define-constant ERR_ALREADY_EXECUTED (err u307))
(define-constant ERR_INVALID_PARAMETERS (err u308))
(define-constant ERR_DAO_PAUSED (err u309))

;; Governance parameters
(define-constant MIN_PROPOSAL_THRESHOLD u1000000)
(define-constant VOTING_PERIOD u1008)
(define-constant QUORUM_THRESHOLD u5000)
(define-constant APPROVAL_THRESHOLD u5100)

;; Data variables
(define-data-var dao-paused bool false)
(define-data-var next-proposal-id uint u1)
(define-data-var total-treasury uint u0)

;; Proposal structure
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 300),
    amount: uint,
    start-block: uint,
    end-block: uint,
    for-votes: uint,
    against-votes: uint,
    executed: bool
  }
)

;; Vote tracking
(define-map votes
  {proposal-id: uint, voter: principal}
  {
    vote-type: uint,
    voting-power: uint,
    block-height: uint
  }
)

;; Member tracking
(define-map dao-members
  principal
  {
    role: uint,
    joined-block: uint,
    reputation: uint
  }
)

;; Fixed the voting power calculation to use proper syntax
(define-private (get-voting-power (voter principal))
  (stx-get-balance voter)
)

;; Security checks
(define-private (is-dao-paused)
  (var-get dao-paused)
)

(define-private (is-owner)
  (is-eq tx-sender CONTRACT_OWNER)
)

;; Simplified proposal outcome calculation
(define-private (calculate-proposal-outcome (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    (let (
      (total-votes (+ (get for-votes proposal) (get against-votes proposal)))
      (quorum-met (>= total-votes QUORUM_THRESHOLD))
      (approval-met (>= (* (get for-votes proposal) u10000) 
                       (* total-votes APPROVAL_THRESHOLD)))
    )
      (and quorum-met approval-met)
    )
    false
  )
)

;; Create proposal
(define-public (create-proposal
  (title (string-ascii 100))
  (description (string-ascii 300))
  (amount uint)
)
  (let (
    (proposal-id (var-get next-proposal-id))
    (proposer-balance (get-voting-power tx-sender))
  )
    (begin
      (asserts! (not (is-dao-paused)) ERR_DAO_PAUSED)
      (asserts! (> (len title) u0) ERR_INVALID_PARAMETERS)
      ;; Add validation for description parameter to fix warning
      (asserts! (and (> (len description) u0) (<= (len description) u300)) ERR_INVALID_PARAMETERS)
      ;; Add validation for amount parameter to fix warning
      (asserts! (<= amount u1000000000000) ERR_INVALID_PARAMETERS)
      (asserts! (>= proposer-balance MIN_PROPOSAL_THRESHOLD) ERR_INSUFFICIENT_TOKENS)
      
      ;; Using stacks-block-height instead of block-height
      (map-set proposals proposal-id {
        proposer: tx-sender,
        title: title,
        description: description,
        amount: amount,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height VOTING_PERIOD),
        for-votes: u0,
        against-votes: u0,
        executed: false
      })
      
      (map-set dao-members tx-sender {
        role: u1,
        joined-block: stacks-block-height,
        reputation: u1
      })
      
      (var-set next-proposal-id (+ proposal-id u1))
      
      (print {
        action: "create-proposal",
        proposal-id: proposal-id,
        proposer: tx-sender
      })
      
      (ok proposal-id)
    )
  )
)

;; Cast vote
(define-public (vote (proposal-id uint) (vote-type uint))
  (let (
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (vote-key {proposal-id: proposal-id, voter: tx-sender})
    (voting-power (get-voting-power tx-sender))
  )
    (begin
      (asserts! (not (is-dao-paused)) ERR_DAO_PAUSED)
      (asserts! (is-none (map-get? votes vote-key)) ERR_ALREADY_VOTED)
      ;; Using stacks-block-height instead of block-height
      (asserts! (<= stacks-block-height (get end-block proposal)) ERR_VOTING_ENDED)
      (asserts! (and (>= vote-type u1) (<= vote-type u2)) ERR_INVALID_PARAMETERS)
      (asserts! (> voting-power u0) ERR_INSUFFICIENT_TOKENS)
      
      (map-set votes vote-key {
        vote-type: vote-type,
        voting-power: voting-power,
        block-height: stacks-block-height
      })
      
      (let (
        (updated-proposal
          (if (is-eq vote-type u1)
            (merge proposal {for-votes: (+ (get for-votes proposal) voting-power)})
            (merge proposal {against-votes: (+ (get against-votes proposal) voting-power)})
          )
        )
      )
        (map-set proposals proposal-id updated-proposal)
      )
      
      (print {
        action: "vote",
        proposal-id: proposal-id,
        voter: tx-sender,
        vote-type: vote-type
      })
      
      (ok true)
    )
  )
)

;; Execute proposal
(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
  )
    (begin
      (asserts! (not (is-dao-paused)) ERR_DAO_PAUSED)
      (asserts! (not (get executed proposal)) ERR_ALREADY_EXECUTED)
      ;; Using stacks-block-height instead of block-height
      (asserts! (> stacks-block-height (get end-block proposal)) ERR_VOTING_ENDED)
      (asserts! (calculate-proposal-outcome proposal-id) ERR_PROPOSAL_NOT_PASSED)
      
      ;; Execute treasury spend
      (if (> (get amount proposal) u0)
        (try! (as-contract (stx-transfer? (get amount proposal) tx-sender (get proposer proposal))))
        true
      )
      
      (map-set proposals proposal-id (merge proposal {executed: true}))
      (var-set total-treasury (- (var-get total-treasury) (get amount proposal)))
      
      (print {
        action: "execute-proposal",
        proposal-id: proposal-id,
        executor: tx-sender
      })
      
      (ok true)
    )
  )
)

;; Fund treasury
(define-public (fund-treasury (amount uint))
  (begin
    ;; Add validation for amount parameter to fix warning and prevent overflow
    (asserts! (and (> amount u0) (<= amount u1000000000000)) ERR_INVALID_PARAMETERS)
    (asserts! (<= (+ (var-get total-treasury) amount) u1000000000000000) ERR_INVALID_PARAMETERS)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set total-treasury (+ (var-get total-treasury) amount))
    (ok true)
  )
)

;; Emergency pause (owner only)
(define-public (pause-dao)
  (begin
    (asserts! (is-owner) ERR_OWNER_ONLY)
    (var-set dao-paused true)
    (ok true)
  )
)

(define-public (unpause-dao)
  (begin
    (asserts! (is-owner) ERR_OWNER_ONLY)
    (var-set dao-paused false)
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes {proposal-id: proposal-id, voter: voter})
)

(define-read-only (get-dao-stats)
  {
    total-proposals: (- (var-get next-proposal-id) u1),
    total-treasury: (var-get total-treasury),
    is-paused: (is-dao-paused)
  }
)

(define-read-only (get-proposal-status (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    {
      active: (<= stacks-block-height (get end-block proposal)),
      passed: (calculate-proposal-outcome proposal-id),
      executed: (get executed proposal)
    }
    {active: false, passed: false, executed: false}
  )
)
