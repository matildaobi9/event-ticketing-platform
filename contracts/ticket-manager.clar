;; Event Ticketing Platform Smart Contract
;; Anti-fraud event ticketing system with resale controls and attendance verification

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-EVENT-NOT-FOUND (err u101))
(define-constant ERR-TICKET-NOT-FOUND (err u102))
(define-constant ERR-TICKET-USED (err u103))
(define-constant ERR-INVALID-TRANSFER (err u104))
(define-constant ERR-RESALE-NOT-ALLOWED (err u105))
(define-constant ERR-PRICE-TOO-HIGH (err u106))
(define-constant ERR-EVENT-CAPACITY-EXCEEDED (err u107))
(define-constant ERR-EVENT-EXPIRED (err u108))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u109))
(define-constant ERR-EVENT-PAUSED (err u110))
(define-constant ERR-ALREADY-CHECKED_IN (err u111))
(define-constant ERR-INVALID-TICKET_TYPE (err u112))

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Contract state
(define-data-var platform-fee-percentage uint u3) ;; 3% platform fee
(define-data-var next-event-id uint u1)
(define-data-var next-ticket-id uint u1)
(define-data-var contract-paused bool false)
(define-data-var total-events-created uint u0)
(define-data-var total-tickets-sold uint u0)

;; Data structures
(define-map events
  { event-id: uint }
  {
    organizer: principal,
    name: (string-ascii 128),
    venue: (string-ascii 128),
    date: uint,
    capacity: uint,
    tickets-sold: uint,
    ticket-price: uint,
    resale-enabled: bool,
    max-resale-price: uint,
    organizer-fee-percentage: uint,
    is-active: bool,
    is-paused: bool,
    created-at: uint
  }
)

(define-map tickets
  { ticket-id: uint }
  {
    event-id: uint,
    owner: principal,
    original-buyer: principal,
    purchase-price: uint,
    is-used: bool,
    is-for-resale: bool,
    resale-price: uint,
    created-at: uint,
    used-at: uint
  }
)

(define-map ticket-transfers
  { ticket-id: uint, transfer-id: uint }
  {
    from: principal,
    to: principal,
    price: uint,
    timestamp: uint,
    transfer-type: (string-ascii 16) ;; "primary", "resale", "gift"
  }
)

(define-map user-ticket-counts
  { user: principal, event-id: uint }
  { count: uint }
)

(define-map event-attendance
  { event-id: uint }
  {
    checked-in: uint,
    total-attendees: uint
  }
)

;; Transfer ID counters for each ticket
(define-map ticket-transfer-counters
  { ticket-id: uint }
  { counter: uint }
)

;; Platform revenue tracking
(define-map platform-revenue
  { event-id: uint }
  {
    primary-sales-revenue: uint,
    resale-fees: uint,
    organizer-fees: uint
  }
)

;; Public functions

;; Create a new event
(define-public (create-event 
  (name (string-ascii 128))
  (venue (string-ascii 128))
  (date uint)
  (capacity uint)
  (ticket-price uint)
  (resale-enabled bool)
  (max-resale-price uint)
  (organizer-fee-percentage uint)
)
  (let (
    (event-id (var-get next-event-id))
  )
    (asserts! (not (var-get contract-paused)) ERR-EVENT-PAUSED)
    (asserts! (> capacity u0) ERR-EVENT-CAPACITY-EXCEEDED)
    (asserts! (> ticket-price u0) ERR-INSUFFICIENT-PAYMENT)
    (asserts! (<= organizer-fee-percentage u20) ERR-PRICE-TOO-HIGH) ;; Max 20% organizer fee
    
    ;; Create the event
    (map-set events
      { event-id: event-id }
      {
        organizer: tx-sender,
        name: name,
        venue: venue,
        date: date,
        capacity: capacity,
        tickets-sold: u0,
        ticket-price: ticket-price,
        resale-enabled: resale-enabled,
        max-resale-price: max-resale-price,
        organizer-fee-percentage: organizer-fee-percentage,
        is-active: true,
        is-paused: false,
        created-at: block-height
      }
    )
    
    ;; Initialize attendance tracking
    (map-set event-attendance
      { event-id: event-id }
      {
        checked-in: u0,
        total-attendees: u0
      }
    )
    
    ;; Initialize revenue tracking
    (map-set platform-revenue
      { event-id: event-id }
      {
        primary-sales-revenue: u0,
        resale-fees: u0,
        organizer-fees: u0
      }
    )
    
    ;; Update counters
    (var-set next-event-id (+ event-id u1))
    (var-set total-events-created (+ (var-get total-events-created) u1))
    
    (ok event-id)
  )
)

