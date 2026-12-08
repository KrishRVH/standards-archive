------------------------------- MODULE MCCounter -------------------------------
(***************************************************************************)
(* Definitions that only the model configurations use. NeverSaturated is   *)
(* a witness: TLC must find it violated, which shows that the count can    *)
(* reach the limit. Each mutant replaces one definition of the counter     *)
(* with a broken one, and TLC must find the property it breaks violated.   *)
(***************************************************************************)
EXTENDS Counter

\* False once the count reaches the limit, so TLC must show that it can.
\* @type: Bool;
NeverSaturated == count < Limit

\* Apply without saturation, which breaks TypeOK.
\* @type: Bool;
ApplyUnbounded ==
  /\ pending # 0
  /\ count' = count + pending
  /\ pending' = 0

\* Apply that adds the step twice, which breaks Refinement.
\* @type: Bool;
ApplyTwice ==
  /\ pending # 0
  /\ count' =
       IF count + 2 * pending <= Limit THEN count + 2 * pending ELSE Limit
  /\ pending' = 0

\* The counter without fairness, which breaks RequestsApplied.
\* @type: Bool;
UnfairSpec == Init /\ [][Next]_vars

================================================================================
