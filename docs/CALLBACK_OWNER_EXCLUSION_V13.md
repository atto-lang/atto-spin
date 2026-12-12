# V13 two-slot callback cancellation and exclusion

The reference extends V12 with an idempotent cancellation request. A request keeps the owner reservation live; only actual completion releases it. Stale generation/ticket/owner requests cannot affect a later invocation. Tests include repeated same-owner cancellation/acquisition races.

The finite two-slot/two-owner SMT abstraction checks 11 counterexample queries and five satisfiable controls. It uses atomic transitions and represents the owner table by the active owner indices. It does not prove mutex implementation refinement, asynchronous cancellation delivery, compiler certificate validity, unforgeable token authority, fairness or arbitrary-size registry correctness. Test and solver expectations are pending execution.