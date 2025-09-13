;; Social Reputation System Smart Contract
;; Manages decentralized reputation scoring and community trust

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u400))
(define-constant ERR_USER_NOT_FOUND (err u401))
(define-constant ERR_CONTENT_NOT_FOUND (err u402))
(define-constant ERR_ALREADY_VOTED (err u403))
(define-constant ERR_INSUFFICIENT_STAKE (err u404))
(define-constant ERR_INVALID_SCORE (err u405))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u406))
(define-constant ERR_PROPOSAL_ENDED (err u407))
(define-constant ERR_INVALID_DURATION (err u408))
(define-constant ERR_MINIMUM_REPUTATION (err u409))
(define-constant ERR_COOLDOWN_ACTIVE (err u410))
(define-constant CONTRACT_OWNER tx-sender)
(define-constant BLOCKS_PER_DAY u144) ;; Approximately 144 blocks per day
(define-constant MIN_STAKE_AMOUNT u1000000) ;; 1 STX minimum stake

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var reputation-decay-rate uint u95) ;; 95% (5% decay per period)
(define-data-var minimum-voting-reputation uint u100)
(define-data-var stake-weight-multiplier uint u10)
(define-data-var contract-paused bool false)
(define-data-var total-users-registered uint u0)

;; Data Maps
(define-map user-reputation
    { user: principal }
    {
        base-score: uint,
        content-creator-score: uint,
        community-participant-score: uint,
        trustworthiness-score: uint,
        last-updated: uint,
        total-votes-received: uint,
        total-votes-cast: uint,
        registration-date: uint
    }
)

(define-map content-reputation
    { content-id: uint }
    {
        quality-score: uint,
        engagement-score: uint,
        authenticity-score: uint,
        total-upvotes: uint,
        total-downvotes: uint,
        stake-weighted-score: uint,
        last-evaluated: uint
    }
)

(define-map user-stakes
    { user: principal }
    {
        staked-amount: uint,
        locked-until: uint,
        stake-multiplier: uint,
        slashed-amount: uint
    }
)

(define-map reputation-votes
    { voter: principal, content-id: uint }
    {
        vote-type: (string-ascii 10), ;; "upvote" or "downvote"
        stake-amount: uint,
        vote-timestamp: uint,
        vote-weight: uint,
        reviewed: bool
    }
)

(define-map governance-proposals
    { proposal-id: uint }
    {
        proposer: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        proposal-type: (string-ascii 50),
        parameter-name: (string-ascii 50),
        new-value: uint,
        voting-ends: uint,
        total-votes-for: uint,
        total-votes-against: uint,
        executed: bool,
        minimum-quorum: uint
    }
)

(define-map proposal-votes
    { proposal-id: uint, voter: principal }
    {
        vote: bool, ;; true for "for", false for "against"
        voting-power: uint,
        voted-at: uint
    }
)

(define-map user-trust-network
    { truster: principal, trustee: principal }
    {
        trust-level: uint, ;; 1-100 scale
        established-at: uint,
        interaction-count: uint,
        mutual-trust: bool
    }
)

(define-map reputation-penalties
    { user: principal }
    {
        total-penalties: uint,
        active-penalties: uint,
        penalty-reasons: (string-ascii 200),
        last-penalty-date: uint,
        rehabilitation-progress: uint
    }
)

(define-map community-moderation
    { moderator: principal, content-id: uint }
    {
        action-type: (string-ascii 30), ;; "flag", "approve", "remove"
        reason: (string-ascii 200),
        timestamp: uint,
        stake-required: uint,
        community-consensus: bool
    }
)

;; Public Functions

;; Register user in reputation system
(define-public (register-user)
    (let
        ((user tx-sender))
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-none (map-get? user-reputation { user: user })) ERR_NOT_AUTHORIZED)
        
        ;; Initialize user reputation
        (map-set user-reputation
            { user: user }
            {
                base-score: u500, ;; Starting reputation
                content-creator-score: u0,
                community-participant-score: u0,
                trustworthiness-score: u500,
                last-updated: block-height,
                total-votes-received: u0,
                total-votes-cast: u0,
                registration-date: block-height
            }
        )
        
        ;; Initialize stake record
        (map-set user-stakes
            { user: user }
            {
                staked-amount: u0,
                locked-until: u0,
                stake-multiplier: u100,
                slashed-amount: u0
            }
        )
        
        ;; Update counter
        (var-set total-users-registered (+ (var-get total-users-registered) u1))
        
        (ok true)
    )
)

