;; FacultyPact - Transparent Academic Governance on Stacks
;; Coordinates decision-making for academic policy development,
;; tenure reviews, and institutional mandates.

;; =========================================================
;; CONSTANTS
;; =========================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-ALREADY-REGISTERED   (err u101))
(define-constant ERR-NOT-REGISTERED       (err u102))
(define-constant ERR-PROPOSAL-NOT-FOUND   (err u103))
(define-constant ERR-PROPOSAL-CLOSED      (err u104))
(define-constant ERR-PROPOSAL-ACTIVE      (err u105))
(define-constant ERR-ALREADY-VOTED        (err u106))
(define-constant ERR-INVALID-INPUT        (err u107))
(define-constant ERR-QUORUM-NOT-MET       (err u108))
(define-constant ERR-TENURE-NOT-FOUND     (err u109))
(define-constant ERR-TENURE-CLOSED        (err u110))
(define-constant ERR-ALREADY-REVIEWED     (err u111))
(define-constant ERR-MANDATE-NOT-FOUND    (err u112))
(define-constant ERR-MANDATE-CLOSED       (err u113))
(define-constant ERR-ALREADY-ENDORSED     (err u114))
(define-constant ERR-DEADLINE-PASSED      (err u115))
(define-constant ERR-DEADLINE-NOT-PASSED  (err u116))
(define-constant ERR-SELF-REVIEW          (err u117))
(define-constant ERR-INVALID-ROLE         (err u118))

;; Faculty roles (stored as uint)
(define-constant ROLE-FACULTY     u1)
(define-constant ROLE-CHAIR       u2)
(define-constant ROLE-DEAN        u3)
(define-constant ROLE-PROVOST     u4)
(define-constant ROLE-ADMIN       u5)

;; Proposal types
(define-constant PTYPE-POLICY     u1)
(define-constant PTYPE-CURRICULUM u2)
(define-constant PTYPE-BUDGET     u3)
(define-constant PTYPE-GOVERNANCE u4)

;; Vote values
(define-constant VOTE-YES         u1)
(define-constant VOTE-NO          u2)
(define-constant VOTE-ABSTAIN     u3)

;; Tenure verdict values
(define-constant VERDICT-APPROVE  u1)
(define-constant VERDICT-REJECT   u2)
(define-constant VERDICT-DEFER    u3)

;; Minimum blocks for voting windows (~1 day, ~2 days, ~7 days at ~10 min/block)
(define-constant MIN-PROPOSAL-DURATION  u144)
(define-constant MIN-TENURE-DURATION    u288)
(define-constant MIN-MANDATE-DURATION   u72)

;; Quorum threshold: 50% of registered faculty (in basis points, 5000 = 50%)
(define-constant QUORUM-BASIS-POINTS    u5000)
(define-constant BASIS-POINTS-DENOM     u10000)

;; =========================================================
;; DATA MAPS AND VARS
;; =========================================================

;; Global counters
(define-data-var proposal-count  uint u0)
(define-data-var tenure-count    uint u0)
(define-data-var mandate-count   uint u0)
(define-data-var faculty-count   uint u0)

;; Faculty registry
(define-map faculty-registry
  { member: principal }
  {
    role:          uint,
    department:    (string-ascii 64),
    name:          (string-ascii 128),
    registered-at: uint,
    active:        bool
  }
)

;; Proposals for academic policy development
(define-map proposals
  { proposal-id: uint }
  {
    proposer:      principal,
    title:         (string-ascii 128),
    description:   (string-ascii 512),
    ptype:         uint,
    created-at:    uint,
    deadline:      uint,
    yes-votes:     uint,
    no-votes:      uint,
    abstain-votes: uint,
    executed:      bool,
    passed:        bool,
    finalized:     bool
  }
)

;; Tracks whether a faculty member has voted on a proposal
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: uint, voted-at: uint }
)

