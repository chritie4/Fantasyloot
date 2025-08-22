;; Box Management Contract - Stacks Fantasy Loot
;; Handles loot box type creation, pricing, availability, and administrative controls

;; =============================================================================
;; CONSTANTS
;; =============================================================================

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-INVALID-PARAMS (err u102))
(define-constant ERR-BOX-PAUSED (err u103))
(define-constant ERR-BOX-UNAVAILABLE (err u104))
(define-constant ERR-INSUFFICIENT-SUPPLY (err u105))
(define-constant ERR-INVALID-PRICE (err u106))
(define-constant ERR-INVALID-SUPPLY (err u107))
(define-constant ERR-INVALID-TIME-WINDOW (err u108))

;; Box type constants
(define-constant BOX-TYPE-COMMON u1)
(define-constant BOX-TYPE-WARRIOR u2)
(define-constant BOX-TYPE-MAGE u3)
(define-constant BOX-TYPE-ARCHER u4)
(define-constant BOX-TYPE-LEGENDARY u5)

;; Maximum values for validation
(define-constant MAX-SUPPLY u1000000)
(define-constant MAX-PRICE u100000000) ;; 100 STX in microSTX
(define-constant MIN-PRICE u1000000)   ;; 1 STX in microSTX

;; =============================================================================
;; DATA STRUCTURES
;; =============================================================================

;; Loot box type definition
(define-map loot-box-types
  { box-type: uint }
  {
    name: (string-ascii 50),
    description: (string-ascii 200),
    price: uint,
    max-supply: uint,
    current-supply: uint,
    available-from: uint,
    available-until: uint,
    is-active: bool,
    is-paused: bool,
    created-at: uint,
    updated-at: uint,
    rarity-weights: (list 5 uint), ;; [common, uncommon, rare, epic, legendary]
    bonus-multiplier: uint
  }
)

;; Track total box types created
(define-data-var next-box-type-id uint u6) ;; Start from 6 since 1-5 are predefined

;; Admin addresses
(define-map admins principal bool)

;; Global pause state
(define-data-var global-pause bool false)

;; Box purchase statistics
(define-map box-stats
  { box-type: uint }
  {
    total-purchased: uint,
    total-opened: uint,
    revenue-generated: uint,
    last-purchase-time: uint
  }
)

;; =============================================================================
;; AUTHORIZATION FUNCTIONS
;; =============================================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-admin)
  (or (is-owner) (default-to false (map-get? admins tx-sender)))
)

(define-public (add-admin (admin principal))
  (begin
    (asserts! (is-owner) ERR-OWNER-ONLY)
    (ok (map-set admins admin true))
  )
)

(define-public (remove-admin (admin principal))
  (begin
    (asserts! (is-owner) ERR-OWNER-ONLY)
    (ok (map-delete admins admin))
  )
)

;; =============================================================================
;; BOX TYPE MANAGEMENT FUNCTIONS
;; =============================================================================

