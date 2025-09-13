;; Content Ownership and Monetization Smart Contract
;; Manages content registration, licensing, and revenue distribution

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u300))
(define-constant ERR_CONTENT_NOT_FOUND (err u301))
(define-constant ERR_CONTENT_ALREADY_EXISTS (err u302))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u303))
(define-constant ERR_INVALID_AMOUNT (err u304))
(define-constant ERR_INVALID_LICENSE (err u305))
(define-constant ERR_LICENSE_NOT_ACTIVE (err u306))
(define-constant ERR_CREATOR_ONLY (err u307))
(define-constant ERR_INVALID_CONTENT_HASH (err u308))
(define-constant ERR_TRANSFER_FAILED (err u309))
(define-constant CONTRACT_OWNER tx-sender)

;; Data Variables
(define-data-var content-counter uint u0)
(define-data-var platform-fee-percentage uint u150) ;; 1.5%
(define-data-var contract-paused bool false)
(define-data-var total-content-created uint u0)
(define-data-var total-revenue-distributed uint u0)

;; Data Maps
(define-map content-registry
    { content-id: uint }
    {
        creator: principal,
        content-hash: (string-ascii 100),
        title: (string-ascii 100),
        description: (string-ascii 500),
        content-uri: (string-ascii 200),
        category: (string-ascii 50),
        created-at: uint,
        license-active: bool,
        total-views: uint,
        total-revenue: uint
    }
)

(define-map content-licenses
    { content-id: uint }
    {
        license-type: (string-ascii 50),
        base-price: uint,
        usage-rights: (string-ascii 200),
        duration: uint,
        commercial-allowed: bool,
        modification-allowed: bool,
        active: bool
    }
)

(define-map license-purchases
    { buyer: principal, content-id: uint }
    {
        purchase-price: uint,
        purchased-at: uint,
        expires-at: uint,
        license-type: (string-ascii 50),
        usage-count: uint
    }
)

(define-map creator-earnings
    { creator: principal }
    {
        total-earned: uint,
        total-withdrawn: uint,
        content-count: uint,
        license-sales: uint
    }
)

(define-map content-engagement
    { content-id: uint, user: principal }
    {
        views: uint,
        likes: uint,
        shares: uint,
        last-interaction: uint
    }
)

(define-map revenue-sharing
    { content-id: uint, collaborator: principal }
    {
        share-percentage: uint,
        role: (string-ascii 50),
        earnings: uint
    }
)

(define-map content-subscriptions
    { subscriber: principal, creator: principal }
    {
        subscription-tier: (string-ascii 30),
        monthly-fee: uint,
        subscribed-at: uint,
        expires-at: uint,
        auto-renew: bool
    }
)

;; Public Functions

;; Register new content
(define-public (register-content 
    (content-hash (string-ascii 100))
    (title (string-ascii 100))
    (description (string-ascii 500))
    (content-uri (string-ascii 200))
    (category (string-ascii 50))
)
    (let
        (
            (new-content-id (+ (var-get content-counter) u1))
            (creator tx-sender)
        )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (> (len content-hash) u0) ERR_INVALID_CONTENT_HASH)
        (asserts! (> (len title) u0) ERR_INVALID_AMOUNT)
        ;; Note: In production, implement proper hash collision detection
        
        ;; Register content
        (map-set content-registry
            { content-id: new-content-id }
            {
                creator: creator,
                content-hash: content-hash,
                title: title,
                description: description,
                content-uri: content-uri,
                category: category,
                created-at: block-height,
                license-active: false,
                total-views: u0,
                total-revenue: u0
            }
        )
        
        ;; Update creator stats
        (update-creator-stats creator)
        
        ;; Update counters
        (var-set content-counter new-content-id)
        (var-set total-content-created (+ (var-get total-content-created) u1))
        
        (ok new-content-id)
    )
)

;; Create license terms for content
(define-public (create-content-license
    (content-id uint)
    (license-type (string-ascii 50))
    (base-price uint)
    (usage-rights (string-ascii 200))
    (duration uint)
    (commercial-allowed bool)
    (modification-allowed bool)
)
    (let
        ((content-info (get-content-info content-id)))
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-some content-info) ERR_CONTENT_NOT_FOUND)
        (asserts! (is-eq tx-sender (get creator (unwrap-panic content-info))) ERR_CREATOR_ONLY)
        (asserts! (> base-price u0) ERR_INVALID_AMOUNT)
        
        ;; Create license
        (map-set content-licenses
            { content-id: content-id }
            {
                license-type: license-type,
                base-price: base-price,
                usage-rights: usage-rights,
                duration: duration,
                commercial-allowed: commercial-allowed,
                modification-allowed: modification-allowed,
                active: true
            }
        )
        
        ;; Update content to mark license as active
        (map-set content-registry
            { content-id: content-id }
            (merge (unwrap-panic content-info) { license-active: true })
        )
        
        (ok true)
    )
)

