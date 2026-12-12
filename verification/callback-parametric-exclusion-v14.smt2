; Arbitrary finite N slots and M owners; pairwise inductive proof.
; The selected slot s and arbitrary observation indices x,y range over N.
; Only the needed instances of the pre-state invariant and owner-free guard
; are assumed, so UNSAT covers arbitrary N,M without finite enumeration.
(set-logic QF_AUFLIA)
(declare-const N Int)
(declare-const M Int)
(declare-const s Int)
(declare-const x Int)
(declare-const y Int)
(declare-const o Int)
(declare-const event Int)
(declare-const cert Bool)
(declare-const explicit_mut Bool)
(declare-const owner_free Bool)
(declare-const eg Int)
(declare-const et Int)
(declare-const P (Array Int Bool))
(declare-const G (Array Int Int))
(declare-const T (Array Int Int))
(declare-const A (Array Int Int))
(declare-const C (Array Int Bool))
(define-fun MAX () Int 9223372036854775807)
(define-fun valid_slot ((i Int)) Bool (and (<= 0 i) (< i N)))
(define-fun valid_owner ((a Int)) Bool (and (<= 0 a) (< a M)))
(assert (and (> N 0) (> M 0) (valid_slot s) (valid_slot x) (valid_slot y)
 (valid_owner o) (<= 0 event) (<= event 4)))
(define-fun local_inv ((p Bool) (g Int) (t Int) (a Int) (c Bool)) Bool
 (and (<= 0 g) (<= g MAX) (<= 0 t) (<= t MAX)
  (or (= a -1) (valid_owner a))
  (=> (>= a 0) (and p (> t 0))) (=> c (>= a 0))))
(define-fun pre_inv ((i Int)) Bool
 (local_inv (select P i) (select G i) (select T i) (select A i) (select C i)))
(assert (and (pre_inv s) (pre_inv x) (pre_inv y)))
(define-fun pair_ok ((i Int) (j Int)) Bool
 (or (= i j) (< (select A i) 0) (< (select A j) 0) (not (= (select A i) (select A j)))))
(assert (and (pair_ok x y) (pair_ok x s) (pair_ok y s)))
; Instantiate the global owner-free premise at every observed index.
(assert (=> owner_free (and (not (= (select A s) o)) (not (= (select A x) o)) (not (= (select A y) o)))))
(define-fun install () Bool (and (= event 0) cert (= (select A s) -1) (< (select G s) MAX)))
(define-fun invoke () Bool (and (= event 1) (select P s) (= (select A s) -1)
 (= eg (select G s)) explicit_mut owner_free (< (select T s) MAX)))
(define-fun matches () Bool (and (= (select A s) o) (= eg (select G s)) (= et (select T s))))
(define-fun release () Bool (and (= event 2) matches))
(define-fun remove () Bool (and (= event 3) (select P s) (= (select A s) -1) (< (select G s) MAX)))
(define-fun cancel () Bool (and (= event 4) matches))
(define-fun admitted () Bool (or install invoke release remove cancel))
(define-fun NP () (Array Int Bool) (store P s (ite install true (ite remove false (select P s)))))
(define-fun NG () (Array Int Int) (store G s (ite (or install remove) (+ (select G s) 1) (select G s))))
(define-fun NT () (Array Int Int) (store T s (ite invoke (+ (select T s) 1) (select T s))))
(define-fun NA () (Array Int Int) (store A s (ite invoke o (ite release -1 (select A s)))))
(define-fun NC () (Array Int Bool) (store C s (ite cancel true (ite (or invoke release) false (select C s)))))
; arbitrary distinct pair cannot gain the same active owner
(push)(assert (and (not (= x y)) (>= (select NA x) 0) (= (select NA x) (select NA y))))(check-sat)(pop)
; arbitrary slot invariant preserved
(push)(assert (not (local_inv (select NP x) (select NG x) (select NT x) (select NA x) (select NC x))))(check-sat)(pop)
; denial preserves whole state
(push)(assert (and (not admitted) (or (not (= NP P)) (not (= NG G)) (not (= NT T)) (not (= NA A)) (not (= NC C)))))(check-sat)(pop)
; frame for unrelated slots
(push)(assert (and (not (= x s)) (or (not (= (select NP x) (select P x))) (not (= (select NG x) (select G x))) (not (= (select NT x) (select T x))) (not (= (select NA x) (select A x))) (not (= (select NC x) (select C x))))))(check-sat)(pop)
; cancellation never releases any owner or modifies generation/ticket
(push)(assert (and cancel (or (not (= NA A)) (not (= NG G)) (not (= NT T)))))(check-sat)(pop)
; active slot cannot be replaced
(push)(assert (and (>= (select A s) 0) (or install remove invoke)))(check-sat)(pop)
; wrong ticket cannot release
(push)(assert (and (= event 2) (not (= et (select T s))) release))(check-sat)(pop)
; counter bounds
(push)(assert (and (= (select T s) MAX) invoke))(check-sat)(pop)
(push)(assert (and (= (select G s) MAX) (or install remove)))(check-sat)(pop)
; owner-free guard required
(push)(assert (and invoke (not owner_free)))(check-sat)(pop)
; controls: arbitrary dimension acquisition, distinct owner, cancellation,
; stale completion and release after cancellation
(push)(assert (and (> N 8) (> M 4) invoke (= (select NA s) o)))(check-sat)(pop)
(push)(assert (and (not (= x s)) invoke (>= (select A x) 0) (not (= (select A x) o))))(check-sat)(pop)
(push)(assert (and cancel (select NC s) (= (select NA s) o)))(check-sat)(pop)
(push)(assert (and (= event 2) (= (select A s) o) (< et (select T s)) (not release)))(check-sat)(pop)
(push)(assert (and release (select C s) (= (select NA s) -1) (not (select NC s))))(check-sat)(pop)
