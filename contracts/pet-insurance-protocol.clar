;; Pet Insurance Protocol Contract
;; Parametric pet insurance with automated claims processing based on veterinary records and health data

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u300))
(define-constant ERR-NOT-FOUND (err u301))
(define-constant ERR-NOT-AUTHORIZED (err u302))
(define-constant ERR-INVALID-POLICY (err u303))
(define-constant ERR-POLICY-EXPIRED (err u304))
(define-constant ERR-CLAIM-EXISTS (err u305))
(define-constant ERR-INSUFFICIENT-COVERAGE (err u306))
(define-constant ERR-INVALID-AMOUNT (err u307))

;; Policy status constants
(define-constant POLICY-ACTIVE u1)
(define-constant POLICY-EXPIRED u2)
(define-constant POLICY-CANCELLED u3)
(define-constant POLICY-SUSPENDED u4)

;; Claim status constants
(define-constant CLAIM-SUBMITTED u1)
(define-constant CLAIM-UNDER-REVIEW u2)
(define-constant CLAIM-APPROVED u3)
(define-constant CLAIM-REJECTED u4)
(define-constant CLAIM-PAID u5)

;; Data Variables
(define-data-var next-policy-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var total-policies uint u0)
(define-data-var total-claims uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var total-claims-paid uint u0)

;; Data Maps
(define-map insurance-policies
  { policy-id: uint }
  {
    pet-id: uint,
    policy-holder: principal,
    coverage-type: (string-ascii 50),
    coverage-amount: uint,
    annual-premium: uint,
    deductible: uint,
    start-date: uint,
    end-date: uint,
    status: uint,
    last-premium-payment: uint,
    claims-count: uint,
    total-claims-amount: uint
  }
)

(define-map insurance-claims
  { claim-id: uint }
  {
    policy-id: uint,
    claimant: principal,
    pet-id: uint,
    incident-date: uint,
    claim-amount: uint,
    veterinarian: principal,
    diagnosis: (string-ascii 200),
    treatment: (string-ascii 200),
    supporting-documents: (string-ascii 64), ;; IPFS hash
    status: uint,
    submission-date: uint,
    review-date: (optional uint),
    payout-date: (optional uint),
    payout-amount: (optional uint)
  }
)

(define-map premium-payments
  { policy-id: uint, payment-id: uint }
  {
    payer: principal,
    amount: uint,
    payment-date: uint,
    period-start: uint,
    period-end: uint
  }
)

(define-map policy-coverage-details
  { policy-id: uint }
  {
    illness-coverage: bool,
    accident-coverage: bool,
    preventive-care: bool,
    dental-coverage: bool,
    emergency-coverage: bool,
    max-per-incident: uint,
    max-annual-limit: uint,
    waiting-period: uint
  }
)

(define-map authorized-veterinarians
  { vet-address: principal }
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    clinic-name: (string-ascii 100),
    is-authorized: bool,
    authorization-date: uint
  }
)

(define-map risk-factors
  { pet-id: uint }
  {
    age-factor: uint,
    breed-factor: uint,
    health-score: uint,
    claim-history-factor: uint,
    location-factor: uint,
    calculated-premium: uint,
    last-assessment: uint
  }
)

(define-map claim-evidence
  { claim-id: uint, evidence-id: uint }
  {
    evidence-type: (string-ascii 50),
    document-hash: (string-ascii 64),
    submitted-by: principal,
    submission-date: uint,
    is-verified: bool
  }
)

;; Private Functions
(define-private (is-policy-active (policy-id uint))
  (match (map-get? insurance-policies { policy-id: policy-id })
    policy (and (is-eq (get status policy) POLICY-ACTIVE)
                (>= (get end-date policy) stacks-block-height))
    false
  )
)

(define-private (calculate-base-premium (pet-id uint) (coverage-amount uint) (coverage-type (string-ascii 50)))
  (let ((base-rate u1000)) ;; Base rate of 10.00 STX per 1000 STX coverage
    (* (/ coverage-amount u1000) base-rate)
  )
)

(define-private (apply-risk-multiplier (base-premium uint) (pet-id uint))
  (match (map-get? risk-factors { pet-id: pet-id })
    risk-data (let ((age-mult (get age-factor risk-data))
                    (breed-mult (get breed-factor risk-data))
                    (health-mult (get health-score risk-data)))
                (/ (* (* (* base-premium age-mult) breed-mult) health-mult) u10000))
    base-premium
  )
)