;; Purchase license for content
(define-public (purchase-content-license (content-id uint))
    (let
        (
            (buyer tx-sender)
            (license-info (get-license-info content-id))
            (content-info (get-content-info content-id))
            (base-price (get base-price (unwrap! license-info ERR_INVALID_LICENSE)))
            (creator (get creator (unwrap! content-info ERR_CONTENT_NOT_FOUND)))
            (platform-fee (/ (* base-price (var-get platform-fee-percentage)) u10000))
            (creator-payment (- base-price platform-fee))
            (duration (get duration (unwrap! license-info ERR_INVALID_LICENSE)))
        )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (get active (unwrap! license-info ERR_INVALID_LICENSE)) ERR_LICENSE_NOT_ACTIVE)
        (asserts! (not (is-eq buyer creator)) ERR_NOT_AUTHORIZED)
        
        ;; Transfer payment from buyer to creator
        (try! (stx-transfer? creator-payment buyer creator))
        
        ;; Transfer platform fee
        (try! (stx-transfer? platform-fee buyer CONTRACT_OWNER))
        
        ;; Record license purchase
        (map-set license-purchases
            { buyer: buyer, content-id: content-id }
            {
                purchase-price: base-price,
                purchased-at: block-height,
                expires-at: (+ block-height duration),
                license-type: (get license-type (unwrap-panic license-info)),
                usage-count: u0
            }
        )
        
        ;; Update creator earnings
        (update-creator-earnings creator base-price)
        
        ;; Update content revenue
        (update-content-revenue content-id base-price)
        
        ;; Update total distributed
        (var-set total-revenue-distributed (+ (var-get total-revenue-distributed) base-price))
        
        (ok true)
    )
)

;; Subscribe to creator content
(define-public (subscribe-to-creator
    (creator principal)
    (subscription-tier (string-ascii 30))
    (monthly-fee uint)
    (duration-months uint)
)
    (let
        (
            (subscriber tx-sender)
            (total-cost (* monthly-fee duration-months))
            (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u10000))
            (creator-revenue (- total-cost platform-fee))
            (expiry-blocks (* duration-months u4320)) ;; Approx 1 month in blocks
        )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (> monthly-fee u0) ERR_INVALID_AMOUNT)
        (asserts! (> duration-months u0) ERR_INVALID_AMOUNT)
        (asserts! (not (is-eq subscriber creator)) ERR_NOT_AUTHORIZED)
        
        ;; Transfer subscription payment
        (try! (stx-transfer? creator-revenue subscriber creator))
        (try! (stx-transfer? platform-fee subscriber CONTRACT_OWNER))
        
        ;; Record subscription
        (map-set content-subscriptions
            { subscriber: subscriber, creator: creator }
            {
                subscription-tier: subscription-tier,
                monthly-fee: monthly-fee,
                subscribed-at: block-height,
                expires-at: (+ block-height expiry-blocks),
                auto-renew: false
            }
        )
        
        ;; Update creator earnings
        (update-creator-earnings creator total-cost)
        
        (ok true)
    )
)

;; Record content engagement (views, likes, shares)
(define-public (record-engagement
    (content-id uint)
    (engagement-type (string-ascii 20))
)
    (let
        (
            (user tx-sender)
            (content-info (get-content-info content-id))
            (current-engagement (get-user-engagement content-id user))
        )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-some content-info) ERR_CONTENT_NOT_FOUND)
        
        ;; Update engagement based on type
        (if (is-eq engagement-type "view")
            (update-engagement-record content-id user "views")
            (if (is-eq engagement-type "like")
                (update-engagement-record content-id user "likes")
                (update-engagement-record content-id user "shares")
            )
        )
        
        ;; Update content total views
        (update-content-views content-id)
        
        (ok true)
    )
)

;; Add revenue sharing collaborator
(define-public (add-revenue-collaborator
    (content-id uint)
    (collaborator principal)
    (share-percentage uint)
    (role (string-ascii 50))
)
    (let
        ((content-info (get-content-info content-id)))
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-some content-info) ERR_CONTENT_NOT_FOUND)
        (asserts! (is-eq tx-sender (get creator (unwrap-panic content-info))) ERR_CREATOR_ONLY)
        (asserts! (and (> share-percentage u0) (<= share-percentage u10000)) ERR_INVALID_AMOUNT) ;; Max 100%
        
        ;; Add collaborator
        (map-set revenue-sharing
            { content-id: content-id, collaborator: collaborator }
            {
                share-percentage: share-percentage,
                role: role,
                earnings: u0
            }
        )
        
        (ok true)
    )
)

;; Transfer content ownership
(define-public (transfer-content-ownership (content-id uint) (new-owner principal))
    (let
        ((content-info (get-content-info content-id)))
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-some content-info) ERR_CONTENT_NOT_FOUND)
        (asserts! (is-eq tx-sender (get creator (unwrap-panic content-info))) ERR_CREATOR_ONLY)
        (asserts! (not (is-eq tx-sender new-owner)) ERR_NOT_AUTHORIZED)
        
        ;; Update ownership
        (map-set content-registry
            { content-id: content-id }
            (merge (unwrap-panic content-info) { creator: new-owner })
        )
        
        (ok true)
    )
)

