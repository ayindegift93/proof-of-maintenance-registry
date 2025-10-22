;; IoT Integration Adapter Smart Contract
;; Links off-chain IoT sensor data with on-chain maintenance records

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-already-exists (err u302))
(define-constant err-unauthorized (err u303))
(define-constant err-invalid-data (err u304))
(define-constant err-discrepancy-found (err u305))
(define-constant err-device-inactive (err u306))

;; Data Variables
(define-data-var sensor-event-counter uint u0)
(define-data-var oracle-address principal tx-sender)
(define-data-var verification-window uint u10) ;; blocks for data verification

;; Data Maps
(define-map iot-devices
  (string-ascii 64)
  {
    device-type: (string-ascii 64),
    equipment-id: (string-ascii 64),
    registered-by: principal,
    active: bool,
    last-reading: uint,
    registered-at: uint
  }
)

(define-map sensor-events
  uint
  {
    device-id: (string-ascii 64),
    event-type: (string-ascii 64),
    event-data: (string-ascii 256),
    event-hash: (buff 32),
    timestamp: uint,
    block-recorded: uint,
    verified: bool
  }
)

(define-map maintenance-iot-link
  uint ;; maintenance record ID
  (list 20 uint) ;; linked sensor event IDs
)

(define-map sensor-event-links
  uint ;; sensor event ID
  uint ;; maintenance record ID
)

(define-map discrepancy-flags
  uint ;; maintenance record ID
  {
    flagged: bool,
    reason: (string-ascii 256),
    flagged-at: uint,
    flagged-by: principal
  }
)

(define-map authorized-oracles
  principal
  {
    name: (string-ascii 128),
    active: bool,
    events-submitted: uint,
    authorized-at: uint
  }
)

;; Read-only functions

(define-read-only (get-device-info (device-id (string-ascii 64)))
  (ok (map-get? iot-devices device-id))
)

(define-read-only (get-sensor-event (event-id uint))
  (ok (map-get? sensor-events event-id))
)

(define-read-only (get-linked-events (record-id uint))
  (ok (default-to (list) (map-get? maintenance-iot-link record-id)))
)

(define-read-only (get-event-record-link (event-id uint))
  (ok (map-get? sensor-event-links event-id))
)

(define-read-only (get-discrepancy-info (record-id uint))
  (ok (map-get? discrepancy-flags record-id))
)

(define-read-only (is-device-active (device-id (string-ascii 64)))
  (match (map-get? iot-devices device-id)
    device-info (ok (get active device-info))
    (ok false)
  )
)

(define-read-only (get-oracle-info (oracle principal))
  (ok (map-get? authorized-oracles oracle))
)

(define-read-only (get-event-count)
  (ok (var-get sensor-event-counter))
)

(define-read-only (is-oracle-authorized (oracle principal))
  (match (map-get? authorized-oracles oracle)
    oracle-info (ok (get active oracle-info))
    (ok false)
  )
)

;; Private functions

(define-private (add-event-to-record (record-id uint) (event-id uint))
  (let
    (
      (current-events (default-to (list) (map-get? maintenance-iot-link record-id)))
    )
    (map-set maintenance-iot-link record-id (unwrap-panic (as-max-len? (append current-events event-id) u20)))
  )
)

(define-private (increment-oracle-events (oracle principal))
  (match (map-get? authorized-oracles oracle)
    oracle-info
      (map-set authorized-oracles oracle (merge oracle-info { 
        events-submitted: (+ (get events-submitted oracle-info) u1) 
      }))
    false
  )
)

;; Public functions

(define-public (register-iot-device
  (device-id (string-ascii 64))
  (device-type (string-ascii 64))
  (equipment-id (string-ascii 64))
)
  (begin
    (asserts! (is-none (map-get? iot-devices device-id)) err-already-exists)
    (asserts! (> (len device-id) u0) err-invalid-data)
    (asserts! (> (len device-type) u0) err-invalid-data)
    (asserts! (> (len equipment-id) u0) err-invalid-data)
    (ok (map-set iot-devices device-id {
      device-type: device-type,
      equipment-id: equipment-id,
      registered-by: tx-sender,
      active: true,
      last-reading: u0,
      registered-at: stacks-block-height
    }))
  )
)

