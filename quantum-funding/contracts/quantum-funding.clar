;; QuantumFunding - Social Impact Platform
;; A revolutionary platform for community-driven impact funding allocation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-project-inactive (err u106))
(define-constant err-already-voted (err u107))

;; Data Variables
(define-data-var platform-fee-percentage uint u2) ;; 2% platform fee
(define-data-var min-stake-amount uint u1000000) ;; 1 STX minimum stake
(define-data-var next-project-id uint u1)

;; Data Maps

;; User reputation scores (quantum-weighted)
(define-map user-reputation
    principal
    {
        reputation-score: uint,
        prediction-accuracy: uint,
        total-predictions: uint,
        stake-weight: uint
    }
)

;; Project registry
(define-map projects
    uint ;; project-id
    {
        creator: principal,
        title: (string-ascii 256),
        funding-goal: uint,
        current-funding: uint,
        impact-score: uint,
        status: (string-ascii 20),
        created-at: uint,
        deadline: uint,
        beneficiary: principal
    }
)

;; Impact predictions
(define-map impact-predictions
    { project-id: uint, predictor: principal }
    {
        predicted-impact: uint,
        stake-amount: uint,
        prediction-time: uint,
        resolved: bool,
        correct: bool
    }
)

;; Funding contributions
(define-map project-contributions
    { project-id: uint, contributor: principal }
    {
        amount: uint,
        timestamp: uint,
        voting-weight: uint
    }
)

;; Impact verification data
(define-map impact-verifications
    uint ;; project-id
    {
        environmental-score: uint,
        social-score: uint,
        economic-score: uint,
        verified-at: uint,
        verifier: principal,
        oracle-data-hash: (buff 32)
    }
)

;; Read-only functions

(define-read-only (get-user-reputation (user principal))
    (default-to 
        { reputation-score: u0, prediction-accuracy: u0, total-predictions: u0, stake-weight: u0 }
        (map-get? user-reputation user)
    )
)

(define-read-only (get-project (project-id uint))
    (map-get? projects project-id)
)

(define-read-only (get-impact-prediction (project-id uint) (predictor principal))
    (map-get? impact-predictions { project-id: project-id, predictor: predictor })
)

(define-read-only (get-contribution (project-id uint) (contributor principal))
    (map-get? project-contributions { project-id: project-id, contributor: contributor })
)

(define-read-only (get-impact-verification (project-id uint))
    (map-get? impact-verifications project-id)
)

(define-read-only (get-platform-fee)
    (var-get platform-fee-percentage)
)

(define-read-only (get-min-stake)
    (var-get min-stake-amount)
)

(define-read-only (calculate-voting-weight (user principal))
    (let
        (
            (rep (get-user-reputation user))
            (base-weight u100)
            (reputation-bonus (get reputation-score rep))
            (accuracy-bonus (get prediction-accuracy rep))
        )
        (+ base-weight (+ reputation-bonus accuracy-bonus))
    )
)

;; Public functions

;; Initialize user reputation
(define-public (initialize-reputation)
    (let
        (
            (existing-rep (map-get? user-reputation tx-sender))
        )
        (if (is-none existing-rep)
            (begin
                (map-set user-reputation tx-sender
                    {
                        reputation-score: u100,
                        prediction-accuracy: u50,
                        total-predictions: u0,
                        stake-weight: u0
                    }
                )
                (ok true)
            )
            (ok false)
        )
    )
)

;; Create a new project
(define-public (create-project 
    (title (string-ascii 256))
    (funding-goal uint)
    (deadline uint)
    (beneficiary principal)
)
    (let
        (
            (project-id (var-get next-project-id))
        )
        (asserts! (> funding-goal u0) err-invalid-amount)
        (asserts! (> deadline block-height) err-invalid-amount)
        
        (map-set projects project-id
            {
                creator: tx-sender,
                title: title,
                funding-goal: funding-goal,
                current-funding: u0,
                impact-score: u0,
                status: "active",
                created-at: block-height,
                deadline: deadline,
                beneficiary: beneficiary
            }
        )
        
        (var-set next-project-id (+ project-id u1))
        (ok project-id)
    )
)

;; Submit impact prediction with stake
(define-public (submit-impact-prediction (project-id uint) (predicted-impact uint) (stake-amount uint))
    (let
        (
            (project (unwrap! (map-get? projects project-id) err-not-found))
            (existing-prediction (map-get? impact-predictions { project-id: project-id, predictor: tx-sender }))
            (user-rep (get-user-reputation tx-sender))
        )
        (asserts! (is-eq (get status project) "active") err-project-inactive)
        (asserts! (is-none existing-prediction) err-already-voted)
        (asserts! (>= stake-amount (var-get min-stake-amount)) err-invalid-amount)
        (asserts! (>= predicted-impact u0) err-invalid-amount)
        
        ;; Transfer stake to contract
        (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
        
        ;; Record prediction
        (map-set impact-predictions
            { project-id: project-id, predictor: tx-sender }
            {
                predicted-impact: predicted-impact,
                stake-amount: stake-amount,
                prediction-time: block-height,
                resolved: false,
                correct: false
            }
        )
        
        ;; Update user reputation stake weight
        (map-set user-reputation tx-sender
            (merge user-rep { 
                total-predictions: (+ (get total-predictions user-rep) u1),
                stake-weight: (+ (get stake-weight user-rep) stake-amount)
            })
        )
        
        (ok true)
    )
)

;; Contribute funding to project
(define-public (contribute-to-project (project-id uint) (amount uint))
    (let
        (
            (project (unwrap! (map-get? projects project-id) err-not-found))
            (voting-weight (calculate-voting-weight tx-sender))
            (existing-contribution (map-get? project-contributions { project-id: project-id, contributor: tx-sender }))
            (new-amount (if (is-some existing-contribution)
                (+ amount (get amount (unwrap-panic existing-contribution)))
                amount
            ))
        )
        (asserts! (is-eq (get status project) "active") err-project-inactive)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (<= block-height (get deadline project)) err-project-inactive)
        
        ;; Transfer funds to contract
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Update project funding
        (map-set projects project-id
            (merge project { current-funding: (+ (get current-funding project) amount) })
        )
        
        ;; Record contribution
        (map-set project-contributions
            { project-id: project-id, contributor: tx-sender }
            {
                amount: new-amount,
                timestamp: block-height,
                voting-weight: voting-weight
            }
        )
        
        (ok true)
    )
)

