;; storage-rewards
;; Token incentive system for storage providers in the decentralized cloud network

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u300))
(define-constant ERR_ALREADY_EXISTS (err u301))
(define-constant ERR_NOT_FOUND (err u302))
(define-constant ERR_INSUFFICIENT_BALANCE (err u303))
(define-constant ERR_INVALID_INPUT (err u304))
(define-constant ERR_INSUFFICIENT_STAKE (err u305))
(define-constant ERR_REWARD_CALCULATION_ERROR (err u306))
(define-constant ERR_PROVIDER_INACTIVE (err u307))

;; Contract constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant MIN_STAKE_AMOUNT u5000000) ;; 5 STX in microSTX
(define-constant REWARD_CALCULATION_PERIOD u144) ;; ~24 hours in blocks
(define-constant MAX_PROVIDERS u500)
(define-constant PERFORMANCE_THRESHOLD u80) ;; 80% minimum performance

;; Token constants
(define-constant TOKEN_DECIMALS u6)
(define-constant INITIAL_TOKEN_SUPPLY u1000000000000) ;; 1 million tokens
(define-constant REWARD_POOL_PERCENTAGE u10) ;; 10% of supply for rewards

;; Provider status constants
(define-constant STATUS_ACTIVE u1)
(define-constant STATUS_INACTIVE u2)
(define-constant STATUS_SUSPENDED u3)
(define-constant STATUS_SLASHED u4)

;; Data variables
(define-data-var total-providers uint u0)
(define-data-var total-staked uint u0)
(define-data-var reward-pool uint (* INITIAL_TOKEN_SUPPLY (/ REWARD_POOL_PERCENTAGE u100)))
(define-data-var current-epoch uint u1)
(define-data-var total-storage-capacity uint u0)
(define-data-var network-uptime-score uint u100)

;; Data structures
(define-map storage-providers
  { provider: principal }
  {
    stake-amount: uint,
    storage-capacity: uint,
    uptime-percentage: uint,
    reputation-score: uint,
    total-rewards-earned: uint,
    registration-block: uint,
    last-activity: uint,
    status: uint,
    provider-endpoint: (string-ascii 256),
    service-tier: uint
  }
)

(define-map provider-performance
  { provider: principal, epoch: uint }
  {
    blocks-online: uint,
    total-blocks: uint,
    storage-utilization: uint,
    verification-score: uint,
    client-satisfaction: uint,
    bandwidth-provided: uint
  }
)

(define-map reward-distributions
  { epoch: uint }
  {
    total-rewards-distributed: uint,
    participating-providers: uint,
    average-performance: uint,
    distribution-block: uint
  }
)

(define-map provider-rewards
  { provider: principal, epoch: uint }
  {
    base-reward: uint,
    performance-bonus: uint,
    uptime-bonus: uint,
    total-reward: uint,
    claimed: bool
  }
)

(define-map staking-pools
  { pool-id: uint }
  {
    pool-name: (string-ascii 64),
    min-stake: uint,
    reward-multiplier: uint,
    total-staked: uint,
    participant-count: uint,
    is-active: bool
  }
)

(define-map provider-stakes
  { provider: principal }
  {
    staked-amount: uint,
    stake-pool-id: uint,
    stake-timestamp: uint,
    unstake-requests: (list 10 uint),
    locked-until: uint
  }
)

(define-map network-metrics
  { metric-type: (string-ascii 32), block-height: uint }
  {
    metric-value: uint,
    recorded-by: principal,
    verification-count: uint
  }
)

(define-map governance-proposals
  { proposal-id: uint }
  {
    proposal-type: (string-ascii 64),
    description: (string-ascii 512),
    proposer: principal,
    voting-deadline: uint,
    yes-votes: uint,
    no-votes: uint,
    total-stake-voted: uint,
    executed: bool
  }
)

;; Private functions

