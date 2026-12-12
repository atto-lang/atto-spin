# Explicit exclusive middleware and route preparation

Candidate source migration only. Existing middleware hooks modify headers, may settle a response and return a continuation decision; route preparation writes path parameters. Both operations now declare exclusive formal loans and receive explicit exclusive actuals. The hook array, constructor, builder registration, and two guest hooks use the same callable shape. Read-only request lookup helpers and historical .ores files remain unchanged. The middleware dispatch order, transfer checks and all HTTP assertions remain intact.

Existing Java replay fails on stored callable signature admission before reaching the modified calls. This change does not relax the compiler's borrow escape guard and does not establish that an HttpExchange loan can be used for response transfer. Require Java #3411 evidence and real guest replay, then parity on the immutable shared conformance corpus. Source checks performed: exact occurrence counts on predecessor blobs, 5 framework callable shapes and 2 guest shapes, 2 explicit lambda formals, and explicit route/hook actuals. No compiled execution yet.

Public candidate API change: hooks now declare a mutable loan. The broader response helper ownership audit remains open; do not infer safety or alter legacy supported pins.
