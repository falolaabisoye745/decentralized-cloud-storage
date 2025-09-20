;; file-integrity
;; Smart contract ensuring file integrity and availability in the decentralized storage network

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u400))
(define-constant ERR_FILE_NOT_FOUND (err u401))
(define-constant ERR_INVALID_HASH (err u402))
(define-constant ERR_INSUFFICIENT_REPLICAS (err u403))
(define-constant ERR_PROVIDER_NOT_FOUND (err u404))
(define-constant ERR_INTEGRITY_CHECK_FAILED (err u405))
(define-constant ERR_ACCESS_DENIED (err u406))
(define-constant ERR_FILE_ALREADY_EXISTS (err u407))
(define-constant ERR_INVALID_INPUT (err u408))
(define-constant ERR_NOT_FOUND (err u409))

;; Contract constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant MIN_REPLICAS u3)
(define-constant MAX_REPLICAS u10)
(define-constant INTEGRITY_CHECK_INTERVAL u144) ;; ~24 hours in blocks
(define-constant MAX_FILE_SIZE u104857600) ;; 100MB in bytes
(define-constant CHALLENGE_TIMEOUT u72) ;; ~12 hours

;; File status constants
(define-constant STATUS_ACTIVE u1)
(define-constant STATUS_DEGRADED u2)
(define-constant STATUS_CRITICAL u3)
(define-constant STATUS_LOST u4)
(define-constant STATUS_RECOVERING u5)

;; Access permission constants
(define-constant ACCESS_PRIVATE u1)
(define-constant ACCESS_PUBLIC u2)
(define-constant ACCESS_SHARED u3)

;; Data variables
(define-data-var total-files uint u0)
(define-data-var total-storage-used uint u0)
(define-data-var next-file-id uint u1)
(define-data-var integrity-check-fee uint u1000)
(define-data-var network-health-score uint u100)

;; Data structures
(define-map files
  { file-id: uint }
  {
    file-hash: (buff 32),
    file-size: uint,
    owner: principal,
    upload-timestamp: uint,
    last-verified: uint,
    access-level: uint,
    encryption-key: (optional (buff 32)),
    metadata: (string-ascii 512),
    status: uint,
    required-replicas: uint,
    current-replicas: uint
  }
)

(define-map file-replicas
  { file-id: uint, provider: principal }
  {
    replica-hash: (buff 32),
    storage-timestamp: uint,
    last-proof-of-storage: uint,
    verification-count: uint,
    is-verified: bool,
    provider-endpoint: (string-ascii 256)
  }
)

(define-map file-access-permissions
  { file-id: uint, user: principal }
  {
    permission-level: uint,
    granted-timestamp: uint,
    granted-by: principal,
    expires-at: (optional uint),
    access-count: uint
  }
)

(define-map integrity-challenges
  { challenge-id: uint }
  {
    file-id: uint,
    provider: principal,
    challenger: principal,
    challenge-data: (buff 32),
    created-at: uint,
    deadline: uint,
    response: (optional (buff 32)),
    is-resolved: bool,
    is-successful: bool
  }
)

(define-map provider-file-counts
  { provider: principal }
  {
    total-files: uint,
    total-size: uint,
    successful-verifications: uint,
    failed-verifications: uint,
    reputation-score: uint
  }
)

(define-map file-recovery-requests
  { recovery-id: uint }
  {
    file-id: uint,
    requesting-user: principal,
    failed-providers: (list 10 principal),
    target-providers: (list 10 principal),
    recovery-deadline: uint,
    is-completed: bool,
    recovery-cost: uint
  }
)

(define-map backup-schedules
  { file-id: uint }
  {
    backup-frequency: uint,
    last-backup: uint,
    next-backup: uint,
    backup-providers: (list 5 principal),
    is-active: bool
  }
)

(define-map file-sharing-links
  { link-id: uint }
  {
    file-id: uint,
    creator: principal,
    access-token: (buff 32),
    created-at: uint,
    expires-at: uint,
    max-downloads: uint,
    current-downloads: uint,
    is-active: bool
  }
)

