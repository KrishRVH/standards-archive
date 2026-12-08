# TLA+ Agent Contract

Read `README.md` before changing a module, a configuration, or the policy. A
passing gate means TLC, TLAPS, and Apalache agree; make them agree by fixing the
design, the claim, or the proof, never by weakening a check.

- Change `Policy.MODELS` state counts and depths only after you can explain
  why the state space changed. Paste TLC's numbers, not estimates.
- Add a new invariant or property together with its theorem, a passing model
  that checks it, and a mutant that TLC finds violating it. The audit names
  whichever is missing.
- Fix a counterexample in the design or the claim. Do not add a state
  constraint, a smaller model, or an exception to hide it.
- Prove steps; do not leave a step without a proof or mark one `OMITTED`.
  Cite only the TLAPS pragmas the audit allows.
- Run `mise run tla:tlaps:update` only when asked, and review the lock diff it
  makes: TLAPS replaces its 1.6.0-pre build in place.
