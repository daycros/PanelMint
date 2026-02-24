;; PanelMint
;; Mints batch-level tokens for solar panels.
;; On-chain manufacturing-efficiency attestations and origin verification
;; for clean-energy supply chains.

;; ============================================================
;; Constants
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER             (err u100))
(define-constant ERR-NOT-AUTHORIZED        (err u101))
(define-constant ERR-BATCH-NOT-FOUND       (err u102))
(define-constant ERR-TOKEN-NOT-FOUND       (err u103))
(define-constant ERR-ALREADY-ATTESTED      (err u104))
(define-constant ERR-INVALID-EFFICIENCY    (err u105))
(define-constant ERR-INVALID-QUANTITY      (err u106))
(define-constant ERR-BATCH-CLOSED          (err u107))
(define-constant ERR-NOT-TOKEN-OWNER       (err u108))
(define-constant ERR-ALREADY-REGISTERED    (err u109))
(define-constant ERR-ORIGIN-NOT-FOUND      (err u110))
(define-constant ERR-TRANSFER-FAILED       (err u111))
(define-constant ERR-INVALID-STRING        (err u112))
(define-constant ERR-PANEL-RETIRED         (err u113))

;; Efficiency is stored as basis points (0-10000 = 0.00%-100.00%)
(define-constant MAX-EFFICIENCY u10000)
(define-constant MIN-EFFICIENCY u1)

;; Maximum panels per batch mint
(define-constant MAX-BATCH-SIZE u500)

;; ============================================================
;; Data Variables
;; ============================================================

(define-data-var last-batch-id  uint u0)
(define-data-var last-token-id  uint u0)
(define-data-var total-panels   uint u0)
(define-data-var total-retired  uint u0)

;; ============================================================
;; Data Maps
;; ============================================================

;; Authorized manufacturers / attestors
(define-map authorized-manufacturers principal bool)

;; Origin registry: country/region codes mapped to their metadata
;; origin-id => { name, iso-code, active }
(define-map origin-registry
  uint
  { name: (string-ascii 64), iso-code: (string-ascii 8), active: bool })

(define-data-var last-origin-id uint u0)

;; Map principal => origin-id for quick lookup
(define-map manufacturer-origin principal uint)

;; Batch records
(define-map batches
  uint
  {
    manufacturer:      principal,
    origin-id:         uint,
    model-ref:         (string-ascii 64),
    panel-count:       uint,
    efficiency-bp:     uint,
    watt-peak:         uint,
    minted-at-block:   uint,
    attested:          bool,
    attestor:          (optional principal),
    attested-at-block: (optional uint),
    open:              bool
  })

;; Individual panel tokens
(define-map panel-tokens
  uint
  {
    batch-id:        uint,
    serial-index:    uint,
    owner:           principal,
    retired:         bool,
    retired-at:      (optional uint),
    transferred-at:  (optional uint)
  })

;; batch-id => number of tokens minted so far in that batch
(define-map batch-token-count uint uint)

;; (batch-id, index) => token-id  for enumeration
(define-map batch-token-index { batch-id: uint, index: uint } uint)

;; owner => count of tokens owned
(define-map owner-token-count principal uint)

;; (owner, index) => token-id  for enumeration
(define-map owner-token-index { owner: principal, index: uint } uint)

;; token-id => slot index within the owner's enumeration list (reverse map)
(define-map token-slot-in-owner uint uint)

;; ============================================================
;; Private Helpers
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER))

(define-private (is-manufacturer (who principal))
  (default-to false (map-get? authorized-manufacturers who)))

(define-private (next-batch-id)
  (let ((nid (+ (var-get last-batch-id) u1)))
    (var-set last-batch-id nid)
    nid))

(define-private (next-token-id)
  (let ((nid (+ (var-get last-token-id) u1)))
    (var-set last-token-id nid)
    nid))

(define-private (next-origin-id)
  (let ((nid (+ (var-get last-origin-id) u1)))
    (var-set last-origin-id nid)
    nid))

;; Add token to owner index (also records the reverse slot mapping)
(define-private (add-token-to-owner (owner principal) (tid uint))
  (let ((cnt (default-to u0 (map-get? owner-token-count owner))))
    (map-set owner-token-index { owner: owner, index: cnt } tid)
    (map-set token-slot-in-owner tid cnt)
    (map-set owner-token-count owner (+ cnt u1))))

