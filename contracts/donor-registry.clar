;; Donor Registry Contract
;; Manages organ donation registration, NFT minting, and consent tracking for immutable donor IDs

;; Token Definitions
(define-non-fungible-token donor-nft uint)

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-DONOR-NOT-FOUND (err u101))
(define-constant ERR-DONOR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-CONSENT (err u103))
(define-constant ERR-NFT-MINT-FAILED (err u104))
(define-constant ERR-INVALID-DONOR-ID (err u105))
(define-constant ERR-CONSENT-EXPIRED (err u106))
(define-constant ERR-FAMILY-OVERRIDE (err u107))
(define-constant MAX-NAME-LENGTH u100)
(define-constant MAX-ORGANS-LIST u20)
(define-constant CONSENT-VALID-BLOCKS u144000) ;; ~1000 days

;; Data Variables
(define-data-var donor-counter uint u0)
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var emergency-contact-required bool true)

;; Data Maps
(define-map donors
  { donor-id: uint }
  {
    owner: principal,
    full-name: (string-ascii 100),
    date-of-birth: uint,
    blood-type: (string-ascii 5),
    emergency-contact: principal,
    registration-date: uint,
    consent-timestamp: uint,
    is-active: bool,
    family-override-allowed: bool,
    nft-minted: bool
  }
)

(define-map consent-details
  { donor-id: uint }
  {
    organs-consented: (list 20 (string-ascii 20)),
    conditional-consent: bool,
    conditions: (string-ascii 300),
    witness: (optional principal),
    medical-restrictions: (string-ascii 200),
    consent-valid-until: uint
  }
)

(define-map donor-by-principal
  { owner: principal }
  { donor-id: uint }
)

(define-map family-contacts
  { donor-id: uint, contact-id: uint }
  {
    contact-principal: principal,
    relationship: (string-ascii 50),
    priority-level: uint,
    notification-consent: bool
  }
)

(define-map consent-history
  { donor-id: uint, version: uint }
  {
    timestamp: uint,
    action: (string-ascii 50),
    previous-organs: (list 20 (string-ascii 20)),
    new-organs: (list 20 (string-ascii 20)),
    updated-by: principal
  }
)

(define-map family-contact-counters
  { donor-id: uint }
  { counter: uint }
)

(define-map consent-version-counters
  { donor-id: uint }
  { counter: uint }
)

;; Public Functions

;; Register as an organ donor and mint NFT ID
(define-public (register-donor
    (full-name (string-ascii 100))
    (date-of-birth uint)
    (blood-type (string-ascii 5))
    (emergency-contact principal)
    (organs-consented (list 20 (string-ascii 20)))
    (conditional-consent bool)
    (conditions (string-ascii 300))
  )
  (let
    (
      (donor-id (+ (var-get donor-counter) u1))
      (current-block stacks-block-height)
      (consent-expiry (+ current-block CONSENT-VALID-BLOCKS))
    )
    ;; Check if user already registered
    (asserts! (is-none (map-get? donor-by-principal { owner: tx-sender })) ERR-DONOR-ALREADY-EXISTS)
    ;; Validate inputs
    (asserts! (<= (len full-name) MAX-NAME-LENGTH) ERR-INVALID-CONSENT)
    (asserts! (> date-of-birth u0) ERR-INVALID-CONSENT)
    (asserts! (<= (len organs-consented) MAX-ORGANS-LIST) ERR-INVALID-CONSENT)
    
    ;; Create donor record
    (map-set donors
      { donor-id: donor-id }
      {
        owner: tx-sender,
        full-name: full-name,
        date-of-birth: date-of-birth,
        blood-type: blood-type,
        emergency-contact: emergency-contact,
        registration-date: current-block,
        consent-timestamp: current-block,
        is-active: true,
        family-override-allowed: true,
        nft-minted: false
      }
    )
    
    ;; Create consent details
    (map-set consent-details
      { donor-id: donor-id }
      {
        organs-consented: organs-consented,
        conditional-consent: conditional-consent,
        conditions: conditions,
        witness: none,
        medical-restrictions: "",
        consent-valid-until: consent-expiry
      }
    )
    
    ;; Map principal to donor ID
    (map-set donor-by-principal
      { owner: tx-sender }
      { donor-id: donor-id }
    )
    
    ;; Initialize counters
    (map-set family-contact-counters
      { donor-id: donor-id }
      { counter: u0 }
    )
    
    (map-set consent-version-counters
      { donor-id: donor-id }
      { counter: u0 }
    )
    
    ;; Update global counter
    (var-set donor-counter donor-id)
    
    ;; Mint NFT
    (match (nft-mint? donor-nft donor-id tx-sender)
      success (begin
        (map-set donors
          { donor-id: donor-id }
          (merge (unwrap-panic (map-get? donors { donor-id: donor-id })) { nft-minted: true })
        )
        (ok donor-id)
      )
      error ERR-NFT-MINT-FAILED
    )
  )
)

