------------------------------ MODULE CounterSpec ------------------------------
(***************************************************************************)
(* The contract for the saturating counter. Each step adds a positive      *)
(* amount to the count, and the count never exceeds Limit. This module     *)
(* imports no implementation, so the contract cannot restate one.          *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT
    \* The largest value the count may reach.
    \* @type: Int;
    Limit

CONSTANT
    \* The amounts one step may add.
    \* @type: Set(Int);
    Steps

\* The limit is a natural number.
ASSUME LimitIsNat == Limit \in Nat

\* Every step adds a positive amount.
ASSUME StepsArePositive == \A step \in Steps: step \in Nat /\ step > 0

VARIABLE
    \* The current count.
    \* @type: Int;
  count

\* The smaller of two numbers.
\* @type: (Int, Int) => Int;
Min(left, right) == IF left <= right THEN left ELSE right

\* Every variable, for stuttering steps.
\* @type: <<Int>>;
vars == << count >>

\* The count starts at zero.
\* @type: Bool;
Init == count = 0

\* Adds one step to the count, saturating at the limit.
\* @type: Int => Bool;
Advance(step) == count' = Min(Limit, count + step)

\* Some permitted step advances the count.
\* @type: Bool;
Next == \E step \in Steps: Advance(step)

\* Every behavior the contract permits.
\* @type: Bool;
Spec == Init /\ [][Next]_vars

================================================================================
