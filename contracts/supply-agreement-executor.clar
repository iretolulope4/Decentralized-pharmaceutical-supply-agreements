;; Supply Agreement Executor Smart Contract
;; Manages pharmaceutical supply agreements with price escalation, delivery verification, and dispute resolution

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-agreement-expired (err u104))
(define-constant err-agreement-inactive (err u105))
(define-constant err-already-exists (err u106))
(define-constant err-delivery-failed (err u107))
(define-constant err-price-cap-exceeded (err u108))
(define-constant err-invalid-parameters (err u109))

;; Agreement Status
(define-constant status-active u1)
(define-constant status-paused u2)
(define-constant status-completed u3)
(define-constant status-terminated u4)

;; Delivery Status
(define-constant delivery-pending u1)
(define-constant delivery-confirmed u2)
(define-constant delivery-rejected u3)
(define-constant delivery-disputed u4)

;; Basis points for percentage calculations (10000 = 100%)
(define-constant bps-denominator u10000)

;; Data Variables
(define-data-var total-agreements-count uint u0)
(define-data-var total-deliveries-count uint u0)

;; Data Maps

;; Supply Agreement details
(define-map agreements
    { agreement-id: uint }
    {
        buyer: principal,
        supplier: principal,
        drug-name: (string-utf8 100),
        base-price: uint,
        price-escalation-rate: uint,
        max-price-cap: uint,
        total-quantity: uint,
        delivered-quantity: uint,
        agreement-start: uint,
        agreement-end: uint,
        status: uint,
        created-at: uint
    }
)

;; Delivery records
(define-map deliveries
    { agreement-id: uint, delivery-id: uint }
    {
        quantity: uint,
        quality-score: uint,
        delivery-date: uint,
        expected-date: uint,
        price-per-unit: uint,
        total-amount: uint,
        status: uint,
        verified-by: (optional principal)
    }
)

;; Price adjustment history
(define-map price-adjustments
    { agreement-id: uint, adjustment-id: uint }
    {
        old-price: uint,
        new-price: uint,
        adjustment-date: uint,
        reason: (string-ascii 50)
    }
)

;; Dispute records
(define-map disputes
    { agreement-id: uint, dispute-id: uint }
    {
        delivery-id: uint,
        raised-by: principal,
        reason: (string-utf8 200),
        status: uint,
        resolution: (optional (string-utf8 200)),
        created-at: uint,
        resolved-at: (optional uint)
    }
)

;; Performance metrics
(define-map supplier-performance
    { agreement-id: uint }
    {
        on-time-deliveries: uint,
        late-deliveries: uint,
        quality-average: uint,
        disputes-count: uint
    }
)

;; Counters
(define-map agreement-delivery-count
    { agreement-id: uint }
    { count: uint }
)

(define-map agreement-dispute-count
    { agreement-id: uint }
    { count: uint }
)

(define-map agreement-adjustment-count
    { agreement-id: uint }
    { count: uint }
)

;; Read-only functions

(define-read-only (get-agreement (agreement-id uint))
    (map-get? agreements { agreement-id: agreement-id })
)

(define-read-only (get-delivery (agreement-id uint) (delivery-id uint))
    (map-get? deliveries { agreement-id: agreement-id, delivery-id: delivery-id })
)

(define-read-only (get-dispute (agreement-id uint) (dispute-id uint))
    (map-get? disputes { agreement-id: agreement-id, dispute-id: dispute-id })
)

(define-read-only (get-price-adjustment (agreement-id uint) (adjustment-id uint))
    (map-get? price-adjustments { agreement-id: agreement-id, adjustment-id: adjustment-id })
)

(define-read-only (get-supplier-performance (agreement-id uint))
    (map-get? supplier-performance { agreement-id: agreement-id })
)

(define-read-only (get-total-agreements)
    (var-get total-agreements-count)
)

