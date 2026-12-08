----------------------------- MODULE CounterProofs -----------------------------
(***************************************************************************)
(* Proofs that the counter keeps its type, refines its contract, and       *)
(* applies every request, for every value of the constants. TLC checks     *)
(* the same properties on the finite models in tests.                      *)
(***************************************************************************)
EXTENDS Counter, TLAPS

\* The counter keeps its type in every reachable state.
THEOREM TypeCorrect == Spec => []TypeOK
<1>1. Init => TypeOK
    BY LimitIsNat DEF Init, TypeOK
<1>2. TypeOK /\ [Next]_vars => TypeOK'
    BY LimitIsNat, StepsArePositive DEF TypeOK, Next, Request, Apply, vars
<1>3. QED
    BY <1>1, <1>2, PTL DEF Spec

\* The counter refines its contract.
THEOREM Refines == Spec => Refinement
<1>1. Init => Contract!Init
    BY DEF Init, Contract!Init
<1>2. TypeOK /\ [Next]_vars => [Contract!Next]_Contract!vars
    <2>1. SUFFICES ASSUME TypeOK, [Next]_vars
                 PROVE [Contract!Next]_Contract!vars
        OBVIOUS
    <2>2. CASE \E step \in Steps : Request(step)
        BY <2>2 DEF Request, Contract!vars
    <2>3. CASE Apply
        <3>1. pending \in Steps
            BY <2>1, <2>3 DEF Apply, TypeOK
        <3>2. Contract!Advance(pending)
            BY <2>1, <2>3, <3>1, LimitIsNat, StepsArePositive
            DEF Apply, TypeOK, Contract!Advance, Contract!Min
        <3>3. QED
            BY <3>1, <3>2 DEF Contract!Next
    <2>4. CASE UNCHANGED vars
        BY <2>4 DEF vars, Contract!vars
    <2>5. QED
        BY <2>1, <2>2, <2>3, <2>4 DEF Next
<1>3. QED
    BY <1>1, <1>2, TypeCorrect, PTL DEF Spec, Refinement, Contract!Spec

\* Every request is eventually applied.
THEOREM Live == Spec => RequestsApplied
<1>1. DEFINE Waiting == pending # 0
             Applied == pending = 0
<1>2. Waiting /\ [Next]_vars => Waiting' \/ Applied'
    OBVIOUS
<1>3. Waiting /\ <<Apply>>_vars => Applied'
    BY DEF Apply
<1>4. Waiting => ENABLED <<Apply>>_vars
    BY ExpandENABLED DEF Apply, vars
<1>5. QED
    BY <1>2, <1>3, <1>4, PTL DEF Spec, RequestsApplied

================================================================================