(define-private (is-claim-valid (claim-id uint) (policy-id uint))
  (and (is-policy-active policy-id)
       (match (map-get? insurance-claims { claim-id: claim-id })
         claim (is-eq (get policy-id claim) policy-id)
         false
       )
  )
)

(define-private (calculate-claim-payout (claim-amount uint) (policy-id uint))
  (match (map-get? insurance-policies { policy-id: policy-id })
    policy (let ((deductible (get deductible policy))
                 (coverage-amount (get coverage-amount policy)))
             (if (> claim-amount deductible)
                 (if (< (- claim-amount deductible) coverage-amount) (- claim-amount deductible) coverage-amount)
                 u0))
    u0
  )
)

;; Public Functions

;; Create insurance policy
(define-public (create-policy (pet-id uint)
                             (coverage-type (string-ascii 50))
                             (coverage-amount uint)
                             (deductible uint)
                             (policy-duration uint))
  (let ((policy-id (var-get next-policy-id))
        (base-premium (calculate-base-premium pet-id coverage-amount coverage-type))
        (annual-premium (apply-risk-multiplier base-premium pet-id)))
    
    (asserts! (> coverage-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (> policy-duration u0) ERR-INVALID-POLICY)
    
    ;; Create policy
    (map-set insurance-policies { policy-id: policy-id }
             {
               pet-id: pet-id,
               policy-holder: tx-sender,
               coverage-type: coverage-type,
               coverage-amount: coverage-amount,
               annual-premium: annual-premium,
               deductible: deductible,
               start-date: stacks-block-height,
               end-date: (+ stacks-block-height policy-duration),
               status: POLICY-ACTIVE,
               last-premium-payment: u0,
               claims-count: u0,
               total-claims-amount: u0
             })
    
    ;; Set coverage details
    (map-set policy-coverage-details { policy-id: policy-id }
             {
               illness-coverage: true,
               accident-coverage: true,
               preventive-care: false,
               dental-coverage: false,
               emergency-coverage: true,
               max-per-incident: coverage-amount,
               max-annual-limit: (* coverage-amount u3),
               waiting-period: u1440 ;; 10 days in blocks (assuming 10 minutes per block)
             })
    
    ;; Update counters
    (var-set next-policy-id (+ policy-id u1))
    (var-set total-policies (+ (var-get total-policies) u1))
    
    (ok policy-id)
  )
)

;; Pay premium
(define-public (pay-premium (policy-id uint) (payment-period uint))
  (let ((policy-data (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-NOT-FOUND))
        (premium-amount (get annual-premium policy-data))
        (payment-id (get claims-count policy-data)))
    
    (asserts! (is-eq tx-sender (get policy-holder policy-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status policy-data) POLICY-ACTIVE) ERR-INVALID-POLICY)
    (asserts! (>= (stx-get-balance tx-sender) premium-amount) ERR-INSUFFICIENT-COVERAGE)
    
    ;; Transfer premium payment
    (try! (stx-transfer? premium-amount tx-sender (as-contract tx-sender)))
    
    ;; Record payment
    (map-set premium-payments { policy-id: policy-id, payment-id: payment-id }
             {
               payer: tx-sender,
               amount: premium-amount,
               payment-date: stacks-block-height,
               period-start: stacks-block-height,
               period-end: (+ stacks-block-height payment-period)
             })
    
    ;; Update policy
    (map-set insurance-policies { policy-id: policy-id }
             (merge policy-data {
               last-premium-payment: stacks-block-height,
               end-date: (+ stacks-block-height payment-period)
             }))
    
    ;; Update global counter
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) premium-amount))
    
    (ok true)
  )
)