;; Create a new loot box type with custom parameters
(define-public (create-loot-box-type 
  (name (string-ascii 50))
  (description (string-ascii 200))
  (price uint)
  (max-supply uint)
  (available-from uint)
  (available-until uint)
  (rarity-weights (list 5 uint))
  (bonus-multiplier uint)
)
  (let
    (
      (box-type-id (var-get next-box-type-id))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate admin permissions
    (asserts! (is-admin) ERR-OWNER-ONLY)
    
    ;; Validate parameters
    (asserts! (and (>= price MIN-PRICE) (<= price MAX-PRICE)) ERR-INVALID-PRICE)
    (asserts! (and (> max-supply u0) (<= max-supply MAX-SUPPLY)) ERR-INVALID-SUPPLY)
    (asserts! (< available-from available-until) ERR-INVALID-TIME-WINDOW)
    (asserts! (is-eq (len rarity-weights) u5) ERR-INVALID-PARAMS)
    (asserts! (> bonus-multiplier u0) ERR-INVALID-PARAMS)
    
    ;; Create the loot box type
    (map-set loot-box-types
      { box-type: box-type-id }
      {
        name: name,
        description: description,
        price: price,
        max-supply: max-supply,
        current-supply: u0,
        available-from: available-from,
        available-until: available-until,
        is-active: true,
        is-paused: false,
        created-at: current-time,
        updated-at: current-time,
        rarity-weights: rarity-weights,
        bonus-multiplier: bonus-multiplier
      }
    )
    
    ;; Initialize stats
    (map-set box-stats
      { box-type: box-type-id }
      {
        total-purchased: u0,
        total-opened: u0,
        revenue-generated: u0,
        last-purchase-time: u0
      }
    )
    
    ;; Increment next box type ID
    (var-set next-box-type-id (+ box-type-id u1))
    
    (ok box-type-id)
  )
)

;; Update pricing for different box types
(define-public (set-box-price (box-type uint) (new-price uint))
  (let
    (
      (box-data (unwrap! (map-get? loot-box-types { box-type: box-type }) ERR-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate admin permissions
    (asserts! (is-admin) ERR-OWNER-ONLY)
    
    ;; Validate price
    (asserts! (and (>= new-price MIN-PRICE) (<= new-price MAX-PRICE)) ERR-INVALID-PRICE)
    
    ;; Update the box type with new price
    (ok (map-set loot-box-types
      { box-type: box-type }
      (merge box-data { 
        price: new-price,
        updated-at: current-time
      })
    ))
  )
)

;; Control box supply and availability windows
(define-public (set-box-availability 
  (box-type uint) 
  (max-supply uint) 
  (available-from uint) 
  (available-until uint)
  (is-active bool)
)
  (let
    (
      (box-data (unwrap! (map-get? loot-box-types { box-type: box-type }) ERR-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate admin permissions
    (asserts! (is-admin) ERR-OWNER-ONLY)
    
    ;; Validate parameters
    (asserts! (and (> max-supply u0) (<= max-supply MAX-SUPPLY)) ERR-INVALID-SUPPLY)
    (asserts! (< available-from available-until) ERR-INVALID-TIME-WINDOW)
    (asserts! (>= max-supply (get current-supply box-data)) ERR-INVALID-SUPPLY)
    
    ;; Update the box type availability
    (ok (map-set loot-box-types
      { box-type: box-type }
      (merge box-data { 
        max-supply: max-supply,
        available-from: available-from,
        available-until: available-until,
        is-active: is-active,
        updated-at: current-time
      })
    ))
  )
)

;; Emergency pause functionality for specific boxes
(define-public (pause-box-sales (box-type uint) (pause bool))
  (let
    (
      (box-data (unwrap! (map-get? loot-box-types { box-type: box-type }) ERR-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate admin permissions
    (asserts! (is-admin) ERR-OWNER-ONLY)
    
    ;; Update pause status
    (ok (map-set loot-box-types
      { box-type: box-type }
      (merge box-data { 
        is-paused: pause,
        updated-at: current-time
      })
    ))
  )
)

;; Global pause for all box sales
(define-public (set-global-pause (pause bool))
  (begin
    (asserts! (is-admin) ERR-OWNER-ONLY)
    (ok (var-set global-pause pause))
  )
)

;; =============================================================================
;; QUERY FUNCTIONS
;; =============================================================================

;; Retrieve box metadata and current stats
(define-read-only (get-box-info (box-type uint))
  (let
    (
      (box-data (map-get? loot-box-types { box-type: box-type }))
      (stats-data (map-get? box-stats { box-type: box-type }))
    )
    (match box-data
      box-info (ok {
        box-info: box-info,
        stats: (default-to {
          total-purchased: u0,
          total-opened: u0,
          revenue-generated: u0,
          last-purchase-time: u0
        } stats-data)
      })
      ERR-NOT-FOUND
    )
  )
)

;; Get all active box types
(define-read-only (get-active-box-types)
  (ok (list 
    (get-box-info BOX-TYPE-COMMON)
    (get-box-info BOX-TYPE-WARRIOR)
    (get-box-info BOX-TYPE-MAGE)
    (get-box-info BOX-TYPE-ARCHER)
    (get-box-info BOX-TYPE-LEGENDARY)
  ))
)

;; Check if a box type is available for purchase
(define-read-only (is-box-available (box-type uint))
  (let
    (
      (box-data (unwrap! (map-get? loot-box-types { box-type: box-type }) ERR-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (global-paused (var-get global-pause))
    )
    (ok (and
      (get is-active box-data)
      (not (get is-paused box-data))
      (not global-paused)
      (>= current-time (get available-from box-data))
      (<= current-time (get available-until box-data))
      (< (get current-supply box-data) (get max-supply box-data))
    ))
  )
)

;; Get box price
(define-read-only (get-box-price (box-type uint))
  (match (map-get? loot-box-types { box-type: box-type })
    box-data (ok (get price box-data))
    ERR-NOT-FOUND
  )
)

;; Get remaining supply
(define-read-only (get-remaining-supply (box-type uint))
  (match (map-get? loot-box-types { box-type: box-type })
    box-data (ok (- (get max-supply box-data) (get current-supply box-data)))
    ERR-NOT-FOUND
  )
)

;; =============================================================================
;; INTERNAL FUNCTIONS (for other contracts to call)
;; =============================================================================

;; Increment supply when box is purchased (called by purchase contract)
(define-public (increment-box-supply (box-type uint) (amount uint))
  (let
    (
      (box-data (unwrap! (map-get? loot-box-types { box-type: box-type }) ERR-NOT-FOUND))
      (stats-data (default-to {
        total-purchased: u0,
        total-opened: u0,
        revenue-generated: u0,
        last-purchase-time: u0
      } (map-get? box-stats { box-type: box-type })))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (new-supply (+ (get current-supply box-data) amount))
      (revenue (+ (get revenue-generated stats-data) (* amount (get price box-data))))
    )
    ;; Validate supply doesn't exceed maximum
    (asserts! (<= new-supply (get max-supply box-data)) ERR-INSUFFICIENT-SUPPLY)
    
    ;; Update supply
    (map-set loot-box-types
      { box-type: box-type }
      (merge box-data { current-supply: new-supply })
    )
    
    ;; Update stats
    (map-set box-stats
      { box-type: box-type }
      (merge stats-data {
        total-purchased: (+ (get total-purchased stats-data) amount),
        revenue-generated: revenue,
        last-purchase-time: current-time
      })
    )
    
    (ok true)
  )
)

;; Update opened count (called by opening contract)
(define-public (increment-opened-count (box-type uint) (amount uint))
  (let
    (
      (stats-data (default-to {
        total-purchased: u0,
        total-opened: u0,
        revenue-generated: u0,
        last-purchase-time: u0
      } (map-get? box-stats { box-type: box-type })))
    )
    (ok (map-set box-stats
      { box-type: box-type }
      (merge stats-data {
        total-opened: (+ (get total-opened stats-data) amount)
      })
    ))
  )
)

;; =============================================================================
;; INITIALIZATION
;; =============================================================================

;; Initialize default box types
(define-private (init-default-boxes)
  (begin
    ;; Common Box
    (map-set loot-box-types
      { box-type: BOX-TYPE-COMMON }
      {
        name: "Common Loot Box",
        description: "Basic loot box with common items and small chance for rare drops",
        price: u5000000, ;; 5 STX
        max-supply: u100000,
        current-supply: u0,
        available-from: u0,
        available-until: u999999999999,
        is-active: true,
        is-paused: false,
        created-at: u0,
        updated-at: u0,
        rarity-weights: (list u6000 u2500 u1000 u400 u100),
        bonus-multiplier: u100
      }
    )
    
    ;; Warrior Box
    (map-set loot-box-types
      { box-type: BOX-TYPE-WARRIOR }
      {
        name: "Warrior Loot Box",
        description: "Warrior-themed box with weapons and armor",
        price: u10000000, ;; 10 STX
        max-supply: u50000,
        current-supply: u0,
        available-from: u0,
        available-until: u999999999999,
        is-active: true,
        is-paused: false,
        created-at: u0,
        updated-at: u0,
        rarity-weights: (list u5000 u3000 u1500 u500 u100),
        bonus-multiplier: u110
      }
    )
    
    ;; Mage Box
    (map-set loot-box-types
      { box-type: BOX-TYPE-MAGE }
      {
        name: "Mage Loot Box",
        description: "Magical items and spell components",
        price: u10000000, ;; 10 STX
        max-supply: u50000,
        current-supply: u0,
        available-from: u0,
        available-until: u999999999999,
        is-active: true,
        is-paused: false,
        created-at: u0,
        updated-at: u0,
        rarity-weights: (list u5000 u3000 u1500 u500 u100),
        bonus-multiplier: u110
      }
    )
    
    ;; Archer Box
    (map-set loot-box-types
      { box-type: BOX-TYPE-ARCHER }
      {
        name: "Archer Loot Box",
        description: "Ranged weapons and agility gear",
        price: u10000000, ;; 10 STX
        max-supply: u50000,
        current-supply: u0,
        available-from: u0,
        available-until: u999999999999,
        is-active: true,
        is-paused: false,
        created-at: u0,
        updated-at: u0,
        rarity-weights: (list u5000 u3000 u1500 u500 u100),
        bonus-multiplier: u110
      }
    )
    
    ;; Legendary Box
    (map-set loot-box-types
      { box-type: BOX-TYPE-LEGENDARY }
      {
        name: "Legendary Loot Box",
        description: "Premium box with guaranteed rare items",
        price: u50000000, ;; 50 STX
        max-supply: u10000,
        current-supply: u0,
        available-from: u0,
        available-until: u999999999999,
        is-active: true,
        is-paused: false,
        created-at: u0,
        updated-at: u0,
        rarity-weights: (list u2000 u3000 u3000 u1500 u500),
        bonus-multiplier: u150
      }
    )
    
    ;; Initialize stats for all default boxes
    (map-set box-stats { box-type: BOX-TYPE-COMMON } {
      total-purchased: u0, total-opened: u0, revenue-generated: u0, last-purchase-time: u0
    })
    (map-set box-stats { box-type: BOX-TYPE-WARRIOR } {
      total-purchased: u0, total-opened: u0, revenue-generated: u0, last-purchase-time: u0
    })
    (map-set box-stats { box-type: BOX-TYPE-MAGE } {
      total-purchased: u0, total-opened: u0, revenue-generated: u0, last-purchase-time: u0
    })
    (map-set box-stats { box-type: BOX-TYPE-ARCHER } {
      total-purchased: u0, total-opened: u0, revenue-generated: u0, last-purchase-time: u0
    })
    (map-set box-stats { box-type: BOX-TYPE-LEGENDARY } {
      total-purchased: u0, total-opened: u0, revenue-generated: u0, last-purchase-time: u0
    })
  )
)

;; Initialize the contract
(init-default-boxes)