;; Stake tokens to increase voting power
(define-public (stake-for-reputation (amount uint) (lock-duration uint))
    (let
        (
            (user tx-sender)
            (current-stake (get-user-stake user))
            (lock-until (+ block-height lock-duration))
        )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (>= amount MIN_STAKE_AMOUNT) ERR_INSUFFICIENT_STAKE)
        (asserts! (> lock-duration u0) ERR_INVALID_DURATION)
        (asserts! (is-some (map-get? user-reputation { user: user })) ERR_USER_NOT_FOUND)
        
        ;; Transfer stake to contract
        (try! (stx-transfer? amount user (as-contract tx-sender)))
        
        ;; Update stake record
        (map-set user-stakes
            { user: user }
            {
                staked-amount: (+ (get staked-amount current-stake) amount),
                locked-until: lock-until,
                stake-multiplier: (calculate-stake-multiplier amount lock-duration),
                slashed-amount: (get slashed-amount current-stake)
            }
        )
        
        (ok true)
    )
)

;; Vote on content quality and authenticity
(define-public (vote-on-content (content-id uint) (vote-type (string-ascii 10)) (stake-amount uint))
    (let
        (
            (voter tx-sender)
            (voter-reputation (get-user-reputation voter))
            (content-rep (get-content-reputation content-id))
            (vote-weight (calculate-vote-weight voter stake-amount))
        )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-some voter-reputation) ERR_USER_NOT_FOUND)
        (asserts! (>= (get-total-reputation-score voter) (var-get minimum-voting-reputation)) ERR_MINIMUM_REPUTATION)
        (asserts! (is-none (map-get? reputation-votes { voter: voter, content-id: content-id })) ERR_ALREADY_VOTED)
        (asserts! (>= stake-amount MIN_STAKE_AMOUNT) ERR_INSUFFICIENT_STAKE)
        (asserts! (or (is-eq vote-type "upvote") (is-eq vote-type "downvote")) ERR_INVALID_SCORE)
        
        ;; Lock stake for vote
        (try! (stx-transfer? stake-amount voter (as-contract tx-sender)))
        
        ;; Record vote
        (map-set reputation-votes
            { voter: voter, content-id: content-id }
            {
                vote-type: vote-type,
                stake-amount: stake-amount,
                vote-timestamp: block-height,
                vote-weight: vote-weight,
                reviewed: false
            }
        )
        
        ;; Update content reputation
        (update-content-reputation content-id vote-type vote-weight)
        
        ;; Update voter's participation score
        (update-user-participation voter)
        
        (ok true)
    )
)

;; Create governance proposal
(define-public (create-proposal
    (title (string-ascii 100))
    (description (string-ascii 500))
    (proposal-type (string-ascii 50))
    (parameter-name (string-ascii 50))
    (new-value uint)
    (voting-duration uint)
)
    (let
        (
            (proposer tx-sender)
            (new-proposal-id (+ (var-get proposal-counter) u1))
            (proposer-reputation (get-total-reputation-score proposer))
        )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (>= proposer-reputation u1000) ERR_MINIMUM_REPUTATION) ;; Minimum reputation to propose
        (asserts! (> voting-duration u0) ERR_INVALID_DURATION)
        (asserts! (> (len title) u0) ERR_INVALID_SCORE)
        
        ;; Create proposal
        (map-set governance-proposals
            { proposal-id: new-proposal-id }
            {
                proposer: proposer,
                title: title,
                description: description,
                proposal-type: proposal-type,
                parameter-name: parameter-name,
                new-value: new-value,
                voting-ends: (+ block-height voting-duration),
                total-votes-for: u0,
                total-votes-against: u0,
                executed: false,
                minimum-quorum: (/ (var-get total-users-registered) u10) ;; 10% quorum
            }
        )
        
        ;; Update counter
        (var-set proposal-counter new-proposal-id)
        
        (ok new-proposal-id)
    )
)

