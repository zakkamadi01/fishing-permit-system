;; Fishing Permit System
;; A blockchain-based solution for managing fishing permits, tracking catches, and preventing overfishing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-permit-not-found (err u102))
(define-constant err-permit-expired (err u103))
(define-constant err-permit-revoked (err u104))
(define-constant err-invalid-zone (err u105))
(define-constant err-invalid-species (err u106))
(define-constant err-quota-exceeded (err u107))
(define-constant err-invalid-permit (err u108))
(define-constant err-not-permit-owner (err u109))
(define-constant err-already-authority (err u110))
(define-constant err-not-authority (err u111))
(define-constant err-invalid-duration (err u112))
(define-constant err-invalid-quota (err u113))
(define-constant err-violation-not-found (err u114))
(define-constant err-catch-not-found (err u115))

;; Data Variables
(define-data-var permit-id-nonce uint u0)
(define-data-var catch-id-nonce uint u0)
(define-data-var violation-id-nonce uint u0)
(define-data-var total-permits-issued uint u0)
(define-data-var total-permits-active uint u0)
(define-data-var total-catches-logged uint u0)
(define-data-var total-violations-recorded uint u0)

;; Data Maps
(define-map authorities principal bool)

(define-map permits
  uint
  {
    owner: principal,
    issue-date: uint,
    expiration-date: uint,
    zones: (list 10 uint),
    species: (list 10 (string-ascii 50)),
    quota-allocated: uint,
    quota-used: uint,
    active: bool,
    revoked: bool,
    issuing-authority: principal
  }
)

(define-map permit-owners principal (list 50 uint))

(define-map catch-logs
  uint
  {
    permit-id: uint,
    fisher: principal,
    species: (string-ascii 50),
    quantity: uint,
    zone: uint,
    timestamp: uint,
    verified: bool
  }
)

(define-map permit-catch-history uint (list 100 uint))

(define-map violations
  uint
  {
    permit-id: uint,
    violator: principal,
    violation-type: (string-ascii 100),
    description: (string-ascii 500),
    penalty-amount: uint,
    timestamp: uint,
    reported-by: principal,
    resolved: bool
  }
)

(define-map permit-violations uint (list 20 uint))

(define-map zone-activity
  uint
  {
    total-catches: uint,
    total-quantity: uint,
    active-permits: uint
  }
)

(define-map species-totals
  (string-ascii 50)
  {
    total-caught: uint,
    total-permits: uint
  }
)

;; Initialize contract owner as first authority
(map-set authorities contract-owner true)

;; Private Functions
(define-private (is-authority (user principal))
  (default-to false (map-get? authorities user))
)

(define-private (check-permit-validity (permit-id uint))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
      (current-time stacks-block-height)
    )
    (asserts! (get active permit-data) err-permit-revoked)
    (asserts! (not (get revoked permit-data)) err-permit-revoked)
    (asserts! (<= current-time (get expiration-date permit-data)) err-permit-expired)
    (ok true)
  )
)

(define-private (is-zone-authorized (permit-id uint) (zone uint))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) false))
      (authorized-zones (get zones permit-data))
    )
    (is-some (index-of authorized-zones zone))
  )
)

(define-private (is-species-authorized (permit-id uint) (species (string-ascii 50)))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) false))
      (authorized-species (get species permit-data))
    )
    (is-some (index-of authorized-species species))
  )
)

(define-private (update-permit-quota (permit-id uint) (quantity uint))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
      (current-used (get quota-used permit-data))
      (new-used (+ current-used quantity))
    )
    (asserts! (<= new-used (get quota-allocated permit-data)) err-quota-exceeded)
    (map-set permits permit-id (merge permit-data { quota-used: new-used }))
    (ok new-used)
  )
)

(define-private (add-permit-to-owner (owner principal) (permit-id uint))
  (let
    (
      (current-permits (default-to (list) (map-get? permit-owners owner)))
      (new-list (unwrap-panic (as-max-len? (append current-permits permit-id) u50)))
    )
    (map-set permit-owners owner new-list)
    true
  )
)

(define-private (add-catch-to-permit (permit-id uint) (catch-id uint))
  (let
    (
      (current-catches (default-to (list) (map-get? permit-catch-history permit-id)))
      (new-list (unwrap-panic (as-max-len? (append current-catches catch-id) u100)))
    )
    (map-set permit-catch-history permit-id new-list)
    true
  )
)