;; Remove token from owner index by swapping with the last element.
;; Uses the O(1) reverse map (token-slot-in-owner) - no recursion needed.
(define-private (remove-token-from-owner (owner principal) (tid uint))
  (let (
    (cnt (default-to u0 (map-get? owner-token-count owner)))
    (idx (default-to u0 (map-get? token-slot-in-owner tid)))
  )
    (if (is-eq cnt u0)
      true
      (let ((last-idx (- cnt u1)))
        (map-delete token-slot-in-owner tid)
        (if (is-eq idx last-idx)
          (map-set owner-token-count owner last-idx)
          (let ((last-tid (default-to u0
                  (map-get? owner-token-index
                    { owner: owner, index: last-idx }))))
            (map-set owner-token-index { owner: owner, index: idx } last-tid)
            (map-set token-slot-in-owner last-tid idx)
            (map-set owner-token-count owner last-idx)))))))

;; Mint a single panel token within a batch and return its token-id
(define-private (mint-single-panel
    (batch-id uint) (serial-index uint) (owner principal))
  (let (
    (tid       (next-token-id))
    (batch-cnt (default-to u0 (map-get? batch-token-count batch-id)))
  )
    (map-set panel-tokens tid
      {
        batch-id:       batch-id,
        serial-index:   serial-index,
        owner:          owner,
        retired:        false,
        retired-at:     none,
        transferred-at: none
      })
    (map-set batch-token-index
      { batch-id: batch-id, index: batch-cnt } tid)
    (map-set batch-token-count batch-id (+ batch-cnt u1))
    (add-token-to-owner owner tid)
    (var-set total-panels (+ (var-get total-panels) u1))
    tid))

;; Constant list of serial indices u1-u500 (one entry per possible panel slot).
;; fold iterates over these; the accumulator's `remaining` counter acts as a gate
;; so only the first `quantity` entries actually trigger a mint.
(define-constant BATCH-INDICES (list
  u1 u2 u3 u4 u5 u6 u7 u8 u9 u10
  u11 u12 u13 u14 u15 u16 u17 u18 u19 u20
  u21 u22 u23 u24 u25 u26 u27 u28 u29 u30
  u31 u32 u33 u34 u35 u36 u37 u38 u39 u40
  u41 u42 u43 u44 u45 u46 u47 u48 u49 u50
  u51 u52 u53 u54 u55 u56 u57 u58 u59 u60
  u61 u62 u63 u64 u65 u66 u67 u68 u69 u70
  u71 u72 u73 u74 u75 u76 u77 u78 u79 u80
  u81 u82 u83 u84 u85 u86 u87 u88 u89 u90
  u91 u92 u93 u94 u95 u96 u97 u98 u99 u100
  u101 u102 u103 u104 u105 u106 u107 u108 u109 u110
  u111 u112 u113 u114 u115 u116 u117 u118 u119 u120
  u121 u122 u123 u124 u125 u126 u127 u128 u129 u130
  u131 u132 u133 u134 u135 u136 u137 u138 u139 u140
  u141 u142 u143 u144 u145 u146 u147 u148 u149 u150
  u151 u152 u153 u154 u155 u156 u157 u158 u159 u160
  u161 u162 u163 u164 u165 u166 u167 u168 u169 u170
  u171 u172 u173 u174 u175 u176 u177 u178 u179 u180
  u181 u182 u183 u184 u185 u186 u187 u188 u189 u190
  u191 u192 u193 u194 u195 u196 u197 u198 u199 u200
  u201 u202 u203 u204 u205 u206 u207 u208 u209 u210
  u211 u212 u213 u214 u215 u216 u217 u218 u219 u220
  u221 u222 u223 u224 u225 u226 u227 u228 u229 u230
  u231 u232 u233 u234 u235 u236 u237 u238 u239 u240
  u241 u242 u243 u244 u245 u246 u247 u248 u249 u250
  u251 u252 u253 u254 u255 u256 u257 u258 u259 u260
  u261 u262 u263 u264 u265 u266 u267 u268 u269 u270
  u271 u272 u273 u274 u275 u276 u277 u278 u279 u280
  u281 u282 u283 u284 u285 u286 u287 u288 u289 u290
  u291 u292 u293 u294 u295 u296 u297 u298 u299 u300
  u301 u302 u303 u304 u305 u306 u307 u308 u309 u310
  u311 u312 u313 u314 u315 u316 u317 u318 u319 u320
  u321 u322 u323 u324 u325 u326 u327 u328 u329 u330
  u331 u332 u333 u334 u335 u336 u337 u338 u339 u340
  u341 u342 u343 u344 u345 u346 u347 u348 u349 u350
  u351 u352 u353 u354 u355 u356 u357 u358 u359 u360
  u361 u362 u363 u364 u365 u366 u367 u368 u369 u370
  u371 u372 u373 u374 u375 u376 u377 u378 u379 u380
  u381 u382 u383 u384 u385 u386 u387 u388 u389 u390
  u391 u392 u393 u394 u395 u396 u397 u398 u399 u400
  u401 u402 u403 u404 u405 u406 u407 u408 u409 u410
  u411 u412 u413 u414 u415 u416 u417 u418 u419 u420
  u421 u422 u423 u424 u425 u426 u427 u428 u429 u430
  u431 u432 u433 u434 u435 u436 u437 u438 u439 u440
  u441 u442 u443 u444 u445 u446 u447 u448 u449 u450
  u451 u452 u453 u454 u455 u456 u457 u458 u459 u460
  u461 u462 u463 u464 u465 u466 u467 u468 u469 u470
  u471 u472 u473 u474 u475 u476 u477 u478 u479 u480
  u481 u482 u483 u484 u485 u486 u487 u488 u489 u490
  u491 u492 u493 u494 u495 u496 u497 u498 u499 u500))