;; Private functions

(define-private (increment-file-id)
  (let ((current-id (var-get next-file-id)))
    (var-set next-file-id (+ current-id u1))
    current-id
  )
)

(define-private (verify-file-hash (file-hash (buff 32)) (expected-hash (buff 32)))
  (is-eq file-hash expected-hash)
)

(define-private (calculate-storage-cost (file-size uint) (replica-count uint))
  (let (
    (base-cost (* file-size u10)) ;; 10 micro-tokens per byte
    (replica-multiplier (* replica-count u5)) ;; 5 micro-tokens per replica
  )
    (+ base-cost replica-multiplier)
  )
)

(define-private (is-file-owner-or-authorized (file-id uint) (user principal))
  (match (map-get? files { file-id: file-id })
    file-data (or 
                (is-eq (get owner file-data) user)
                (is-some (map-get? file-access-permissions { file-id: file-id, user: user }))
                (is-eq (get access-level file-data) ACCESS_PUBLIC))
    false
  )
)

(define-private (update-provider-stats (provider principal) (success bool))
  (let (
    (current-stats (default-to {
      total-files: u0,
      total-size: u0,
      successful-verifications: u0,
      failed-verifications: u0,
      reputation-score: u100
    } (map-get? provider-file-counts { provider: provider })))
  )
    (map-set provider-file-counts
      { provider: provider }
      (merge current-stats {
        successful-verifications: (if success 
                                   (+ (get successful-verifications current-stats) u1)
                                   (get successful-verifications current-stats)),
        failed-verifications: (if success
                               (get failed-verifications current-stats)
                               (+ (get failed-verifications current-stats) u1))
      })
    )
    true
  )
)

(define-private (select-providers-for-replicas (replica-count uint))
  ;; Simplified provider selection - in production, this would use more sophisticated logic
  (list tx-sender)
)

(define-private (initiate-recovery-process (file-id uint) (failed-provider principal))
  (let (
    (file-data (unwrap! (map-get? files { file-id: file-id }) false))
    (current-replicas (get current-replicas file-data))
    (required-replicas (get required-replicas file-data))
  )
    (if (< current-replicas required-replicas)
      (begin
        ;; Update file status to degraded or critical
        (map-set files
          { file-id: file-id }
          (merge file-data {
            status: (if (< current-replicas u2) STATUS_CRITICAL STATUS_DEGRADED),
            current-replicas: (- current-replicas u1)
          })
        )
        true
      )
      true
    )
  )
)

;; Read-only functions

(define-read-only (get-file-info (file-id uint))
  (map-get? files { file-id: file-id })
)

(define-read-only (get-file-replicas (file-id uint))
  (map-get? file-replicas { file-id: file-id, provider: tx-sender })
)

(define-read-only (get-total-files)
  (var-get total-files)
)

(define-read-only (get-total-storage-used)
  (var-get total-storage-used)
)

(define-read-only (get-network-health)
  (var-get network-health-score)
)

(define-read-only (check-file-access (file-id uint) (user principal))
  (is-file-owner-or-authorized file-id user)
)

(define-read-only (get-provider-stats (provider principal))
  (map-get? provider-file-counts { provider: provider })
)

(define-read-only (calculate-file-cost (file-size uint) (replica-count uint))
  (calculate-storage-cost file-size replica-count)
)

(define-read-only (get-integrity-challenge (challenge-id uint))
  (map-get? integrity-challenges { challenge-id: challenge-id })
)

(define-read-only (is-file-healthy (file-id uint))
  (match (map-get? files { file-id: file-id })
    file-data (and 
                (is-eq (get status file-data) STATUS_ACTIVE)
                (>= (get current-replicas file-data) (get required-replicas file-data)))
    false
  )
)

;; Public functions