(define-private (calculate-base-reward (provider principal) (epoch uint))
  (let (
    (provider-data (unwrap! (map-get? storage-providers { provider: provider }) u0))
    (total-capacity (var-get total-storage-capacity))
    (provider-capacity (get storage-capacity provider-data))
    (epoch-rewards (/ (var-get reward-pool) u52)) ;; Weekly rewards
  )
    (if (> total-capacity u0)
      (/ (* epoch-rewards provider-capacity) total-capacity)
      u0
    )
  )
)

(define-private (calculate-performance-bonus (provider principal) (epoch uint))
  (match (map-get? provider-performance { provider: provider, epoch: epoch })
    perf-data (let (
      (uptime-score (if (> (get total-blocks perf-data) u0)
                      (/ (* (get blocks-online perf-data) u100) (get total-blocks perf-data))
                      u0))
      (verification-score (get verification-score perf-data))
      (avg-score (/ (+ uptime-score verification-score) u2))
    )
      (if (>= avg-score PERFORMANCE_THRESHOLD)
        (/ (* (calculate-base-reward provider epoch) (- avg-score u50)) u100)
        u0
      )
    )
    u0
  )
)

(define-private (is-provider-eligible (provider principal))
  (match (map-get? storage-providers { provider: provider })
    provider-data (and 
                    (is-eq (get status provider-data) STATUS_ACTIVE)
                    (>= (get stake-amount provider-data) MIN_STAKE_AMOUNT)
                    (>= (get uptime-percentage provider-data) PERFORMANCE_THRESHOLD))
    false
  )
)

(define-private (update-network-metrics (metric-type (string-ascii 32)) (value uint))
  (let (
    (current-block block-height)
  )
    (map-set network-metrics
      { metric-type: metric-type, block-height: current-block }
      {
        metric-value: value,
        recorded-by: tx-sender,
        verification-count: u1
      }
    )
    true
  )
)

(define-private (slash-provider (provider principal) (slash-percentage uint))
  (let (
    (provider-data (unwrap! (map-get? storage-providers { provider: provider }) false))
    (stake-data (unwrap! (map-get? provider-stakes { provider: provider }) false))
    (slash-amount (/ (* (get staked-amount stake-data) slash-percentage) u100))
    (remaining-stake (- (get staked-amount stake-data) slash-amount))
  )
    ;; Update stake amount
    (map-set provider-stakes
      { provider: provider }
      (merge stake-data { staked-amount: remaining-stake })
    )
    
    ;; Update provider status if stake falls below minimum
    (if (< remaining-stake MIN_STAKE_AMOUNT)
      (map-set storage-providers
        { provider: provider }
        (merge provider-data { status: STATUS_SLASHED })
      )
      true
    )
    
    ;; Add slashed amount to reward pool
    (var-set reward-pool (+ (var-get reward-pool) slash-amount))
    
    true
  )
)

;; Read-only functions

(define-read-only (get-provider-info (provider principal))
  (map-get? storage-providers { provider: provider })
)

(define-read-only (get-provider-performance (provider principal) (epoch uint))
  (map-get? provider-performance { provider: provider, epoch: epoch })
)

(define-read-only (get-provider-rewards (provider principal) (epoch uint))
  (map-get? provider-rewards { provider: provider, epoch: epoch })
)

(define-read-only (get-total-providers)
  (var-get total-providers)
)

(define-read-only (get-total-staked)
  (var-get total-staked)
)

(define-read-only (get-reward-pool-size)
  (var-get reward-pool)
)

(define-read-only (get-current-epoch)
  (var-get current-epoch)
)

(define-read-only (get-network-capacity)
  (var-get total-storage-capacity)
)

(define-read-only (calculate-estimated-rewards (provider principal))
  (let (
    (base-reward (calculate-base-reward provider (var-get current-epoch)))
    (performance-bonus (calculate-performance-bonus provider (var-get current-epoch)))
  )
    (+ base-reward performance-bonus)
  )
)

(define-read-only (get-staking-pool-info (pool-id uint))
  (map-get? staking-pools { pool-id: pool-id })
)

(define-read-only (get-network-uptime)
  (var-get network-uptime-score)
)

(define-read-only (is-provider-active (provider principal))
  (match (map-get? storage-providers { provider: provider })
    provider-data (is-eq (get status provider-data) STATUS_ACTIVE)
    false
  )
)