;; Tenure review cases
(define-map tenure-reviews
  { review-id: uint }
  {
    candidate:      principal,
    candidate-name: (string-ascii 128),
    department:     (string-ascii 64),
    submitted-by:   principal,
    created-at:     uint,
    deadline:       uint,
    approve-count:  uint,
    reject-count:   uint,
    defer-count:    uint,
    finalized:      bool,
    outcome:        uint   ;; 0 = pending, 1 = approved, 2 = rejected, 3 = deferred
  }
)

;; Tracks committee member reviews on a tenure case
(define-map tenure-review-votes
  { review-id: uint, reviewer: principal }
  { verdict: uint, notes-hash: (buff 32), reviewed-at: uint }
)

;; Institutional mandates (directives from dean/provost level)
(define-map mandates
  { mandate-id: uint }
  {
    issuer:            principal,
    title:             (string-ascii 128),
    directive:         (string-ascii 512),
    required-role:     uint,
    created-at:        uint,
    deadline:          uint,
    endorsement-count: uint,
    objection-count:   uint,
    finalized:         bool,
    adopted:           bool
  }
)

;; Tracks endorsements/objections to mandates
(define-map mandate-responses
  { mandate-id: uint, responder: principal }
  { endorsed: bool, responded-at: uint }
)

;; Audit action count per principal
(define-map audit-log-count
  { actor: principal }
  { count: uint }
)

;; =========================================================
;; PRIVATE HELPER FUNCTIONS
;; =========================================================

(define-private (is-registered (who principal))
  (match (map-get? faculty-registry { member: who })
    entry (get active entry)
    false
  )
)

(define-private (get-role (who principal))
  (match (map-get? faculty-registry { member: who })
    entry (get role entry)
    u0
  )
)

(define-private (has-min-role (who principal) (min-role uint))
  (>= (get-role who) min-role)
)

(define-private (is-owner (who principal))
  (is-eq who CONTRACT-OWNER)
)

(define-private (calc-quorum-needed)
  (/ (* (var-get faculty-count) QUORUM-BASIS-POINTS) BASIS-POINTS-DENOM)
)

(define-private (bump-audit-count (actor principal))
  (let ((current (default-to { count: u0 }
                   (map-get? audit-log-count { actor: actor }))))
    (map-set audit-log-count { actor: actor }
      { count: (+ (get count current) u1) }
    )
  )
)

(define-private (validate-role (role uint))
  (or (is-eq role ROLE-FACULTY)
      (or (is-eq role ROLE-CHAIR)
          (or (is-eq role ROLE-DEAN)
              (or (is-eq role ROLE-PROVOST)
                  (is-eq role ROLE-ADMIN)
              )
          )
      )
  )
)

(define-private (validate-ptype (ptype uint))
  (or (is-eq ptype PTYPE-POLICY)
      (or (is-eq ptype PTYPE-CURRICULUM)
          (or (is-eq ptype PTYPE-BUDGET)
              (is-eq ptype PTYPE-GOVERNANCE)
          )
      )
  )
)

;; =========================================================
;; FACULTY REGISTRATION
;; =========================================================

;; Register a new faculty member (admin or owner only)
(define-public (register-faculty
    (member     principal)
    (role       uint)
    (department (string-ascii 64))
    (name       (string-ascii 128))
  )
  (begin
    (asserts! (or (is-owner tx-sender) (has-min-role tx-sender ROLE-ADMIN))
              ERR-NOT-AUTHORIZED)
    (asserts! (validate-role role)   ERR-INVALID-ROLE)
    (asserts! (is-none (map-get? faculty-registry { member: member }))
              ERR-ALREADY-REGISTERED)
    (asserts! (> (len department) u0) ERR-INVALID-INPUT)
    (asserts! (> (len name) u0)       ERR-INVALID-INPUT)
    (map-set faculty-registry { member: member }
      {
        role:          role,
        department:    department,
        name:          name,
        registered-at: stacks-block-height,
        active:        true
      }
    )
    (var-set faculty-count (+ (var-get faculty-count) u1))
    (bump-audit-count tx-sender)
    (ok true)
  )
)

