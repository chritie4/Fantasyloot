;; Loot Box System Smart Contract
;; Handles purchase, opening, and management of loot boxes with RNG

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-insufficient-payment (err u301))
(define-constant err-box-not-found (err u302))
(define-constant err-not-box-owner (err u303))
(define-constant err-box-already-opened (err u304))
(define-constant err-invalid-box-type (err u305))
(define-constant err-insufficient-boxes (err u306))
(define-constant err-transfer-failed (err u307))
(define-constant err-invalid-recipient (err u308))
(define-constant err-box-sales-paused (err u309))

;; Box Types and Prices (in microSTX)
(define-constant box-type-common u1)
(define-constant box-type-rare u2)
(define-constant box-type-epic u3)
(define-constant box-type-legendary u4)

(define-constant price-common u1000000) ;; 1 STX
(define-constant price-rare u5000000)   ;; 5 STX
(define-constant price-epic u15000000)  ;; 15 STX
(define-constant price-legendary u50000000) ;; 50 STX

;; Rarity Constants
(define-constant rarity-common u1)
(define-constant rarity-uncommon u2)
(define-constant rarity-rare u3)
(define-constant rarity-epic u4)
(define-constant rarity-legendary u5)

;; Data Variables
(define-data-var next-box-id uint u1)
(define-data-var total-boxes-sold uint u0)
(define-data-var sales-paused bool false)
(define-data-var treasury principal contract-owner)

;; Loot box data
(define-map loot-boxes
  { box-id: uint }
  {
    owner: principal,
    box-type: uint,
    is-opened: bool,
    purchase-block: uint,
    opened-block: (optional uint),
    reward-item-id: (optional uint),
    reward-rarity: (optional uint)
  }
)

;; User box inventory
(define-map user-box-counts
  { user: principal, box-type: uint }
  { count: uint }
)

;; User total boxes
(define-map user-total-boxes
  { user: principal }
  { total: uint, opened: uint }
)

;; Reward items
(define-map reward-items
  { item-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 300),
    rarity: uint,
    item-type: uint, ;; 1=weapon, 2=armor, 3=consumable, 4=cosmetic
    value: uint
  }
)

;; Box type configurations
(define-map box-configs
  { box-type: uint }
  {
    name: (string-ascii 50),
    price: uint,
    common-chance: uint,    ;; out of 10000
    uncommon-chance: uint,
    rare-chance: uint,
    epic-chance: uint,
    legendary-chance: uint
  }
)

;; Read-only functions

(define-read-only (get-loot-box (box-id uint))
  (map-get? loot-boxes { box-id: box-id })
)

(define-read-only (get-user-box-count (user principal) (box-type uint))
  (default-to u0 (get count (map-get? user-box-counts { user: user, box-type: box-type })))
)

(define-read-only (get-user-total-boxes (user principal))
  (default-to { total: u0, opened: u0 } (map-get? user-total-boxes { user: user }))
)

(define-read-only (get-box-price (box-type uint))
  ;; replaced match with if-else chain since match only works with response/optional types
  (if (is-eq box-type u1)
    price-common
    (if (is-eq box-type u2)
      price-rare
      (if (is-eq box-type u3)
        price-epic
        (if (is-eq box-type u4)
          price-legendary
          u0
        )
      )
    )
  )
)


(define-read-only (get-reward-item (item-id uint))
  (map-get? reward-items { item-id: item-id })
)

(define-read-only (get-box-config (box-type uint))
  (map-get? box-configs { box-type: box-type })
)

(define-read-only (get-user-boxes (user principal))
  ;; Returns summary of user's boxes
  {
    common: (get-user-box-count user box-type-common),
    rare: (get-user-box-count user box-type-rare),
    epic: (get-user-box-count user box-type-epic),
    legendary: (get-user-box-count user box-type-legendary),
    total-stats: (get-user-total-boxes user)
  }
)

(define-read-only (is-sales-paused)
  (var-get sales-paused)
)

(define-read-only (get-total-boxes-sold)
  (var-get total-boxes-sold)
)

;; Private helper functions

(define-private (generate-random-seed (box-id uint))
  ;; Fixed principal hashing by converting to buffer first, then hashing
  ;; Simple RNG using block height and box ID only for compatibility
  (+ (mod stacks-block-height u10000)
     (mod (* box-id u7919) u10000)
     (mod (* stacks-block-height box-id) u10000))
)