;; fold step: mint one panel if the `remaining` counter is still positive
(define-private (mint-panel-fold-step
    (serial uint)
    (acc { batch-id: uint, remaining: uint, owner: principal }))
  (if (is-eq (get remaining acc) u0)
    acc
    (begin
      (mint-single-panel (get batch-id acc) serial (get owner acc))
      { batch-id:  (get batch-id acc),
        remaining: (- (get remaining acc) u1),
        owner:     (get owner acc) })))

;; ============================================================
;; Owner Admin Functions
;; ============================================================

;; Register a manufacturer so they can mint batches and attest efficiency
(define-public (register-manufacturer (who principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (not (is-manufacturer who)) ERR-ALREADY-REGISTERED)
    (ok (map-set authorized-manufacturers who true))))

;; Revoke a previously registered manufacturer
(define-public (revoke-manufacturer (who principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set authorized-manufacturers who false))))

;; Add a geographic origin to the registry and return its new origin-id
(define-public (add-origin
    (name     (string-ascii 64))
    (iso-code (string-ascii 8)))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (let ((oid (next-origin-id)))
      (map-set origin-registry oid
        { name: name, iso-code: iso-code, active: true })
      (ok oid))))

;; Deactivate an origin so it can no longer be assigned to new batches
(define-public (deactivate-origin (origin-id uint))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (let ((rec (unwrap! (map-get? origin-registry origin-id)
                  ERR-ORIGIN-NOT-FOUND)))
      (map-set origin-registry origin-id (merge rec { active: false }))
      (ok true))))

;; Associate a manufacturer principal with an origin-id
(define-public (set-manufacturer-origin (who principal) (origin-id uint))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (is-some (map-get? origin-registry origin-id))
              ERR-ORIGIN-NOT-FOUND)
    (ok (map-set manufacturer-origin who origin-id))))

;; ============================================================
;; Batch Minting
;; ============================================================

;; Create a new panel batch and mint all tokens to the calling manufacturer.
;;
;; Parameters:
;;   model-ref     - alphanumeric model / product reference (max 64 chars)
;;   efficiency-bp - rated panel efficiency in basis points (1-10000)
;;                   e.g. 2250 represents 22.50%
;;   watt-peak     - rated peak power per panel in Watts
;;   quantity      - number of panels to mint (1-500)
;;
;; Returns the new batch-id on success.
(define-public (mint-batch
    (model-ref     (string-ascii 64))
    (efficiency-bp uint)
    (watt-peak     uint)
    (quantity      uint))
  (begin
    (asserts! (is-manufacturer tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= efficiency-bp MIN-EFFICIENCY)
                   (<= efficiency-bp MAX-EFFICIENCY))
              ERR-INVALID-EFFICIENCY)
    (asserts! (and (>= quantity u1) (<= quantity MAX-BATCH-SIZE))
              ERR-INVALID-QUANTITY)
    (let (
      (bid     (next-batch-id))
      (orig-id (default-to u0 (map-get? manufacturer-origin tx-sender)))
    )
      (map-set batches bid
        {
          manufacturer:      tx-sender,
          origin-id:         orig-id,
          model-ref:         model-ref,
          panel-count:       quantity,
          efficiency-bp:     efficiency-bp,
          watt-peak:         watt-peak,
          minted-at-block:   stacks-block-height,
          attested:          false,
          attestor:          none,
          attested-at-block: none,
          open:              true
        })
      (fold mint-panel-fold-step BATCH-INDICES
        { batch-id: bid, remaining: quantity, owner: tx-sender })
      (ok bid))))

;; ============================================================
;; Efficiency Attestation
;; ============================================================