;; Deactivate a faculty member (admin or owner only)
(define-public (deactivate-faculty (member principal))
  (begin
    (asserts! (or (is-owner tx-sender) (has-min-role tx-sender ROLE-ADMIN))
              ERR-NOT-AUTHORIZED)
    (let ((entry (unwrap! (map-get? faculty-registry { member: member })
                          ERR-NOT-REGISTERED)))
      (asserts! (get active entry) ERR-NOT-REGISTERED)
      (map-set faculty-registry { member: member }
        (merge entry { active: false })
      )
      (var-set faculty-count (- (var-get faculty-count) u1))
      (bump-audit-count tx-sender)
      (ok true)
    )
  )
)

;; Update a faculty member's role (admin or owner only)
(define-public (update-faculty-role (member principal) (new-role uint))
  (begin
    (asserts! (or (is-owner tx-sender) (has-min-role tx-sender ROLE-ADMIN))
              ERR-NOT-AUTHORIZED)
    (asserts! (validate-role new-role) ERR-INVALID-ROLE)
    (let ((entry (unwrap! (map-get? faculty-registry { member: member })
                          ERR-NOT-REGISTERED)))
      (asserts! (get active entry) ERR-NOT-REGISTERED)
      (map-set faculty-registry { member: member }
        (merge entry { role: new-role })
      )
      (bump-audit-count tx-sender)
      (ok true)
    )
  )
)

;; =========================================================
;; PROPOSAL MANAGEMENT
;; =========================================================

;; Create a new academic policy proposal
(define-public (create-proposal
    (title       (string-ascii 128))
    (description (string-ascii 512))
    (ptype       uint)
    (duration    uint)
  )
  (begin
    (asserts! (is-registered tx-sender)  ERR-NOT-REGISTERED)
    (asserts! (validate-ptype ptype)     ERR-INVALID-INPUT)
    (asserts! (> (len title) u0)         ERR-INVALID-INPUT)
    (asserts! (> (len description) u0)   ERR-INVALID-INPUT)
    (asserts! (>= duration MIN-PROPOSAL-DURATION) ERR-INVALID-INPUT)
    (let ((pid (+ (var-get proposal-count) u1)))
      (map-set proposals { proposal-id: pid }
        {
          proposer:      tx-sender,
          title:         title,
          description:   description,
          ptype:         ptype,
          created-at:    stacks-block-height,
          deadline:      (+ stacks-block-height duration),
          yes-votes:     u0,
          no-votes:      u0,
          abstain-votes: u0,
          executed:      false,
          passed:        false,
          finalized:     false
        }
      )
      (var-set proposal-count pid)
      (bump-audit-count tx-sender)
      (ok pid)
    )
  )
)

;; Cast a vote on an open proposal
(define-public (vote-on-proposal (proposal-id uint) (vote uint))
  (begin
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (asserts! (or (is-eq vote VOTE-YES)
                  (or (is-eq vote VOTE-NO)
                      (is-eq vote VOTE-ABSTAIN)))
              ERR-INVALID-INPUT)
    (let ((p (unwrap! (map-get? proposals { proposal-id: proposal-id })
                      ERR-PROPOSAL-NOT-FOUND)))
      (asserts! (not (get finalized p))                    ERR-PROPOSAL-CLOSED)
      (asserts! (<= stacks-block-height (get deadline p))  ERR-DEADLINE-PASSED)
      (asserts! (is-none (map-get? proposal-votes
                           { proposal-id: proposal-id, voter: tx-sender }))
                ERR-ALREADY-VOTED)
      (map-set proposal-votes
        { proposal-id: proposal-id, voter: tx-sender }
        { vote: vote, voted-at: stacks-block-height }
      )
      (map-set proposals { proposal-id: proposal-id }
        (merge p
          {
            yes-votes:     (if (is-eq vote VOTE-YES)
                              (+ (get yes-votes p) u1)
                              (get yes-votes p)),
            no-votes:      (if (is-eq vote VOTE-NO)
                              (+ (get no-votes p) u1)
                              (get no-votes p)),
            abstain-votes: (if (is-eq vote VOTE-ABSTAIN)
                              (+ (get abstain-votes p) u1)
                              (get abstain-votes p))
          }
        )
      )
      (bump-audit-count tx-sender)
      (ok true)
    )
  )
)

