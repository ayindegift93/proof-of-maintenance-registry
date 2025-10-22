;; Verification DAO Smart Contract
;; Governs verification process for maintenance records through decentralized voting

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-invalid-role (err u204))
(define-constant err-already-voted (err u205))
(define-constant err-proposal-closed (err u206))
(define-constant err-insufficient-votes (err u207))

;; Role types
(define-constant role-insurer u1)
(define-constant role-auditor u2)
(define-constant role-manufacturer u3)
(define-constant role-regulator u4)

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var voting-threshold uint u3)
(define-data-var proposal-duration uint u144) ;; ~24 hours in blocks

;; Data Maps
(define-map dao-members
  principal
  {
    role: uint,
    reputation: uint,
    active: bool,
    joined-at: uint,
    votes-cast: uint
  }
)

(define-map verification-proposals
  uint
  {
    record-id: uint,
    proposer: principal,
    yes-votes: uint,
    no-votes: uint,
    status: (string-ascii 20),
    created-at: uint,
    expires-at: uint,
    executed: bool
  }
)

(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, voted-at: uint }
)

(define-map member-proposals
  principal
  (list 50 uint)
)

(define-map role-names
  uint
  (string-ascii 20)
)

;; Initialize role names
(map-set role-names role-insurer "insurer")
(map-set role-names role-auditor "auditor")
(map-set role-names role-manufacturer "manufacturer")
(map-set role-names role-regulator "regulator")

;; Read-only functions

(define-read-only (get-member-info (member principal))
  (ok (map-get? dao-members member))
)

(define-read-only (get-proposal (proposal-id uint))
  (ok (map-get? verification-proposals proposal-id))
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (ok (map-get? proposal-votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-voting-threshold)
  (ok (var-get voting-threshold))
)

(define-read-only (get-proposal-count)
  (ok (var-get proposal-counter))
)

(define-read-only (is-member-active (member principal))
  (match (map-get? dao-members member)
    member-info (ok (get active member-info))
    (ok false)
  )
)

(define-read-only (get-member-proposals (member principal))
  (ok (default-to (list) (map-get? member-proposals member)))
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (ok (is-some (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })))
)

(define-read-only (get-role-name (role-id uint))
  (ok (map-get? role-names role-id))
)

;; Private functions

(define-private (is-valid-role (role uint))
  (or (is-eq role role-insurer)
      (or (is-eq role role-auditor)
          (or (is-eq role role-manufacturer)
              (is-eq role role-regulator))))
)

(define-private (add-proposal-to-member (member principal) (proposal-id uint))
  (let
    (
      (current-proposals (default-to (list) (map-get? member-proposals member)))
    )
    (map-set member-proposals member (unwrap-panic (as-max-len? (append current-proposals proposal-id) u50)))
  )
)

(define-private (increment-member-votes (member principal))
  (match (map-get? dao-members member)
    member-info
      (map-set dao-members member (merge member-info { votes-cast: (+ (get votes-cast member-info) u1) }))
    false
  )
)

(define-private (update-member-reputation (member principal) (increment uint))
  (match (map-get? dao-members member)
    member-info
      (map-set dao-members member (merge member-info { reputation: (+ (get reputation member-info) increment) }))
    false
  )
)

;; Public functions

(define-public (register-member (role uint))
  (begin
    (asserts! (is-valid-role role) err-invalid-role)
    (asserts! (is-none (map-get? dao-members tx-sender)) err-already-exists)
    (ok (map-set dao-members tx-sender {
      role: role,
      reputation: u100,
      active: true,
      joined-at: stacks-block-height,
      votes-cast: u0
    }))
  )
)

(define-public (deactivate-member (member principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? dao-members member)
      member-info
        (ok (map-set dao-members member (merge member-info { active: false })))
      err-not-found
    )
  )
)

(define-public (create-verification-proposal (record-id uint))
  (let
    (
      (proposal-id (+ (var-get proposal-counter) u1))
      (expires-at (+ stacks-block-height (var-get proposal-duration)))
    )
    (match (map-get? dao-members tx-sender)
      member-info
        (begin
          (asserts! (get active member-info) err-unauthorized)
          (map-set verification-proposals proposal-id {
            record-id: record-id,
            proposer: tx-sender,
            yes-votes: u0,
            no-votes: u0,
            status: "active",
            created-at: stacks-block-height,
            expires-at: expires-at,
            executed: false
          })
          (add-proposal-to-member tx-sender proposal-id)
          (var-set proposal-counter proposal-id)
          (ok proposal-id)
        )
      err-unauthorized
    )
  )
)

(define-public (cast-vote (proposal-id uint) (vote-yes bool))
  (let
    (
      (voter tx-sender)
    )
    (match (map-get? verification-proposals proposal-id)
      proposal
        (begin
          (asserts! (< stacks-block-height (get expires-at proposal)) err-proposal-closed)
          (asserts! (not (get executed proposal)) err-proposal-closed)
          (asserts! (is-eq (get status proposal) "active") err-proposal-closed)
          (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })) err-already-voted)
          
          (match (map-get? dao-members voter)
            member-info
              (begin
                (asserts! (get active member-info) err-unauthorized)
                (map-set proposal-votes { proposal-id: proposal-id, voter: voter } { vote: vote-yes, voted-at: stacks-block-height })
                (if vote-yes
                  (map-set verification-proposals proposal-id (merge proposal { yes-votes: (+ (get yes-votes proposal) u1) }))
                  (map-set verification-proposals proposal-id (merge proposal { no-votes: (+ (get no-votes proposal) u1) }))
                )
                (increment-member-votes voter)
                (ok true)
              )
            err-unauthorized
          )
        )
      err-not-found
    )
  )
)

(define-public (execute-proposal (proposal-id uint))
  (match (map-get? verification-proposals proposal-id)
    proposal
      (begin
        (asserts! (not (get executed proposal)) err-proposal-closed)
        (asserts! (>= (get yes-votes proposal) (var-get voting-threshold)) err-insufficient-votes)
        (map-set verification-proposals proposal-id (merge proposal { 
          status: "approved",
          executed: true 
        }))
        (update-member-reputation (get proposer proposal) u10)
        (ok true)
      )
    err-not-found
  )
)

(define-public (reject-proposal (proposal-id uint))
  (match (map-get? verification-proposals proposal-id)
    proposal
      (begin
        (asserts! (not (get executed proposal)) err-proposal-closed)
        (asserts! (or 
          (>= (get no-votes proposal) (var-get voting-threshold))
          (>= stacks-block-height (get expires-at proposal))
        ) err-unauthorized)
        (map-set verification-proposals proposal-id (merge proposal { 
          status: "rejected",
          executed: true 
        }))
        (ok true)
      )
    err-not-found
  )
)

(define-public (update-voting-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-threshold u0) err-invalid-role)
    (ok (var-set voting-threshold new-threshold))
  )
)

(define-public (update-proposal-duration (new-duration uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-duration u0) err-invalid-role)
    (ok (var-set proposal-duration new-duration))
  )
)

(define-public (increase-member-reputation (member principal) (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (update-member-reputation member amount))
  )
)

;; title: verification-dao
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

