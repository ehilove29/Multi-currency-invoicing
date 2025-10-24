;; Multi-Currency Invoicing Smart Contract
;; Supports multiple currencies with conversion rates and flexible payment terms

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-paid (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-currency-not-supported (err u106))
(define-constant err-invalid-conversion-rate (err u107))
(define-constant err-partial-payment-not-allowed (err u108))

;; Data Variables
(define-data-var invoice-nonce uint u0)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% (250 basis points)

;; Supported Currencies
;; Using string identifiers for currencies
(define-map supported-currencies 
  { currency: (string-ascii 10) }
  { 
    active: bool,
    decimal-places: uint
  }
)

;; Conversion Rates (relative to base currency STX)
;; Rate stored as integer with 6 decimal precision
;; Example: 1 USD = 0.5 STX would be stored as 500000
(define-map conversion-rates
  { 
    from-currency: (string-ascii 10),
    to-currency: (string-ascii 10)
  }
  {
    rate: uint,
    last-updated: uint
  }
)

;; Invoice Structure
(define-map invoices
  { invoice-id: uint }
  {
    issuer: principal,
    recipient: principal,
    amount: uint,
    currency: (string-ascii 10),
    description: (string-utf8 256),
    status: (string-ascii 20), ;; "pending", "paid", "cancelled", "overdue"
    created-at: uint,
    due-date: uint,
    paid-at: (optional uint),
    paid-amount: uint,
    payment-currency: (optional (string-ascii 10)),
    allow-partial-payment: bool
  }
)

;; Payment History
(define-map payment-history
  { invoice-id: uint, payment-index: uint }
  {
    payer: principal,
    amount: uint,
    currency: (string-ascii 10),
    timestamp: uint,
    transaction-note: (optional (string-utf8 128))
  }
)

(define-map invoice-payment-count
  { invoice-id: uint }
  { count: uint }
)

;; User Invoice Lists
(define-map user-issued-invoices
  { user: principal, index: uint }
  { invoice-id: uint }
)

(define-map user-received-invoices
  { user: principal, index: uint }
  { invoice-id: uint }
)

(define-map user-issued-count
  { user: principal }
  { count: uint }
)

(define-map user-received-count
  { user: principal }
  { count: uint }
)

;; Initialize supported currencies
(map-set supported-currencies { currency: "STX" } { active: true, decimal-places: u6 })
(map-set supported-currencies { currency: "USD" } { active: true, decimal-places: u2 })
(map-set supported-currencies { currency: "EUR" } { active: true, decimal-places: u2 })
(map-set supported-currencies { currency: "BTC" } { active: true, decimal-places: u8 })

;; Initialize some default conversion rates (1 million = 1.0 for precision)
(map-set conversion-rates 
  { from-currency: "USD", to-currency: "STX" } 
  { rate: u500000, last-updated: u0 })
(map-set conversion-rates 
  { from-currency: "EUR", to-currency: "STX" } 
  { rate: u550000, last-updated: u0 })
(map-set conversion-rates 
  { from-currency: "BTC", to-currency: "STX" } 
  { rate: u50000000000, last-updated: u0 })

;; Read-only functions

(define-read-only (get-invoice (invoice-id uint))
  (ok (map-get? invoices { invoice-id: invoice-id }))
)

(define-read-only (get-supported-currency (currency (string-ascii 10)))
  (ok (map-get? supported-currencies { currency: currency }))
)

(define-read-only (get-conversion-rate (from-currency (string-ascii 10)) (to-currency (string-ascii 10)))
  (ok (map-get? conversion-rates { from-currency: from-currency, to-currency: to-currency }))
)

(define-read-only (get-payment-history (invoice-id uint) (payment-index uint))
  (ok (map-get? payment-history { invoice-id: invoice-id, payment-index: payment-index }))
)

(define-read-only (get-user-issued-invoice (user principal) (index uint))
  (ok (map-get? user-issued-invoices { user: user, index: index }))
)

(define-read-only (get-user-received-invoice (user principal) (index uint))
  (ok (map-get? user-received-invoices { user: user, index: index }))
)

(define-read-only (get-platform-fee-percentage)
  (ok (var-get platform-fee-percentage))
)

(define-read-only (calculate-platform-fee (amount uint))
  (ok (/ (* amount (var-get platform-fee-percentage)) u10000))
)

;; Convert amount from one currency to another
(define-read-only (convert-currency (amount uint) (from-currency (string-ascii 10)) (to-currency (string-ascii 10)))
  (if (is-eq from-currency to-currency)
    (ok amount)
    (match (map-get? conversion-rates { from-currency: from-currency, to-currency: to-currency })
      rate-data (ok (/ (* amount (get rate rate-data)) u1000000))
      (err err-currency-not-supported)
    )
  )
)

;; Private functions

(define-private (is-currency-supported (currency (string-ascii 10)))
  (match (map-get? supported-currencies { currency: currency })
    currency-data (get active currency-data)
    false
  )
)

;; Public functions

;; Add or update a supported currency
(define-public (add-currency (currency (string-ascii 10)) (decimal-places uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set supported-currencies 
      { currency: currency }
      { active: true, decimal-places: decimal-places }
    ))
  )
)