;; Administrative functions
(define-public (update-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (asserts! (<= new-fee u1000) ERR_INVALID_AMOUNT) ;; Max 10%
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)

(define-public (toggle-contract-pause)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (var-set contract-paused (not (var-get contract-paused)))
        (ok (var-get contract-paused))
    )
)

;; Read-Only Functions

;; Get content information
(define-read-only (get-content-info (content-id uint))
    (map-get? content-registry { content-id: content-id })
)

;; Get license information
(define-read-only (get-license-info (content-id uint))
    (map-get? content-licenses { content-id: content-id })
)

;; Get license purchase info
(define-read-only (get-license-purchase (buyer principal) (content-id uint))
    (map-get? license-purchases { buyer: buyer, content-id: content-id })
)

;; Get creator earnings
(define-read-only (get-creator-earnings (creator principal))
    (default-to
        { total-earned: u0, total-withdrawn: u0, content-count: u0, license-sales: u0 }
        (map-get? creator-earnings { creator: creator })
    )
)

;; Get user engagement for content
(define-read-only (get-user-engagement (content-id uint) (user principal))
    (default-to
        { views: u0, likes: u0, shares: u0, last-interaction: u0 }
        (map-get? content-engagement { content-id: content-id, user: user })
    )
)

;; Get subscription info
(define-read-only (get-subscription (subscriber principal) (creator principal))
    (map-get? content-subscriptions { subscriber: subscriber, creator: creator })
)

;; Get revenue sharing info
(define-read-only (get-revenue-sharing (content-id uint) (collaborator principal))
    (map-get? revenue-sharing { content-id: content-id, collaborator: collaborator })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-content: (var-get total-content-created),
        total-revenue: (var-get total-revenue-distributed),
        platform-fee: (var-get platform-fee-percentage),
        contract-paused: (var-get contract-paused)
    }
)

;; Check if user has valid license
(define-read-only (has-valid-license (user principal) (content-id uint))
    (let
        ((license-purchase (get-license-purchase user content-id)))
        (match license-purchase
            purchase (> (get expires-at purchase) block-height)
            false
        )
    )
)

;; Private Functions

;; Note: Hash collision detection removed for simplicity
;; In production, implement proper indexing for content hash checking

;; Update creator statistics
(define-private (update-creator-stats (creator principal))
    (let
        ((current-stats (get-creator-earnings creator)))
        (map-set creator-earnings
            { creator: creator }
            {
                total-earned: (get total-earned current-stats),
                total-withdrawn: (get total-withdrawn current-stats),
                content-count: (+ (get content-count current-stats) u1),
                license-sales: (get license-sales current-stats)
            }
        )
    )
)

;; Update creator earnings
(define-private (update-creator-earnings (creator principal) (amount uint))
    (let
        ((current-stats (get-creator-earnings creator)))
        (map-set creator-earnings
            { creator: creator }
            {
                total-earned: (+ (get total-earned current-stats) amount),
                total-withdrawn: (get total-withdrawn current-stats),
                content-count: (get content-count current-stats),
                license-sales: (+ (get license-sales current-stats) u1)
            }
        )
    )
)

;; Update content revenue
(define-private (update-content-revenue (content-id uint) (amount uint))
    (let
        ((content-info (unwrap-panic (get-content-info content-id))))
        (map-set content-registry
            { content-id: content-id }
            (merge content-info { total-revenue: (+ (get total-revenue content-info) amount) })
        )
    )
)

;; Update content views
(define-private (update-content-views (content-id uint))
    (let
        ((content-info (unwrap-panic (get-content-info content-id))))
        (map-set content-registry
            { content-id: content-id }
            (merge content-info { total-views: (+ (get total-views content-info) u1) })
        )
    )
)

;; Update engagement record
(define-private (update-engagement-record (content-id uint) (user principal) (engagement-type (string-ascii 10)))
    (let
        ((current-engagement (get-user-engagement content-id user)))
        (if (is-eq engagement-type "views")
            (map-set content-engagement
                { content-id: content-id, user: user }
                (merge current-engagement { 
                    views: (+ (get views current-engagement) u1),
                    last-interaction: block-height
                })
            )
            (if (is-eq engagement-type "likes")
                (map-set content-engagement
                    { content-id: content-id, user: user }
                    (merge current-engagement {
                        likes: (+ (get likes current-engagement) u1),
                        last-interaction: block-height
                    })
                )
                (map-set content-engagement
                    { content-id: content-id, user: user }
                    (merge current-engagement {
                        shares: (+ (get shares current-engagement) u1),
                        last-interaction: block-height
                    })
                )
            )
        )
    )
)
