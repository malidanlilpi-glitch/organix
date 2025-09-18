;; Medical Records Contract
;; Handles medical information, eligibility status, and healthcare provider interactions for organ donation

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-RECORD-NOT-FOUND (err u201))
(define-constant ERR-INVALID-PROVIDER (err u202))
(define-constant ERR-MEDICAL-RESTRICTION (err u203))
(define-constant ERR-INVALID-MEDICAL-DATA (err u204))
(define-constant ERR-EMERGENCY-ACCESS-DENIED (err u205))
(define-constant ERR-RECORD-SEALED (err u206))
(define-constant MAX-CONDITIONS-LENGTH u500)
(define-constant MAX-MEDICATIONS-LIST u50)
(define-constant EMERGENCY-ACCESS-WINDOW u1440) ;; ~10 days in blocks

;; Data Variables
(define-data-var record-counter uint u0)
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var emergency-access-enabled bool true)

;; Data Maps
(define-map medical-records
  { donor-id: uint }
  {
    height-cm: uint,
    weight-kg: uint,
    blood-pressure: (string-ascii 20),
    allergies: (string-ascii 300),
    current-medications: (list 50 (string-ascii 50)),
    chronic-conditions: (string-ascii 500),
    last-physical-exam: uint,
    smoking-status: (string-ascii 20),
    alcohol-consumption: (string-ascii 30),
    medical-restrictions: (string-ascii 400),
    last-updated: uint,
    updated-by: principal
  }
)

(define-map healthcare-providers
  { provider-id: principal }
  {
    provider-name: (string-ascii 100),
    license-number: (string-ascii 50),
    specialty: (string-ascii 80),
    verified: bool,
    verification-date: uint,
    emergency-access: bool
  }
)

(define-map provider-access
  { donor-id: uint, provider-id: principal }
  {
    access-level: (string-ascii 20),
    granted-date: uint,
    granted-by: principal,
    access-expires: uint,
    emergency-override: bool
  }
)

(define-map organ-compatibility
  { donor-id: uint }
  {
    hla-type: (string-ascii 100),
    cmv-status: (string-ascii 20),
    hepatitis-status: (string-ascii 50),
    hiv-status: (string-ascii 20),
    organ-viability: (list 20 { organ: (string-ascii 20), viable: bool, condition: (string-ascii 50) }),
    last-compatibility-check: uint,
    verified-by: (optional principal)
  }
)

(define-map medical-clearance
  { donor-id: uint }
  {
    cleared-for-donation: bool,
    clearance-date: uint,
    clearing-physician: principal,
    restrictions: (string-ascii 300),
    valid-until: uint,
    emergency-clearance: bool
  }
)

(define-map emergency-access-log
  { access-id: uint }
  {
    donor-id: uint,
    accessing-provider: principal,
    access-timestamp: uint,
    access-reason: (string-ascii 200),
    patient-condition: (string-ascii 100),
    authorized-by: (optional principal)
  }
)

(define-map access-counters
  { counter-type: (string-ascii 20) }
  { counter: uint }
)

;; Public Functions

;; Register healthcare provider
(define-public (register-provider
    (provider-name (string-ascii 100))
    (license-number (string-ascii 50))
    (specialty (string-ascii 80))
  )
  (let
    (
      (current-block stacks-block-height)
    )
    ;; Check if provider already exists
    (asserts! (is-none (map-get? healthcare-providers { provider-id: tx-sender })) ERR-INVALID-PROVIDER)
    
    ;; Register provider (needs admin verification)
    (map-set healthcare-providers
      { provider-id: tx-sender }
      {
        provider-name: provider-name,
        license-number: license-number,
        specialty: specialty,
        verified: false,
        verification-date: u0,
        emergency-access: false
      }
    )
    
    (ok tx-sender)
  )
)

;; Verify healthcare provider (admin only)
(define-public (verify-provider (provider-id principal) (emergency-access bool))
  (let
    (
      (provider-data (unwrap! (map-get? healthcare-providers { provider-id: provider-id }) ERR-INVALID-PROVIDER))
      (current-block stacks-block-height)
    )
    ;; Admin authorization
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Update provider verification
    (map-set healthcare-providers
      { provider-id: provider-id }
      (merge provider-data {
        verified: true,
        verification-date: current-block,
        emergency-access: emergency-access
      })
    )
    
    (ok provider-id)
  )
)