;; Vote on governance proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
    (let
        (
            (voter tx-sender)
            (proposal (get-proposal proposal-id))
            (voter-reputation (get-total-reputation-score voter))
            (voting-power (+ voter-reputation (get-stake-voting-power voter)))
        )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-some proposal) ERR_PROPOSAL_NOT_FOUND)
        (asserts! (< block-height (get voting-ends (unwrap-panic proposal))) ERR_PROPOSAL_ENDED)
        (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })) ERR_ALREADY_VOTED)
        (asserts! (>= voter-reputation (var-get minimum-voting-reputation)) ERR_MINIMUM_REPUTATION)
        
        ;; Record vote
        (map-set proposal-votes
            { proposal-id: proposal-id, voter: voter }
            {
                vote: vote,
                voting-power: voting-power,
                voted-at: block-height
            }
        )
        
        ;; Update proposal vote tallies
        (update-proposal-votes proposal-id vote voting-power)
        
        (ok true)
    )
)

;; Establish trust relationship with another user
(define-public (establish-trust (trustee principal) (trust-level uint))
    (let
        ((truster tx-sender))
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (not (is-eq truster trustee)) ERR_NOT_AUTHORIZED)
        (asserts! (and (>= trust-level u1) (<= trust-level u100)) ERR_INVALID_SCORE)
        (asserts! (is-some (map-get? user-reputation { user: trustee })) ERR_USER_NOT_FOUND)
        
        ;; Create or update trust relationship
        (map-set user-trust-network
            { truster: truster, trustee: trustee }
            {
                trust-level: trust-level,
                established-at: block-height,
                interaction-count: (+ (get-trust-interaction-count truster trustee) u1),
                mutual-trust: (check-mutual-trust truster trustee trust-level)
            }
        )
        
        ;; Update trustworthiness scores for both users
        (update-trustworthiness-score trustee trust-level true)
        
        (ok true)
    )
)

;; Report malicious behavior (community moderation)
(define-public (report-malicious-behavior
    (reported-user principal)
    (content-id uint)
    (reason (string-ascii 200))
    (stake-amount uint)
)
    (let
        ((reporter tx-sender))
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (>= stake-amount MIN_STAKE_AMOUNT) ERR_INSUFFICIENT_STAKE)
        (asserts! (not (is-eq reporter reported-user)) ERR_NOT_AUTHORIZED)
        (asserts! (>= (get-total-reputation-score reporter) u500) ERR_MINIMUM_REPUTATION)
        
        ;; Stake tokens for report
        (try! (stx-transfer? stake-amount reporter (as-contract tx-sender)))
        
        ;; Record moderation action
        (map-set community-moderation
            { moderator: reporter, content-id: content-id }
            {
                action-type: "flag",
                reason: reason,
                timestamp: block-height,
                stake-required: stake-amount,
                community-consensus: false
            }
        )
        
        ;; Apply preliminary penalty to reported user
        (apply-reputation-penalty reported-user u50 reason) ;; Temporary 50 point penalty
        
        (ok true)
    )
)

;; Administrative function to slash malicious actors
(define-public (slash-user (user principal) (slash-percentage uint) (reason (string-ascii 200)))
    (let
        ((user-stake (get-user-stake user)))
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (asserts! (<= slash-percentage u100) ERR_INVALID_SCORE)
        
        ;; Calculate slash amount
        (let
            ((slash-amount (/ (* (get staked-amount user-stake) slash-percentage) u100)))
            
            ;; Update stake record with slash
            (map-set user-stakes
                { user: user }
                {
                    staked-amount: (- (get staked-amount user-stake) slash-amount),
                    locked-until: (get locked-until user-stake),
                    stake-multiplier: (get stake-multiplier user-stake),
                    slashed-amount: (+ (get slashed-amount user-stake) slash-amount)
                }
            )
            
            ;; Apply reputation penalty
            (apply-reputation-penalty user (* slash-percentage u10) reason)
        )
        
        (ok true)
    )
)