;; Public functions

(define-public (register-storage-provider 
    (storage-capacity uint)
    (provider-endpoint (string-ascii 256))
    (service-tier uint)
    (stake-amount uint)
  )
  (let (
    (provider tx-sender)
  )
    (asserts! (>= stake-amount MIN_STAKE_AMOUNT) ERR_INSUFFICIENT_STAKE)
    (asserts! (< (var-get total-providers) MAX_PROVIDERS) ERR_INVALID_INPUT)
    (asserts! (is-none (map-get? storage-providers { provider: provider })) ERR_ALREADY_EXISTS)
    (asserts! (> storage-capacity u0) ERR_INVALID_INPUT)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? stake-amount provider (as-contract tx-sender)))
    
    ;; Register provider
    (map-set storage-providers
      { provider: provider }
      {
        stake-amount: stake-amount,
        storage-capacity: storage-capacity,
        uptime-percentage: u100,
        reputation-score: u100,
        total-rewards-earned: u0,
        registration-block: block-height,
        last-activity: block-height,
        status: STATUS_ACTIVE,
        provider-endpoint: provider-endpoint,
        service-tier: service-tier
      }
    )
    
    ;; Initialize stake tracking
    (map-set provider-stakes
      { provider: provider }
      {
        staked-amount: stake-amount,
        stake-pool-id: u1, ;; Default pool
        stake-timestamp: block-height,
        unstake-requests: (list),
        locked-until: (+ block-height u1008) ;; ~1 week lock
      }
    )
    
    ;; Update totals
    (var-set total-providers (+ (var-get total-providers) u1))
    (var-set total-staked (+ (var-get total-staked) stake-amount))
    (var-set total-storage-capacity (+ (var-get total-storage-capacity) storage-capacity))
    
    (ok provider)
  )
)

(define-public (update-provider-performance 
    (provider principal)
    (blocks-online uint)
    (total-blocks uint)
    (storage-utilization uint)
    (verification-score uint)
  )
  (let (
    (epoch-number (var-get current-epoch))
    (reporter tx-sender)
  )
    (asserts! (is-provider-eligible provider) ERR_PROVIDER_INACTIVE)
    (asserts! (> total-blocks u0) ERR_INVALID_INPUT)
    (asserts! (<= blocks-online total-blocks) ERR_INVALID_INPUT)
    (asserts! (<= verification-score u100) ERR_INVALID_INPUT)
    
    ;; Update performance metrics
    (map-set provider-performance
      { provider: provider, epoch: epoch-number }
      {
        blocks-online: blocks-online,
        total-blocks: total-blocks,
        storage-utilization: storage-utilization,
        verification-score: verification-score,
        client-satisfaction: u85, ;; Default satisfaction
        bandwidth-provided: storage-utilization
      }
    )
    
    ;; Update provider last activity
    (match (map-get? storage-providers { provider: provider })
      provider-data (map-set storage-providers
                      { provider: provider }
                      (merge provider-data { last-activity: block-height }))
      false
    )
    
    (ok true)
  )
)

(define-public (distribute-epoch-rewards)
  (let (
    (current-epoch-number (var-get current-epoch))
    (total-rewards-available (/ (var-get reward-pool) u52)) ;; Weekly distribution
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (> total-rewards-available u0) ERR_INSUFFICIENT_BALANCE)
    
    ;; Record epoch distribution
    (map-set reward-distributions
      { epoch: current-epoch-number }
      {
        total-rewards-distributed: total-rewards-available,
        participating-providers: (var-get total-providers),
        average-performance: (var-get network-uptime-score),
        distribution-block: block-height
      }
    )
    
    ;; Update reward pool
    (var-set reward-pool (- (var-get reward-pool) total-rewards-available))
    
    ;; Increment epoch
    (var-set current-epoch (+ current-epoch-number u1))
    
    (ok current-epoch-number)
  )
)

