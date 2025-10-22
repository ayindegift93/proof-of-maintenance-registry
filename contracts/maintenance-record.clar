;; Maintenance Record Smart Contract
;; Stores hashed metadata of completed maintenance tasks with integrity and traceability

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-data (err u104))
(define-constant err-duplicate-record (err u105))

;; Data Variables
(define-data-var record-counter uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
(define-map maintenance-records
  uint
  {
    equipment-id: (string-ascii 64),
    technician-id: (string-ascii 64),
    task-type: (string-ascii 128),
    task-date: uint,
    parts-used: (string-ascii 256),
    cost: uint,
    data-hash: (buff 32),
    digital-signature: (buff 65),
    verified: bool,
    timestamp: uint,
    submitter: principal
  }
)

(define-map technician-registry
  principal
  {
    technician-id: (string-ascii 64),
    name: (string-ascii 128),
    certification: (string-ascii 128),
    active: bool,
    registered-at: uint
  }
)

(define-map equipment-records
  (string-ascii 64)
  (list 100 uint)
)

(define-map record-existence-check
  { equipment-id: (string-ascii 64), task-date: uint }
  bool
)

;; Read-only functions

(define-read-only (get-maintenance-record (record-id uint))
  (ok (map-get? maintenance-records record-id))
)

(define-read-only (get-technician-info (technician principal))
  (ok (map-get? technician-registry technician))
)

(define-read-only (get-equipment-history (equipment-id (string-ascii 64)))
  (ok (default-to (list) (map-get? equipment-records equipment-id)))
)

(define-read-only (get-record-count)
  (ok (var-get record-counter))
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

(define-read-only (check-duplicate-record (equipment-id (string-ascii 64)) (task-date uint))
  (ok (default-to false (map-get? record-existence-check { equipment-id: equipment-id, task-date: task-date })))
)

(define-read-only (is-technician-active (technician principal))
  (match (map-get? technician-registry technician)
    tech-info (ok (get active tech-info))
    (ok false)
  )
)

;; Private functions

(define-private (add-record-to-equipment (equipment-id (string-ascii 64)) (record-id uint))
  (let
    (
      (current-records (default-to (list) (map-get? equipment-records equipment-id)))
    )
    (map-set equipment-records equipment-id (unwrap-panic (as-max-len? (append current-records record-id) u100)))
  )
)

;; Public functions

(define-public (register-technician 
  (technician-id (string-ascii 64))
  (name (string-ascii 128))
  (certification (string-ascii 128))
)
  (begin
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (is-none (map-get? technician-registry tx-sender)) err-already-exists)
    (ok (map-set technician-registry tx-sender {
      technician-id: technician-id,
      name: name,
      certification: certification,
      active: true,
      registered-at: stacks-block-height
    }))
  )
)

(define-public (deactivate-technician (technician principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? technician-registry technician)
      tech-info
        (ok (map-set technician-registry technician (merge tech-info { active: false })))
      err-not-found
    )
  )
)

(define-public (submit-maintenance-record
  (equipment-id (string-ascii 64))
  (technician-id (string-ascii 64))
  (task-type (string-ascii 128))
  (task-date uint)
  (parts-used (string-ascii 256))
  (cost uint)
  (data-hash (buff 32))
  (digital-signature (buff 65))
)
  (let
    (
      (record-id (+ (var-get record-counter) u1))
      (duplicate-check (default-to false (map-get? record-existence-check { equipment-id: equipment-id, task-date: task-date })))
    )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (not duplicate-check) err-duplicate-record)
    (asserts! (> (len equipment-id) u0) err-invalid-data)
    (asserts! (> (len technician-id) u0) err-invalid-data)
    (asserts! (> (len task-type) u0) err-invalid-data)
    (asserts! (> task-date u0) err-invalid-data)
    (asserts! (is-eq (len data-hash) u32) err-invalid-data)
    (asserts! (is-eq (len digital-signature) u65) err-invalid-data)
    
    (match (map-get? technician-registry tx-sender)
      tech-info
        (begin
          (asserts! (get active tech-info) err-unauthorized)
          (map-set maintenance-records record-id {
            equipment-id: equipment-id,
            technician-id: technician-id,
            task-type: task-type,
            task-date: task-date,
            parts-used: parts-used,
            cost: cost,
            data-hash: data-hash,
            digital-signature: digital-signature,
            verified: false,
            timestamp: stacks-block-height,
            submitter: tx-sender
          })
          (map-set record-existence-check { equipment-id: equipment-id, task-date: task-date } true)
          (add-record-to-equipment equipment-id record-id)
          (var-set record-counter record-id)
          (ok record-id)
        )
      err-unauthorized
    )
  )
)

(define-public (verify-record (record-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? maintenance-records record-id)
      record
        (ok (map-set maintenance-records record-id (merge record { verified: true })))
      err-not-found
    )
  )
)

(define-public (update-record-cost (record-id uint) (new-cost uint))
  (begin
    (match (map-get? maintenance-records record-id)
      record
        (begin
          (asserts! (is-eq tx-sender (get submitter record)) err-unauthorized)
          (asserts! (not (get verified record)) err-unauthorized)
          (ok (map-set maintenance-records record-id (merge record { cost: new-cost })))
        )
      err-not-found
    )
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set contract-paused true))
  )
)

(define-public (resume-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set contract-paused false))
  )
)

(define-public (get-records-by-technician (technician principal))
  (ok (filter is-technician-record (list 
    u1 u2 u3 u4 u5 u6 u7 u8 u9 u10
  )))
)

(define-private (is-technician-record (record-id uint))
  (match (map-get? maintenance-records record-id)
    record (is-eq (get submitter record) tx-sender)
    false
  )
)

;; title: maintenance-record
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

