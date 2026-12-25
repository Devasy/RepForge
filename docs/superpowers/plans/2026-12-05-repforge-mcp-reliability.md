# RepForge MCP reliability implementation plan

**Goal** Make the existing SQL-first audit path dependable and correct the misleading fallback results observed in the live review.

**Design** Keep the current MCP transport and separate SQLite read-only connection. Share analytics definitions at the app-service layer so the phone Coach and desktop tools see the same semantics. Prefer additive tool fields and keep existing generic goal semantics explicit.

1. Reproduce a transient SQLite lock and verify a bounded retry succeeds after it clears. Keep validation and row limits in place and close each failed connection before retrying. Test failure when the lock persists. Check whether activity persistence can reduce contention without delaying reports or losing approval outcomes.
2. Add regression tests for a workout late on the selected end date, a night crossing the first of the month, and empty nights. Use inclusive local calendar dates for date-only workout inputs and return coverage metadata. Reuse one deduplicated sleep timeseries for health summaries and correlations.
3. Test an assisted 13-rep set against a lower unassisted set. Make exercise-strength comparisons load-aware, show the scope of generic goals and PRs, and provide a way to read unassisted results. Preserve ambiguous legacy sets as ambiguous.
4. Run focused tests, project tests where supported, and Dart analysis. Open a PR against main, monitor CI and CodeRabbit, and address verified findings on the same PR.

**Review focus** Read-only failures and cleanup, date-boundary inclusivity, overlapping sleep versus genuinely fragmented nights, duplicate sessions on one calendar day, ambiguous legacy loads and explicitly unknown imported loads.
