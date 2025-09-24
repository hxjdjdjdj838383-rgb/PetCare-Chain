;; Pet Identity Registry Contract
;; Blockchain-based pet identification with medical history, vaccination records, and ownership verification

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-NOT-AUTHORIZED (err u103))
(define-constant ERR-INVALID-SPECIES (err u104))
(define-constant ERR-INVALID-AGE (err u105))

;; Data Variables
(define-data-var next-pet-id uint u1)
(define-data-var total-registered-pets uint u0)

;; Data Maps
(define-map pets
  { pet-id: uint }
  {
    name: (string-ascii 50),
    species: (string-ascii 20),
    breed: (string-ascii 50),
    age: uint,
    owner: principal,
    microchip-id: (optional (string-ascii 20)),
    registration-block: uint,
    is-active: bool
  }
)

(define-map pet-medical-records
  { pet-id: uint, record-id: uint }
  {
    veterinarian: principal,
    visit-date: uint,
    diagnosis: (string-ascii 200),
    treatment: (string-ascii 200),
    medications: (string-ascii 200),
    next-appointment: (optional uint),
    record-hash: (string-ascii 64)
  }
)

(define-map vaccination-records
  { pet-id: uint, vaccine-id: uint }
  {
    vaccine-name: (string-ascii 50),
    vaccination-date: uint,
    veterinarian: principal,
    next-due-date: uint,
    batch-number: (string-ascii 20),
    is-valid: bool
  }
)

(define-map owner-pets
  { owner: principal }
  { pet-ids: (list 100 uint) }
)

(define-map pet-ownership-history
  { pet-id: uint, transfer-id: uint }
  {
    from-owner: principal,
    to-owner: principal,
    transfer-date: uint,
    transfer-reason: (string-ascii 100)
  }
)

(define-map authorized-veterinarians
  { vet-address: principal }
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    is-authorized: bool,
    authorization-date: uint
  }
)

(define-map pet-record-counters
  { pet-id: uint }
  {
    medical-records: uint,
    vaccination-records: uint,
    ownership-transfers: uint
  }
)

;; Private Functions
(define-private (is-valid-species (species (string-ascii 20)))
  (or (is-eq species "dog")
      (is-eq species "cat")
      (is-eq species "bird")
      (is-eq species "rabbit")
      (is-eq species "reptile")
      (is-eq species "fish")
      (is-eq species "other"))
)

(define-private (is-owner-or-authorized (pet-id uint) (caller principal))
  (match (map-get? pets { pet-id: pet-id })
    pet-data (or (is-eq caller (get owner pet-data))
                 (is-some (map-get? authorized-veterinarians { vet-address: caller })))
    false
  )
)

(define-private (increment-counter (pet-id uint) (counter-type (string-ascii 20)))
  (let ((current-counters (default-to { medical-records: u0, vaccination-records: u0, ownership-transfers: u0 }
                                      (map-get? pet-record-counters { pet-id: pet-id }))))
    (if (is-eq counter-type "medical")
        (map-set pet-record-counters { pet-id: pet-id }
                 (merge current-counters { medical-records: (+ (get medical-records current-counters) u1) }))
        (if (is-eq counter-type "vaccination")
            (map-set pet-record-counters { pet-id: pet-id }
                     (merge current-counters { vaccination-records: (+ (get vaccination-records current-counters) u1) }))
            (map-set pet-record-counters { pet-id: pet-id }
                     (merge current-counters { ownership-transfers: (+ (get ownership-transfers current-counters) u1) }))))
    (ok true)
  )
)

;; Public Functions

;; Register a new pet
(define-public (register-pet (name (string-ascii 50))
                            (species (string-ascii 20))
                            (breed (string-ascii 50))
                            (age uint)
                            (microchip-id (optional (string-ascii 20))))
  (let ((pet-id (var-get next-pet-id)))
    (asserts! (is-valid-species species) ERR-INVALID-SPECIES)
    (asserts! (and (>= age u0) (<= age u50)) ERR-INVALID-AGE)
    
    ;; Register the pet
    (map-set pets { pet-id: pet-id }
             {
               name: name,
               species: species,
               breed: breed,
               age: age,
               owner: tx-sender,
               microchip-id: microchip-id,
               registration-block: stacks-block-height,
               is-active: true
             })
    
    ;; Update owner's pet list
    (let ((current-pets (default-to { pet-ids: (list) } (map-get? owner-pets { owner: tx-sender }))))
      (map-set owner-pets { owner: tx-sender }
               { pet-ids: (unwrap! (as-max-len? (append (get pet-ids current-pets) pet-id) u100) ERR-OWNER-ONLY) }))
    
    ;; Initialize counters
    (map-set pet-record-counters { pet-id: pet-id }
             { medical-records: u0, vaccination-records: u0, ownership-transfers: u0 })
    
    ;; Update global counters
    (var-set next-pet-id (+ pet-id u1))
    (var-set total-registered-pets (+ (var-get total-registered-pets) u1))
    
    (ok pet-id)
  )
)