;; Submit insurance claim
(define-public (submit-claim (policy-id uint)
                            (pet-id uint)
                            (incident-date uint)
                            (claim-amount uint)
                            (veterinarian principal)
                            (diagnosis (string-ascii 200))
                            (treatment (string-ascii 200))
                            (supporting-documents (string-ascii 64)))
  (let ((claim-id (var-get next-claim-id))
        (policy-data (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-NOT-FOUND)))
    
    (asserts! (is-eq tx-sender (get policy-holder policy-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-policy-active policy-id) ERR-POLICY-EXPIRED)
    (asserts! (is-eq pet-id (get pet-id policy-data)) ERR-INVALID-POLICY)
    (asserts! (> claim-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (is-some (map-get? authorized-veterinarians { vet-address: veterinarian })) ERR-NOT-AUTHORIZED)
    
    ;; Create claim
    (map-set insurance-claims { claim-id: claim-id }
             {
               policy-id: policy-id,
               claimant: tx-sender,
               pet-id: pet-id,
               incident-date: incident-date,
               claim-amount: claim-amount,
               veterinarian: veterinarian,
               diagnosis: diagnosis,
               treatment: treatment,
               supporting-documents: supporting-documents,
               status: CLAIM-SUBMITTED,
               submission-date: stacks-block-height,
               review-date: none,
               payout-date: none,
               payout-amount: none
             })
    
    ;; Update policy claim count
    (map-set insurance-policies { policy-id: policy-id }
             (merge policy-data {
               claims-count: (+ (get claims-count policy-data) u1),
               total-claims-amount: (+ (get total-claims-amount policy-data) claim-amount)
             }))
    
    ;; Update counters
    (var-set next-claim-id (+ claim-id u1))
    (var-set total-claims (+ (var-get total-claims) u1))
    
    (ok claim-id)
  )
)

;; Process claim (automated or admin)
(define-public (process-claim (claim-id uint) (approved bool))
  (let ((claim-data (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-NOT-FOUND))
        (policy-data (unwrap! (map-get? insurance-policies { policy-id: (get policy-id claim-data) }) ERR-NOT-FOUND)))
    
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (is-eq (get status claim-data) CLAIM-SUBMITTED) ERR-INVALID-POLICY)
    
    (if approved
        (let ((payout-amount (calculate-claim-payout (get claim-amount claim-data) (get policy-id claim-data))))
          ;; Approve and pay claim
          (try! (as-contract (stx-transfer? payout-amount tx-sender (get claimant claim-data))))
          
          (map-set insurance-claims { claim-id: claim-id }
                   (merge claim-data {
                     status: CLAIM-PAID,
                     review-date: (some stacks-block-height),
                     payout-date: (some stacks-block-height),
                     payout-amount: (some payout-amount)
                   }))
          
          ;; Update global counter
          (var-set total-claims-paid (+ (var-get total-claims-paid) payout-amount))
          (ok payout-amount))
        
        ;; Reject claim
        (begin
          (map-set insurance-claims { claim-id: claim-id }
                   (merge claim-data {
                     status: CLAIM-REJECTED,
                     review-date: (some stacks-block-height)
                   }))
          (ok u0))
    )
  )
)

;; Authorize veterinarian
(define-public (authorize-veterinarian (vet-address principal)
                                      (name (string-ascii 100))
                                      (license-number (string-ascii 50))
                                      (clinic-name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set authorized-veterinarians { vet-address: vet-address }
             {
               name: name,
               license-number: license-number,
               clinic-name: clinic-name,
               is-authorized: true,
               authorization-date: stacks-block-height
             })
    
    (ok true)
  )
)

;; Update risk factors for premium calculation
(define-public (update-risk-factors (pet-id uint)
                                   (age-factor uint)
                                   (breed-factor uint)
                                   (health-score uint)
                                   (claim-history-factor uint)
                                   (location-factor uint))
  (let ((base-premium (calculate-base-premium pet-id u100000 "comprehensive"))
        (calculated-premium (apply-risk-multiplier base-premium pet-id)))
    
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set risk-factors { pet-id: pet-id }
             {
               age-factor: age-factor,
               breed-factor: breed-factor,
               health-score: health-score,
               claim-history-factor: claim-history-factor,
               location-factor: location-factor,
               calculated-premium: calculated-premium,
               last-assessment: stacks-block-height
             })
    
    (ok calculated-premium)
  )
)

;; Read-only functions
(define-read-only (get-policy-info (policy-id uint))
  (map-get? insurance-policies { policy-id: policy-id })
)

(define-read-only (get-claim-info (claim-id uint))
  (map-get? insurance-claims { claim-id: claim-id })
)

(define-read-only (get-policy-coverage (policy-id uint))
  (map-get? policy-coverage-details { policy-id: policy-id })
)

(define-read-only (is-veterinarian-authorized (vet-address principal))
  (is-some (map-get? authorized-veterinarians { vet-address: vet-address }))
)

(define-read-only (get-total-policies)
  (var-get total-policies)
)

(define-read-only (get-total-claims)
  (var-get total-claims)
)

(define-read-only (get-protocol-stats)
  {
    total-policies: (var-get total-policies),
    total-claims: (var-get total-claims),
    total-premiums-collected: (var-get total-premiums-collected),
    total-claims-paid: (var-get total-claims-paid)
  }
)

