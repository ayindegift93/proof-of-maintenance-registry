;; Audit Index Smart Contract
;; Provides aggregated index of verified maintenance records for compliance reporting

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-not-found (err u401))
(define-constant err-already-exists (err u402))
(define-constant err-unauthorized (err u403))
(define-constant err-invalid-data (err u404))
(define-constant err-access-denied (err u405))

;; Access levels
(define-constant access-public u1)
(define-constant access-restricted u2)
(define-constant access-confidential u3)

;; Data Variables
(define-data-var audit-entry-counter uint u0)
(define-data-var report-counter uint u0)
(define-data-var indexing-enabled bool true)

;; Data Maps
(define-map audit-entries
  uint
  {
    record-id: uint,
    equipment-id: (string-ascii 64),
    task-type: (string-ascii 128),
    verification-status: (string-ascii 20),
    compliance-level: uint,
    indexed-at: uint,
    indexed-by: principal,
    access-level: uint
  }
)

(define-map equipment-audit-index
  (string-ascii 64)
  (list 100 uint) ;; audit entry IDs
)

(define-map compliance-reports
  uint
  {
    report-name: (string-ascii 128),
    report-type: (string-ascii 64),
    entry-count: uint,
    generated-by: principal,
    generated-at: uint,
    start-period: uint,
    end-period: uint,
    access-level: uint
  }
)

(define-map authorized-auditors
  principal
  {
    name: (string-ascii 128),
    organization: (string-ascii 128),
    access-level: uint,
    active: bool,
    authorized-at: uint,
    audits-performed: uint
  }
)

(define-map report-entries
  uint ;; report ID
  (list 200 uint) ;; audit entry IDs
)

(define-map record-audit-map
  uint ;; maintenance record ID
  uint ;; audit entry ID
)

(define-map access-logs
  { auditor: principal, entry-id: uint }
  { accessed-at: uint, access-count: uint }
)

;; Read-only functions

(define-read-only (get-audit-entry (entry-id uint))
  (ok (map-get? audit-entries entry-id))
)

(define-read-only (get-equipment-audit-history (equipment-id (string-ascii 64)))
  (ok (default-to (list) (map-get? equipment-audit-index equipment-id)))
)

(define-read-only (get-compliance-report (report-id uint))
  (ok (map-get? compliance-reports report-id))
)

(define-read-only (get-auditor-info (auditor principal))
  (ok (map-get? authorized-auditors auditor))
)

(define-read-only (get-report-entries (report-id uint))
  (ok (default-to (list) (map-get? report-entries report-id)))
)

(define-read-only (get-record-audit-entry (record-id uint))
  (ok (map-get? record-audit-map record-id))
)

(define-read-only (get-audit-count)
  (ok (var-get audit-entry-counter))
)

(define-read-only (get-report-count)
  (ok (var-get report-counter))
)

(define-read-only (is-auditor-authorized (auditor principal))
  (match (map-get? authorized-auditors auditor)
    auditor-info (ok (get active auditor-info))
    (ok false)
  )
)

(define-read-only (check-access-permission (auditor principal) (required-level uint))
  (match (map-get? authorized-auditors auditor)
    auditor-info
      (ok (and (get active auditor-info) (<= required-level (get access-level auditor-info))))
    (ok false)
  )
)

(define-read-only (get-access-log (auditor principal) (entry-id uint))
  (ok (map-get? access-logs { auditor: auditor, entry-id: entry-id }))
)

;; Private functions

(define-private (add-entry-to-equipment (equipment-id (string-ascii 64)) (entry-id uint))
  (let
    (
      (current-entries (default-to (list) (map-get? equipment-audit-index equipment-id)))
    )
    (map-set equipment-audit-index equipment-id (unwrap-panic (as-max-len? (append current-entries entry-id) u100)))
  )
)

(define-private (add-entry-to-report (report-id uint) (entry-id uint))
  (let
    (
      (current-entries (default-to (list) (map-get? report-entries report-id)))
    )
    (map-set report-entries report-id (unwrap-panic (as-max-len? (append current-entries entry-id) u200)))
  )
)

(define-private (increment-auditor-count (auditor principal))
  (match (map-get? authorized-auditors auditor)
    auditor-info
      (map-set authorized-auditors auditor (merge auditor-info { 
        audits-performed: (+ (get audits-performed auditor-info) u1) 
      }))
    false
  )
)

(define-private (log-access (auditor principal) (entry-id uint))
  (let
    (
      (existing-log (map-get? access-logs { auditor: auditor, entry-id: entry-id }))
    )
    (match existing-log
      log-info
        (map-set access-logs { auditor: auditor, entry-id: entry-id } {
          accessed-at: stacks-block-height,
          access-count: (+ (get access-count log-info) u1)
        })
      (map-set access-logs { auditor: auditor, entry-id: entry-id } {
        accessed-at: stacks-block-height,
        access-count: u1
      })
    )
  )
)

