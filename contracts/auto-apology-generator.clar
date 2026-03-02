;; Auto-Apology Generator Contract
;; Crafts personalized 'sorry for the delay' messages with temporal vagueness

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-template (err u202))
(define-constant err-template-exists (err u203))
(define-constant err-invalid-delay (err u204))
(define-constant err-unauthorized (err u206))
(define-constant err-invalid-context (err u207))
(define-constant err-max-templates-reached (err u208))
(define-constant err-invalid-sender (err u209))

;; Limits and defaults
(define-constant max-templates-per-user u50)
(define-constant max-apologies-per-sender u100)
(define-constant min-delay-days u1)
(define-constant max-delay-days u365)

;; Data Variables
(define-data-var total-apologies-generated uint u0)
(define-data-var contract-enabled bool true)
(define-data-var default-template-id uint u1)

;; Data Maps

;; Apology message templates
(define-map apology-templates
  { user: principal, template-id: uint }
  {
    template-text: (string-ascii 500),
    context-type: (string-ascii 50),
    vagueness-level: uint,
    created-at: uint,
    usage-count: uint,
    active: bool
  }
)

;; User template counter
(define-map user-template-count principal uint)

;; Generated apologies history
(define-map apology-history
  { user: principal, apology-id: uint }
  {
    recipient: principal,
    template-used: uint,
    delay-days: uint,
    generated-at: uint,
    context: (string-ascii 100),
    delivered: bool
  }
)

;; User apology counter
(define-map user-apology-count principal uint)

;; Sender apology tracking
(define-map sender-apologies
  { user: principal, sender: principal }
  {
    total-apologies-sent: uint,
    last-apology-sent: uint,
    average-delay: uint
  }
)

;; User settings
(define-map user-settings
  principal
  {
    auto-apology-enabled: bool,
    preferred-template: (optional uint),
    max-delay-threshold: uint,
    vagueness-preference: uint
  }
)

;; Read-only functions

;; Get apology template
(define-read-only (get-apology-template (user principal) (template-id uint))
  (ok (map-get? apology-templates { user: user, template-id: template-id }))
)

;; Get user template count
(define-read-only (get-user-template-count (user principal))
  (ok (default-to u0 (map-get? user-template-count user)))
)

;; Get apology history
(define-read-only (get-apology-history (user principal) (apology-id uint))
  (ok (map-get? apology-history { user: user, apology-id: apology-id }))
)

;; Get sender apology stats
(define-read-only (get-sender-apology-stats (user principal) (sender principal))
  (ok (map-get? sender-apologies { user: user, sender: sender }))
)

;; Get user settings
(define-read-only (get-user-settings (user principal))
  (ok (default-to
    {
      auto-apology-enabled: false,
      preferred-template: none,
      max-delay-threshold: u30,
      vagueness-preference: u5
    }
    (map-get? user-settings user)
  ))
)