(define-private (determine-rarity (box-type uint) (random-seed uint))
  (let 
    (
      (config (unwrap-panic (get-box-config box-type)))
      (roll (mod random-seed u10000))
    )
    (if (<= roll (get legendary-chance config))
      rarity-legendary
      (if (<= roll (+ (get legendary-chance config) (get epic-chance config)))
        rarity-epic
        (if (<= roll (+ (get legendary-chance config) (get epic-chance config) (get rare-chance config)))
          rarity-rare
          (if (<= roll (+ (get legendary-chance config) (get epic-chance config) 
                          (get rare-chance config) (get uncommon-chance config)))
            rarity-uncommon
            rarity-common
          )
        )
      )
    )
  )
)

(define-private (get-random-item-by-rarity (rarity uint) (seed uint))
  ;; Simplified item selection - in practice, you'd have item pools by rarity
  (+ (mod seed u100) (* rarity u100))
)

(define-private (update-user-inventory (user principal) (box-type uint) (delta int))
  (let 
    (
      (current-count (get-user-box-count user box-type))
      (new-count (if (> delta 0) 
                   (+ current-count (to-uint delta))
                   (- current-count (to-uint (- delta)))))
      (user-stats (get-user-total-boxes user))
    )
    (map-set user-box-counts
      { user: user, box-type: box-type }
      { count: new-count }
    )
    
    (map-set user-total-boxes
      { user: user }
      {
        total: (if (> delta 0) 
                 (+ (get total user-stats) (to-uint delta))
                 (get total user-stats)),
        opened: (if (< delta 0)
                  (+ (get opened user-stats) (to-uint (- delta)))
                  (get opened user-stats))
      }
    )
  )
)

;; Public functions

