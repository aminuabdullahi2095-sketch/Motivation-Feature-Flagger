;; title: gradual-rollout-engine
;; version: 1.0.0
;; summary: Ramps a new habit to 100% over a configurable timeframe
;; description: This contract manages gradual rollout of behavioral changes,
;;              allowing features to progressively activate from 0% to 100%
;;              over a specified duration (default: 2 weeks / 14 days)

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_PERCENTAGE (err u101))
(define-constant ERR_INVALID_DURATION (err u102))
(define-constant ERR_ROLLOUT_NOT_STARTED (err u103))
(define-constant ERR_ROLLOUT_ALREADY_STARTED (err u104))
(define-constant ERR_INVALID_FEATURE_ID (err u105))
(define-constant ERR_FEATURE_NOT_FOUND (err u106))
(define-constant DEFAULT_ROLLOUT_DAYS u14)
(define-constant BLOCKS_PER_DAY u144)
(define-constant MAX_PERCENTAGE u100)
(define-constant MIN_PERCENTAGE u0)

;; Data Variables
(define-data-var next-feature-id uint u1)
(define-data-var total-features-count uint u0)

;; Data Maps
(define-map rollout-features
  { feature-id: uint }
  {
    feature-name: (string-ascii 64),
    owner: principal,
    start-block: uint,
    duration-days: uint,
    current-percentage: uint,
    target-percentage: uint,
    is-active: bool,
    is-paused: bool,
    created-at: uint
  }
)

(define-map feature-activations
  { feature-id: uint, user: principal }
  {
    is-enrolled: bool,
    enrolled-at: uint,
    current-exposure: uint
  }
)

(define-map rollout-history
  { feature-id: uint, stacks-block-height: uint }
  {
    percentage-at-block: uint,
    timestamp: uint
  }
)

;; Private Functions

(define-private (calculate-rollout-percentage (start-block uint) (duration-days uint))
  (let
    (
      (current-block stacks-block-height)
      (total-blocks (* duration-days BLOCKS_PER_DAY))
      (elapsed-blocks (- current-block start-block))
    )
    (if (>= elapsed-blocks total-blocks)
      MAX_PERCENTAGE
      (/ (* elapsed-blocks MAX_PERCENTAGE) total-blocks)
    )
  )
)

(define-private (is-authorized (feature-id uint) (caller principal))
  (match (map-get? rollout-features { feature-id: feature-id })
    feature-data (or (is-eq caller (get owner feature-data)) (is-eq caller CONTRACT_OWNER))
    false
  )
)

(define-private (update-rollout-history (feature-id uint) (percentage uint))
  (map-set rollout-history
    { feature-id: feature-id, stacks-block-height: stacks-block-height }
    { percentage-at-block: percentage, timestamp: stacks-block-height }
  )
)

;; Public Functions

(define-public (create-rollout-feature (feature-name (string-ascii 64)) (duration-days uint))
  (let
    (
      (feature-id (var-get next-feature-id))
    )
    (asserts! (> duration-days u0) ERR_INVALID_DURATION)
    (asserts! (<= (len feature-name) u64) ERR_INVALID_FEATURE_ID)
    
    (map-set rollout-features
      { feature-id: feature-id }
      {
        feature-name: feature-name,
        owner: tx-sender,
        start-block: u0,
        duration-days: duration-days,
        current-percentage: MIN_PERCENTAGE,
        target-percentage: MAX_PERCENTAGE,
        is-active: false,
        is-paused: false,
        created-at: stacks-block-height
      }
    )
    
    (var-set next-feature-id (+ feature-id u1))
    (var-set total-features-count (+ (var-get total-features-count) u1))
    (ok feature-id)
  )
)