;; Calculate temporal vagueness
(define-read-only (calculate-temporal-vagueness (delay-days uint) (vagueness-level uint))
  (let
    (
      (base-vagueness (if (< delay-days u7)
                        "recently"
                        (if (< delay-days u30)
                          "a while ago"
                          (if (< delay-days u90)
                            "some time back"
                            "quite a while ago"))))
    )
    (ok base-vagueness)
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  (ok {
    total-apologies: (var-get total-apologies-generated),
    contract-enabled: (var-get contract-enabled),
    default-template: (var-get default-template-id)
  })
)

;; Get user apology count
(define-read-only (get-user-apology-count (user principal))
  (ok (default-to u0 (map-get? user-apology-count user)))
)

;; Public functions

;; Create apology template
(define-public (create-apology-template (template-text (string-ascii 500)) (context-type (string-ascii 50)) (vagueness-level uint))
  (let
    (
      (caller tx-sender)
      (current-count (default-to u0 (map-get? user-template-count caller)))
      (new-template-id (+ current-count u1))
    )
    (asserts! (var-get contract-enabled) err-unauthorized)
    (asserts! (< current-count max-templates-per-user) err-max-templates-reached)
    (asserts! (> (len template-text) u10) err-invalid-template)
    (asserts! (<= vagueness-level u10) err-invalid-template)
    
    ;; Create template
    (map-set apology-templates { user: caller, template-id: new-template-id }
      {
        template-text: template-text,
        context-type: context-type,
        vagueness-level: vagueness-level,
        created-at: stacks-block-height,
        usage-count: u0,
        active: true
      }
    )
    
    ;; Update count
    (map-set user-template-count caller new-template-id)
    
    (ok new-template-id)
  )
)

;; Generate personalized apology
(define-public (generate-apology (recipient principal) (delay-days uint) (context (string-ascii 100)))
  (let
    (
      (caller tx-sender)
      (current-apology-count (default-to u0 (map-get? user-apology-count caller)))
      (new-apology-id (+ current-apology-count u1))
      (settings (unwrap! (get-user-settings caller) err-not-found))
      (template-id (default-to u1 (get preferred-template settings)))
    )
    (asserts! (var-get contract-enabled) err-unauthorized)
    (asserts! (>= delay-days min-delay-days) err-invalid-delay)
    (asserts! (<= delay-days max-delay-days) err-invalid-delay)
    (asserts! (> (len context) u0) err-invalid-context)
    
    ;; Record apology
    (map-set apology-history { user: caller, apology-id: new-apology-id }
      {
        recipient: recipient,
        template-used: template-id,
        delay-days: delay-days,
        generated-at: stacks-block-height,
        context: context,
        delivered: false
      }
    )
    
    ;; Update counters
    (map-set user-apology-count caller new-apology-id)
    
    ;; Update sender apology tracking
    (update-sender-apology-stats caller recipient delay-days)
    
    ;; Increment template usage if exists
    (increment-template-usage caller template-id)
    
    ;; Update global stats
    (var-set total-apologies-generated (+ (var-get total-apologies-generated) u1))
    
    (ok new-apology-id)
  )
)

;; Update apology template
(define-public (update-apology-template (template-id uint) (template-text (string-ascii 500)) (vagueness-level uint))
  (let
    (
      (caller tx-sender)
      (template (unwrap! (map-get? apology-templates { user: caller, template-id: template-id }) err-not-found))
    )
    (asserts! (> (len template-text) u10) err-invalid-template)
    (asserts! (<= vagueness-level u10) err-invalid-template)
    
    (map-set apology-templates { user: caller, template-id: template-id }
      (merge template {
        template-text: template-text,
        vagueness-level: vagueness-level
      })
    )
    
    (ok true)
  )
)

;; Toggle template active status
(define-public (toggle-template-status (template-id uint))
  (let
    (
      (caller tx-sender)
      (template (unwrap! (map-get? apology-templates { user: caller, template-id: template-id }) err-not-found))
    )
    (map-set apology-templates { user: caller, template-id: template-id }
      (merge template {
        active: (not (get active template))
      })
    )
    
    (ok (not (get active template)))
  )
)

;; Mark apology as delivered
(define-public (mark-apology-delivered (apology-id uint))
  (let
    (
      (caller tx-sender)
      (apology (unwrap! (map-get? apology-history { user: caller, apology-id: apology-id }) err-not-found))
    )
    (map-set apology-history { user: caller, apology-id: apology-id }
      (merge apology {
        delivered: true
      })
    )
    
    (ok true)
  )
)

;; Update user settings
(define-public (update-user-settings (auto-enabled bool) (preferred-template-id (optional uint)) (max-delay uint) (vagueness uint))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (<= max-delay max-delay-days) err-invalid-delay)
    (asserts! (<= vagueness u10) err-invalid-template)
    
    (map-set user-settings caller
      {
        auto-apology-enabled: auto-enabled,
        preferred-template: preferred-template-id,
        max-delay-threshold: max-delay,
        vagueness-preference: vagueness
      }
    )
    
    (ok true)
  )
)

;; Batch generate apologies
(define-public (batch-generate-apologies (recipients (list 50 principal)) (delay-days uint) (context (string-ascii 100)))
  (let
    (
      (caller tx-sender)
      (results (fold process-apology-batch recipients { user: caller, delay: delay-days, ctx: context, count: u0 }))
    )
    (ok (get count results))
  )
)

;; Private functions

;; Helper for batch generation
(define-private (process-apology-batch (recipient principal) (context-data { user: principal, delay: uint, ctx: (string-ascii 100), count: uint }))
  (let
    (
      (user (get user context-data))
      (delay-days (get delay context-data))
      (ctx (get ctx context-data))
      (current-count (get count context-data))
      (current-apology-count (default-to u0 (map-get? user-apology-count user)))
      (new-apology-id (+ current-apology-count u1))
    )
    (map-set apology-history { user: user, apology-id: new-apology-id }
      {
        recipient: recipient,
        template-used: u1,
        delay-days: delay-days,
        generated-at: stacks-block-height,
        context: ctx,
        delivered: false
      }
    )
    (map-set user-apology-count user new-apology-id)
    { user: user, delay: delay-days, ctx: ctx, count: (+ current-count u1) }
  )
)

;; Update sender apology statistics
(define-private (update-sender-apology-stats (user principal) (sender principal) (delay-days uint))
  (let
    (
      (current-stats (default-to
        { total-apologies-sent: u0, last-apology-sent: u0, average-delay: u0 }
        (map-get? sender-apologies { user: user, sender: sender })
      ))
      (total-sent (get total-apologies-sent current-stats))
      (current-avg (get average-delay current-stats))
      (new-total (+ total-sent u1))
      (new-avg (/ (+ (* current-avg total-sent) delay-days) new-total))
    )
    (map-set sender-apologies { user: user, sender: sender }
      {
        total-apologies-sent: new-total,
        last-apology-sent: stacks-block-height,
        average-delay: new-avg
      }
    )
  )
)

;; Increment template usage count
(define-private (increment-template-usage (user principal) (template-id uint))
  (match (map-get? apology-templates { user: user, template-id: template-id })
    template
      (map-set apology-templates { user: user, template-id: template-id }
        (merge template {
          usage-count: (+ (get usage-count template) u1)
        })
      )
    false
  )
)

;; Admin functions

;; Toggle contract status
(define-public (toggle-contract-status)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-enabled (not (var-get contract-enabled)))
    (ok (var-get contract-enabled))
  )
)

;; Set default template
(define-public (set-default-template (template-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set default-template-id template-id)
    (ok true)
  )
)

;; title: auto-apology-generator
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