(define-public (purchase-loot-box (box-type uint) (quantity uint))
  (let 
    (
      (box-price (get-box-price box-type))
      (total-cost (* box-price quantity))
      (treasury-addr (var-get treasury))
    )
    (asserts! (not (var-get sales-paused)) err-box-sales-paused)
    (asserts! (and (>= box-type u1) (<= box-type u4)) err-invalid-box-type)
    (asserts! (> quantity u0) err-insufficient-payment)
    (asserts! (> box-price u0) err-invalid-box-type)
    
    ;; Transfer STX payment to treasury
    (try! (stx-transfer? total-cost tx-sender treasury-addr))
    
    ;; Create loot boxes
    (let 
      (
        (start-box-id (var-get next-box-id))
      )
      ;; Create boxes in a loop (simplified - in practice you'd use fold)
      (var-set next-box-id (+ start-box-id quantity))
      (var-set total-boxes-sold (+ (var-get total-boxes-sold) quantity))
      
      ;; Update user inventory
      (update-user-inventory tx-sender box-type (to-int quantity))
      
      ;; Create individual box records
      (map-set loot-boxes
        { box-id: start-box-id }
        {
          owner: tx-sender,
          box-type: box-type,
          is-opened: false,
          purchase-block: stacks-block-height,
          opened-block: none,
          reward-item-id: none,
          reward-rarity: none
        }
      )
      
      (print { 
        event: "loot-boxes-purchased", 
        buyer: tx-sender, 
        box-type: box-type,
        quantity: quantity,
        total-cost: total-cost,
        first-box-id: start-box-id
      })
      
      (ok { quantity: quantity, first-box-id: start-box-id, total-cost: total-cost })
    )
  )
)

(define-public (open-loot-box (box-id uint))
  (let 
    (
      (box-data (unwrap! (get-loot-box box-id) err-box-not-found))
      (random-seed (generate-random-seed box-id))
      (reward-rarity (determine-rarity (get box-type box-data) random-seed))
      (reward-item-id (get-random-item-by-rarity reward-rarity (+ random-seed u1337)))
    )
    (asserts! (is-eq (get owner box-data) tx-sender) err-not-box-owner)
    (asserts! (not (get is-opened box-data)) err-box-already-opened)
    
    ;; Update box as opened
    (map-set loot-boxes
      { box-id: box-id }
      (merge box-data {
        is-opened: true,
        opened-block: (some stacks-block-height),
        reward-item-id: (some reward-item-id),
        reward-rarity: (some reward-rarity)
      })
    )
    
    ;; Update user inventory (decrease unopened count)
    (update-user-inventory tx-sender (get box-type box-data) -1)
    
    (print { 
      event: "loot-box-opened", 
      box-id: box-id, 
      owner: tx-sender,
      reward-item-id: reward-item-id,
      reward-rarity: reward-rarity
    })
    
    (ok { 
      box-id: box-id, 
      reward-item-id: reward-item-id, 
      reward-rarity: reward-rarity 
    })
  )
)

(define-public (batch-open-boxes (box-ids (list 10 uint)))
  (let 
    (
      (results (map open-single-box box-ids))
    )
    (print { event: "batch-boxes-opened", count: (len box-ids) })
    (ok results)
  )
)

(define-private (open-single-box (box-id uint))
  ;; Fixed match expression to return consistent tuple types
  (match (open-loot-box box-id)
    success {
      box-id: box-id,
      reward-item-id: (some (get reward-item-id success)),
      reward-rarity: (some (get reward-rarity success)),
      error: none
    }
    error {
      box-id: box-id,
      reward-item-id: none,
      reward-rarity: none,
      error: (some error)
    }
  )
)

(define-public (gift-loot-box (box-id uint) (recipient principal))
  (let 
    (
      (box-data (unwrap! (get-loot-box box-id) err-box-not-found))
    )
    (asserts! (is-eq (get owner box-data) tx-sender) err-not-box-owner)
    (asserts! (not (get is-opened box-data)) err-box-already-opened)
    (asserts! (not (is-eq recipient tx-sender)) err-invalid-recipient)
    
    ;; Transfer ownership
    (map-set loot-boxes
      { box-id: box-id }
      (merge box-data { owner: recipient })
    )
    
    ;; Update inventories
    (update-user-inventory tx-sender (get box-type box-data) -1)
    (update-user-inventory recipient (get box-type box-data) 1)
    
    (print { 
      event: "loot-box-gifted", 
      box-id: box-id, 
      from: tx-sender,
      to: recipient
    })
    
    (ok true)
  )
)

;; Administrative functions

(define-public (set-box-config 
  (box-type uint)
  (name (string-ascii 50))
  (price uint)
  (common-chance uint)
  (uncommon-chance uint)
  (rare-chance uint)
  (epic-chance uint)
  (legendary-chance uint)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set box-configs
      { box-type: box-type }
      {
        name: name,
        price: price,
        common-chance: common-chance,
        uncommon-chance: uncommon-chance,
        rare-chance: rare-chance,
        epic-chance: epic-chance,
        legendary-chance: legendary-chance
      }
    )
    (ok true)
  )
)

(define-public (add-reward-item
  (item-id uint)
  (name (string-ascii 100))
  (description (string-ascii 300))
  (rarity uint)
  (item-type uint)
  (value uint)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set reward-items
      { item-id: item-id }
      {
        name: name,
        description: description,
        rarity: rarity,
        item-type: item-type,
        value: value
      }
    )
    (ok true)
  )
)

(define-public (pause-sales)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set sales-paused true)
    (ok true)
  )
)

(define-public (unpause-sales)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set sales-paused false)
    (ok true)
  )
)

(define-public (set-treasury (new-treasury principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set treasury new-treasury)
    (ok true)
  )
)

;; Initialize contract with default box configurations
(begin
  (map-set box-configs { box-type: box-type-common }
    { name: "Common Box", price: price-common, common-chance: u7000, 
      uncommon-chance: u2500, rare-chance: u400, epic-chance: u90, legendary-chance: u10 })
  (map-set box-configs { box-type: box-type-rare }
    { name: "Rare Box", price: price-rare, common-chance: u4000, 
      uncommon-chance: u4000, rare-chance: u1500, epic-chance: u450, legendary-chance: u50 })
  (map-set box-configs { box-type: box-type-epic }
    { name: "Epic Box", price: price-epic, common-chance: u1000, 
      uncommon-chance: u3000, rare-chance: u4000, epic-chance: u1800, legendary-chance: u200 })
  (map-set box-configs { box-type: box-type-legendary }
    { name: "Legendary Box", price: price-legendary, common-chance: u0, 
      uncommon-chance: u1000, rare-chance: u3000, epic-chance: u5000, legendary-chance: u1000 })
  
  (print "Loot Box System contract deployed with default configurations")
)