;; Caretaker Matching System Contract
;; Decentralized platform connecting pet owners with verified pet sitters and emergency care providers

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-NOT-AUTHORIZED (err u202))
(define-constant ERR-INVALID-STATUS (err u203))
(define-constant ERR-BOOKING-EXISTS (err u204))
(define-constant ERR-INSUFFICIENT-FUNDS (err u205))
(define-constant ERR-BOOKING-EXPIRED (err u206))

;; Service status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-CONFIRMED u2)
(define-constant STATUS-IN-PROGRESS u3)
(define-constant STATUS-COMPLETED u4)
(define-constant STATUS-CANCELLED u5)

;; Data Variables
(define-data-var next-provider-id uint u1)
(define-data-var next-booking-id uint u1)
(define-data-var platform-fee-rate uint u250) ;; 2.5% in basis points
(define-data-var total-providers uint u0)
(define-data-var total-bookings uint u0)

;; Data Maps
(define-map service-providers
  { provider-id: uint }
  {
    address: principal,
    name: (string-ascii 100),
    bio: (string-ascii 500),
    services: (list 10 (string-ascii 50)),
    hourly-rate: uint,
    location: (string-ascii 100),
    availability: (list 7 bool), ;; Days of week availability
    total-ratings: uint,
    rating-sum: uint,
    is-verified: bool,
    is-active: bool,
    registration-date: uint
  }
)

(define-map service-bookings
  { booking-id: uint }
  {
    pet-owner: principal,
    provider-id: uint,
    pet-id: uint,
    service-type: (string-ascii 50),
    start-time: uint,
    end-time: uint,
    total-cost: uint,
    status: uint,
    special-instructions: (string-ascii 300),
    booking-date: uint,
    completion-date: (optional uint)
  }
)

(define-map provider-reviews
  { booking-id: uint }
  {
    reviewer: principal,
    provider-id: uint,
    rating: uint, ;; 1-5 stars
    comment: (string-ascii 300),
    review-date: uint,
    is-verified: bool
  }
)

(define-map provider-earnings
  { provider-id: uint }
  {
    total-earned: uint,
    pending-withdrawal: uint,
    completed-services: uint
  }
)

(define-map emergency-contacts
  { provider-id: uint }
  {
    phone: (string-ascii 20),
    email: (string-ascii 100),
    emergency-services: (list 5 (string-ascii 50)),
    response-time: uint ;; in minutes
  }
)

(define-map booking-escrows
  { booking-id: uint }
  {
    amount: uint,
    depositor: principal,
    is-released: bool,
    release-date: (optional uint)
  }
)

(define-map provider-schedules
  { provider-id: uint, date: uint }
  {
    available-slots: (list 24 bool), ;; Hourly availability for the day
    booked-slots: (list 24 uint) ;; Booking IDs for each hour
  }
)

;; Private Functions
(define-private (is-valid-rating (rating uint))
  (and (>= rating u1) (<= rating u5))
)

(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-rate)) u10000)
)

(define-private (is-provider-available (provider-id uint) (start-time uint) (end-time uint))
  (match (map-get? service-providers { provider-id: provider-id })
    provider (and (get is-active provider) (get is-verified provider))
    false
  )
)

(define-private (update-provider-rating (provider-id uint) (new-rating uint))
  (match (map-get? service-providers { provider-id: provider-id })
    provider
    (let ((current-total (get total-ratings provider))
          (current-sum (get rating-sum provider))
          (new-total (+ current-total u1))
          (new-sum (+ current-sum new-rating)))
      (map-set service-providers { provider-id: provider-id }
               (merge provider {
                 total-ratings: new-total,
                 rating-sum: new-sum
               }))
      (ok true))
    (err ERR-NOT-FOUND)
  )
)

;; Public Functions

;; Register as a service provider
(define-public (register-provider (name (string-ascii 100))
                                 (bio (string-ascii 500))
                                 (services (list 10 (string-ascii 50)))
                                 (hourly-rate uint)
                                 (location (string-ascii 100))
                                 (availability (list 7 bool)))
  (let ((provider-id (var-get next-provider-id)))
    (map-set service-providers { provider-id: provider-id }
             {
               address: tx-sender,
               name: name,
               bio: bio,
               services: services,
               hourly-rate: hourly-rate,
               location: location,
               availability: availability,
               total-ratings: u0,
               rating-sum: u0,
               is-verified: false,
               is-active: true,
               registration-date: stacks-block-height
             })
    
    ;; Initialize earnings
    (map-set provider-earnings { provider-id: provider-id }
             {
               total-earned: u0,
               pending-withdrawal: u0,
               completed-services: u0
             })
    
    ;; Update global counter
    (var-set next-provider-id (+ provider-id u1))
    (var-set total-providers (+ (var-get total-providers) u1))
    
    (ok provider-id)
  )
)

;; Create a service booking
(define-public (create-booking (provider-id uint)
                              (pet-id uint)
                              (service-type (string-ascii 50))
                              (start-time uint)
                              (end-time uint)
                              (special-instructions (string-ascii 300)))
  (let ((booking-id (var-get next-booking-id))
        (provider-data (unwrap! (map-get? service-providers { provider-id: provider-id }) ERR-NOT-FOUND))
        (duration (- end-time start-time))
        (total-cost (* duration (get hourly-rate provider-data))))
    
    (asserts! (is-provider-available provider-id start-time end-time) ERR-NOT-AUTHORIZED)
    (asserts! (> end-time start-time) ERR-INVALID-STATUS)
    (asserts! (>= (stx-get-balance tx-sender) total-cost) ERR-INSUFFICIENT-FUNDS)
    
    ;; Create booking
    (map-set service-bookings { booking-id: booking-id }
             {
               pet-owner: tx-sender,
               provider-id: provider-id,
               pet-id: pet-id,
               service-type: service-type,
               start-time: start-time,
               end-time: end-time,
               total-cost: total-cost,
               status: STATUS-PENDING,
               special-instructions: special-instructions,
               booking-date: stacks-block-height,
               completion-date: none
             })
    
    ;; Create escrow
    (try! (stx-transfer? total-cost tx-sender (as-contract tx-sender)))
    (map-set booking-escrows { booking-id: booking-id }
             {
               amount: total-cost,
               depositor: tx-sender,
               is-released: false,
               release-date: none
             })
    
    ;; Update counters
    (var-set next-booking-id (+ booking-id u1))
    (var-set total-bookings (+ (var-get total-bookings) u1))
    
    (ok booking-id)
  )
)