;; Update medical records (donor or authorized provider)
(define-public (update-medical-record
    (donor-id uint)
    (height-cm uint)
    (weight-kg uint)
    (allergies (string-ascii 300))
    (medications (list 50 (string-ascii 50)))
    (chronic-conditions (string-ascii 500))
    (smoking-status (string-ascii 20))
    (medical-restrictions (string-ascii 400))
  )
  (let
    (
      (current-block stacks-block-height)
      (provider-data (map-get? healthcare-providers { provider-id: tx-sender }))
      (access-data (map-get? provider-access { donor-id: donor-id, provider-id: tx-sender }))
    )
    ;; Authorization: either donor themselves or authorized provider
    (asserts! (or
      ;; Check if tx-sender is a verified provider with access
      (match provider-data
        provider-info (and
          (get verified provider-info)
          (match access-data
            access-info (and
              (> (get access-expires access-info) current-block)
              (or (is-eq (get access-level access-info) "full") (is-eq (get access-level access-info) "medical"))
            )
            false
          )
        )
        false
      )
      ;; Check if it's the donor themselves (would need cross-contract call to donor-registry in real implementation)
      false ;; Simplified for this implementation
    ) ERR-UNAUTHORIZED)
    
    ;; Validate medical data
    (asserts! (and (> height-cm u0) (< height-cm u300)) ERR-INVALID-MEDICAL-DATA)
    (asserts! (and (> weight-kg u0) (< weight-kg u500)) ERR-INVALID-MEDICAL-DATA)
    (asserts! (<= (len medications) MAX-MEDICATIONS-LIST) ERR-INVALID-MEDICAL-DATA)
    
    ;; Update medical record
    (map-set medical-records
      { donor-id: donor-id }
      {
        height-cm: height-cm,
        weight-kg: weight-kg,
        blood-pressure: "",
        allergies: allergies,
        current-medications: medications,
        chronic-conditions: chronic-conditions,
        last-physical-exam: current-block,
        smoking-status: smoking-status,
        alcohol-consumption: "unknown",
        medical-restrictions: medical-restrictions,
        last-updated: current-block,
        updated-by: tx-sender
      }
    )
    
    (ok donor-id)
  )
)

;; Grant provider access to medical records
(define-public (grant-provider-access
    (donor-id uint)
    (provider-id principal)
    (access-level (string-ascii 20))
    (duration-blocks uint)
  )
  (let
    (
      (current-block stacks-block-height)
      (access-expiry (+ current-block duration-blocks))
      (provider-data (unwrap! (map-get? healthcare-providers { provider-id: provider-id }) ERR-INVALID-PROVIDER))
    )
    ;; Check provider is verified
    (asserts! (get verified provider-data) ERR-INVALID-PROVIDER)
    
    ;; In a real implementation, this would require donor authorization
    ;; For simplicity, we'll allow any verified provider to be granted access
    
    ;; Grant access
    (map-set provider-access
      { donor-id: donor-id, provider-id: provider-id }
      {
        access-level: access-level,
        granted-date: current-block,
        granted-by: tx-sender,
        access-expires: access-expiry,
        emergency-override: false
      }
    )
    
    (ok access-expiry)
  )
)

;; Update organ compatibility assessment
(define-public (update-compatibility-assessment
    (donor-id uint)
    (hla-type (string-ascii 100))
    (cmv-status (string-ascii 20))
    (hepatitis-status (string-ascii 50))
    (hiv-status (string-ascii 20))
    (organ-viability (list 20 { organ: (string-ascii 20), viable: bool, condition: (string-ascii 50) }))
  )
  (let
    (
      (current-block stacks-block-height)
      (provider-data (unwrap! (map-get? healthcare-providers { provider-id: tx-sender }) ERR-INVALID-PROVIDER))
    )
    ;; Verify provider authorization for compatibility assessments
    (asserts! (and
      (get verified provider-data)
      (or 
        (is-eq (get specialty provider-data) "transplant")
        (is-eq (get specialty provider-data) "hematology")
        (is-eq tx-sender (var-get contract-admin))
      )
    ) ERR-UNAUTHORIZED)
    
    ;; Update compatibility data
    (map-set organ-compatibility
      { donor-id: donor-id }
      {
        hla-type: hla-type,
        cmv-status: cmv-status,
        hepatitis-status: hepatitis-status,
        hiv-status: hiv-status,
        organ-viability: organ-viability,
        last-compatibility-check: current-block,
        verified-by: (some tx-sender)
      }
    )
    
    (ok donor-id)
  )
)

;; Issue medical clearance for donation
(define-public (issue-medical-clearance
    (donor-id uint)
    (cleared bool)
    (restrictions (string-ascii 300))
    (valid-duration-blocks uint)
  )
  (let
    (
      (current-block stacks-block-height)
      (valid-until (+ current-block valid-duration-blocks))
      (provider-data (unwrap! (map-get? healthcare-providers { provider-id: tx-sender }) ERR-INVALID-PROVIDER))
    )
    ;; Verify provider can issue clearance
    (asserts! (and
      (get verified provider-data)
      (or 
        (is-eq (get specialty provider-data) "transplant")
        (is-eq (get specialty provider-data) "internal-medicine")
        (is-eq tx-sender (var-get contract-admin))
      )
    ) ERR-UNAUTHORIZED)
    
    ;; Issue clearance
    (map-set medical-clearance
      { donor-id: donor-id }
      {
        cleared-for-donation: cleared,
        clearance-date: current-block,
        clearing-physician: tx-sender,
        restrictions: restrictions,
        valid-until: valid-until,
        emergency-clearance: false
      }
    )
    
    (ok valid-until)
  )
)

