;; Strategic Mark as Read Contract
;; Manages bulk email status updates with importance-based filtering

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-threshold (err u102))
(define-constant err-already-bankrupt (err u103))
(define-constant err-not-bankrupt (err u104))
(define-constant err-invalid-importance (err u105))
(define-constant err-unauthorized (err u106))
(define-constant err-invalid-sender (err u107))
(define-constant err-batch-too-large (err u108))

;; Default bankruptcy threshold
(define-constant default-bankruptcy-threshold u1000)
(define-constant max-batch-size u100)
(define-constant min-importance-score u0)
(define-constant max-importance-score u100)

;; Data Variables
(define-data-var total-bankruptcies uint u0)
(define-data-var total-emails-marked uint u0)
(define-data-var contract-enabled bool true)

;; Data Maps

;; User profile tracking unread counts and bankruptcy status
(define-map user-profiles
  principal
  {
    unread-count: uint,
    is-bankrupt: bool,
    bankruptcy-declared-at: (optional uint),
    total-marked-read: uint,
    custom-threshold: (optional uint),
    last-action-block: uint
  }
)

;; Sender importance scoring
(define-map sender-importance
  { user: principal, sender: principal }
  {
    importance-score: uint,
    total-emails-received: uint,
    emails-marked-read: uint,
    last-interaction: uint
  }
)

;; Operation history log
(define-map operation-logs
  { user: principal, operation-id: uint }
  {
    operation-type: (string-ascii 50),
    timestamp: uint,
    emails-affected: uint,
    details: (string-ascii 200)
  }
)

;; User operation counter
(define-map user-operation-count principal uint)

;; Read-only functions

;; Get user profile
(define-read-only (get-user-profile (user principal))
  (ok (default-to 
    {
      unread-count: u0,
      is-bankrupt: false,
      bankruptcy-declared-at: none,
      total-marked-read: u0,
      custom-threshold: none,
      last-action-block: u0
    }
    (map-get? user-profiles user)
  ))
)

;; Get sender importance for a user
(define-read-only (get-sender-importance (user principal) (sender principal))
  (ok (map-get? sender-importance { user: user, sender: sender }))
)

;; Calculate importance score based on interaction history
(define-read-only (calculate-importance-score (user principal) (sender principal))
  (let
    (
      (sender-data (map-get? sender-importance { user: user, sender: sender }))
    )
    (match sender-data
      data 
        (let
          (
            (total-received (get total-emails-received data))
            (marked-read (get emails-marked-read data))
            (read-ratio (if (> total-received u0)
                          (/ (* marked-read u100) total-received)
                          u50))
            (recency-bonus (if (> (get last-interaction data) (- stacks-block-height u1000)) u10 u0))
            (base-score (+ read-ratio recency-bonus))
          )
          (ok (if (> base-score max-importance-score) max-importance-score base-score))
        )
      (ok u50) ;; Default medium importance for unknown senders
    )
  )
)

;; Check if user is bankrupt
(define-read-only (is-user-bankrupt (user principal))
  (ok (get is-bankrupt (default-to 
    { unread-count: u0, is-bankrupt: false, bankruptcy-declared-at: none, 
      total-marked-read: u0, custom-threshold: none, last-action-block: u0 }
    (map-get? user-profiles user)
  )))
)

