;; Cooperative Governance System
;; Manages democratic decision-making for housing cooperatives with resident voting

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u401))
(define-constant err-not-found (err u404))
(define-constant err-invalid-amount (err u400))
(define-constant err-already-exists (err u409))
(define-constant err-voting-closed (err u410))
(define-constant err-already-voted (err u411))
(define-constant err-not-member (err u412))

;; Data Variables
(define-data-var total-cooperatives uint u0)
(define-data-var total-members uint u0)
(define-data-var total-proposals uint u0)
(define-data-var min-voting-period uint u1008) ;; ~7 days in blocks

;; Data Maps
(define-map cooperatives (string-ascii 50) {
    admin: principal,
    name: (string-ascii 100),
    total-units: uint,
    occupied-units: uint,
    member-count: uint,
    voting-threshold: uint, ;; percentage required for passage (e.g., 67 = 67%)
    quorum-required: uint, ;; minimum participation percentage
    created-at: uint,
    active: bool
})

(define-map members {coop-id: (string-ascii 50), member: principal} {
    unit-number: uint,
    membership-date: uint,
    voting-power: uint, ;; usually 1, could vary by equity share
    active-member: bool,
    committee-roles: (string-ascii 200), ;; "maintenance,finance,social"
    contact-info: (string-ascii 100)
})

(define-map proposals uint {
    coop-id: (string-ascii 50),
    proposer: principal,
    title: (string-ascii 150),
    description: (string-ascii 500),
    proposal-type: (string-ascii 30), ;; "maintenance", "finance", "governance", "bylaw-change"
    budget-amount: uint,
    voting-deadline: uint,
    votes-for: uint,
    votes-against: uint,
    votes-abstain: uint,
    total-eligible-voters: uint,
    status: (string-ascii 20), ;; "active", "passed", "rejected", "executed"
    created-at: uint
})

(define-map member-votes {proposal-id: uint, member: principal} {
    vote-choice: (string-ascii 10), ;; "for", "against", "abstain"
    vote-weight: uint,
    vote-timestamp: uint,
    comment: (string-ascii 200)
})

(define-map maintenance-requests uint {
    coop-id: (string-ascii 50),
    requestor: principal,
    unit-number: uint,
    issue-type: (string-ascii 50), ;; "plumbing", "electrical", "hvac", "structural"
    description: (string-ascii 300),
    priority-level: (string-ascii 10), ;; "low", "medium", "high", "emergency"
    estimated-cost: uint,
    status: (string-ascii 20), ;; "submitted", "approved", "in-progress", "completed"
    assigned-to: principal,
    created-at: uint,
    completed-at: uint
})

(define-map community-assessments {coop-id: (string-ascii 50), period: (string-ascii 20)} {
    base-assessment: uint, ;; monthly assessment per unit
    special-assessment: uint, ;; one-time assessment if any
    total-collected: uint,
    total-due: uint,
    assessment-period: (string-ascii 20), ;; "2024-01", "2024-Q1", etc.
    due-date: uint,
    approved-by-vote: bool
})

;; ID counters
(define-data-var next-proposal-id uint u1)
(define-data-var next-maintenance-id uint u1)

;; Read-only functions
(define-read-only (get-cooperative (coop-id (string-ascii 50)))
    (map-get? cooperatives coop-id)
)

(define-read-only (get-member (coop-id (string-ascii 50)) (member principal))
    (map-get? members {coop-id: coop-id, member: member})
)