(define-public (store-file 
    (file-hash (buff 32))
    (file-size uint)
    (replica-count uint)
    (access-level uint)
    (metadata (string-ascii 512))
    (encryption-key (optional (buff 32)))
  )
  (let (
    (file-id (increment-file-id))
    (owner tx-sender)
    (storage-cost (calculate-storage-cost file-size replica-count))
  )
    (asserts! (and (>= replica-count MIN_REPLICAS) (<= replica-count MAX_REPLICAS)) ERR_INVALID_INPUT)
    (asserts! (<= file-size MAX_FILE_SIZE) ERR_INVALID_INPUT)
    (asserts! (or (is-eq access-level ACCESS_PRIVATE) 
                  (is-eq access-level ACCESS_PUBLIC) 
                  (is-eq access-level ACCESS_SHARED)) ERR_INVALID_INPUT)
    
    ;; Payment would be handled here in a production system
    ;; (try! (stx-transfer? storage-cost owner CONTRACT_OWNER))
    
    ;; Create file record
    (map-set files
      { file-id: file-id }
      {
        file-hash: file-hash,
        file-size: file-size,
        owner: owner,
        upload-timestamp: block-height,
        last-verified: block-height,
        access-level: access-level,
        encryption-key: encryption-key,
        metadata: metadata,
        status: STATUS_ACTIVE,
        required-replicas: replica-count,
        current-replicas: u0 ;; Will be updated as replicas are created
      }
    )
    
    ;; Update global statistics
    (var-set total-files (+ (var-get total-files) u1))
    (var-set total-storage-used (+ (var-get total-storage-used) file-size))
    
    (ok file-id)
  )
)

(define-public (create-file-replica 
    (file-id uint)
    (replica-hash (buff 32))
    (provider-endpoint (string-ascii 256))
  )
  (let (
    (provider tx-sender)
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR_FILE_NOT_FOUND))
  )
    (asserts! (verify-file-hash replica-hash (get file-hash file-data)) ERR_INVALID_HASH)
    (asserts! (is-none (map-get? file-replicas { file-id: file-id, provider: provider })) ERR_FILE_ALREADY_EXISTS)
    
    ;; Create replica record
    (map-set file-replicas
      { file-id: file-id, provider: provider }
      {
        replica-hash: replica-hash,
        storage-timestamp: block-height,
        last-proof-of-storage: block-height,
        verification-count: u0,
        is-verified: true,
        provider-endpoint: provider-endpoint
      }
    )
    
    ;; Update file replica count
    (map-set files
      { file-id: file-id }
      (merge file-data { current-replicas: (+ (get current-replicas file-data) u1) })
    )
    
    ;; Update provider statistics
    (let (
      (provider-stats (default-to {
        total-files: u0,
        total-size: u0,
        successful-verifications: u0,
        failed-verifications: u0,
        reputation-score: u100
      } (map-get? provider-file-counts { provider: provider })))
    )
      (map-set provider-file-counts
        { provider: provider }
        (merge provider-stats {
          total-files: (+ (get total-files provider-stats) u1),
          total-size: (+ (get total-size provider-stats) (get file-size file-data))
        })
      )
    )
    
    (ok true)
  )
)

(define-public (verify-file-integrity (file-id uint) (provider principal))
  (let (
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR_FILE_NOT_FOUND))
    (replica-data (unwrap! (map-get? file-replicas { file-id: file-id, provider: provider }) ERR_PROVIDER_NOT_FOUND))
  )
    ;; Simplified integrity check - in production, this would involve cryptographic proofs
    (let (
      (is-valid (verify-file-hash (get replica-hash replica-data) (get file-hash file-data)))
    )
      ;; Update replica verification status
      (map-set file-replicas
        { file-id: file-id, provider: provider }
        (merge replica-data {
          last-proof-of-storage: block-height,
          verification-count: (+ (get verification-count replica-data) u1),
          is-verified: is-valid
        })
      )
      
      ;; Update file last verified timestamp
      (map-set files
        { file-id: file-id }
        (merge file-data { last-verified: block-height })
      )
      
      ;; Update provider statistics
      (update-provider-stats provider is-valid)
      
      (if is-valid
        (ok true)
        (begin
          ;; Initiate recovery if verification fails
          (initiate-recovery-process file-id provider)
          ERR_INTEGRITY_CHECK_FAILED
        )
      )
    )
  )
)