(define-read-only (calculate-current-price (agreement-id uint))
    (let (
        (agreement (unwrap! (get-agreement agreement-id) err-not-found))
        (base-price (get base-price agreement))
        (escalation-rate (get price-escalation-rate agreement))
        (max-cap (get max-price-cap agreement))
        (start-block (get agreement-start agreement))
        (blocks-elapsed (- stacks-block-height start-block))
        (years-elapsed (/ blocks-elapsed u52560))
        (price-increase (/ (* (* base-price escalation-rate) years-elapsed) bps-denominator))
        (new-price (+ base-price price-increase))
    )
        (ok (if (<= new-price max-cap) new-price max-cap))
    )
)

(define-read-only (calculate-delivery-payment (agreement-id uint) (quantity uint))
    (let (
        (current-price (unwrap! (calculate-current-price agreement-id) err-not-found))
    )
        (ok (* current-price quantity))
    )
)

;; Public functions

(define-public (create-agreement 
    (buyer principal)
    (supplier principal)
    (drug-name (string-utf8 100))
    (base-price uint)
    (price-escalation-rate uint)
    (max-price-cap uint)
    (total-quantity uint)
    (duration-blocks uint)
)
    (let (
        (agreement-id (+ (var-get total-agreements-count) u1))
    )
        (asserts! (> base-price u0) err-invalid-amount)
        (asserts! (> total-quantity u0) err-invalid-amount)
        (asserts! (>= max-price-cap base-price) err-invalid-parameters)
        (asserts! (< price-escalation-rate u5000) err-invalid-parameters)
        
        (map-set agreements
            { agreement-id: agreement-id }
            {
                buyer: buyer,
                supplier: supplier,
                drug-name: drug-name,
                base-price: base-price,
                price-escalation-rate: price-escalation-rate,
                max-price-cap: max-price-cap,
                total-quantity: total-quantity,
                delivered-quantity: u0,
                agreement-start: stacks-block-height,
                agreement-end: (+ stacks-block-height duration-blocks),
                status: status-active,
                created-at: stacks-block-height
            }
        )
        
        (map-set agreement-delivery-count { agreement-id: agreement-id } { count: u0 })
        (map-set agreement-dispute-count { agreement-id: agreement-id } { count: u0 })
        (map-set agreement-adjustment-count { agreement-id: agreement-id } { count: u0 })
        (map-set supplier-performance
            { agreement-id: agreement-id }
            {
                on-time-deliveries: u0,
                late-deliveries: u0,
                quality-average: u0,
                disputes-count: u0
            }
        )
        
        (var-set total-agreements-count agreement-id)
        (ok agreement-id)
    )
)

(define-public (record-delivery
    (agreement-id uint)
    (quantity uint)
    (quality-score uint)
    (expected-date uint)
)
    (let (
        (agreement (unwrap! (get-agreement agreement-id) err-not-found))
        (delivery-count-data (unwrap! (map-get? agreement-delivery-count { agreement-id: agreement-id }) err-not-found))
        (delivery-id (+ (get count delivery-count-data) u1))
        (current-price (unwrap! (calculate-current-price agreement-id) err-not-found))
        (total-amount (* current-price quantity))
        (performance (unwrap! (get-supplier-performance agreement-id) err-not-found))
        (is-on-time (<= stacks-block-height expected-date))
    )
        (asserts! (is-eq tx-sender (get supplier agreement)) err-unauthorized)
        (asserts! (is-eq (get status agreement) status-active) err-agreement-inactive)
        (asserts! (> quality-score u0) err-invalid-parameters)
        (asserts! (<= quality-score u100) err-invalid-parameters)
        (asserts! (> quantity u0) err-invalid-amount)
        
        (map-set deliveries
            { agreement-id: agreement-id, delivery-id: delivery-id }
            {
                quantity: quantity,
                quality-score: quality-score,
                delivery-date: stacks-block-height,
                expected-date: expected-date,
                price-per-unit: current-price,
                total-amount: total-amount,
                status: delivery-pending,
                verified-by: none
            }
        )
        
        (map-set agreement-delivery-count
            { agreement-id: agreement-id }
            { count: delivery-id }
        )
        
        (map-set supplier-performance
            { agreement-id: agreement-id }
            (merge performance {
                on-time-deliveries: (if is-on-time (+ (get on-time-deliveries performance) u1) (get on-time-deliveries performance)),
                late-deliveries: (if is-on-time (get late-deliveries performance) (+ (get late-deliveries performance) u1))
            })
        )
        
        (ok delivery-id)
    )
)