(define-public (deactivate-device (device-id (string-ascii 64)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? iot-devices device-id)
      device-info
        (ok (map-set iot-devices device-id (merge device-info { active: false })))
      err-not-found
    )
  )
)

(define-public (authorize-oracle (oracle principal) (name (string-ascii 128)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? authorized-oracles oracle)) err-already-exists)
    (ok (map-set authorized-oracles oracle {
      name: name,
      active: true,
      events-submitted: u0,
      authorized-at: stacks-block-height
    }))
  )
)

(define-public (deauthorize-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? authorized-oracles oracle)
      oracle-info
        (ok (map-set authorized-oracles oracle (merge oracle-info { active: false })))
      err-not-found
    )
  )
)

(define-public (submit-sensor-event
  (device-id (string-ascii 64))
  (event-type (string-ascii 64))
  (event-data (string-ascii 256))
  (event-hash (buff 32))
  (timestamp uint)
)
  (let
    (
      (event-id (+ (var-get sensor-event-counter) u1))
    )
    (match (map-get? authorized-oracles tx-sender)
      oracle-info
        (begin
          (asserts! (get active oracle-info) err-unauthorized)
          (match (map-get? iot-devices device-id)
            device-info
              (begin
                (asserts! (get active device-info) err-device-inactive)
                (asserts! (> timestamp u0) err-invalid-data)
                (asserts! (is-eq (len event-hash) u32) err-invalid-data)
                (map-set sensor-events event-id {
                  device-id: device-id,
                  event-type: event-type,
                  event-data: event-data,
                  event-hash: event-hash,
                  timestamp: timestamp,
                  block-recorded: stacks-block-height,
                  verified: false
                })
                (map-set iot-devices device-id (merge device-info { last-reading: timestamp }))
                (increment-oracle-events tx-sender)
                (var-set sensor-event-counter event-id)
                (ok event-id)
              )
            err-not-found
          )
        )
      err-unauthorized
    )
  )
)

(define-public (link-event-to-record (record-id uint) (event-id uint))
  (begin
    (match (map-get? authorized-oracles tx-sender)
      oracle-info
        (begin
          (asserts! (get active oracle-info) err-unauthorized)
          (asserts! (is-some (map-get? sensor-events event-id)) err-not-found)
          (map-set sensor-event-links event-id record-id)
          (add-event-to-record record-id event-id)
          (ok true)
        )
      err-unauthorized
    )
  )
)

(define-public (verify-sensor-event (event-id uint))
  (begin
    (match (map-get? authorized-oracles tx-sender)
      oracle-info
        (begin
          (asserts! (get active oracle-info) err-unauthorized)
          (match (map-get? sensor-events event-id)
            event-info
              (ok (map-set sensor-events event-id (merge event-info { verified: true })))
            err-not-found
          )
        )
      err-unauthorized
    )
  )
)

(define-public (flag-discrepancy
  (record-id uint)
  (reason (string-ascii 256))
)
  (begin
    (match (map-get? authorized-oracles tx-sender)
      oracle-info
        (begin
          (asserts! (get active oracle-info) err-unauthorized)
          (ok (map-set discrepancy-flags record-id {
            flagged: true,
            reason: reason,
            flagged-at: stacks-block-height,
            flagged-by: tx-sender
          }))
        )
      err-unauthorized
    )
  )
)

(define-public (clear-discrepancy (record-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? discrepancy-flags record-id)
      flag-info
        (ok (map-set discrepancy-flags record-id (merge flag-info { flagged: false })))
      err-not-found
    )
  )
)

(define-public (update-verification-window (new-window uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-window u0) err-invalid-data)
    (ok (var-set verification-window new-window))
  )
)

(define-public (update-device-equipment (device-id (string-ascii 64)) (new-equipment-id (string-ascii 64)))
  (begin
    (match (map-get? iot-devices device-id)
      device-info
        (begin
          (asserts! (is-eq tx-sender (get registered-by device-info)) err-unauthorized)
          (ok (map-set iot-devices device-id (merge device-info { equipment-id: new-equipment-id })))
        )
      err-not-found
    )
  )
)

;; title: iot-integration-adapter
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