;; Update consent preferences
(define-public (update-consent
    (donor-id uint)
    (new-organs (list 20 (string-ascii 20)))
    (conditional-consent bool)
    (conditions (string-ascii 300))
  )
  (let
    (
      (donor-data (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
      (current-consent (unwrap! (map-get? consent-details { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
      (version-counter (default-to u0 (get counter (map-get? consent-version-counters { donor-id: donor-id }))))
      (new-version (+ version-counter u1))
      (current-block stacks-block-height)
    )
    ;; Authorization check
    (asserts! (is-eq tx-sender (get owner donor-data)) ERR-UNAUTHORIZED)
    (asserts! (get is-active donor-data) ERR-INVALID-CONSENT)
    
    ;; Record consent history
    (map-set consent-history
      { donor-id: donor-id, version: new-version }
      {
        timestamp: current-block,
        action: "consent-updated",
        previous-organs: (get organs-consented current-consent),
        new-organs: new-organs,
        updated-by: tx-sender
      }
    )
    
    ;; Update consent details
    (map-set consent-details
      { donor-id: donor-id }
      (merge current-consent {
        organs-consented: new-organs,
        conditional-consent: conditional-consent,
        conditions: conditions,
        consent-valid-until: (+ current-block CONSENT-VALID-BLOCKS)
      })
    )
    
    ;; Update donor timestamp
    (map-set donors
      { donor-id: donor-id }
      (merge donor-data { consent-timestamp: current-block })
    )
    
    ;; Update version counter
    (map-set consent-version-counters
      { donor-id: donor-id }
      { counter: new-version }
    )
    
    (ok new-version)
  )
)

;; Add family emergency contact
(define-public (add-family-contact
    (donor-id uint)
    (contact-principal principal)
    (relationship (string-ascii 50))
    (priority-level uint)
  )
  (let
    (
      (donor-data (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
      (contact-counter (default-to u0 (get counter (map-get? family-contact-counters { donor-id: donor-id }))))
      (contact-id (+ contact-counter u1))
    )
    ;; Authorization check
    (asserts! (is-eq tx-sender (get owner donor-data)) ERR-UNAUTHORIZED)
    
    ;; Add family contact
    (map-set family-contacts
      { donor-id: donor-id, contact-id: contact-id }
      {
        contact-principal: contact-principal,
        relationship: relationship,
        priority-level: priority-level,
        notification-consent: true
      }
    )
    
    ;; Update counter
    (map-set family-contact-counters
      { donor-id: donor-id }
      { counter: contact-id }
    )
    
    (ok contact-id)
  )
)

;; Deactivate donor registration (reversible)
(define-public (deactivate-donor (donor-id uint))
  (let
    (
      (donor-data (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
    )
    ;; Authorization check
    (asserts! (is-eq tx-sender (get owner donor-data)) ERR-UNAUTHORIZED)
    
    ;; Update donor status
    (map-set donors
      { donor-id: donor-id }
      (merge donor-data { is-active: false })
    )
    
    (ok true)
  )
)

;; Reactivate donor registration
(define-public (reactivate-donor (donor-id uint))
  (let
    (
      (donor-data (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
    )
    ;; Authorization check
    (asserts! (is-eq tx-sender (get owner donor-data)) ERR-UNAUTHORIZED)
    
    ;; Update donor status and refresh consent
    (map-set donors
      { donor-id: donor-id }
      (merge donor-data {
        is-active: true,
        consent-timestamp: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Admin function to verify donor eligibility
(define-public (verify-donor-eligibility (donor-id uint) (eligible bool))
  (let
    (
      (donor-data (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
    )
    ;; Admin authorization
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Update eligibility status (this could be extended with medical verification)
    ;; For now, we just update the active status based on admin verification
    (map-set donors
      { donor-id: donor-id }
      (merge donor-data { is-active: eligible })
    )
    
    (ok eligible)
  )
)

;; Read Only Functions

;; Get donor information by donor ID
(define-read-only (get-donor (donor-id uint))
  (map-get? donors { donor-id: donor-id })
)

;; Get donor ID by principal
(define-read-only (get-donor-id (owner principal))
  (get donor-id (map-get? donor-by-principal { owner: owner }))
)

;; Get consent details
(define-read-only (get-consent-details (donor-id uint))
  (map-get? consent-details { donor-id: donor-id })
)

;; Get family contact
(define-read-only (get-family-contact (donor-id uint) (contact-id uint))
  (map-get? family-contacts { donor-id: donor-id, contact-id: contact-id })
)

;; Get consent history entry
(define-read-only (get-consent-history (donor-id uint) (version uint))
  (map-get? consent-history { donor-id: donor-id, version: version })
)

;; Check if donor is eligible for donation
(define-read-only (is-eligible-donor (donor-id uint))
  (match (map-get? donors { donor-id: donor-id })
    donor-data (and
      (get is-active donor-data)
      (get nft-minted donor-data)
    )
    false
  )
)

;; Check if consent is still valid
(define-read-only (is-consent-valid (donor-id uint))
  (match (map-get? consent-details { donor-id: donor-id })
    consent-data (> (get consent-valid-until consent-data) stacks-block-height)
    false
  )
)

;; Get total registered donors
(define-read-only (get-total-donors)
  (var-get donor-counter)
)

;; Get NFT owner
(define-read-only (get-nft-owner (donor-id uint))
  (nft-get-owner? donor-nft donor-id)
)

;; Verify donor status for medical personnel
(define-read-only (verify-donor-status (donor-id uint))
  (let
    (
      (donor-data (map-get? donors { donor-id: donor-id }))
      (consent-data (map-get? consent-details { donor-id: donor-id }))
    )
    (match donor-data
      donor-info (match consent-data
        consent-info {
          is-active: (get is-active donor-info),
          consent-valid: (> (get consent-valid-until consent-info) stacks-block-height),
          nft-verified: (get nft-minted donor-info),
          has-conditional-consent: (get conditional-consent consent-info)
        }
        { is-active: false, consent-valid: false, nft-verified: false, has-conditional-consent: false }
      )
      { is-active: false, consent-valid: false, nft-verified: false, has-conditional-consent: false }
    )
  )
)

;; Private Functions

;; Helper function to validate organ list
(define-private (is-valid-organ-list (organs (list 20 (string-ascii 20))))
  (<= (len organs) MAX-ORGANS-LIST)
)

