(set-logic QF_LIA)
; Abstract transition model for one failed suspended condition inside try/defer/catch/finally.
; Phase 0 awaiting condition, 1 defer due, 2 catch due, 3 finally due, 4 resumed.
; Counts represent committed cleanup actions; no claim of evaluator refinement or liveness.
(declare-const p Int)
(declare-const d Int)
(declare-const c Int)
(declare-const f Int)
(declare-const p2 Int)
(declare-const d2 Int)
(declare-const c2 Int)
(declare-const f2 Int)
(define-fun inv ((phase Int) (deferred Int) (caught Int) (finalized Int)) Bool
 (and (<= 0 phase 4)
      (= deferred (ite (>= phase 2) 1 0))
      (= caught (ite (>= phase 3) 1 0))
      (= finalized (ite (>= phase 4) 1 0))))
(define-fun step () Bool
 (or
  (and (= p 0) (= p2 1) (= d2 d) (= c2 c) (= f2 f))
  (and (= p 1) (= p2 2) (= d2 (+ d 1)) (= c2 c) (= f2 f))
  (and (= p 2) (= p2 3) (= d2 d) (= c2 (+ c 1)) (= f2 f))
  (and (= p 3) (= p2 4) (= d2 d) (= c2 c) (= f2 (+ f 1)))
  (and (= p 4) (= p2 4) (= d2 d) (= c2 c) (= f2 f))))
; Inductive preservation, including duplicate late delivery as terminal stutter.
(push)
(assert (inv p d c f)) (assert step)
(assert (not (inv p2 d2 c2 f2)))
(check-sat)
(pop)
; Resumption requires all three cleanup actions exactly once.
(push)
(assert (inv p d c f)) (assert step) (assert (= p2 4))
(assert (not (and (= d2 1) (= c2 1) (= f2 1))))
(check-sat)
(pop)
; A catch cannot commit before defer, and finally cannot commit before catch.
(push)
(assert (inv p d c f)) (assert step)
(assert (or (and (> c2 c) (not (= d 1))) (and (> f2 f) (not (= c 1)))))
(check-sat)
(pop)
; Mutant: condition callback throws outside continuation and skips cleanup.
(push)
(assert (inv p d c f)) (assert (= p 0))
(assert (not (inv 4 d c f)))
(check-sat)
(pop)
; Mutant: duplicate terminal callback repeats finally.
(push)
(assert (inv p d c f)) (assert (= p 4))
(assert (not (inv 4 d c (+ f 1))))
(check-sat)
(pop)