;; Submit an on-chain efficiency attestation for a batch.
;; Any authorized manufacturer can attest; only one attestation per batch.
;; The attested efficiency-bp replaces the originally declared value.
(define-public (attest-efficiency
    (batch-id              uint)
    (verified-efficiency-bp uint))
  (begin
    (asserts! (is-manufacturer tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= verified-efficiency-bp MIN-EFFICIENCY)
                   (<= verified-efficiency-bp MAX-EFFICIENCY))
              ERR-INVALID-EFFICIENCY)
    (let ((batch (unwrap! (map-get? batches batch-id) ERR-BATCH-NOT-FOUND)))
      (asserts! (not (get attested batch)) ERR-ALREADY-ATTESTED)
      (map-set batches batch-id
        (merge batch
          {
            attested:          true,
            attestor:          (some tx-sender),
            attested-at-block: (some stacks-block-height),
            efficiency-bp:     verified-efficiency-bp
          }))
      (ok true))))

;; ============================================================
;; Token Transfer
;; ============================================================

;; Transfer a panel token from the caller to a recipient.
;; Retired panels cannot be transferred.
(define-public (transfer (token-id uint) (recipient principal))
  (let ((token (unwrap! (map-get? panel-tokens token-id) ERR-TOKEN-NOT-FOUND)))
    (asserts! (is-eq (get owner token) tx-sender) ERR-NOT-TOKEN-OWNER)
    (asserts! (not (get retired token)) ERR-PANEL-RETIRED)
    (remove-token-from-owner tx-sender token-id)
    (add-token-to-owner recipient token-id)
    (map-set panel-tokens token-id
      (merge token
        {
          owner:          recipient,
          transferred-at: (some stacks-block-height)
        }))
    (ok true)))

;; ============================================================
;; Panel Retirement (end-of-life / decommission)
;; ============================================================

;; Permanently retire a panel token (e.g. end-of-life, decommission).
;; Only the current owner may retire. Retirement is irreversible.
(define-public (retire-panel (token-id uint))
  (let ((token (unwrap! (map-get? panel-tokens token-id) ERR-TOKEN-NOT-FOUND)))
    (asserts! (is-eq (get owner token) tx-sender) ERR-NOT-TOKEN-OWNER)
    (asserts! (not (get retired token)) ERR-PANEL-RETIRED)
    (map-set panel-tokens token-id
      (merge token
        {
          retired:    true,
          retired-at: (some stacks-block-height)
        }))
    (var-set total-retired (+ (var-get total-retired) u1))
    (ok true)))

;; ============================================================
;; Read-Only Queries
;; ============================================================

(define-read-only (get-batch (batch-id uint))
  (map-get? batches batch-id))

(define-read-only (get-panel-token (token-id uint))
  (map-get? panel-tokens token-id))

(define-read-only (get-origin (origin-id uint))
  (map-get? origin-registry origin-id))

(define-read-only (get-manufacturer-origin (who principal))
  (map-get? manufacturer-origin who))

(define-read-only (is-authorized-manufacturer (who principal))
  (is-manufacturer who))

(define-read-only (get-batch-token-count (batch-id uint))
  (default-to u0 (map-get? batch-token-count batch-id)))

(define-read-only (get-batch-token-at-index (batch-id uint) (index uint))
  (map-get? batch-token-index { batch-id: batch-id, index: index }))

(define-read-only (get-owner-token-count (owner principal))
  (default-to u0 (map-get? owner-token-count owner)))

(define-read-only (get-owner-token-at-index (owner principal) (index uint))
  (map-get? owner-token-index { owner: owner, index: index }))

(define-read-only (get-total-panels)
  (var-get total-panels))

(define-read-only (get-total-retired)
  (var-get total-retired))

(define-read-only (get-last-batch-id)
  (var-get last-batch-id))

(define-read-only (get-last-token-id)
  (var-get last-token-id))

;; Return the efficiency-bp recorded for a batch (post-attestation if attested)
(define-read-only (get-batch-efficiency-bp (batch-id uint))
  (match (map-get? batches batch-id)
    batch (some (get efficiency-bp batch))
    none))

;; Return true if the batch has been attested by an authorized party
(define-read-only (is-batch-attested (batch-id uint))
  (match (map-get? batches batch-id)
    batch (get attested batch)
    false))

;; Full provenance lookup: token record + its batch record + origin metadata
(define-read-only (get-panel-provenance (token-id uint))
  (match (map-get? panel-tokens token-id)
    token
      (match (map-get? batches (get batch-id token))
        batch
          (some {
            token:  token,
            batch:  batch,
            origin: (map-get? origin-registry (get origin-id batch))
          })
        none)
    none))