;; Emergency access to medical records
(define-public (emergency-access-medical-record
    (donor-id uint)
    (access-reason (string-ascii 200))
    (patient-condition (string-ascii 100))
  )
  (let
    (
      (current-block stacks-block-height)
      (provider-data (unwrap! (map-get? healthcare-providers { provider-id: tx-sender }) ERR-INVALID-PROVIDER))
      (access-counter (default-to u0 (get counter (map-get? access-counters { counter-type: "emergency" }))))
      (access-id (+ access-counter u1))
    )
    ;; Check emergency access is enabled and provider has emergency privileges
    (asserts! (var-get emergency-access-enabled) ERR-EMERGENCY-ACCESS-DENIED)
    (asserts! (and
      (get verified provider-data)
      (get emergency-access provider-data)
    ) ERR-EMERGENCY-ACCESS-DENIED)
    
    ;; Log emergency access
    (map-set emergency-access-log
      { access-id: access-id }
      {
        donor-id: donor-id,
        accessing-provider: tx-sender,
        access-timestamp: current-block,
        access-reason: access-reason,
        patient-condition: patient-condition,
        authorized-by: none
      }
    )
    
    ;; Grant temporary emergency access
    (map-set provider-access
      { donor-id: donor-id, provider-id: tx-sender }
      {
        access-level: "emergency",
        granted-date: current-block,
        granted-by: tx-sender,
        access-expires: (+ current-block EMERGENCY-ACCESS-WINDOW),
        emergency-override: true
      }
    )
    
    ;; Update counter
    (map-set access-counters
      { counter-type: "emergency" }
      { counter: access-id }
    )
    
    (ok access-id)
  )
)

;; Read Only Functions

;; Get medical record (authorized access only)
(define-read-only (get-medical-record (donor-id uint) (requesting-provider principal))
  (let
    (
      (access-data (map-get? provider-access { donor-id: donor-id, provider-id: requesting-provider }))
      (provider-data (map-get? healthcare-providers { provider-id: requesting-provider }))
      (current-block stacks-block-height)
    )
    (match access-data
      access-info (if (and
        (> (get access-expires access-info) current-block)
        (match provider-data
          provider-info (get verified provider-info)
          false
        )
      )
        (map-get? medical-records { donor-id: donor-id })
        none
      )
      none
    )
  )
)

;; Get provider information
(define-read-only (get-provider (provider-id principal))
  (map-get? healthcare-providers { provider-id: provider-id })
)

;; Get organ compatibility data
(define-read-only (get-compatibility-data (donor-id uint))
  (map-get? organ-compatibility { donor-id: donor-id })
)

;; Get medical clearance status
(define-read-only (get-clearance-status (donor-id uint))
  (match (map-get? medical-clearance { donor-id: donor-id })
    clearance-data {
      cleared: (get cleared-for-donation clearance-data),
      valid: (> (get valid-until clearance-data) stacks-block-height),
      restrictions: (get restrictions clearance-data)
    }
    { cleared: false, valid: false, restrictions: "" }
  )
)

;; Check provider access level
(define-read-only (check-provider-access (donor-id uint) (provider-id principal))
  (match (map-get? provider-access { donor-id: donor-id, provider-id: provider-id })
    access-data (if (> (get access-expires access-data) stacks-block-height)
      (some (get access-level access-data))
      none
    )
    none
  )
)

;; Get emergency access log entry
(define-read-only (get-emergency-access-log (access-id uint))
  (map-get? emergency-access-log { access-id: access-id })
)

;; Check if donor has valid medical clearance
(define-read-only (has-valid-clearance (donor-id uint))
  (match (map-get? medical-clearance { donor-id: donor-id })
    clearance-data (and
      (get cleared-for-donation clearance-data)
      (> (get valid-until clearance-data) stacks-block-height)
    )
    false
  )
)

;; Get basic compatibility summary for matching
(define-read-only (get-compatibility-summary (donor-id uint))
  (match (map-get? organ-compatibility { donor-id: donor-id })
    compat-data {
      hla-type: (get hla-type compat-data),
      blood-type: "", ;; Would need to get from donor registry
      cmv-status: (get cmv-status compat-data),
      last-updated: (get last-compatibility-check compat-data)
    }
    { hla-type: "", blood-type: "", cmv-status: "", last-updated: u0 }
  )
)

;; Private Functions

;; Helper function to validate medical data format
(define-private (is-valid-medical-data (height uint) (weight uint))
  (and (> height u0) (> weight u0) (< height u300) (< weight u500))
)