;; Submit impact verification (oracle function)
(define-public (verify-impact 
    (project-id uint)
    (environmental-score uint)
    (social-score uint)
    (economic-score uint)
    (oracle-data-hash (buff 32))
)
    (let
        (
            (project (unwrap! (map-get? projects project-id) err-not-found))
            (total-impact (+ environmental-score (+ social-score economic-score)))
            (avg-impact (/ total-impact u3))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only) ;; Only oracle can verify
        
        ;; Record verification
        (map-set impact-verifications project-id
            {
                environmental-score: environmental-score,
                social-score: social-score,
                economic-score: economic-score,
                verified-at: block-height,
                verifier: tx-sender,
                oracle-data-hash: oracle-data-hash
            }
        )
        
        ;; Update project impact score
        (map-set projects project-id
            (merge project { 
                impact-score: avg-impact,
                status: "verified"
            })
        )
        
        (ok true)
    )
)

;; Resolve predictions and distribute rewards
(define-public (resolve-prediction (project-id uint) (predictor principal))
    (let
        (
            (project (unwrap! (map-get? projects project-id) err-not-found))
            (prediction (unwrap! (map-get? impact-predictions { project-id: project-id, predictor: predictor }) err-not-found))
            (verification (unwrap! (map-get? impact-verifications project-id) err-not-found))
            (actual-impact (get impact-score project))
            (predicted-impact (get predicted-impact prediction))
            (stake (get stake-amount prediction))
            (user-rep (get-user-reputation predictor))
            (accuracy-threshold u20) ;; 20% tolerance
            (difference (if (> predicted-impact actual-impact)
                (- predicted-impact actual-impact)
                (- actual-impact predicted-impact)
            ))
            (is-accurate (<= difference accuracy-threshold))
        )
        (asserts! (is-eq (get status project) "verified") err-project-inactive)
        (asserts! (not (get resolved prediction)) err-already-voted)
        
        ;; Mark prediction as resolved
        (map-set impact-predictions
            { project-id: project-id, predictor: predictor }
            (merge prediction { resolved: true, correct: is-accurate })
        )
        
        ;; Update reputation based on accuracy
        (if is-accurate
            (begin
                ;; Reward accurate prediction - return stake plus bonus
                (try! (as-contract (stx-transfer? (+ stake (/ stake u10)) tx-sender predictor)))
                (map-set user-reputation predictor
                    (merge user-rep {
                        reputation-score: (+ (get reputation-score user-rep) u10),
                        prediction-accuracy: (+ (get prediction-accuracy user-rep) u5)
                    })
                )
            )
            (begin
                ;; Penalize inaccurate prediction - forfeit stake
                (map-set user-reputation predictor
                    (merge user-rep {
                        reputation-score: (if (> (get reputation-score user-rep) u5) 
                            (- (get reputation-score user-rep) u5) 
                            u0),
                        prediction-accuracy: (if (> (get prediction-accuracy user-rep) u2)
                            (- (get prediction-accuracy user-rep) u2)
                            u0)
                    })
                )
            )
        )
        
        (ok is-accurate)
    )
)

;; Disburse funds to project beneficiary
(define-public (disburse-funds (project-id uint))
    (let
        (
            (project (unwrap! (map-get? projects project-id) err-not-found))
            (verification (unwrap! (map-get? impact-verifications project-id) err-not-found))
            (total-funding (get current-funding project))
            (fee-amount (/ (* total-funding (var-get platform-fee-percentage)) u100))
            (disbursement-amount (- total-funding fee-amount))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-eq (get status project) "verified") err-project-inactive)
        (asserts! (> total-funding u0) err-insufficient-balance)
        
        ;; Transfer funds to beneficiary
        (try! (as-contract (stx-transfer? disbursement-amount tx-sender (get beneficiary project))))
        
        ;; Update project status
        (map-set projects project-id
            (merge project { status: "completed" })
        )
        
        (ok disbursement-amount)
    )
)

;; Admin function to update platform fee
(define-public (set-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee u10) err-invalid-amount) ;; Max 10% fee
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)

;; Admin function to update minimum stake
(define-public (set-min-stake (new-min uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> new-min u0) err-invalid-amount)
        (var-set min-stake-amount new-min)
        (ok true)
    )
)