;; Finalize a proposal after its deadline (any registered member can trigger)
(define-public (finalize-proposal (proposal-id uint))
  (begin
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (let ((p (unwrap! (map-get? proposals { proposal-id: proposal-id })
                      ERR-PROPOSAL-NOT-FOUND)))
      (asserts! (not (get finalized p))                ERR-PROPOSAL-CLOSED)
      (asserts! (> stacks-block-height (get deadline p)) ERR-DEADLINE-NOT-PASSED)
      (let (
        (total   (+ (+ (get yes-votes p) (get no-votes p)) (get abstain-votes p)))
        (quorum  (calc-quorum-needed))
        (yes-cnt (get yes-votes p))
        (no-cnt  (get no-votes p))
      )
        (let ((passed (and (>= total quorum) (> yes-cnt no-cnt))))
          (map-set proposals { proposal-id: proposal-id }
            (merge p { finalized: true, passed: passed })
          )
          (bump-audit-count tx-sender)
          (ok passed)
        )
      )
    )
  )
)

;; =========================================================
;; TENURE REVIEWS
;; =========================================================

;; Submit a tenure review case (chair level or above)
(define-public (submit-tenure-review
    (candidate      principal)
    (candidate-name (string-ascii 128))
    (department     (string-ascii 64))
    (duration       uint)
  )
  (begin
    (asserts! (is-registered tx-sender)           ERR-NOT-REGISTERED)
    (asserts! (has-min-role tx-sender ROLE-CHAIR) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq candidate tx-sender))   ERR-SELF-REVIEW)
    (asserts! (> (len candidate-name) u0)         ERR-INVALID-INPUT)
    (asserts! (> (len department) u0)             ERR-INVALID-INPUT)
    (asserts! (>= duration MIN-TENURE-DURATION)   ERR-INVALID-INPUT)
    (let ((rid (+ (var-get tenure-count) u1)))
      (map-set tenure-reviews { review-id: rid }
        {
          candidate:      candidate,
          candidate-name: candidate-name,
          department:     department,
          submitted-by:   tx-sender,
          created-at:     stacks-block-height,
          deadline:       (+ stacks-block-height duration),
          approve-count:  u0,
          reject-count:   u0,
          defer-count:    u0,
          finalized:      false,
          outcome:        u0
        }
      )
      (var-set tenure-count rid)
      (bump-audit-count tx-sender)
      (ok rid)
    )
  )
)

;; Submit a tenure verdict (chair level or above, not the candidate themselves)
(define-public (submit-tenure-verdict
    (review-id  uint)
    (verdict    uint)
    (notes-hash (buff 32))
  )
  (begin
    (asserts! (is-registered tx-sender)           ERR-NOT-REGISTERED)
    (asserts! (has-min-role tx-sender ROLE-CHAIR) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq verdict VERDICT-APPROVE)
                  (or (is-eq verdict VERDICT-REJECT)
                      (is-eq verdict VERDICT-DEFER)))
              ERR-INVALID-INPUT)
    (let ((r (unwrap! (map-get? tenure-reviews { review-id: review-id })
                      ERR-TENURE-NOT-FOUND)))
      (asserts! (not (get finalized r))                    ERR-TENURE-CLOSED)
      (asserts! (<= stacks-block-height (get deadline r))  ERR-DEADLINE-PASSED)
      (asserts! (not (is-eq tx-sender (get candidate r)))  ERR-SELF-REVIEW)
      (asserts! (is-none (map-get? tenure-review-votes
                           { review-id: review-id, reviewer: tx-sender }))
                ERR-ALREADY-REVIEWED)
      (map-set tenure-review-votes
        { review-id: review-id, reviewer: tx-sender }
        { verdict: verdict, notes-hash: notes-hash, reviewed-at: stacks-block-height }
      )
      (map-set tenure-reviews { review-id: review-id }
        (merge r
          {
            approve-count: (if (is-eq verdict VERDICT-APPROVE)
                              (+ (get approve-count r) u1)
                              (get approve-count r)),
            reject-count:  (if (is-eq verdict VERDICT-REJECT)
                              (+ (get reject-count r) u1)
                              (get reject-count r)),
            defer-count:   (if (is-eq verdict VERDICT-DEFER)
                              (+ (get defer-count r) u1)
                              (get defer-count r))
          }
        )
      )
      (bump-audit-count tx-sender)
      (ok true)
    )
  )
)