(define-private (add-violation-to-permit (permit-id uint) (violation-id uint))
  (let
    (
      (current-violations (default-to (list) (map-get? permit-violations permit-id)))
      (new-list (unwrap-panic (as-max-len? (append current-violations violation-id) u20)))
    )
    (map-set permit-violations permit-id new-list)
    true
  )
)

(define-private (update-zone-stats (zone uint) (quantity uint))
  (let
    (
      (current-stats (default-to { total-catches: u0, total-quantity: u0, active-permits: u0 } 
                                  (map-get? zone-activity zone)))
    )
    (map-set zone-activity zone 
      {
        total-catches: (+ (get total-catches current-stats) u1),
        total-quantity: (+ (get total-quantity current-stats) quantity),
        active-permits: (get active-permits current-stats)
      }
    )
    true
  )
)

(define-private (update-species-stats (species (string-ascii 50)) (quantity uint))
  (let
    (
      (current-stats (default-to { total-caught: u0, total-permits: u0 } 
                                  (map-get? species-totals species)))
    )
    (map-set species-totals species 
      {
        total-caught: (+ (get total-caught current-stats) quantity),
        total-permits: (get total-permits current-stats)
      }
    )
    true
  )
)

;; Public Functions

;; Authority Management
(define-public (add-authority (new-authority principal))
  (begin
    (asserts! (is-authority tx-sender) err-not-authorized)
    (asserts! (not (is-authority new-authority)) err-already-authority)
    (map-set authorities new-authority true)
    (ok true)
  )
)

(define-public (remove-authority (authority principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (is-eq authority contract-owner)) err-owner-only)
    (asserts! (is-authority authority) err-not-authority)
    (map-delete authorities authority)
    (ok true)
  )
)

;; Permit Management
(define-public (issue-permit 
    (owner principal) 
    (duration uint) 
    (zones (list 10 uint)) 
    (species (list 10 (string-ascii 50))) 
    (quota uint))
  (let
    (
      (new-permit-id (+ (var-get permit-id-nonce) u1))
      (current-time stacks-block-height)
      (expiration (+ current-time duration))
    )
    (asserts! (is-authority tx-sender) err-not-authorized)
    (asserts! (> duration u0) err-invalid-duration)
    (asserts! (> quota u0) err-invalid-quota)
    
    (map-set permits new-permit-id
      {
        owner: owner,
        issue-date: current-time,
        expiration-date: expiration,
        zones: zones,
        species: species,
        quota-allocated: quota,
        quota-used: u0,
        active: true,
        revoked: false,
        issuing-authority: tx-sender
      }
    )
    
    (var-set permit-id-nonce new-permit-id)
    (var-set total-permits-issued (+ (var-get total-permits-issued) u1))
    (var-set total-permits-active (+ (var-get total-permits-active) u1))
    
    (add-permit-to-owner owner new-permit-id)
    
    (ok new-permit-id)
  )
)

(define-public (revoke-permit (permit-id uint) (reason (string-ascii 500)))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
    )
    (asserts! (is-authority tx-sender) err-not-authorized)
    (asserts! (get active permit-data) err-permit-revoked)
    
    (map-set permits permit-id (merge permit-data { active: false, revoked: true }))
    (var-set total-permits-active (- (var-get total-permits-active) u1))
    
    (ok true)
  )
)

(define-public (transfer-permit (permit-id uint) (new-owner principal))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
    )
    (asserts! (is-eq tx-sender (get owner permit-data)) err-not-permit-owner)
    (try! (check-permit-validity permit-id))
    
    (map-set permits permit-id (merge permit-data { owner: new-owner }))
    (add-permit-to-owner new-owner permit-id)
    
    (ok true)
  )
)

(define-public (renew-permit (permit-id uint) (additional-duration uint))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
      (new-expiration (+ (get expiration-date permit-data) additional-duration))
    )
    (asserts! (is-authority tx-sender) err-not-authorized)
    (asserts! (> additional-duration u0) err-invalid-duration)
    
    (map-set permits permit-id (merge permit-data { expiration-date: new-expiration }))
    
    (ok new-expiration)
  )
)

(define-public (set-permit-quota (permit-id uint) (new-quota uint))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
    )
    (asserts! (is-authority tx-sender) err-not-authorized)
    (asserts! (>= new-quota (get quota-used permit-data)) err-invalid-quota)
    
    (map-set permits permit-id (merge permit-data { quota-allocated: new-quota }))
    
    (ok true)
  )
)