;; Update conversion rate
(define-public (update-conversion-rate 
  (from-currency (string-ascii 10)) 
  (to-currency (string-ascii 10)) 
  (rate uint)
  (timestamp uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> rate u0) err-invalid-conversion-rate)
    (asserts! (is-currency-supported from-currency) err-currency-not-supported)
    (asserts! (is-currency-supported to-currency) err-currency-not-supported)
    (ok (map-set conversion-rates
      { from-currency: from-currency, to-currency: to-currency }
      { rate: rate, last-updated: timestamp }
    ))
  )
)

;; Create a new invoice
(define-public (create-invoice
  (recipient principal)
  (amount uint)
  (currency (string-ascii 10))
  (description (string-utf8 256))
  (created-at uint)
  (due-date uint)
  (allow-partial-payment bool))
  (let
    (
      (invoice-id (var-get invoice-nonce))
      (issuer-count (default-to u0 (get count (map-get? user-issued-count { user: tx-sender }))))
      (recipient-count (default-to u0 (get count (map-get? user-received-count { user: recipient }))))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-currency-supported currency) err-currency-not-supported)
    (asserts! (>= due-date created-at) err-invalid-status)
    
    ;; Create invoice
    (map-set invoices
      { invoice-id: invoice-id }
      {
        issuer: tx-sender,
        recipient: recipient,
        amount: amount,
        currency: currency,
        description: description,
        status: "pending",
        created-at: created-at,
        due-date: due-date,
        paid-at: none,
        paid-amount: u0,
        payment-currency: none,
        allow-partial-payment: allow-partial-payment
      }
    )
    
    ;; Update user invoice lists
    (map-set user-issued-invoices
      { user: tx-sender, index: issuer-count }
      { invoice-id: invoice-id }
    )
    (map-set user-issued-count
      { user: tx-sender }
      { count: (+ issuer-count u1) }
    )
    
    (map-set user-received-invoices
      { user: recipient, index: recipient-count }
      { invoice-id: invoice-id }
    )
    (map-set user-received-count
      { user: recipient }
      { count: (+ recipient-count u1) }
    )
    
    ;; Increment nonce
    (var-set invoice-nonce (+ invoice-id u1))
    (ok invoice-id)
  )
)

;; Pay an invoice
(define-public (pay-invoice
  (invoice-id uint)
  (payment-amount uint)
  (payment-currency (string-ascii 10))
  (payment-timestamp uint)
  (note (optional (string-utf8 128))))
  (let
    (
      (invoice (unwrap! (map-get? invoices { invoice-id: invoice-id }) err-not-found))
      (payment-count (default-to u0 (get count (map-get? invoice-payment-count { invoice-id: invoice-id }))))
      (converted-amount (unwrap! (convert-currency payment-amount payment-currency (get currency invoice)) err-currency-not-supported))
      (new-paid-amount (+ (get paid-amount invoice) converted-amount))
      (is-full-payment (>= new-paid-amount (get amount invoice)))
    )
    (asserts! (is-eq tx-sender (get recipient invoice)) err-unauthorized)
    (asserts! (is-eq (get status invoice) "pending") err-already-paid)
    (asserts! (> payment-amount u0) err-invalid-amount)
    (asserts! (is-currency-supported payment-currency) err-currency-not-supported)
    (asserts! (or (get allow-partial-payment invoice) is-full-payment) err-partial-payment-not-allowed)
    
    ;; Record payment
    (map-set payment-history
      { invoice-id: invoice-id, payment-index: payment-count }
      {
        payer: tx-sender,
        amount: payment-amount,
        currency: payment-currency,
        timestamp: payment-timestamp,
        transaction-note: note
      }
    )
    
    (map-set invoice-payment-count
      { invoice-id: invoice-id }
      { count: (+ payment-count u1) }
    )
    
    ;; Update invoice
    (map-set invoices
      { invoice-id: invoice-id }
      (merge invoice {
        status: (if is-full-payment "paid" "pending"),
        paid-at: (if is-full-payment (some payment-timestamp) none),
        paid-amount: new-paid-amount,
        payment-currency: (some payment-currency)
      })
    )
    
    (ok is-full-payment)
  )
)

;; Cancel an invoice
(define-public (cancel-invoice (invoice-id uint))
  (let
    (
      (invoice (unwrap! (map-get? invoices { invoice-id: invoice-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get issuer invoice)) err-unauthorized)
    (asserts! (is-eq (get status invoice) "pending") err-invalid-status)
    
    (ok (map-set invoices
      { invoice-id: invoice-id }
      (merge invoice { status: "cancelled" })
    ))
  )
)

;; Mark invoice as overdue (can be called by anyone after due date)
(define-public (mark-overdue (invoice-id uint) (current-timestamp uint))
  (let
    (
      (invoice (unwrap! (map-get? invoices { invoice-id: invoice-id }) err-not-found))
    )
    (asserts! (is-eq (get status invoice) "pending") err-invalid-status)
    (asserts! (> current-timestamp (get due-date invoice)) err-invalid-status)
    
    (ok (map-set invoices
      { invoice-id: invoice-id }
      (merge invoice { status: "overdue" })
    ))
  )
)

;; Update platform fee (owner only)
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u1000) err-invalid-amount) ;; Max 10%
    (ok (var-set platform-fee-percentage new-fee))
  )
)