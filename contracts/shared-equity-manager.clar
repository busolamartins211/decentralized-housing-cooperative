;; Shared Equity Manager
;; Manages equity calculations and ownership transitions for housing cooperatives

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u401))
(define-constant err-not-found (err u404))
(define-constant err-invalid-amount (err u400))
(define-constant err-insufficient-equity (err u402))
(define-constant err-transfer-pending (err u405))
(define-constant err-affordability-limit (err u406))

;; Data Variables
(define-data-var total-properties uint u0)
(define-data-var total-equity-value uint u0)
(define-data-var affordability-cap-percentage uint u30) ;; 30% max appreciation annually
(define-data-var platform-fee-percentage uint u2) ;; 2% transaction fee

;; Data Maps
(define-map properties (string-ascii 50) {
    property-address: (string-ascii 200),
    total-units: uint,
    purchase-price: uint,
    current-market-value: uint,
    last-appraisal-date: uint,
    appreciation-cap: uint, ;; percentage
    affordability-covenant: bool,
    property-type: (string-ascii 30), ;; "limited-equity", "market-rate", "community-land-trust"
    created-at: uint
})

(define-map member-equity {property-id: (string-ascii 50), member: principal} {
    initial-investment: uint,
    monthly-payments: uint,
    total-paid: uint,
    equity-share-percentage: uint, ;; percentage of total property equity
    move-in-date: uint,
    current-equity-value: uint,
    pending-transfer: bool,
    last-updated: uint
})

(define-map equity-transfers uint {
    property-id: (string-ascii 50),
    from-member: principal,
    to-member: principal,
    equity-amount: uint,
    transfer-price: uint,
    right-of-first-refusal-exercised: bool,
    status: (string-ascii 20), ;; "pending", "approved", "completed", "cancelled"
    initiated-at: uint,
    approval-deadline: uint
})

(define-map affordability-restrictions {property-id: (string-ascii 50), restriction-type: (string-ascii 30)} {
    max-income-limit: uint, ;; annual income limit for buyers
    max-sale-price: uint, ;; calculated based on affordability formula
    resale-formula: (string-ascii 100), ;; "purchase-price + improvements + limited-appreciation"
    income-verification-required: bool,
    community-approval-required: bool
})

(define-map property-improvements {property-id: (string-ascii 50), improvement-id: uint} {
    member-responsible: principal,
    improvement-type: (string-ascii 50), ;; "capital", "maintenance", "aesthetic"
    cost-amount: uint,
    equity-increase: uint, ;; how much this adds to property value
    approval-status: (string-ascii 20),
    completion-date: uint
})

(define-map buyout-calculations {property-id: (string-ascii 50), member: principal} {
    initial-equity: uint,
    appreciation-amount: uint,
    improvement-credits: uint,
    total-buyout-value: uint,
    affordability-adjusted-value: uint,
    calculation-date: uint,
    valid-until: uint
})

;; ID counters
(define-data-var next-transfer-id uint u1)
(define-data-var next-improvement-id uint u1)

;; Read-only functions
(define-read-only (get-property (property-id (string-ascii 50)))
    (map-get? properties property-id)
)

(define-read-only (get-member-equity (property-id (string-ascii 50)) (member principal))
    (map-get? member-equity {property-id: property-id, member: member})
)

(define-read-only (get-equity-transfer (transfer-id uint))
    (map-get? equity-transfers transfer-id)
)

(define-read-only (get-affordability-restrictions (property-id (string-ascii 50)) (restriction-type (string-ascii 30)))
    (map-get? affordability-restrictions {property-id: property-id, restriction-type: restriction-type})
)

(define-read-only (get-property-improvement (property-id (string-ascii 50)) (improvement-id uint))
    (map-get? property-improvements {property-id: property-id, improvement-id: improvement-id})
)

(define-read-only (get-buyout-calculation (property-id (string-ascii 50)) (member principal))
    (map-get? buyout-calculations {property-id: property-id, member: member})
)