;; Catch Logging
(define-public (log-catch 
    (permit-id uint) 
    (species (string-ascii 50)) 
    (quantity uint) 
    (zone uint))
  (let
    (
      (new-catch-id (+ (var-get catch-id-nonce) u1))
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
    )
    (asserts! (is-eq tx-sender (get owner permit-data)) err-not-permit-owner)
    (try! (check-permit-validity permit-id))
    (asserts! (is-zone-authorized permit-id zone) err-invalid-zone)
    (asserts! (is-species-authorized permit-id species) err-invalid-species)
    (try! (update-permit-quota permit-id quantity))
    
    (map-set catch-logs new-catch-id
      {
        permit-id: permit-id,
        fisher: tx-sender,
        species: species,
        quantity: quantity,
        zone: zone,
        timestamp: stacks-block-height,
        verified: false
      }
    )
    
    (var-set catch-id-nonce new-catch-id)
    (var-set total-catches-logged (+ (var-get total-catches-logged) u1))
    
    (add-catch-to-permit permit-id new-catch-id)
    (update-zone-stats zone quantity)
    (update-species-stats species quantity)
    
    (ok new-catch-id)
  )
)

(define-public (verify-catch (catch-id uint))
  (let
    (
      (catch-data (unwrap! (map-get? catch-logs catch-id) err-catch-not-found))
    )
    (asserts! (is-authority tx-sender) err-not-authorized)
    
    (map-set catch-logs catch-id (merge catch-data { verified: true }))
    
    (ok true)
  )
)

;; Violation Management
(define-public (report-violation 
    (permit-id uint) 
    (violation-type (string-ascii 100)) 
    (description (string-ascii 500)) 
    (penalty uint))
  (let
    (
      (new-violation-id (+ (var-get violation-id-nonce) u1))
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
    )
    (asserts! (is-authority tx-sender) err-not-authorized)
    
    (map-set violations new-violation-id
      {
        permit-id: permit-id,
        violator: (get owner permit-data),
        violation-type: violation-type,
        description: description,
        penalty-amount: penalty,
        timestamp: stacks-block-height,
        reported-by: tx-sender,
        resolved: false
      }
    )
    
    (var-set violation-id-nonce new-violation-id)
    (var-set total-violations-recorded (+ (var-get total-violations-recorded) u1))
    
    (add-violation-to-permit permit-id new-violation-id)
    
    (ok new-violation-id)
  )
)

(define-public (resolve-violation (violation-id uint))
  (let
    (
      (violation-data (unwrap! (map-get? violations violation-id) err-violation-not-found))
    )
    (asserts! (is-authority tx-sender) err-not-authorized)
    
    (map-set violations violation-id (merge violation-data { resolved: true }))
    
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-permit (permit-id uint))
  (ok (map-get? permits permit-id))
)

(define-read-only (get-catch-log (catch-id uint))
  (ok (map-get? catch-logs catch-id))
)

(define-read-only (get-violation (violation-id uint))
  (ok (map-get? violations violation-id))
)

(define-read-only (get-permits-by-owner (owner principal))
  (ok (map-get? permit-owners owner))
)

(define-read-only (get-permit-catches (permit-id uint))
  (ok (map-get? permit-catch-history permit-id))
)

(define-read-only (get-permit-violations (permit-id uint))
  (ok (map-get? permit-violations permit-id))
)

(define-read-only (get-zone-activity (zone uint))
  (ok (map-get? zone-activity zone))
)

(define-read-only (get-species-totals (species (string-ascii 50)))
  (ok (map-get? species-totals species))
)

(define-read-only (is-valid-permit (permit-id uint))
  (match (check-permit-validity permit-id)
    success (ok true)
    error (ok false)
  )
)

(define-read-only (check-authority (user principal))
  (ok (is-authority user))
)

(define-read-only (get-remaining-quota (permit-id uint))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
    )
    (ok (- (get quota-allocated permit-data) (get quota-used permit-data)))
  )
)

(define-read-only (get-system-stats)
  (ok {
    total-permits-issued: (var-get total-permits-issued),
    total-permits-active: (var-get total-permits-active),
    total-catches-logged: (var-get total-catches-logged),
    total-violations-recorded: (var-get total-violations-recorded)
  })
)

(define-read-only (get-permit-status (permit-id uint))
  (let
    (
      (permit-data (unwrap! (map-get? permits permit-id) err-permit-not-found))
      (is-valid (is-ok (check-permit-validity permit-id)))
    )
    (ok {
      active: (get active permit-data),
      revoked: (get revoked permit-data),
      expired: (> stacks-block-height (get expiration-date permit-data)),
      valid: is-valid,
      quota-remaining: (- (get quota-allocated permit-data) (get quota-used permit-data))
    })
  )
)

;; title: fishing-permit-system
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