;; Public functions

(define-public (authorize-auditor
  (auditor principal)
  (name (string-ascii 128))
  (organization (string-ascii 128))
  (access-level uint)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? authorized-auditors auditor)) err-already-exists)
    (asserts! (or (is-eq access-level access-public)
                  (or (is-eq access-level access-restricted)
                      (is-eq access-level access-confidential))) err-invalid-data)
    (ok (map-set authorized-auditors auditor {
      name: name,
      organization: organization,
      access-level: access-level,
      active: true,
      authorized-at: stacks-block-height,
      audits-performed: u0
    }))
  )
)

(define-public (deauthorize-auditor (auditor principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? authorized-auditors auditor)
      auditor-info
        (ok (map-set authorized-auditors auditor (merge auditor-info { active: false })))
      err-not-found
    )
  )
)

(define-public (create-audit-entry
  (record-id uint)
  (equipment-id (string-ascii 64))
  (task-type (string-ascii 128))
  (verification-status (string-ascii 20))
  (compliance-level uint)
  (access-level uint)
)
  (let
    (
      (entry-id (+ (var-get audit-entry-counter) u1))
    )
    (asserts! (var-get indexing-enabled) err-unauthorized)
    (match (map-get? authorized-auditors tx-sender)
      auditor-info
        (begin
          (asserts! (get active auditor-info) err-unauthorized)
          (asserts! (<= access-level (get access-level auditor-info)) err-access-denied)
          (asserts! (> (len equipment-id) u0) err-invalid-data)
          (asserts! (> (len task-type) u0) err-invalid-data)
          (map-set audit-entries entry-id {
            record-id: record-id,
            equipment-id: equipment-id,
            task-type: task-type,
            verification-status: verification-status,
            compliance-level: compliance-level,
            indexed-at: stacks-block-height,
            indexed-by: tx-sender,
            access-level: access-level
          })
          (map-set record-audit-map record-id entry-id)
          (add-entry-to-equipment equipment-id entry-id)
          (increment-auditor-count tx-sender)
          (var-set audit-entry-counter entry-id)
          (ok entry-id)
        )
      err-unauthorized
    )
  )
)

(define-public (access-audit-entry (entry-id uint))
  (match (map-get? audit-entries entry-id)
    entry-info
      (match (map-get? authorized-auditors tx-sender)
        auditor-info
          (begin
            (asserts! (get active auditor-info) err-unauthorized)
            (asserts! (<= (get access-level entry-info) (get access-level auditor-info)) err-access-denied)
            (log-access tx-sender entry-id)
            (ok entry-info)
          )
        err-unauthorized
      )
    err-not-found
  )
)

(define-public (generate-compliance-report
  (report-name (string-ascii 128))
  (report-type (string-ascii 64))
  (start-period uint)
  (end-period uint)
  (access-level uint)
)
  (let
    (
      (report-id (+ (var-get report-counter) u1))
    )
    (match (map-get? authorized-auditors tx-sender)
      auditor-info
        (begin
          (asserts! (get active auditor-info) err-unauthorized)
          (asserts! (<= access-level (get access-level auditor-info)) err-access-denied)
          (asserts! (> (len report-name) u0) err-invalid-data)
          (asserts! (< start-period end-period) err-invalid-data)
          (map-set compliance-reports report-id {
            report-name: report-name,
            report-type: report-type,
            entry-count: u0,
            generated-by: tx-sender,
            generated-at: stacks-block-height,
            start-period: start-period,
            end-period: end-period,
            access-level: access-level
          })
          (var-set report-counter report-id)
          (ok report-id)
        )
      err-unauthorized
    )
  )
)

(define-public (add-entry-to-compliance-report (report-id uint) (entry-id uint))
  (match (map-get? compliance-reports report-id)
    report-info
      (begin
        (asserts! (is-eq tx-sender (get generated-by report-info)) err-unauthorized)
        (asserts! (is-some (map-get? audit-entries entry-id)) err-not-found)
        (add-entry-to-report report-id entry-id)
        (map-set compliance-reports report-id (merge report-info { 
          entry-count: (+ (get entry-count report-info) u1) 
        }))
        (ok true)
      )
    err-not-found
  )
)

(define-public (update-auditor-access-level (auditor principal) (new-level uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? authorized-auditors auditor)
      auditor-info
        (ok (map-set authorized-auditors auditor (merge auditor-info { access-level: new-level })))
      err-not-found
    )
  )
)

(define-public (toggle-indexing)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set indexing-enabled (not (var-get indexing-enabled))))
  )
)

(define-public (update-entry-access-level (entry-id uint) (new-level uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? audit-entries entry-id)
      entry-info
        (ok (map-set audit-entries entry-id (merge entry-info { access-level: new-level })))
      err-not-found
    )
  )
)

;; title: audit-index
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