;; Finalize a tenure review after its deadline (dean or above)
(define-public (finalize-tenure-review (review-id uint))
  (begin
    (asserts! (is-registered tx-sender)          ERR-NOT-REGISTERED)
    (asserts! (has-min-role tx-sender ROLE-DEAN) ERR-NOT-AUTHORIZED)
    (let ((r (unwrap! (map-get? tenure-reviews { review-id: review-id })
                      ERR-TENURE-NOT-FOUND)))
      (asserts! (not (get finalized r))               ERR-TENURE-CLOSED)
      (asserts! (> stacks-block-height (get deadline r)) ERR-DEADLINE-NOT-PASSED)
      (let (
        (a  (get approve-count r))
        (rj (get reject-count r))
        (d  (get defer-count r))
        (outcome
          (if (and (> a rj) (> a d))
            VERDICT-APPROVE
            (if (and (> rj a) (> rj d))
              VERDICT-REJECT
              VERDICT-DEFER
            )
          )
        )
      )
        (map-set tenure-reviews { review-id: review-id }
          (merge r { finalized: true, outcome: outcome })
        )
        (bump-audit-count tx-sender)
        (ok outcome)
      )
    )
  )
)

;; =========================================================
;; INSTITUTIONAL MANDATES
;; =========================================================

;; Issue an institutional mandate (dean or above)
(define-public (issue-mandate
    (title         (string-ascii 128))
    (directive     (string-ascii 512))
    (required-role uint)
    (duration      uint)
  )
  (begin
    (asserts! (is-registered tx-sender)          ERR-NOT-REGISTERED)
    (asserts! (has-min-role tx-sender ROLE-DEAN) ERR-NOT-AUTHORIZED)
    (asserts! (validate-role required-role)      ERR-INVALID-ROLE)
    (asserts! (> (len title) u0)                 ERR-INVALID-INPUT)
    (asserts! (> (len directive) u0)             ERR-INVALID-INPUT)
    (asserts! (>= duration MIN-MANDATE-DURATION) ERR-INVALID-INPUT)
    (let ((mid (+ (var-get mandate-count) u1)))
      (map-set mandates { mandate-id: mid }
        {
          issuer:            tx-sender,
          title:             title,
          directive:         directive,
          required-role:     required-role,
          created-at:        stacks-block-height,
          deadline:          (+ stacks-block-height duration),
          endorsement-count: u0,
          objection-count:   u0,
          finalized:         false,
          adopted:           false
        }
      )
      (var-set mandate-count mid)
      (bump-audit-count tx-sender)
      (ok mid)
    )
  )
)

;; Respond to a mandate with an endorsement or objection
(define-public (respond-to-mandate (mandate-id uint) (endorse bool))
  (begin
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (let ((m (unwrap! (map-get? mandates { mandate-id: mandate-id })
                      ERR-MANDATE-NOT-FOUND)))
      (asserts! (not (get finalized m))                        ERR-MANDATE-CLOSED)
      (asserts! (<= stacks-block-height (get deadline m))      ERR-DEADLINE-PASSED)
      (asserts! (>= (get-role tx-sender) (get required-role m)) ERR-NOT-AUTHORIZED)
      (asserts! (is-none (map-get? mandate-responses
                           { mandate-id: mandate-id, responder: tx-sender }))
                ERR-ALREADY-ENDORSED)
      (map-set mandate-responses
        { mandate-id: mandate-id, responder: tx-sender }
        { endorsed: endorse, responded-at: stacks-block-height }
      )
      (map-set mandates { mandate-id: mandate-id }
        (merge m
          {
            endorsement-count: (if endorse
                                  (+ (get endorsement-count m) u1)
                                  (get endorsement-count m)),
            objection-count:   (if (not endorse)
                                  (+ (get objection-count m) u1)
                                  (get objection-count m))
          }
        )
      )
      (bump-audit-count tx-sender)
      (ok true)
    )
  )
)