;; Add medical record
(define-public (add-medical-record (pet-id uint)
                                  (diagnosis (string-ascii 200))
                                  (treatment (string-ascii 200))
                                  (medications (string-ascii 200))
                                  (next-appointment (optional uint))
                                  (record-hash (string-ascii 64)))
  (let ((record-id (+ (get medical-records
                          (default-to { medical-records: u0, vaccination-records: u0, ownership-transfers: u0 }
                                      (map-get? pet-record-counters { pet-id: pet-id }))) u1)))
    (asserts! (is-owner-or-authorized pet-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? pets { pet-id: pet-id })) ERR-NOT-FOUND)
    
    (map-set pet-medical-records { pet-id: pet-id, record-id: record-id }
             {
               veterinarian: tx-sender,
               visit-date: stacks-block-height,
               diagnosis: diagnosis,
               treatment: treatment,
               medications: medications,
               next-appointment: next-appointment,
               record-hash: record-hash
             })
    
    (unwrap-panic (increment-counter pet-id "medical"))
    (ok record-id)
  )
)

;; Add vaccination record
(define-public (add-vaccination-record (pet-id uint)
                                      (vaccine-name (string-ascii 50))
                                      (next-due-date uint)
                                      (batch-number (string-ascii 20)))
  (let ((vaccine-id (+ (get vaccination-records
                           (default-to { medical-records: u0, vaccination-records: u0, ownership-transfers: u0 }
                                       (map-get? pet-record-counters { pet-id: pet-id }))) u1)))
    (asserts! (is-owner-or-authorized pet-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? pets { pet-id: pet-id })) ERR-NOT-FOUND)
    
    (map-set vaccination-records { pet-id: pet-id, vaccine-id: vaccine-id }
             {
               vaccine-name: vaccine-name,
               vaccination-date: stacks-block-height,
               veterinarian: tx-sender,
               next-due-date: next-due-date,
               batch-number: batch-number,
               is-valid: true
             })
    
    (unwrap-panic (increment-counter pet-id "vaccination"))
    (ok vaccine-id)
  )
)

;; Transfer pet ownership
(define-public (transfer-ownership (pet-id uint)
                                  (new-owner principal)
                                  (reason (string-ascii 100)))
  (let ((pet-data (unwrap! (map-get? pets { pet-id: pet-id }) ERR-NOT-FOUND))
        (transfer-id (+ (get ownership-transfers
                            (default-to { medical-records: u0, vaccination-records: u0, ownership-transfers: u0 }
                                        (map-get? pet-record-counters { pet-id: pet-id }))) u1)))
    (asserts! (is-eq tx-sender (get owner pet-data)) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq tx-sender new-owner)) ERR-OWNER-ONLY)
    
    ;; Record ownership transfer
    (map-set pet-ownership-history { pet-id: pet-id, transfer-id: transfer-id }
             {
               from-owner: (get owner pet-data),
               to-owner: new-owner,
               transfer-date: stacks-block-height,
               transfer-reason: reason
             })
    
    ;; Update pet owner
    (map-set pets { pet-id: pet-id }
             (merge pet-data { owner: new-owner }))
    
    ;; Update owner lists
    (let ((new-owner-pets (default-to { pet-ids: (list) }
                                      (map-get? owner-pets { owner: new-owner }))))
      (map-set owner-pets { owner: new-owner }
               { pet-ids: (unwrap! (as-max-len? (append (get pet-ids new-owner-pets) pet-id) u100) ERR-OWNER-ONLY) }))
    
    (unwrap-panic (increment-counter pet-id "transfer"))
    (ok transfer-id)
  )
)

;; Authorize veterinarian
(define-public (authorize-veterinarian (vet-address principal)
                                      (name (string-ascii 100))
                                      (license-number (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (map-set authorized-veterinarians { vet-address: vet-address }
             {
               name: name,
               license-number: license-number,
               is-authorized: true,
               authorization-date: stacks-block-height
             })
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-pet-info (pet-id uint))
  (map-get? pets { pet-id: pet-id })
)

(define-read-only (get-owner-pets (owner principal))
  (map-get? owner-pets { owner: owner })
)

(define-read-only (get-total-registered-pets)
  (var-get total-registered-pets)
)

(define-read-only (is-authorized-vet (vet-address principal))
  (is-some (map-get? authorized-veterinarians { vet-address: vet-address }))
)