;; Update contract parameters (governance)
(define-public (update-contract-parameter (parameter-name (string-ascii 50)) (new-value uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        
        (if (is-eq parameter-name "reputation-decay-rate")
            (var-set reputation-decay-rate new-value)
            (if (is-eq parameter-name "minimum-voting-reputation")
                (var-set minimum-voting-reputation new-value)
                (if (is-eq parameter-name "stake-weight-multiplier")
                    (var-set stake-weight-multiplier new-value)
                    false
                )
            )
        )
        
        (ok true)
    )
)

;; Read-Only Functions

;; Get user reputation scores
(define-read-only (get-user-reputation (user principal))
    (map-get? user-reputation { user: user })
)

;; Get content reputation
(define-read-only (get-content-reputation (content-id uint))
    (default-to
        { quality-score: u0, engagement-score: u0, authenticity-score: u0, 
          total-upvotes: u0, total-downvotes: u0, stake-weighted-score: u0, last-evaluated: u0 }
        (map-get? content-reputation { content-id: content-id })
    )
)

;; Get user stake information
(define-read-only (get-user-stake (user principal))
    (default-to
        { staked-amount: u0, locked-until: u0, stake-multiplier: u100, slashed-amount: u0 }
        (map-get? user-stakes { user: user })
    )
)

;; Get proposal information
(define-read-only (get-proposal (proposal-id uint))
    (map-get? governance-proposals { proposal-id: proposal-id })
)

;; Get total reputation score for user
(define-read-only (get-total-reputation-score (user principal))
    (let
        ((rep (get-user-reputation user)))
        (match rep
            reputation (+
                (get base-score reputation)
                (get content-creator-score reputation)
                (get community-participant-score reputation)
                (get trustworthiness-score reputation)
            )
            u0
        )
    )
)

;; Get voting power including stakes
(define-read-only (get-stake-voting-power (user principal))
    (let
        ((stake (get-user-stake user)))
        (* (get staked-amount stake) (get stake-multiplier stake))
    )
)

;; Get trust relationship
(define-read-only (get-trust-relationship (truster principal) (trustee principal))
    (map-get? user-trust-network { truster: truster, trustee: trustee })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-users: (var-get total-users-registered),
        total-proposals: (var-get proposal-counter),
        reputation-decay-rate: (var-get reputation-decay-rate),
        minimum-voting-reputation: (var-get minimum-voting-reputation),
        contract-paused: (var-get contract-paused)
    }
)

;; Private Functions

;; Calculate voting weight based on reputation and stake
(define-private (calculate-vote-weight (voter principal) (stake-amount uint))
    (let
        (
            (base-reputation (get-total-reputation-score voter))
            (stake-multiplier (/ stake-amount MIN_STAKE_AMOUNT))
        )
        (+ base-reputation (* stake-multiplier (var-get stake-weight-multiplier)))
    )
)

;; Calculate stake multiplier based on amount and duration
(define-private (calculate-stake-multiplier (amount uint) (duration uint))
    (let
        (
            (amount-factor (/ amount MIN_STAKE_AMOUNT))
            (duration-factor (/ duration BLOCKS_PER_DAY))
        )
        ;; Implement min function manually since min is not available
        (let ((multiplier (* (+ amount-factor duration-factor) u10)))
            (+ u100 (if (< multiplier u900) multiplier u900))
        )
    )
)

;; Update content reputation based on vote
(define-private (update-content-reputation (content-id uint) (vote-type (string-ascii 10)) (vote-weight uint))
    (let
        ((current-rep (get-content-reputation content-id)))
        (if (is-eq vote-type "upvote")
            (map-set content-reputation
                { content-id: content-id }
                {
                    quality-score: (+ (get quality-score current-rep) vote-weight),
                    engagement-score: (get engagement-score current-rep),
                    authenticity-score: (+ (get authenticity-score current-rep) (/ vote-weight u2)),
                    total-upvotes: (+ (get total-upvotes current-rep) u1),
                    total-downvotes: (get total-downvotes current-rep),
                    stake-weighted-score: (+ (get stake-weighted-score current-rep) vote-weight),
                    last-evaluated: block-height
                }
            )
            (map-set content-reputation
                { content-id: content-id }
                {
                    quality-score: (if (> (get quality-score current-rep) vote-weight) 
                                    (- (get quality-score current-rep) vote-weight) u0),
                    engagement-score: (get engagement-score current-rep),
                    authenticity-score: (if (> (get authenticity-score current-rep) (/ vote-weight u2))
                                        (- (get authenticity-score current-rep) (/ vote-weight u2)) u0),
                    total-upvotes: (get total-upvotes current-rep),
                    total-downvotes: (+ (get total-downvotes current-rep) u1),
                    stake-weighted-score: (if (> (get stake-weighted-score current-rep) vote-weight)
                                          (- (get stake-weighted-score current-rep) vote-weight) u0),
                    last-evaluated: block-height
                }
            )
        )
    )
)

