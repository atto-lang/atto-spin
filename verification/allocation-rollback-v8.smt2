; Abstract reserve/copy/publish/retire transaction, mathematical integers.
(set-logic QF_LIA)
(declare-const old Int)
(declare-const other Int)
(declare-const budget Int)
(declare-const fresh Int)
(declare-const phase Int)
(declare-const fail Bool)
(assert (and (<= 0 old) (<= 0 other) (<= 0 fresh) (<= (+ old other fresh) budget) (<= budget 9223372036854775807) (<= 0 phase) (<= phase 3)))
; 0 planned, 1 allocated, 2 copied, 3 committed. Failure is precommit only.
(assert (=> fail (< phase 3)))
(define-fun charge () Int (+ other old (ite (and (>= phase 1) (not fail)) fresh 0)))
(define-fun published () Int (ite (= phase 3) fresh old))
(define-fun final-charge () Int (+ other (ite (= phase 3) fresh old)))
(define-fun generation () Int (ite (= phase 3) 1 0))
; precommit authority preserved
(push)(assert (and (< phase 3) (not (= published old))))(check-sat)(pop)
; failed transaction restores accounting
(push)(assert (and fail (not (= charge (+ other old)))))(check-sat)(pop)
; transient budget invariant
(push)(assert (> charge budget))(check-sat)(pop)
; final budget invariant
(push)(assert (> final-charge budget))(check-sat)(pop)
; no generation advance on failure
(push)(assert (and fail (not (= generation 0))))(check-sat)(pop)
; commit retains old + new charge until retirement
(push)(assert (and (= phase 3) (not (= (- charge final-charge) old))))(check-sat)(pop)
; successful commit publishes new owner exactly once in this single transaction
(push)(assert (and (= phase 3) (or (not (= published fresh)) (not (= generation 1)))))(check-sat)(pop)
; controls: phase 1 can consume budget; phase 3 can release old; failure reachable
(push)(assert (and (= phase 1) (not fail) (> fresh 0) (> charge (+ old other))))(check-sat)(pop)
(push)(assert (and (= phase 3) (> old 0) (> charge final-charge)))(check-sat)(pop)
(push)(assert (and fail (= phase 2) (> fresh 0)))(check-sat)(pop)
