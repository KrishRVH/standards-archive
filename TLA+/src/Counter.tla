-------------------------------- MODULE Counter --------------------------------
(***************************************************************************)
(* A saturating counter that takes a step in two actions: a request        *)
(* records the step, and a later apply adds it. The counter refines the    *)
(* contract in CounterSpec, and weak fairness applies every request.       *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT
    \* The largest value the count may reach.
    \* @type: Int;
    Limit

CONSTANT
    \* The amounts one request may ask for.
    \* @type: Set(Int);
    Steps

\* The limit is a natural number.
ASSUME LimitIsNat == Limit \in Nat

\* Every step adds a positive amount, so zero can mean "no request".
ASSUME StepsArePositive == \A step \in Steps: step \in Nat /\ step > 0

VARIABLE
    \* The current count.
    \* @type: Int;
  count

VARIABLE
    \* The requested step that is not applied yet, or zero for none.
    \* @type: Int;
  pending

\* Every variable, for stuttering steps.
\* @type: <<Int, Int>>;
vars == << count, pending >>

\* The count stays within the limit, and a request holds a permitted step.
\* @type: Bool;
TypeOK == count \in 0 .. Limit /\ pending \in Steps \union { 0 }

\* The counter starts at zero with no request.
\* @type: Bool;
Init == count = 0 /\ pending = 0

\* Records a step when no request is pending.
\* @type: Int => Bool;
Request(step) == pending = 0 /\ pending' = step /\ UNCHANGED count

\* Adds the pending step to the count, saturating at the limit.
\* @type: Bool;
Apply ==
  /\ pending # 0
  /\ count' = IF count + pending <= Limit THEN count + pending ELSE Limit
  /\ pending' = 0

\* Some request is recorded, or the pending one is applied.
\* @type: Bool;
Next == ( \E step \in Steps: Request(step) ) \/ Apply

\* Every behavior of the counter. Weak fairness on Apply applies every request.
\* @type: Bool;
Spec == Init /\ [][Next]_vars /\ WF_vars(Apply)

\* The contract, with the counter's own count.
Contract == INSTANCE CounterSpec

\* The counter refines its contract.
\* @type: Bool;
Refinement == Contract!Spec

\* Every request is eventually applied.
\* @type: Bool;
RequestsApplied == pending # 0 ~> pending = 0

================================================================================