(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

(define-read-only (get-member-vote (proposal-id uint) (member principal))
    (map-get? member-votes {proposal-id: proposal-id, member: member})
)

(define-read-only (get-maintenance-request (request-id uint))
    (map-get? maintenance-requests request-id)
)

(define-read-only (get-community-assessment (coop-id (string-ascii 50)) (period (string-ascii 20)))
    (map-get? community-assessments {coop-id: coop-id, period: period})
)

(define-read-only (get-governance-stats)
    {
        total-cooperatives: (var-get total-cooperatives),
        total-members: (var-get total-members),
        total-proposals: (var-get total-proposals),
        min-voting-period: (var-get min-voting-period),
        next-proposal-id: (var-get next-proposal-id)
    }
)

(define-read-only (calculate-voting-results (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal-info (let (
            (total-votes (+ (get votes-for proposal-info) (+ (get votes-against proposal-info) (get votes-abstain proposal-info))))
            (participation-rate (if (> (get total-eligible-voters proposal-info) u0)
                                   (/ (* total-votes u100) (get total-eligible-voters proposal-info))
                                   u0))
            (approval-rate (if (> total-votes u0)
                             (/ (* (get votes-for proposal-info) u100) total-votes)
                             u0))
        )
        {
            total-votes: total-votes,
            participation-rate: participation-rate,
            approval-rate: approval-rate,
            votes-for: (get votes-for proposal-info),
            votes-against: (get votes-against proposal-info),
            votes-abstain: (get votes-abstain proposal-info),
            eligible-voters: (get total-eligible-voters proposal-info)
        })
        {
            total-votes: u0,
            participation-rate: u0,
            approval-rate: u0,
            votes-for: u0,
            votes-against: u0,
            votes-abstain: u0,
            eligible-voters: u0
        }
    )
)

;; Public functions
(define-public (register-cooperative
    (coop-id (string-ascii 50))
    (name (string-ascii 100))
    (total-units uint)
    (voting-threshold uint)
    (quorum-required uint))
    (let ((coop-data {
        admin: tx-sender,
        name: name,
        total-units: total-units,
        occupied-units: u0,
        member-count: u0,
        voting-threshold: voting-threshold,
        quorum-required: quorum-required,
        created-at: stacks-block-height,
        active: true
    }))
    (asserts! (is-none (map-get? cooperatives coop-id)) err-already-exists)
    (asserts! (> total-units u0) err-invalid-amount)
    (asserts! (and (>= voting-threshold u51) (<= voting-threshold u100)) err-invalid-amount)
    (asserts! (and (>= quorum-required u25) (<= quorum-required u100)) err-invalid-amount)
    
    (map-set cooperatives coop-id coop-data)
    (var-set total-cooperatives (+ (var-get total-cooperatives) u1))
    (ok true))
)

(define-public (add-member
    (coop-id (string-ascii 50))
    (new-member principal)
    (unit-number uint)
    (committee-roles (string-ascii 200)))
    (let ((coop-info (unwrap! (map-get? cooperatives coop-id) err-not-found))
          (member-data {
            unit-number: unit-number,
            membership-date: stacks-block-height,
            voting-power: u1,
            active-member: true,
            committee-roles: committee-roles,
            contact-info: ""
          }))
    (asserts! (is-eq tx-sender (get admin coop-info)) err-unauthorized)
    (asserts! (is-none (map-get? members {coop-id: coop-id, member: new-member})) err-already-exists)
    (asserts! (<= unit-number (get total-units coop-info)) err-invalid-amount)
    
    (map-set members {coop-id: coop-id, member: new-member} member-data)
    
    ;; Update cooperative member count
    (map-set cooperatives coop-id
        (merge coop-info {
            member-count: (+ (get member-count coop-info) u1),
            occupied-units: (+ (get occupied-units coop-info) u1)
        }))
    
    (var-set total-members (+ (var-get total-members) u1))
    (ok true))
)

(define-public (create-proposal
    (coop-id (string-ascii 50))
    (title (string-ascii 150))
    (description (string-ascii 500))
    (proposal-type (string-ascii 30))
    (budget-amount uint)
    (voting-duration uint))
    (let ((coop-info (unwrap! (map-get? cooperatives coop-id) err-not-found))
          (member-info (unwrap! (map-get? members {coop-id: coop-id, member: tx-sender}) err-not-member))
          (proposal-id (var-get next-proposal-id))
          (proposal-data {
            coop-id: coop-id,
            proposer: tx-sender,
            title: title,
            description: description,
            proposal-type: proposal-type,
            budget-amount: budget-amount,
            voting-deadline: (+ stacks-block-height (if (> voting-duration (var-get min-voting-period)) voting-duration (var-get min-voting-period))),
            votes-for: u0,
            votes-against: u0,
            votes-abstain: u0,
            total-eligible-voters: (get member-count coop-info),
            status: "active",
            created-at: stacks-block-height
          }))
    (asserts! (get active-member member-info) err-not-member)
    (asserts! (> voting-duration u0) err-invalid-amount)
    
    (map-set proposals proposal-id proposal-data)
    (var-set next-proposal-id (+ proposal-id u1))
    (var-set total-proposals (+ (var-get total-proposals) u1))
    
    (print {action: "proposal-created", proposal-id: proposal-id, coop: coop-id, proposer: tx-sender})
    (ok proposal-id))
)

(define-public (cast-vote
    (proposal-id uint)
    (vote-choice (string-ascii 10))
    (comment (string-ascii 200)))
    (let ((proposal-info (unwrap! (map-get? proposals proposal-id) err-not-found))
          (member-info (unwrap! (map-get? members {coop-id: (get coop-id proposal-info), member: tx-sender}) err-not-member))
          (vote-data {
            vote-choice: vote-choice,
            vote-weight: (get voting-power member-info),
            vote-timestamp: stacks-block-height,
            comment: comment
          }))
    (asserts! (get active-member member-info) err-not-member)
    (asserts! (is-eq (get status proposal-info) "active") err-voting-closed)
    (asserts! (< stacks-block-height (get voting-deadline proposal-info)) err-voting-closed)
    (asserts! (is-none (map-get? member-votes {proposal-id: proposal-id, member: tx-sender})) err-already-voted)
    (asserts! (or (is-eq vote-choice "for") (or (is-eq vote-choice "against") (is-eq vote-choice "abstain"))) err-invalid-amount)
    
    ;; Record the vote
    (map-set member-votes {proposal-id: proposal-id, member: tx-sender} vote-data)
    
    ;; Update proposal vote counts
    (let ((vote-weight (get voting-power member-info)))
        (if (is-eq vote-choice "for")
            (map-set proposals proposal-id
                (merge proposal-info {votes-for: (+ (get votes-for proposal-info) vote-weight)}))
            (if (is-eq vote-choice "against")
                (map-set proposals proposal-id
                    (merge proposal-info {votes-against: (+ (get votes-against proposal-info) vote-weight)}))
                (map-set proposals proposal-id
                    (merge proposal-info {votes-abstain: (+ (get votes-abstain proposal-info) vote-weight)})))))
    
    (print {action: "vote-cast", proposal-id: proposal-id, voter: tx-sender, choice: vote-choice})
    (ok true))
)

(define-public (finalize-proposal (proposal-id uint))
    (let ((proposal-info (unwrap! (map-get? proposals proposal-id) err-not-found))
          (coop-info (unwrap! (map-get? cooperatives (get coop-id proposal-info)) err-not-found))
          (voting-results (calculate-voting-results proposal-id)))
    (asserts! (>= stacks-block-height (get voting-deadline proposal-info)) err-voting-closed)
    (asserts! (is-eq (get status proposal-info) "active") err-voting-closed)
    
    (let ((quorum-met (>= (get participation-rate voting-results) (get quorum-required coop-info)))
          (threshold-met (>= (get approval-rate voting-results) (get voting-threshold coop-info)))
          (final-status (if (and quorum-met threshold-met) "passed" "rejected")))
        
        (map-set proposals proposal-id (merge proposal-info {status: final-status}))
        
        (print {action: "proposal-finalized", proposal-id: proposal-id, status: final-status, 
               participation: (get participation-rate voting-results), approval: (get approval-rate voting-results)})
        (ok final-status)))
)

(define-public (submit-maintenance-request
    (coop-id (string-ascii 50))
    (unit-number uint)
    (issue-type (string-ascii 50))
    (description (string-ascii 300))
    (priority-level (string-ascii 10))
    (estimated-cost uint))
    (let ((member-info (unwrap! (map-get? members {coop-id: coop-id, member: tx-sender}) err-not-member))
          (request-id (var-get next-maintenance-id))
          (request-data {
            coop-id: coop-id,
            requestor: tx-sender,
            unit-number: unit-number,
            issue-type: issue-type,
            description: description,
            priority-level: priority-level,
            estimated-cost: estimated-cost,
            status: "submitted",
            assigned-to: contract-owner, ;; Default assignment
            created-at: stacks-block-height,
            completed-at: u0
          }))
    (asserts! (get active-member member-info) err-not-member)
    (asserts! (or (is-eq (get unit-number member-info) unit-number) 
                 (is-eq unit-number u0)) err-unauthorized) ;; Unit 0 for common area issues
    
    (map-set maintenance-requests request-id request-data)
    (var-set next-maintenance-id (+ request-id u1))
    
    (print {action: "maintenance-requested", request-id: request-id, coop: coop-id, requestor: tx-sender})
    (ok request-id))
)

(define-public (set-community-assessment
    (coop-id (string-ascii 50))
    (period (string-ascii 20))
    (base-assessment uint)
    (special-assessment uint)
    (due-date uint))
    (let ((coop-info (unwrap! (map-get? cooperatives coop-id) err-not-found))
          (assessment-data {
            base-assessment: base-assessment,
            special-assessment: special-assessment,
            total-collected: u0,
            total-due: (* (+ base-assessment special-assessment) (get member-count coop-info)),
            assessment-period: period,
            due-date: due-date,
            approved-by-vote: false
          }))
    (asserts! (is-eq tx-sender (get admin coop-info)) err-unauthorized)
    (asserts! (> base-assessment u0) err-invalid-amount)
    (asserts! (> due-date stacks-block-height) err-invalid-amount)
    
    (map-set community-assessments {coop-id: coop-id, period: period} assessment-data)
    (print {action: "assessment-set", coop: coop-id, period: period, amount: base-assessment})
    (ok true))
)

(define-public (update-member-status
    (coop-id (string-ascii 50))
    (member principal)
    (active bool))
    (let ((coop-info (unwrap! (map-get? cooperatives coop-id) err-not-found))
          (member-info (unwrap! (map-get? members {coop-id: coop-id, member: member}) err-not-found)))
    (asserts! (is-eq tx-sender (get admin coop-info)) err-unauthorized)
    
    (map-set members {coop-id: coop-id, member: member}
        (merge member-info {active-member: active}))
    
    (print {action: "member-status-updated", coop: coop-id, member: member, active: active})
    (ok true))
)

;; title: cooperative-governance-system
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

