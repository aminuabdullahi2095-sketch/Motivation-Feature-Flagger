;; title: kill-switch-for-overwhelm
;; version: 1.0.0
;; summary: Instantly disables features if stress spikes are detected
;; description: Emergency shutdown mechanism for behavioral features that monitors
;;              stress levels and provides instant deactivation capabilities to
;;              protect user well-being during overwhelming situations

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_ALREADY_ACTIVE (err u201))
(define-constant ERR_ALREADY_DISABLED (err u202))
(define-constant ERR_INVALID_STRESS_LEVEL (err u203))
(define-constant ERR_FEATURE_NOT_FOUND (err u204))
(define-constant ERR_INVALID_THRESHOLD (err u205))
(define-constant ERR_COOLDOWN_ACTIVE (err u206))
(define-constant DEFAULT_STRESS_THRESHOLD u80)
(define-constant MAX_STRESS_LEVEL u100)
(define-constant MIN_STRESS_LEVEL u0)
(define-constant COOLDOWN_BLOCKS u144)
(define-constant EMERGENCY_OVERRIDE_THRESHOLD u95)

;; Data Variables
(define-data-var global-kill-switch-active bool false)
(define-data-var next-switch-id uint u1)
(define-data-var total-switches-count uint u0)
(define-data-var global-stress-threshold uint DEFAULT_STRESS_THRESHOLD)
(define-data-var last-global-trigger-block uint u0)

;; Data Maps
(define-map kill-switches
  { switch-id: uint }
  {
    switch-name: (string-ascii 64),
    owner: principal,
    is-active: bool,
    stress-threshold: uint,
    last-triggered-block: uint,
    trigger-count: uint,
    created-at: uint,
    auto-disable-enabled: bool
  }
)

(define-map stress-readings
  { switch-id: uint, user: principal }
  {
    current-stress-level: uint,
    last-updated: uint,
    peak-stress-level: uint,
    readings-count: uint
  }
)

(define-map trigger-history
  { switch-id: uint, trigger-block: uint }
  {
    triggered-by: principal,
    stress-level-at-trigger: uint,
    reason: (string-ascii 128)
  }
)

(define-map user-overrides
  { switch-id: uint, user: principal }
  {
    has-override: bool,
    override-enabled-at: uint,
    is-permanently-disabled: bool
  }
)

;; Private Functions

(define-private (is-authorized (switch-id uint) (caller principal))
  (match (map-get? kill-switches { switch-id: switch-id })
    switch-data (or (is-eq caller (get owner switch-data)) (is-eq caller CONTRACT_OWNER))
    false
  )
)

(define-private (check-stress-threshold (stress-level uint) (threshold uint))
  (>= stress-level threshold)
)

(define-private (is-cooldown-expired (last-trigger-block uint))
  (>= (- stacks-block-height last-trigger-block) COOLDOWN_BLOCKS)
)

(define-private (record-trigger (switch-id uint) (stress-level uint) (reason (string-ascii 128)))
  (begin
    (map-set trigger-history
      { switch-id: switch-id, trigger-block: stacks-block-height }
      {
        triggered-by: tx-sender,
        stress-level-at-trigger: stress-level,
        reason: reason
      }
    )
    true
  )
)

(define-private (update-switch-trigger-stats (switch-id uint))
  (match (map-get? kill-switches { switch-id: switch-id })
    switch-data
      (map-set kill-switches
        { switch-id: switch-id }
        (merge switch-data {
          last-triggered-block: stacks-block-height,
          trigger-count: (+ (get trigger-count switch-data) u1)
        })
      )
    false
  )
)

;; Public Functions

(define-public (create-kill-switch (switch-name (string-ascii 64)) (stress-threshold uint))
  (let
    (
      (switch-id (var-get next-switch-id))
    )
    (asserts! (<= stress-threshold MAX_STRESS_LEVEL) ERR_INVALID_THRESHOLD)
    (asserts! (>= stress-threshold MIN_STRESS_LEVEL) ERR_INVALID_THRESHOLD)
    (asserts! (<= (len switch-name) u64) ERR_FEATURE_NOT_FOUND)
    
    (map-set kill-switches
      { switch-id: switch-id }
      {
        switch-name: switch-name,
        owner: tx-sender,
        is-active: true,
        stress-threshold: stress-threshold,
        last-triggered-block: u0,
        trigger-count: u0,
        created-at: stacks-block-height,
        auto-disable-enabled: true
      }
    )
    
    (var-set next-switch-id (+ switch-id u1))
    (var-set total-switches-count (+ (var-get total-switches-count) u1))
    (ok switch-id)
  )
)