(define-public (start-rollout (feature-id uint))
  (let
    (
      (feature-data (unwrap! (map-get? rollout-features { feature-id: feature-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (is-authorized feature-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get is-active feature-data) false) ERR_ROLLOUT_ALREADY_STARTED)
    
    (map-set rollout-features
      { feature-id: feature-id }
      (merge feature-data {
        start-block: stacks-block-height,
        is-active: true,
        current-percentage: MIN_PERCENTAGE
      })
    )
    
    (update-rollout-history feature-id MIN_PERCENTAGE)
    (ok true)
  )
)

(define-public (update-rollout (feature-id uint))
  (let
    (
      (feature-data (unwrap! (map-get? rollout-features { feature-id: feature-id }) ERR_FEATURE_NOT_FOUND))
      (new-percentage (calculate-rollout-percentage (get start-block feature-data) (get duration-days feature-data)))
    )
    (asserts! (get is-active feature-data) ERR_ROLLOUT_NOT_STARTED)
    (asserts! (is-eq (get is-paused feature-data) false) ERR_UNAUTHORIZED)
    
    (map-set rollout-features
      { feature-id: feature-id }
      (merge feature-data { current-percentage: new-percentage })
    )
    
    (update-rollout-history feature-id new-percentage)
    (ok new-percentage)
  )
)

(define-public (pause-rollout (feature-id uint))
  (let
    (
      (feature-data (unwrap! (map-get? rollout-features { feature-id: feature-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (is-authorized feature-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (get is-active feature-data) ERR_ROLLOUT_NOT_STARTED)
    
    (map-set rollout-features
      { feature-id: feature-id }
      (merge feature-data { is-paused: true })
    )
    (ok true)
  )
)

(define-public (resume-rollout (feature-id uint))
  (let
    (
      (feature-data (unwrap! (map-get? rollout-features { feature-id: feature-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (is-authorized feature-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (get is-paused feature-data) ERR_UNAUTHORIZED)
    
    (map-set rollout-features
      { feature-id: feature-id }
      (merge feature-data { is-paused: false })
    )
    (ok true)
  )
)

(define-public (enroll-user (feature-id uint))
  (let
    (
      (feature-data (unwrap! (map-get? rollout-features { feature-id: feature-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (get is-active feature-data) ERR_ROLLOUT_NOT_STARTED)
    
    (map-set feature-activations
      { feature-id: feature-id, user: tx-sender }
      {
        is-enrolled: true,
        enrolled-at: stacks-block-height,
        current-exposure: (get current-percentage feature-data)
      }
    )
    (ok true)
  )
)

(define-public (set-target-percentage (feature-id uint) (new-target uint))
  (let
    (
      (feature-data (unwrap! (map-get? rollout-features { feature-id: feature-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (is-authorized feature-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (<= new-target MAX_PERCENTAGE) ERR_INVALID_PERCENTAGE)
    
    (map-set rollout-features
      { feature-id: feature-id }
      (merge feature-data { target-percentage: new-target })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-rollout-percentage (feature-id uint))
  (match (map-get? rollout-features { feature-id: feature-id })
    feature-data (ok (get current-percentage feature-data))
    ERR_FEATURE_NOT_FOUND
  )
)

(define-read-only (get-feature-info (feature-id uint))
  (ok (map-get? rollout-features { feature-id: feature-id }))
)

(define-read-only (is-user-enrolled (feature-id uint) (user principal))
  (match (map-get? feature-activations { feature-id: feature-id, user: user })
    activation-data (ok (get is-enrolled activation-data))
    (ok false)
  )
)

(define-read-only (get-user-exposure (feature-id uint) (user principal))
  (match (map-get? feature-activations { feature-id: feature-id, user: user })
    activation-data (ok (get current-exposure activation-data))
    (ok u0)
  )
)

(define-read-only (get-total-features)
  (ok (var-get total-features-count))
)

(define-read-only (is-rollout-complete (feature-id uint))
  (match (map-get? rollout-features { feature-id: feature-id })
    feature-data (ok (>= (get current-percentage feature-data) (get target-percentage feature-data)))
    ERR_FEATURE_NOT_FOUND
  )
)

(define-read-only (get-rollout-status (feature-id uint))
  (match (map-get? rollout-features { feature-id: feature-id })
    feature-data
      (ok {
        is-active: (get is-active feature-data),
        is-paused: (get is-paused feature-data),
        current-percentage: (get current-percentage feature-data),
        target-percentage: (get target-percentage feature-data)
      })
    ERR_FEATURE_NOT_FOUND
  )
)