(define-read-only (get-equity-stats)
    {
        total-properties: (var-get total-properties),
        total-equity-value: (var-get total-equity-value),
        affordability-cap-percentage: (var-get affordability-cap-percentage),
        platform-fee-percentage: (var-get platform-fee-percentage),
        next-transfer-id: (var-get next-transfer-id)
    }
)

(define-read-only (calculate-current-equity (property-id (string-ascii 50)) (member principal))
    (match (map-get? member-equity {property-id: property-id, member: member})
        equity-info (match (map-get? properties property-id)
            property-info (let (
                (base-equity (get total-paid equity-info))
                (property-appreciation (- (get current-market-value property-info) (get purchase-price property-info)))
                (member-share (get equity-share-percentage equity-info))
                (appreciation-share (/ (* property-appreciation member-share) u100))
                (cap-limit (/ (* base-equity (var-get affordability-cap-percentage)) u100))
                (capped-appreciation (if (get affordability-covenant property-info)
                                        (if (< appreciation-share cap-limit) appreciation-share cap-limit)
                                        appreciation-share))
            )
            {
                base-equity: base-equity,
                appreciation-share: capped-appreciation,
                total-current-equity: (+ base-equity capped-appreciation),
                equity-share-percentage: member-share,
                property-value: (get current-market-value property-info)
            })
            {
                base-equity: u0,
                appreciation-share: u0,
                total-current-equity: u0,
                equity-share-percentage: u0,
                property-value: u0
            })
        {
            base-equity: u0,
            appreciation-share: u0,
            total-current-equity: u0,
            equity-share-percentage: u0,
            property-value: u0
        }
    )
)

;; Public functions
(define-public (register-property
    (property-id (string-ascii 50))
    (property-address (string-ascii 200))
    (total-units uint)
    (purchase-price uint)
    (property-type (string-ascii 30))
    (affordability-covenant bool))
    (let ((property-data {
        property-address: property-address,
        total-units: total-units,
        purchase-price: purchase-price,
        current-market-value: purchase-price,
        last-appraisal-date: stacks-block-height,
        appreciation-cap: (var-get affordability-cap-percentage),
        affordability-covenant: affordability-covenant,
        property-type: property-type,
        created-at: stacks-block-height
    }))
    (asserts! (is-none (map-get? properties property-id)) err-not-found)
    (asserts! (> purchase-price u0) err-invalid-amount)
    (asserts! (> total-units u0) err-invalid-amount)
    
    (map-set properties property-id property-data)
    (var-set total-properties (+ (var-get total-properties) u1))
    (var-set total-equity-value (+ (var-get total-equity-value) purchase-price))
    
    ;; Set affordability restrictions for limited equity cooperatives
    (if affordability-covenant
        (map-set affordability-restrictions {property-id: property-id, restriction-type: "income-limit"} {
            max-income-limit: (* purchase-price u3), ;; 3x property value as income limit
            max-sale-price: purchase-price,
            resale-formula: "purchase-price + improvements + capped-appreciation",
            income-verification-required: true,
            community-approval-required: true
        })
        true)
    
    (print {action: "property-registered", property-id: property-id, address: property-address, price: purchase-price})
    (ok true))
)

(define-public (add-member-equity
    (property-id (string-ascii 50))
    (member principal)
    (initial-investment uint)
    (equity-share-percentage uint))
    (let ((property-info (unwrap! (map-get? properties property-id) err-not-found))
          (equity-data {
            initial-investment: initial-investment,
            monthly-payments: u0,
            total-paid: initial-investment,
            equity-share-percentage: equity-share-percentage,
            move-in-date: stacks-block-height,
            current-equity-value: initial-investment,
            pending-transfer: false,
            last-updated: stacks-block-height
          }))
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (asserts! (is-none (map-get? member-equity {property-id: property-id, member: member})) err-not-found)
    (asserts! (> initial-investment u0) err-invalid-amount)
    (asserts! (and (> equity-share-percentage u0) (<= equity-share-percentage u100)) err-invalid-amount)
    
    (map-set member-equity {property-id: property-id, member: member} equity-data)
    (print {action: "member-equity-added", property-id: property-id, member: member, investment: initial-investment})
    (ok true))
)