;; Get bankruptcy threshold for user
(define-read-only (get-bankruptcy-threshold (user principal))
  (let
    (
      (profile (map-get? user-profiles user))
    )
    (ok (match profile
      data (default-to default-bankruptcy-threshold (get custom-threshold data))
      default-bankruptcy-threshold
    ))
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  (ok {
    total-bankruptcies: (var-get total-bankruptcies),
    total-emails-marked: (var-get total-emails-marked),
    contract-enabled: (var-get contract-enabled)
  })
)

;; Get operation log
(define-read-only (get-operation-log (user principal) (operation-id uint))
  (ok (map-get? operation-logs { user: user, operation-id: operation-id }))
)

;; Public functions

;; Declare email bankruptcy
(define-public (declare-bankruptcy (unread-count uint))
  (let
    (
      (caller tx-sender)
      (current-profile (default-to 
        { unread-count: u0, is-bankrupt: false, bankruptcy-declared-at: none, 
          total-marked-read: u0, custom-threshold: none, last-action-block: u0 }
        (map-get? user-profiles caller)
      ))
      (threshold (default-to default-bankruptcy-threshold (get custom-threshold current-profile)))
    )
    (asserts! (var-get contract-enabled) err-unauthorized)
    (asserts! (not (get is-bankrupt current-profile)) err-already-bankrupt)
    (asserts! (>= unread-count threshold) err-invalid-threshold)
    
    ;; Update user profile
    (map-set user-profiles caller
      (merge current-profile {
        unread-count: unread-count,
        is-bankrupt: true,
        bankruptcy-declared-at: (some stacks-block-height),
        last-action-block: stacks-block-height
      })
    )
    
    ;; Log operation
    (log-operation caller "bankruptcy-declared" u0 "Inbox insolvency officially declared")
    
    ;; Update global stats
    (var-set total-bankruptcies (+ (var-get total-bankruptcies) u1))
    
    (ok true)
  )
)

;; Mark emails as read with importance filtering
(define-public (mark-emails-read (senders (list 100 principal)) (min-importance uint))
  (let
    (
      (caller tx-sender)
      (sender-count (len senders))
    )
    (asserts! (var-get contract-enabled) err-unauthorized)
    (asserts! (<= sender-count max-batch-size) err-batch-too-large)
    (asserts! (<= min-importance max-importance-score) err-invalid-importance)
    
    ;; Process batch
    (let
      (
        (processed (fold process-sender-marking senders { user: caller, min-importance: min-importance, count: u0 }))
      )
      ;; Update user stats
      (update-user-marked-count caller (get count processed))
      
      ;; Log operation
      (log-operation caller "bulk-mark-read" (get count processed) "Strategic email status update")
      
      ;; Update global stats
      (var-set total-emails-marked (+ (var-get total-emails-marked) (get count processed)))
      
      (ok (get count processed))
    )
  )
)

;; Update bankruptcy threshold
(define-public (set-bankruptcy-threshold (new-threshold uint))
  (let
    (
      (caller tx-sender)
      (current-profile (default-to 
        { unread-count: u0, is-bankrupt: false, bankruptcy-declared-at: none, 
          total-marked-read: u0, custom-threshold: none, last-action-block: u0 }
        (map-get? user-profiles caller)
      ))
    )
    (asserts! (> new-threshold u0) err-invalid-threshold)
    
    (map-set user-profiles caller
      (merge current-profile {
        custom-threshold: (some new-threshold),
        last-action-block: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Reset bankruptcy status
(define-public (reset-bankruptcy)
  (let
    (
      (caller tx-sender)
      (current-profile (default-to 
        { unread-count: u0, is-bankrupt: false, bankruptcy-declared-at: none, 
          total-marked-read: u0, custom-threshold: none, last-action-block: u0 }
        (map-get? user-profiles caller)
      ))
    )
    (asserts! (get is-bankrupt current-profile) err-not-bankrupt)
    
    (map-set user-profiles caller
      (merge current-profile {
        unread-count: u0,
        is-bankrupt: false,
        last-action-block: stacks-block-height
      })
    )
    
    (log-operation caller "bankruptcy-reset" u0 "Inbox restored to solvency")
    
    (ok true)
  )
)

;; Private functions

;; Process individual sender marking
(define-private (process-sender-marking (sender principal) (context { user: principal, min-importance: uint, count: uint }))
  (let
    (
      (user (get user context))
      (min-importance (get min-importance context))
      (importance-result (unwrap-panic (calculate-importance-score user sender)))
    )
    (if (>= importance-result min-importance)
      (begin
        ;; Update sender importance data
        (update-sender-importance user sender)
        ;; Increment count
        { user: user, min-importance: min-importance, count: (+ (get count context) u1) }
      )
      context
    )
  )
)

;; Update sender importance tracking
(define-private (update-sender-importance (user principal) (sender principal))
  (let
    (
      (current-data (default-to 
        { importance-score: u50, total-emails-received: u0, emails-marked-read: u0, last-interaction: u0 }
        (map-get? sender-importance { user: user, sender: sender })
      ))
    )
    (map-set sender-importance { user: user, sender: sender }
      {
        importance-score: (get importance-score current-data),
        total-emails-received: (+ (get total-emails-received current-data) u1),
        emails-marked-read: (+ (get emails-marked-read current-data) u1),
        last-interaction: stacks-block-height
      }
    )
  )
)

;; Update user marked count
(define-private (update-user-marked-count (user principal) (count uint))
  (let
    (
      (current-profile (default-to 
        { unread-count: u0, is-bankrupt: false, bankruptcy-declared-at: none, 
          total-marked-read: u0, custom-threshold: none, last-action-block: u0 }
        (map-get? user-profiles user)
      ))
    )
    (map-set user-profiles user
      (merge current-profile {
        total-marked-read: (+ (get total-marked-read current-profile) count),
        unread-count: (if (>= (get unread-count current-profile) count)
                        (- (get unread-count current-profile) count)
                        u0),
        last-action-block: stacks-block-height
      })
    )
  )
)

;; Log operation
(define-private (log-operation (user principal) (op-type (string-ascii 50)) (affected uint) (details (string-ascii 200)))
  (let
    (
      (current-count (default-to u0 (map-get? user-operation-count user)))
      (new-count (+ current-count u1))
    )
    (map-set operation-logs { user: user, operation-id: new-count }
      {
        operation-type: op-type,
        timestamp: stacks-block-height,
        emails-affected: affected,
        details: details
      }
    )
    (map-set user-operation-count user new-count)
  )
)

;; Admin functions

;; Toggle contract enabled status
(define-public (toggle-contract-status)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-enabled (not (var-get contract-enabled)))
    (ok (var-get contract-enabled))
  )
)

;; title: strategic-mark-as-read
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