;; Update user's community participation score
(define-private (update-user-participation (user principal))
    (let
        ((current-rep (unwrap-panic (get-user-reputation user))))
        (map-set user-reputation
            { user: user }
            (merge current-rep {
                community-participant-score: (+ (get community-participant-score current-rep) u10),
                total-votes-cast: (+ (get total-votes-cast current-rep) u1),
                last-updated: block-height
            })
        )
    )
)

;; Update proposal vote tallies
(define-private (update-proposal-votes (proposal-id uint) (vote bool) (voting-power uint))
    (let
        ((proposal (unwrap-panic (get-proposal proposal-id))))
        (if vote
            (map-set governance-proposals
                { proposal-id: proposal-id }
                (merge proposal { total-votes-for: (+ (get total-votes-for proposal) voting-power) })
            )
            (map-set governance-proposals
                { proposal-id: proposal-id }
                (merge proposal { total-votes-against: (+ (get total-votes-against proposal) voting-power) })
            )
        )
    )
)

;; Get trust interaction count between users
(define-private (get-trust-interaction-count (truster principal) (trustee principal))
    (let
        ((trust-rel (get-trust-relationship truster trustee)))
        (match trust-rel
            relationship (get interaction-count relationship)
            u0
        )
    )
)

;; Check if trust is mutual between two users
(define-private (check-mutual-trust (truster principal) (trustee principal) (trust-level uint))
    (let
        ((reverse-trust (get-trust-relationship trustee truster)))
        (match reverse-trust
            relationship (and (>= (get trust-level relationship) u50) (>= trust-level u50))
            false
        )
    )
)

;; Update trustworthiness score based on trust received
(define-private (update-trustworthiness-score (user principal) (trust-level uint) (increase bool))
    (let
        ((current-rep (unwrap-panic (get-user-reputation user))))
        (map-set user-reputation
            { user: user }
            (merge current-rep {
                trustworthiness-score: (if increase
                    (+ (get trustworthiness-score current-rep) (/ trust-level u10))
                    (if (> (get trustworthiness-score current-rep) (/ trust-level u10))
                        (- (get trustworthiness-score current-rep) (/ trust-level u10))
                        u0
                    )
                ),
                last-updated: block-height
            })
        )
    )
)

;; Apply reputation penalty to user
(define-private (apply-reputation-penalty (user principal) (penalty-amount uint) (reason (string-ascii 200)))
    (let
        ((current-rep (unwrap-panic (get-user-reputation user))))
        ;; Update reputation with penalty
        (map-set user-reputation
            { user: user }
            (merge current-rep {
                base-score: (if (> (get base-score current-rep) penalty-amount)
                           (- (get base-score current-rep) penalty-amount) u0),
                last-updated: block-height
            })
        )
        
        ;; Record penalty
        (let
            ((current-penalties (default-to 
                { total-penalties: u0, active-penalties: u0, penalty-reasons: "", 
                  last-penalty-date: u0, rehabilitation-progress: u0 }
                (map-get? reputation-penalties { user: user }))))
            (map-set reputation-penalties
                { user: user }
                {
                    total-penalties: (+ (get total-penalties current-penalties) penalty-amount),
                    active-penalties: (+ (get active-penalties current-penalties) penalty-amount),
                    penalty-reasons: reason,
                    last-penalty-date: block-height,
                    rehabilitation-progress: u0
                }
            )
        )
    )
)