(define-public (verify-delivery
    (agreement-id uint)
    (delivery-id uint)
    (accepted bool)
)
    (let (
        (agreement (unwrap! (get-agreement agreement-id) err-not-found))
        (delivery (unwrap! (get-delivery agreement-id delivery-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get buyer agreement)) err-unauthorized)
        (asserts! (is-eq (get status delivery) delivery-pending) err-invalid-parameters)
        
        (if accepted
            (begin
                (try! (stx-transfer? (get total-amount delivery) (get buyer agreement) (get supplier agreement)))
                (map-set deliveries
                    { agreement-id: agreement-id, delivery-id: delivery-id }
                    (merge delivery {
                        status: delivery-confirmed,
                        verified-by: (some tx-sender)
                    })
                )
                (map-set agreements
                    { agreement-id: agreement-id }
                    (merge agreement {
                        delivered-quantity: (+ (get delivered-quantity agreement) (get quantity delivery))
                    })
                )
                (ok true)
            )
            (begin
                (map-set deliveries
                    { agreement-id: agreement-id, delivery-id: delivery-id }
                    (merge delivery {
                        status: delivery-rejected,
                        verified-by: (some tx-sender)
                    })
                )
                (ok false)
            )
        )
    )
)

(define-public (raise-dispute
    (agreement-id uint)
    (delivery-id uint)
    (reason (string-utf8 200))
)
    (let (
        (agreement (unwrap! (get-agreement agreement-id) err-not-found))
        (delivery (unwrap! (get-delivery agreement-id delivery-id) err-not-found))
        (dispute-count-data (unwrap! (map-get? agreement-dispute-count { agreement-id: agreement-id }) err-not-found))
        (dispute-id (+ (get count dispute-count-data) u1))
        (performance (unwrap! (get-supplier-performance agreement-id) err-not-found))
    )
        (asserts! (or (is-eq tx-sender (get buyer agreement)) (is-eq tx-sender (get supplier agreement))) err-unauthorized)
        
        (map-set disputes
            { agreement-id: agreement-id, dispute-id: dispute-id }
            {
                delivery-id: delivery-id,
                raised-by: tx-sender,
                reason: reason,
                status: delivery-disputed,
                resolution: none,
                created-at: stacks-block-height,
                resolved-at: none
            }
        )
        
        (map-set agreement-dispute-count
            { agreement-id: agreement-id }
            { count: dispute-id }
        )
        
        (map-set deliveries
            { agreement-id: agreement-id, delivery-id: delivery-id }
            (merge delivery { status: delivery-disputed })
        )
        
        (map-set supplier-performance
            { agreement-id: agreement-id }
            (merge performance {
                disputes-count: (+ (get disputes-count performance) u1)
            })
        )
        
        (ok dispute-id)
    )
)

(define-public (toggle-agreement-status (agreement-id uint))
    (let (
        (agreement (unwrap! (get-agreement agreement-id) err-not-found))
    )
        (asserts! (or (is-eq tx-sender (get buyer agreement)) (is-eq tx-sender (get supplier agreement))) err-unauthorized)
        (let (
            (current-status (get status agreement))
            (new-status (if (is-eq current-status status-active) status-paused status-active))
        )
            (map-set agreements
                { agreement-id: agreement-id }
                (merge agreement { status: new-status })
            )
            (ok new-status)
        )
    )
)

(define-public (complete-agreement (agreement-id uint))
    (let (
        (agreement (unwrap! (get-agreement agreement-id) err-not-found))
    )
        (asserts! (or (is-eq tx-sender (get buyer agreement)) (is-eq tx-sender contract-owner)) err-unauthorized)
        (map-set agreements
            { agreement-id: agreement-id }
            (merge agreement { status: status-completed })
        )
        (ok true)
    )
)

;; title: supply-agreement-executor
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