;; Purchase a ticket for an event
(define-public (purchase-ticket (event-id uint) (quantity uint))
  (let (
    (event-data (unwrap! (map-get? events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
    (total-cost (* (get ticket-price event-data) quantity))
    (user-count (default-to { count: u0 } (map-get? user-ticket-counts { user: tx-sender, event-id: event-id })))
    (ticket-id (var-get next-ticket-id))
  )
    (asserts! (not (var-get contract-paused)) ERR-EVENT-PAUSED)
    (asserts! (get is-active event-data) ERR-EVENT-NOT-FOUND)
    (asserts! (not (get is-paused event-data)) ERR-EVENT-PAUSED)
    (asserts! (> quantity u0) ERR-INSUFFICIENT-PAYMENT)
    (asserts! (<= quantity u5) ERR-EVENT-CAPACITY-EXCEEDED) ;; Max 5 tickets per transaction
    (asserts! (<= (+ (get tickets-sold event-data) quantity) (get capacity event-data)) ERR-EVENT-CAPACITY-EXCEEDED)
    
    ;; Process payment
    (try! (stx-transfer? total-cost tx-sender (get organizer event-data)))
    
    ;; Create a single ticket (simplified for this implementation)
    (map-set tickets
      { ticket-id: ticket-id }
      {
        event-id: event-id,
        owner: tx-sender,
        original-buyer: tx-sender,
        purchase-price: (get ticket-price event-data),
        is-used: false,
        is-for-resale: false,
        resale-price: u0,
        created-at: block-height,
        used-at: u0
      }
    )
    
    ;; Initialize transfer counter
    (map-set ticket-transfer-counters
      { ticket-id: ticket-id }
      { counter: u0 }
    )
    
    ;; Update ticket ID counter
    (var-set next-ticket-id (+ ticket-id u1))
    
    ;; Update event data
    (map-set events
      { event-id: event-id }
      (merge event-data { tickets-sold: (+ (get tickets-sold event-data) u1) })
    )
    
    ;; Update user ticket count
    (map-set user-ticket-counts
      { user: tx-sender, event-id: event-id }
      { count: (+ (get count user-count) u1) }
    )
    
    ;; Update revenue tracking
    (let (
      (revenue-data (unwrap! (map-get? platform-revenue { event-id: event-id }) ERR-EVENT-NOT-FOUND))
    )
      (map-set platform-revenue
        { event-id: event-id }
        (merge revenue-data {
          primary-sales-revenue: (+ (get primary-sales-revenue revenue-data) total-cost)
        })
      )
    )
    
    ;; Update global counter
    (var-set total-tickets-sold (+ (var-get total-tickets-sold) u1))
    
    (ok ticket-id)
  )
)

;; Transfer ticket to another user
(define-public (transfer-ticket (ticket-id uint) (to principal))
  (let (
    (ticket-data (unwrap! (map-get? tickets { ticket-id: ticket-id }) ERR-TICKET-NOT-FOUND))
    (transfer-counter (default-to { counter: u0 } (map-get? ticket-transfer-counters { ticket-id: ticket-id })))
    (new-transfer-id (+ (get counter transfer-counter) u1))
  )
    (asserts! (is-eq tx-sender (get owner ticket-data)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-used ticket-data)) ERR-TICKET-USED)
    (asserts! (not (is-eq tx-sender to)) ERR-INVALID-TRANSFER)
    
    ;; Update ticket ownership
    (map-set tickets
      { ticket-id: ticket-id }
      (merge ticket-data {
        owner: to,
        is-for-resale: false,
        resale-price: u0
      })
    )
    
    ;; Record transfer
    (map-set ticket-transfers
      { ticket-id: ticket-id, transfer-id: new-transfer-id }
      {
        from: tx-sender,
        to: to,
        price: u0,
        timestamp: block-height,
        transfer-type: "gift"
      }
    )
    
    ;; Update transfer counter
    (map-set ticket-transfer-counters
      { ticket-id: ticket-id }
      { counter: new-transfer-id }
    )
    
    (ok ticket-id)
  )
)

;; List ticket for resale
(define-public (list-for-resale (ticket-id uint) (resale-price uint))
  (let (
    (ticket-data (unwrap! (map-get? tickets { ticket-id: ticket-id }) ERR-TICKET-NOT-FOUND))
    (event-data (unwrap! (map-get? events { event-id: (get event-id ticket-data) }) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner ticket-data)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-used ticket-data)) ERR-TICKET-USED)
    (asserts! (get resale-enabled event-data) ERR-RESALE-NOT-ALLOWED)
    (asserts! (<= resale-price (get max-resale-price event-data)) ERR-PRICE-TOO-HIGH)
    
    ;; Update ticket for resale
    (map-set tickets
      { ticket-id: ticket-id }
      (merge ticket-data {
        is-for-resale: true,
        resale-price: resale-price
      })
    )
    
    (ok ticket-id)
  )
)

;; Purchase ticket from resale market
(define-public (purchase-resale-ticket (ticket-id uint))
  (let (
    (ticket-data (unwrap! (map-get? tickets { ticket-id: ticket-id }) ERR-TICKET-NOT-FOUND))
    (event-data (unwrap! (map-get? events { event-id: (get event-id ticket-data) }) ERR-EVENT-NOT-FOUND))
    (resale-price (get resale-price ticket-data))
    (platform-fee (/ (* resale-price (var-get platform-fee-percentage)) u100))
    (organizer-fee (/ (* resale-price (get organizer-fee-percentage event-data)) u100))
    (seller-amount (- resale-price (+ platform-fee organizer-fee)))
    (transfer-counter (default-to { counter: u0 } (map-get? ticket-transfer-counters { ticket-id: ticket-id })))
    (new-transfer-id (+ (get counter transfer-counter) u1))
  )
    (asserts! (get is-for-resale ticket-data) ERR-RESALE-NOT-ALLOWED)
    (asserts! (not (get is-used ticket-data)) ERR-TICKET-USED)
    (asserts! (not (is-eq tx-sender (get owner ticket-data))) ERR-INVALID-TRANSFER)
    
    ;; Process payments
    (try! (stx-transfer? seller-amount tx-sender (get owner ticket-data)))
    (try! (stx-transfer? organizer-fee tx-sender (get organizer event-data)))
    (try! (stx-transfer? platform-fee tx-sender CONTRACT-OWNER))
    
    ;; Update ticket ownership
    (map-set tickets
      { ticket-id: ticket-id }
      (merge ticket-data {
        owner: tx-sender,
        is-for-resale: false,
        resale-price: u0
      })
    )
    
    ;; Record transfer
    (map-set ticket-transfers
      { ticket-id: ticket-id, transfer-id: new-transfer-id }
      {
        from: (get owner ticket-data),
        to: tx-sender,
        price: resale-price,
        timestamp: block-height,
        transfer-type: "resale"
      }
    )
    
    ;; Update transfer counter
    (map-set ticket-transfer-counters
      { ticket-id: ticket-id }
      { counter: new-transfer-id }
    )
    
    ;; Update revenue tracking
    (let (
      (revenue-data (unwrap! (map-get? platform-revenue { event-id: (get event-id ticket-data) }) ERR-EVENT-NOT-FOUND))
    )
      (map-set platform-revenue
        { event-id: (get event-id ticket-data) }
        (merge revenue-data {
          resale-fees: (+ (get resale-fees revenue-data) platform-fee),
          organizer-fees: (+ (get organizer-fees revenue-data) organizer-fee)
        })
      )
    )
    
    (ok ticket-id)
  )
)

;; Check in attendee (verify attendance)
(define-public (check-in-attendee (ticket-id uint))
  (let (
    (ticket-data (unwrap! (map-get? tickets { ticket-id: ticket-id }) ERR-TICKET-NOT-FOUND))
    (event-data (unwrap! (map-get? events { event-id: (get event-id ticket-data) }) ERR-EVENT-NOT-FOUND))
    (attendance-data (unwrap! (map-get? event-attendance { event-id: (get event-id ticket-data) }) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-used ticket-data)) ERR-TICKET-USED)
    
    ;; Mark ticket as used
    (map-set tickets
      { ticket-id: ticket-id }
      (merge ticket-data {
        is-used: true,
        used-at: block-height
      })
    )
    
    ;; Update attendance
    (map-set event-attendance
      { event-id: (get event-id ticket-data) }
      (merge attendance-data {
        checked-in: (+ (get checked-in attendance-data) u1)
      })
    )
    
    (ok ticket-id)
  )
)

;; Administrative functions

;; Pause/unpause contract
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Pause specific event
(define-public (pause-event (event-id uint))
  (let (
    (event-data (unwrap! (map-get? events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    (map-set events
      { event-id: event-id }
      (merge event-data { is-paused: true })
    )
    (ok event-id)
  )
)

;; Set platform fee
(define-public (set-platform-fee (fee-percentage uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= fee-percentage u10) ERR-PRICE-TOO-HIGH) ;; Max 10% platform fee
    (var-set platform-fee-percentage fee-percentage)
    (ok fee-percentage)
  )
)

;; Private functions

;; Helper function for calculating fees
(define-private (calculate-fee (amount uint) (fee-percentage uint))
  (/ (* amount fee-percentage) u100)
)

;; Read-only functions

;; Get event information
(define-read-only (get-event-info (event-id uint))
  (map-get? events { event-id: event-id })
)

;; Get ticket information
(define-read-only (get-ticket-info (ticket-id uint))
  (map-get? tickets { ticket-id: ticket-id })
)

;; Get user ticket count for event
(define-read-only (get-user-ticket-count (user principal) (event-id uint))
  (default-to { count: u0 } (map-get? user-ticket-counts { user: user, event-id: event-id }))
)

;; Get event attendance
(define-read-only (get-event-attendance (event-id uint))
  (map-get? event-attendance { event-id: event-id })
)

;; Get platform revenue for event
(define-read-only (get-platform-revenue (event-id uint))
  (map-get? platform-revenue { event-id: event-id })
)

;; Get transfer information
(define-read-only (get-transfer-info (ticket-id uint) (transfer-id uint))
  (map-get? ticket-transfers { ticket-id: ticket-id, transfer-id: transfer-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-events: (var-get total-events-created),
    total-tickets: (var-get total-tickets-sold),
    platform-fee: (var-get platform-fee-percentage),
    is-paused: (var-get contract-paused)
  }
)

;; Verify ticket authenticity
(define-read-only (verify-ticket-authenticity (ticket-id uint))
  (match (map-get? tickets { ticket-id: ticket-id })
    ticket-data (ok {
      is-valid: true,
      owner: (get owner ticket-data),
      event-id: (get event-id ticket-data),
      is-used: (get is-used ticket-data)
    })
    (ok { is-valid: false, owner: 'SP000000000000000000002Q6VF78, event-id: u0, is-used: false })
  )
)

;; Get platform fee percentage
(define-read-only (get-platform-fee)
  (var-get platform-fee-percentage)
)

;; Check if contract is paused
(define-read-only (is-contract-paused)
  (var-get contract-paused)
)


;; title: ticket-manager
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