(define-public (grant-file-access 
    (file-id uint)
    (user principal)
    (permission-level uint)
    (expires-at (optional uint))
  )
  (let (
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR_FILE_NOT_FOUND))
    (grantor tx-sender)
  )
    (asserts! (is-eq grantor (get owner file-data)) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-eq user grantor)) ERR_INVALID_INPUT)
    
    (map-set file-access-permissions
      { file-id: file-id, user: user }
      {
        permission-level: permission-level,
        granted-timestamp: block-height,
        granted-by: grantor,
        expires-at: expires-at,
        access-count: u0
      }
    )
    
    (ok true)
  )
)

(define-public (revoke-file-access (file-id uint) (user principal))
  (let (
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR_FILE_NOT_FOUND))
    (revoker tx-sender)
  )
    (asserts! (is-eq revoker (get owner file-data)) ERR_NOT_AUTHORIZED)
    (asserts! (is-some (map-get? file-access-permissions { file-id: file-id, user: user })) ERR_NOT_FOUND)
    
    (map-delete file-access-permissions { file-id: file-id, user: user })
    
    (ok true)
  )
)

(define-public (challenge-provider-storage (file-id uint) (provider principal) (challenge-data (buff 32)))
  (let (
    (challenger tx-sender)
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR_FILE_NOT_FOUND))
    (replica-data (unwrap! (map-get? file-replicas { file-id: file-id, provider: provider }) ERR_PROVIDER_NOT_FOUND))
    (challenge-id (var-get next-file-id)) ;; Reusing the counter for simplicity
  )
    (asserts! (is-file-owner-or-authorized file-id challenger) ERR_ACCESS_DENIED)
    
    ;; Create challenge
    (map-set integrity-challenges
      { challenge-id: challenge-id }
      {
        file-id: file-id,
        provider: provider,
        challenger: challenger,
        challenge-data: challenge-data,
        created-at: block-height,
        deadline: (+ block-height CHALLENGE_TIMEOUT),
        response: none,
        is-resolved: false,
        is-successful: false
      }
    )
    
    (ok challenge-id)
  )
)

(define-public (respond-to-challenge (challenge-id uint) (response-data (buff 32)))
  (let (
    (provider tx-sender)
    (challenge-data (unwrap! (map-get? integrity-challenges { challenge-id: challenge-id }) ERR_NOT_FOUND))
  )
    (asserts! (is-eq provider (get provider challenge-data)) ERR_NOT_AUTHORIZED)
    (asserts! (not (get is-resolved challenge-data)) ERR_INVALID_INPUT)
    (asserts! (< block-height (get deadline challenge-data)) ERR_INVALID_INPUT)
    
    ;; Update challenge with response
    (map-set integrity-challenges
      { challenge-id: challenge-id }
      (merge challenge-data {
        response: (some response-data),
        is-resolved: true,
        is-successful: true ;; Simplified - in production, would verify the response
      })
    )
    
    (ok true)
  )
)

(define-public (update-file-status (file-id uint) (new-status uint))
  (let (
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR_FILE_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (or 
                (is-eq new-status STATUS_ACTIVE)
                (is-eq new-status STATUS_DEGRADED)
                (is-eq new-status STATUS_CRITICAL)
                (is-eq new-status STATUS_LOST)
                (is-eq new-status STATUS_RECOVERING)
              ) ERR_INVALID_INPUT)
    
    (map-set files
      { file-id: file-id }
      (merge file-data { status: new-status })
    )
    
    (ok true)
  )
)

(define-public (delete-file (file-id uint))
  (let (
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR_FILE_NOT_FOUND))
    (file-owner (get owner file-data))
  )
    (asserts! (is-eq tx-sender file-owner) ERR_NOT_AUTHORIZED)
    
    ;; Remove file record
    (map-delete files { file-id: file-id })
    
    ;; Update global statistics
    (var-set total-files (- (var-get total-files) u1))
    (var-set total-storage-used (- (var-get total-storage-used) (get file-size file-data)))
    
    (ok true)
  )
)