(define-public (claim-rewards (epoch uint))
  (let (
    (provider tx-sender)
    (reward-data (unwrap! (map-get? provider-rewards { provider: provider, epoch: epoch }) ERR_NOT_FOUND))
  )
    (asserts! (not (get claimed reward-data)) ERR_ALREADY_EXISTS)
    (asserts! (is-provider-eligible provider) ERR_PROVIDER_INACTIVE)
    
    (let (
      (total-reward (get total-reward reward-data))
    )
      ;; Mark as claimed
      (map-set provider-rewards
        { provider: provider, epoch: epoch }
        (merge reward-data { claimed: true })
      )
      
      ;; Transfer rewards (simulated with STX transfer)
      (try! (as-contract (stx-transfer? total-reward tx-sender provider)))
      
      ;; Update provider total rewards
      (match (map-get? storage-providers { provider: provider })
        provider-data (map-set storage-providers
                        { provider: provider }
                        (merge provider-data 
                          { total-rewards-earned: (+ (get total-rewards-earned provider-data) total-reward) }))
        false
      )
      
      (ok total-reward)
    )
  )
)

(define-public (calculate-and-assign-rewards (provider principal))
  (let (
    (current-epoch-value (var-get current-epoch))
    (base-reward (calculate-base-reward provider current-epoch-value))
    (performance-bonus (calculate-performance-bonus provider current-epoch-value))
    (total-reward (+ base-reward performance-bonus))
  )
    (asserts! (is-provider-eligible provider) ERR_PROVIDER_INACTIVE)
    (asserts! (> total-reward u0) ERR_REWARD_CALCULATION_ERROR)
    
    ;; Assign rewards
    (map-set provider-rewards
      { provider: provider, epoch: current-epoch-value }
      {
        base-reward: base-reward,
        performance-bonus: performance-bonus,
        uptime-bonus: u0, ;; Can be calculated based on additional metrics
        total-reward: total-reward,
        claimed: false
      }
    )
    
    (ok total-reward)
  )
)

(define-public (stake-additional-tokens (additional-amount uint))
  (let (
    (provider tx-sender)
    (current-stake (unwrap! (map-get? provider-stakes { provider: provider }) ERR_NOT_FOUND))
    (new-total (+ (get staked-amount current-stake) additional-amount))
  )
    (asserts! (> additional-amount u0) ERR_INVALID_INPUT)
    
    ;; Transfer additional stake
    (try! (stx-transfer? additional-amount provider (as-contract tx-sender)))
    
    ;; Update stake record
    (map-set provider-stakes
      { provider: provider }
      (merge current-stake { staked-amount: new-total })
    )
    
    ;; Update provider stake amount
    (match (map-get? storage-providers { provider: provider })
      provider-data (map-set storage-providers
                      { provider: provider }
                      (merge provider-data { stake-amount: new-total }))
      false
    )
    
    ;; Update total staked
    (var-set total-staked (+ (var-get total-staked) additional-amount))
    
    (ok new-total)
  )
)

(define-public (update-provider-status (provider principal) (new-status uint))
  (let (
    (provider-data (unwrap! (map-get? storage-providers { provider: provider }) ERR_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (or 
                (is-eq new-status STATUS_ACTIVE)
                (is-eq new-status STATUS_INACTIVE)
                (is-eq new-status STATUS_SUSPENDED)
                (is-eq new-status STATUS_SLASHED)
              ) ERR_INVALID_INPUT)
    
    (map-set storage-providers
      { provider: provider }
      (merge provider-data { status: new-status })
    )
    
    (ok true)
  )
)

(define-public (slash-provider-stake (provider principal) (violation-type (string-ascii 64)))
  (let (
    (slash-percentage (if (is-eq violation-type "severe")
                        u50 ;; 50% slash for severe violations
                        u10)) ;; 10% for minor violations
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (is-some (map-get? storage-providers { provider: provider })) ERR_NOT_FOUND)
    
    (slash-provider provider slash-percentage)
    
    ;; Record the slashing event
    (update-network-metrics "slashing-event" u1)
    
    (ok true)
  )
)

(define-public (update-network-capacity (new-capacity uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set total-storage-capacity new-capacity)
    (update-network-metrics "total-capacity" new-capacity)
    (ok true)
  )
)