;; Confirm booking (provider accepts)
(define-public (confirm-booking (booking-id uint))
  (let ((booking-data (unwrap! (map-get? service-bookings { booking-id: booking-id }) ERR-NOT-FOUND))
        (provider-data (unwrap! (map-get? service-providers { provider-id: (get provider-id booking-data) }) ERR-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get address provider-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status booking-data) STATUS-PENDING) ERR-INVALID-STATUS)
    
    (map-set service-bookings { booking-id: booking-id }
             (merge booking-data { status: STATUS-CONFIRMED }))
    
    (ok true)
  )
)

;; Complete service
(define-public (complete-service (booking-id uint))
  (let ((booking-data (unwrap! (map-get? service-bookings { booking-id: booking-id }) ERR-NOT-FOUND))
        (provider-data (unwrap! (map-get? service-providers { provider-id: (get provider-id booking-data) }) ERR-NOT-FOUND))
        (escrow-data (unwrap! (map-get? booking-escrows { booking-id: booking-id }) ERR-NOT-FOUND)))
    
    (asserts! (is-eq tx-sender (get address provider-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status booking-data) STATUS-IN-PROGRESS) ERR-INVALID-STATUS)
    (asserts! (not (get is-released escrow-data)) ERR-INVALID-STATUS)
    
    ;; Update booking status
    (map-set service-bookings { booking-id: booking-id }
             (merge booking-data {
               status: STATUS-COMPLETED,
               completion-date: (some stacks-block-height)
             }))
    
    ;; Release payment
    (let ((platform-fee (calculate-platform-fee (get amount escrow-data)))
          (provider-payment (- (get amount escrow-data) platform-fee)))
      
      (try! (as-contract (stx-transfer? provider-payment tx-sender (get address provider-data))))
      (try! (as-contract (stx-transfer? platform-fee tx-sender CONTRACT-OWNER)))
      
      ;; Update escrow status
      (map-set booking-escrows { booking-id: booking-id }
               (merge escrow-data {
                 is-released: true,
                 release-date: (some stacks-block-height)
               }))
      
      ;; Update provider earnings
      (let ((current-earnings (default-to { total-earned: u0, pending-withdrawal: u0, completed-services: u0 }
                                          (map-get? provider-earnings { provider-id: (get provider-id booking-data) }))))
        (map-set provider-earnings { provider-id: (get provider-id booking-data) }
                 {
                   total-earned: (+ (get total-earned current-earnings) provider-payment),
                   pending-withdrawal: (get pending-withdrawal current-earnings),
                   completed-services: (+ (get completed-services current-earnings) u1)
                 })
        
        (ok true)
      )
    )
  )
)

;; Submit provider review
(define-public (submit-review (booking-id uint)
                             (rating uint)
                             (comment (string-ascii 300)))
  (let ((booking-data (unwrap! (map-get? service-bookings { booking-id: booking-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get pet-owner booking-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status booking-data) STATUS-COMPLETED) ERR-INVALID-STATUS)
    (asserts! (is-valid-rating rating) ERR-INVALID-STATUS)
    
    ;; Create review
    (map-set provider-reviews { booking-id: booking-id }
             {
               reviewer: tx-sender,
               provider-id: (get provider-id booking-data),
               rating: rating,
               comment: comment,
               review-date: stacks-block-height,
               is-verified: true
             })
    
    ;; Update provider rating
    (unwrap-panic (update-provider-rating (get provider-id booking-data) rating))
    
    (ok true)
  )
)

;; Verify provider (admin only)
(define-public (verify-provider (provider-id uint))
  (let ((provider-data (unwrap! (map-get? service-providers { provider-id: provider-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set service-providers { provider-id: provider-id }
             (merge provider-data { is-verified: true }))
    
    (ok true)
  )
)

;; Emergency contact setup
(define-public (set-emergency-contact (provider-id uint)
                                     (phone (string-ascii 20))
                                     (email (string-ascii 100))
                                     (emergency-services (list 5 (string-ascii 50)))
                                     (response-time uint))
  (let ((provider-data (unwrap! (map-get? service-providers { provider-id: provider-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get address provider-data)) ERR-NOT-AUTHORIZED)
    
    (map-set emergency-contacts { provider-id: provider-id }
             {
               phone: phone,
               email: email,
               emergency-services: emergency-services,
               response-time: response-time
             })
    
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-provider-info (provider-id uint))
  (map-get? service-providers { provider-id: provider-id })
)

(define-read-only (get-booking-info (booking-id uint))
  (map-get? service-bookings { booking-id: booking-id })
)

(define-read-only (get-provider-rating (provider-id uint))
  (match (map-get? service-providers { provider-id: provider-id })
    provider (if (> (get total-ratings provider) u0)
                 (some (/ (get rating-sum provider) (get total-ratings provider)))
                 (some u0))
    none
  )
)

(define-read-only (get-total-providers)
  (var-get total-providers)
)

(define-read-only (get-total-bookings)
  (var-get total-bookings)
)