;; Finalize a mandate after its deadline (provost or owner)
(define-public (finalize-mandate (mandate-id uint))
  (begin
    (asserts! (or (is-owner tx-sender) (has-min-role tx-sender ROLE-PROVOST))
              ERR-NOT-AUTHORIZED)
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (let ((m (unwrap! (map-get? mandates { mandate-id: mandate-id })
                      ERR-MANDATE-NOT-FOUND)))
      (asserts! (not (get finalized m))               ERR-MANDATE-CLOSED)
      (asserts! (> stacks-block-height (get deadline m)) ERR-DEADLINE-NOT-PASSED)
      (let ((adopted (> (get endorsement-count m) (get objection-count m))))
        (map-set mandates { mandate-id: mandate-id }
          (merge m { finalized: true, adopted: adopted })
        )
        (bump-audit-count tx-sender)
        (ok adopted)
      )
    )
  )
)

;; =========================================================
;; READ-ONLY FUNCTIONS
;; =========================================================

;; Get faculty member details
(define-read-only (get-faculty (member principal))
  (map-get? faculty-registry { member: member })
)

;; Get the total number of registered active faculty
(define-read-only (get-faculty-count)
  (var-get faculty-count)
)

;; Get proposal details by ID
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

;; Get the total number of proposals created
(define-read-only (get-proposal-count)
  (var-get proposal-count)
)

;; Get a specific vote cast by a member on a proposal
(define-read-only (get-proposal-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

;; Check if a proposal has met the quorum threshold (preview only)
(define-read-only (proposal-meets-quorum (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (>= (+ (+ (get yes-votes p) (get no-votes p)) (get abstain-votes p))
          (calc-quorum-needed))
    false
  )
)

;; Get tenure review details by ID
(define-read-only (get-tenure-review (review-id uint))
  (map-get? tenure-reviews { review-id: review-id })
)

;; Get the total number of tenure reviews submitted
(define-read-only (get-tenure-count)
  (var-get tenure-count)
)

;; Get a specific committee member's verdict on a tenure review
(define-read-only (get-tenure-verdict (review-id uint) (reviewer principal))
  (map-get? tenure-review-votes { review-id: review-id, reviewer: reviewer })
)

;; Get mandate details by ID
(define-read-only (get-mandate (mandate-id uint))
  (map-get? mandates { mandate-id: mandate-id })
)

;; Get the total number of mandates issued
(define-read-only (get-mandate-count)
  (var-get mandate-count)
)

;; Get a specific member's response to a mandate
(define-read-only (get-mandate-response (mandate-id uint) (responder principal))
  (map-get? mandate-responses { mandate-id: mandate-id, responder: responder })
)

;; Get the audit action count for any principal
(define-read-only (get-audit-count (actor principal))
  (default-to { count: u0 } (map-get? audit-log-count { actor: actor }))
)

;; Get the current quorum threshold (number of votes needed)
(define-read-only (get-quorum-needed)
  (calc-quorum-needed)
)

;; Check whether the voting window is still open for a proposal
(define-read-only (is-proposal-open (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (and (not (get finalized p))
           (<= stacks-block-height (get deadline p)))
    false
  )
)

;; Check whether the review window is still open for a tenure case
(define-read-only (is-tenure-review-open (review-id uint))
  (match (map-get? tenure-reviews { review-id: review-id })
    r (and (not (get finalized r))
           (<= stacks-block-height (get deadline r)))
    false
  )
)

;; Check whether the response window is still open for a mandate
(define-read-only (is-mandate-open (mandate-id uint))
  (match (map-get? mandates { mandate-id: mandate-id })
    m (and (not (get finalized m))
           (<= stacks-block-height (get deadline m)))
    false
  )
)

;; Get the contract deployer (owner)
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)