(define-public (record-monthly-payment
    (property-id (string-ascii 50))
    (payment-amount uint))
    (let ((equity-info (unwrap! (map-get? member-equity {property-id: property-id, member: tx-sender}) err-not-found)))
    (asserts! (> payment-amount u0) err-invalid-amount)
    
    (map-set member-equity {property-id: property-id, member: tx-sender}
        (merge equity-info {
            monthly-payments: (+ (get monthly-payments equity-info) payment-amount),
            total-paid: (+ (get total-paid equity-info) payment-amount),
            last-updated: stacks-block-height
        }))
    
    (print {action: "monthly-payment-recorded", property-id: property-id, member: tx-sender, amount: payment-amount})
    (ok true))
)

(define-public (initiate-equity-transfer
    (property-id (string-ascii 50))
    (to-member principal)
    (asking-price uint))
    (let ((equity-info (unwrap! (map-get? member-equity {property-id: property-id, member: tx-sender}) err-not-found))
          (property-info (unwrap! (map-get? properties property-id) err-not-found))
          (current-equity (calculate-current-equity property-id tx-sender))
          (transfer-id (var-get next-transfer-id))
          (transfer-data {
            property-id: property-id,
            from-member: tx-sender,
            to-member: to-member,
            equity-amount: (get total-current-equity current-equity),
            transfer-price: asking-price,
            right-of-first-refusal-exercised: false,
            status: "pending",
            initiated-at: stacks-block-height,
            approval-deadline: (+ stacks-block-height u2016) ;; ~2 weeks
          }))
    (asserts! (not (get pending-transfer equity-info)) err-transfer-pending)
    (asserts! (> asking-price u0) err-invalid-amount)
    
    ;; Check affordability restrictions
    (if (get affordability-covenant property-info)
        (let ((restriction-info (unwrap! (map-get? affordability-restrictions {property-id: property-id, restriction-type: "income-limit"}) err-not-found)))
            (asserts! (<= asking-price (get max-sale-price restriction-info)) err-affordability-limit)
            true)
        true)
    
    ;; Mark equity as pending transfer
    (map-set member-equity {property-id: property-id, member: tx-sender}
        (merge equity-info {pending-transfer: true}))
    
    (map-set equity-transfers transfer-id transfer-data)
    (var-set next-transfer-id (+ transfer-id u1))
    
    (print {action: "equity-transfer-initiated", transfer-id: transfer-id, from: tx-sender, to: to-member})
    (ok transfer-id))
)