(define-public (trigger-kill-switch (switch-id uint) (reason (string-ascii 128)))
  (let
    (
      (switch-data (unwrap! (map-get? kill-switches { switch-id: switch-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (is-authorized switch-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (get is-active switch-data) ERR_ALREADY_DISABLED)
    
    (map-set kill-switches
      { switch-id: switch-id }
      (merge switch-data { is-active: false })
    )
    
    (record-trigger switch-id u0 reason)
    (update-switch-trigger-stats switch-id)
    (ok true)
  )
)

(define-public (reactivate-switch (switch-id uint))
  (let
    (
      (switch-data (unwrap! (map-get? kill-switches { switch-id: switch-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (is-authorized switch-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get is-active switch-data) false) ERR_ALREADY_ACTIVE)
    (asserts! (is-cooldown-expired (get last-triggered-block switch-data)) ERR_COOLDOWN_ACTIVE)
    
    (map-set kill-switches
      { switch-id: switch-id }
      (merge switch-data { is-active: true })
    )
    (ok true)
  )
)

(define-public (update-stress-reading (switch-id uint) (stress-level uint))
  (let
    (
      (switch-data (unwrap! (map-get? kill-switches { switch-id: switch-id }) ERR_FEATURE_NOT_FOUND))
      (existing-reading (map-get? stress-readings { switch-id: switch-id, user: tx-sender }))
      (current-peak (match existing-reading reading (get peak-stress-level reading) u0))
      (current-count (match existing-reading reading (get readings-count reading) u0))
    )
    (asserts! (<= stress-level MAX_STRESS_LEVEL) ERR_INVALID_STRESS_LEVEL)
    
    (map-set stress-readings
      { switch-id: switch-id, user: tx-sender }
      {
        current-stress-level: stress-level,
        last-updated: stacks-block-height,
        peak-stress-level: (if (> stress-level current-peak) stress-level current-peak),
        readings-count: (+ current-count u1)
      }
    )
    
    ;; Auto-trigger if threshold exceeded and auto-disable is enabled
    (if (and 
          (get auto-disable-enabled switch-data)
          (check-stress-threshold stress-level (get stress-threshold switch-data))
          (get is-active switch-data))
      (begin
        (map-set kill-switches
          { switch-id: switch-id }
          (merge switch-data { is-active: false })
        )
        (record-trigger switch-id stress-level "Auto-triggered by stress threshold")
        (update-switch-trigger-stats switch-id)
        (ok true)
      )
      (ok true)
    )
  )
)

(define-public (set-stress-threshold (switch-id uint) (new-threshold uint))
  (let
    (
      (switch-data (unwrap! (map-get? kill-switches { switch-id: switch-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (is-authorized switch-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (<= new-threshold MAX_STRESS_LEVEL) ERR_INVALID_THRESHOLD)
    (asserts! (>= new-threshold MIN_STRESS_LEVEL) ERR_INVALID_THRESHOLD)
    
    (map-set kill-switches
      { switch-id: switch-id }
      (merge switch-data { stress-threshold: new-threshold })
    )
    (ok true)
  )
)

(define-public (toggle-auto-disable (switch-id uint))
  (let
    (
      (switch-data (unwrap! (map-get? kill-switches { switch-id: switch-id }) ERR_FEATURE_NOT_FOUND))
    )
    (asserts! (is-authorized switch-id tx-sender) ERR_UNAUTHORIZED)
    
    (map-set kill-switches
      { switch-id: switch-id }
      (merge switch-data { auto-disable-enabled: (not (get auto-disable-enabled switch-data)) })
    )
    (ok true)
  )
)

(define-public (emergency-global-shutdown (reason (string-ascii 128)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set global-kill-switch-active true)
    (var-set last-global-trigger-block stacks-block-height)
    (ok true)
  )
)

(define-public (global-reactivate)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (var-get global-kill-switch-active) ERR_ALREADY_ACTIVE)
    (asserts! (is-cooldown-expired (var-get last-global-trigger-block)) ERR_COOLDOWN_ACTIVE)
    (var-set global-kill-switch-active false)
    (ok true)
  )
)

(define-public (set-user-override (switch-id uint) (enabled bool))
  (let
    (
      (switch-data (unwrap! (map-get? kill-switches { switch-id: switch-id }) ERR_FEATURE_NOT_FOUND))
    )
    (map-set user-overrides
      { switch-id: switch-id, user: tx-sender }
      {
        has-override: enabled,
        override-enabled-at: stacks-block-height,
        is-permanently-disabled: false
      }
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (is-active (switch-id uint))
  (if (var-get global-kill-switch-active)
    (ok false)
    (match (map-get? kill-switches { switch-id: switch-id })
      switch-data (ok (get is-active switch-data))
      ERR_FEATURE_NOT_FOUND
    )
  )
)

(define-read-only (get-switch-info (switch-id uint))
  (ok (map-get? kill-switches { switch-id: switch-id }))
)

(define-read-only (get-stress-reading (switch-id uint) (user principal))
  (ok (map-get? stress-readings { switch-id: switch-id, user: user }))
)

(define-read-only (get-trigger-count (switch-id uint))
  (match (map-get? kill-switches { switch-id: switch-id })
    switch-data (ok (get trigger-count switch-data))
    ERR_FEATURE_NOT_FOUND
  )
)

(define-read-only (is-global-shutdown-active)
  (ok (var-get global-kill-switch-active))
)

(define-read-only (get-total-switches)
  (ok (var-get total-switches-count))
)

(define-read-only (get-switch-status (switch-id uint))
  (match (map-get? kill-switches { switch-id: switch-id })
    switch-data
      (ok {
        is-active: (get is-active switch-data),
        stress-threshold: (get stress-threshold switch-data),
        trigger-count: (get trigger-count switch-data),
        auto-disable-enabled: (get auto-disable-enabled switch-data)
      })
    ERR_FEATURE_NOT_FOUND
  )
)

(define-read-only (has-user-override (switch-id uint) (user principal))
  (match (map-get? user-overrides { switch-id: switch-id, user: user })
    override-data (ok (get has-override override-data))
    (ok false)
  )
)

