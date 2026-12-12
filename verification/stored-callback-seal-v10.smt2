; Abstract single-slot sealed callback admission and invocation lease protocol.
; Certificate validity is a premise, not a proof of compiler effects.
(set-logic QF_LIA)
(declare-const present Bool)
(declare-const active Bool)
(declare-const gen Int)
(declare-const loan_gen Int)
(declare-const event Int)
(declare-const expected Int)
(declare-const capture_free Bool)
(declare-const nonparking Bool)
(declare-const no_loan_result Bool)
(declare-const explicit_mut Bool)
(declare-const owner_free Bool)
(define-fun MAX () Int 9223372036854775807)
(assert (and (<= 0 gen) (<= gen MAX) (<= 0 loan_gen) (<= loan_gen MAX)
             (<= 0 event) (<= event 3)))
(assert (=> active (and present (= loan_gen gen))))
; 0 = install/replace, 1 = invoke, 2 = release, 3 = remove.
(define-fun install () Bool
  (and (= event 0) (not active) (< gen MAX) capture_free nonparking no_loan_result))
(define-fun invoke () Bool
  (and (= event 1) present (not active) (= expected gen) explicit_mut owner_free))
(define-fun release () Bool (and (= event 2) active (= expected loan_gen)))
(define-fun remove () Bool (and (= event 3) present (not active) (< gen MAX)))
(define-fun admitted () Bool (or install invoke release remove))
(define-fun next_present () Bool (ite install true (ite remove false present)))
(define-fun next_gen () Int (ite (or install remove) (+ gen 1) gen))
(define-fun next_active () Bool (ite invoke true (ite release false active)))
(define-fun next_loan_gen () Int (ite invoke gen loan_gen))
; Inductive invariant and finite counter nonoverflow.
(push)(assert (or (< next_gen 0) (> next_gen MAX)
 (and next_active (or (not next_present) (not (= next_loan_gen next_gen))))))(check-sat)(pop)
; No publication of an unproved certificate.
(push)(assert (and install (not (and capture_free nonparking no_loan_result))))(check-sat)(pop)
; No change of slot generation during an active invocation.
(push)(assert (and active (not (= next_gen gen))))(check-sat)(pop)
; Stale or absent token never acquires authority.
(push)(assert (and (= event 1) (or (not present) (not (= expected gen))) invoke))(check-sat)(pop)
; Explicit, uncontended owner authority required.
(push)(assert (and invoke (or (not explicit_mut) (not owner_free))))(check-sat)(pop)
; Rejection is failure-atomic in the abstract slot state.
(push)(assert (and (not admitted) (or (not (= next_present present))
 (not (= next_gen gen)) (not (= next_active active)) (not (= next_loan_gen loan_gen)))))(check-sat)(pop)
; Wrong-generation completion cannot clear an outstanding invocation.
(push)(assert (and active (= event 2) (not (= expected loan_gen)) (not next_active)))(check-sat)(pop)
; Generation exhaustion never wraps or installs.
(push)(assert (and (= gen MAX) (or install remove)))(check-sat)(pop)
; Positive reachability and stale-token negative control.
(push)(assert (and (not present) install next_present (= next_gen (+ gen 1))))(check-sat)(pop)
(push)(assert (and invoke next_active (= next_loan_gen gen)))(check-sat)(pop)
(push)(assert (and release (not next_active)))(check-sat)(pop)
(push)(assert (and (= event 1) present (not active) explicit_mut owner_free
 (not (= expected gen)) (not invoke)))(check-sat)(pop)