(define-public (approve-equity-transfer (transfer-id uint))
    (let ((transfer-info (unwrap! (map-get? equity-transfers transfer-id) err-not-found))
          (property-info (unwrap! (map-get? properties (get property-id transfer-info)) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (asserts! (is-eq (get status transfer-info) "pending") err-invalid-amount)
    (asserts! (< stacks-block-height (get approval-deadline transfer-info)) err-invalid-amount)
    
    (map-set equity-transfers transfer-id (merge transfer-info {status: "approved"}))
    (print {action: "equity-transfer-approved", transfer-id: transfer-id})
    (ok true))
)

(define-public (complete-equity-transfer (transfer-id uint))
    (let ((transfer-info (unwrap! (map-get? equity-transfers transfer-id) err-not-found))
          (from-equity (unwrap! (map-get? member-equity {property-id: (get property-id transfer-info), member: (get from-member transfer-info)}) err-not-found))
          (platform-fee (/ (* (get transfer-price transfer-info) (var-get platform-fee-percentage)) u100))
          (net-proceeds (- (get transfer-price transfer-info) platform-fee)))
    (asserts! (is-eq (get status transfer-info) "approved") err-unauthorized)
    
    ;; Transfer equity to new member
    (map-set member-equity {property-id: (get property-id transfer-info), member: (get to-member transfer-info)} {
        initial-investment: (get transfer-price transfer-info),
        monthly-payments: u0,
        total-paid: (get transfer-price transfer-info),
        equity-share-percentage: (get equity-share-percentage from-equity),
        move-in-date: stacks-block-height,
        current-equity-value: (get equity-amount transfer-info),
        pending-transfer: false,
        last-updated: stacks-block-height
    })
    
    ;; Remove old member's equity
    (map-delete member-equity {property-id: (get property-id transfer-info), member: (get from-member transfer-info)})
    
    ;; Complete the transfer
    (map-set equity-transfers transfer-id (merge transfer-info {status: "completed"}))
    
    ;; Simulate payment to seller (print for testnet)
    (print {action: "equity-transfer-completed", transfer-id: transfer-id, 
           seller-proceeds: net-proceeds, platform-fee: platform-fee})
    (ok true))
)

(define-public (calculate-buyout-value
    (property-id (string-ascii 50))
    (member principal))
    (let ((equity-info (unwrap! (map-get? member-equity {property-id: property-id, member: member}) err-not-found))
          (property-info (unwrap! (map-get? properties property-id) err-not-found))
          (current-equity (calculate-current-equity property-id member))
          (buyout-data {
            initial-equity: (get initial-investment equity-info),
            appreciation-amount: (get appreciation-share current-equity),
            improvement-credits: u0, ;; Could be calculated from improvements
            total-buyout-value: (get total-current-equity current-equity),
            affordability-adjusted-value: (if (get affordability-covenant property-info)
                                            (get total-current-equity current-equity)
                                            (get total-current-equity current-equity)),
            calculation-date: stacks-block-height,
            valid-until: (+ stacks-block-height u1008) ;; Valid for ~1 week
          }))
    
    (map-set buyout-calculations {property-id: property-id, member: member} buyout-data)
    (print {action: "buyout-calculated", property-id: property-id, member: member, value: (get total-buyout-value buyout-data)})
    (ok (get total-buyout-value buyout-data)))
)

(define-public (update-property-value
    (property-id (string-ascii 50))
    (new-market-value uint))
    (let ((property-info (unwrap! (map-get? properties property-id) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (asserts! (> new-market-value u0) err-invalid-amount)
    
    (map-set properties property-id
        (merge property-info {
            current-market-value: new-market-value,
            last-appraisal-date: stacks-block-height
        }))
    
    (print {action: "property-value-updated", property-id: property-id, new-value: new-market-value})
    (ok true))
)

(define-public (record-property-improvement
    (property-id (string-ascii 50))
    (improvement-type (string-ascii 50))
    (cost-amount uint)
    (equity-increase uint))
    (let ((member-info (unwrap! (map-get? member-equity {property-id: property-id, member: tx-sender}) err-not-found))
          (improvement-id (var-get next-improvement-id))
          (improvement-data {
            member-responsible: tx-sender,
            improvement-type: improvement-type,
            cost-amount: cost-amount,
            equity-increase: equity-increase,
            approval-status: "pending",
            completion-date: stacks-block-height
          }))
    (asserts! (> cost-amount u0) err-invalid-amount)
    
    (map-set property-improvements {property-id: property-id, improvement-id: improvement-id} improvement-data)
    (var-set next-improvement-id (+ improvement-id u1))
    
    (print {action: "improvement-recorded", property-id: property-id, improvement-id: improvement-id, cost: cost-amount})
    (ok improvement-id))
)

(define-public (update-affordability-cap (new-cap uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (and (>= new-cap u5) (<= new-cap u100)) err-invalid-amount)
        (var-set affordability-cap-percentage new-cap)
        (ok true))
)

(define-public (exercise-right-of-first-refusal (transfer-id uint))
    (let ((transfer-info (unwrap! (map-get? equity-transfers transfer-id) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (asserts! (is-eq (get status transfer-info) "pending") err-invalid-amount)
    
    (map-set equity-transfers transfer-id
        (merge transfer-info {
            right-of-first-refusal-exercised: true,
            to-member: contract-owner ;; Community purchases the equity
        }))
    
    (print {action: "right-of-first-refusal-exercised", transfer-id: transfer-id})
    (ok true))
)

;; title: shared-equity-manager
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

