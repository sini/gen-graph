{ prelude }:
let
  inherit (import ./key.nix { inherit prelude; } "gen-graph")
    attrKey
    badResult
    callableAt
    keyedAttrs
    renderId
    say
    within
    ;
  inherit (import ./settled.nix { inherit prelude; }) listedSet unsettled;

  # An edge map is `{ from = [ to … ]; }`: a set whose values are lists. The value test is a primop
  # predicate, so it costs no lambda call; the key is found only on the refusal path.
  edgeMapOr =
    who: subject: m:
    if !builtins.isAttrs m then
      badResult who "step" subject "an edge map { from = [ to … ]; }" m
    else if builtins.all builtins.isList (builtins.attrValues m) then
      m
    else
      let
        k = builtins.head (builtins.filter (k: !builtins.isList m.${k}) (builtins.attrNames m));
      in
      throw "gen-graph.${who}: step ${subject} returned an edge map whose entry ${builtins.toJSON k} is a ${builtins.typeOf m.${k}}, not a list of node ids";
  edgeMaps = import ./edge-maps.nix { inherit prelude; };
  inherit (prelude) door;
  # The loop's own set operations are internal callers of a door, so they call its core (P2
  # §p2.3.2), under the door's own name so no message changes.
  differenceEdges = edgeMaps.threaded.differenceEdges "differenceEdges";

  countEdges =
    m: builtins.foldl' (acc: from: acc + builtins.length (m.${from} or [ ])) 0 (builtins.attrNames m);

  # ── THE REFUSAL A CAP-EXHAUSTED FIXPOINT RAISES, AND WHY THERE ARE TWO OF THEM ──
  #
  # Stopping at the cap, this binding has observed exactly two things: the cap was reached,
  # and no step withdrew an edge the accumulator already held — the guard below refuses that at
  # the step it happens, so arriving here means it never happened, and "neither converged nor
  # shrank" is still exactly what was observed. WHAT THAT MEANS IS NOT OBSERVABLE HERE, because
  # `step` is the caller's. Two unrelated constructions land in this state — a step whose ascent
  # (monotone, or merely inflationary) is longer than the cap, and a step that is STATIONARY IN
  # EDGE CONTENT yet never literally equal, which permuting a target list is enough to produce
  # (`{ a = [ "x" "y" ]; }` ↔ `{ a = [ "y" "x" ]; }`): the subset test passes in BOTH directions
  # so the guard never fires, and `next == current` is literal attrset equality so it never
  # converges either. The guard sees neither, correctly — it tests the subset order and neither
  # of them withdraws. So the generic message states the observation and names neither cause: a
  # message that picked one would tell every caller with a permuting step that their graph is
  # deep, and a message saying the step ASCENDED would be false of the permutation, which
  # reaches the cap having ascended nowhere.
  #
  # A caller whose `step` is FIXED can read the cap for what it means and passes that reading
  # as `refusal`. `closureOf` is the one such caller here.
  capReached =
    maxIter:
    "gen-graph: fixpoint exceeded ${toString maxIter} iterations: the step neither converged nor shrank. `step` is the caller's, so this binding reports what it observed and names no cause.";

  # `fixpoint { maxIter ? 1000; refusal ? capReached; } step seed` (P2, R7): the options first, one
  # closed set checked when `fixpoint opts` is formed (`prelude.door`); `step` is configuration and
  # the seed is the subject iterated, so it comes last. The operands are positional, so their arity
  # is structural and no record check remains.
  fixpoint = door {
    name = "gen-graph.fixpoint";
    optional = [
      "maxIter"
      "refusal"
    ];
  } fixpointCore;
  fixpointCore =
    o: step: seed:
    let
      maxIter = o.maxIter or 1000;
      refusal = o.refusal or capReached;
      st = callableAt "fixpoint" "step" "an edge map" step;
      rf = callableAt "fixpoint" "refusal" "a string" refusal;
      # ── THE TERMINATION GUARD TESTS THE SUBSET ORDER OVER EDGE CONTENT ──
      #
      # The semilattice this fixpoint is computed in orders edge maps by INCLUSION OF
      # (from, to) PAIRS, joined by `unionEdges`; that is the poset Datafun's Lemma 4 takes its
      # ascending chain over, so it is the order the guard must test. `differenceEdges` reads
      # `b.${from} or [ ]` and drops rows that difference to empty, so `differenceEdges current
      # next == { }` IS containment on edge content — not on the literal KEY SET, which
      # `materialize`'s sink rows make shrink on round 0 of every closure over a graph with a
      # sink, and not on CARDINALITY, which a step withdrawing one edge and adding another
      # leaves untouched. Cardinality is SUBSUMED rather than dropped: `current ⊆ next` implies
      # `|current| ≤ |next|`, so this catches every shrink the count caught AND the
      # size-preserving oscillation it could not see, and it names the edge instead of an
      # arithmetic difference.
      #
      # THE PRICE, MEASURED in `sets.elements` — O(E) per round, a full exponent below the
      # computation it guards: over an N-node chain the whole closure reads 2.98 and the guard's
      # own term 2.00, so relative overhead FALLS with size (8.4% at N=50 → 0.6% at N=800).
      # `nrThunks` is BLIND to it (~1.15) because this is primop work allocating Values, not
      # Exprs. On a shallow shape there is nothing to dilute against, and there the invariant is
      # the ABSOLUTE delta — 5,362 elements at 421 nodes and 21,122 at 1,641, identical across
      # three fixtures whose ratios span 29.5% to 41.2%. A cardinality pre-filter would buy some
      # of that back and is UNSOUND: a step removing one edge and adding two grows the count and
      # is still non-ascending.
      #
      # ★ A PRECONDITION THIS ADDS, INSTRUMENTED RATHER THAN CLOSED. `countEdges` was total over
      # attrsets of lists; `differenceEdges` keys an attrset by the target list's ELEMENTS, so
      # the accumulator narrows to attrset of lists of STRINGS, and a non-string target now gets
      # Nix's raw `expected a string but found an integer` where it used to get a named refusal.
      # A door — a per-iteration element-type check — is a second O(E) pass on the happy path
      # for a domain `materialize`, `unionEdges` and `compose` cannot produce, and
      # `builtins.tryEval` does not catch that type error, so the loss is pinned as a cell
      # instead: `test-generic-fixpoint-non-string-edge-target-is-not-refused-by-name`, which
      # says so the day a named refusal returns. Same move as
      # `test-seeded-circular-rederivation-is-supported-and-RETURNED` below.
      go =
        iter: current:
        if iter >= maxIter then
          throw (
            let
              m = rf maxIter;
            in
            if builtins.isString m then
              m
            else
              badResult "fixpoint" "refusal" "on the cap ${toString maxIter}" "a string" m
          )
        else
          let
            next = edgeMapOr "fixpoint" "at iteration ${toString iter}" (st current);
            withdrawn = differenceEdges current next;
            withdrawnPairs = builtins.concatMap (
              from: map (to: "${from} → ${to}") (builtins.sort builtins.lessThan withdrawn.${from})
            ) (builtins.attrNames withdrawn);
          in
          if withdrawnPairs != [ ] then
            throw "gen-graph: fixpoint step is not ascending: it withdrew ${toString (builtins.length withdrawnPairs)} edge(s) the accumulator already held: ${builtins.concatStringsSep ", " withdrawnPairs}. The iterates of a step that retracts are a walk, not an ascending chain, and a walk in a finite carrier cycles rather than converging. `step` must not withdraw an edge the accumulator holds."
          else if next == current then
            current
          else
            go (iter + 1) next;
    in
    go 0 seed;

  # Semi-naive delta-frontier fixpoint: `step dF acc` sees only the current frontier
  # `dF`, not the whole accumulator (the semi-naive saving over `fixpoint`, which
  # re-steps the whole map each iteration). Converges when the frontier empties.
  #
  # ── THE CONVERGENCE CHECK, AND WHY IT IS NOT THE SUBSET GUARD ──
  #
  # This line used to read "No monotonicity guard — union-accumulation cannot shrink the
  # result", published as the reason none was needed. THE SENTENCE IS TRUE ABOUT THE
  # ACCUMULATOR AND SAYS NOTHING ABOUT THE CONTENT. A subset predicate is VACUOUS here —
  # `unionEdges` cannot shrink, so it holds no matter what `step` concluded or why. What
  # union cannot do is RETRACT: a conclusion drawn while a fact was absent stays in the
  # result after that fact arrives, and the run then converges on an accumulation the
  # converged graph does not support. Terminating, well-formed, wrong, with nothing
  # reporting.
  #
  # ★ FINITENESS BUYS NOTHING AGAINST IT. Finite height bounds CHAINS, and a chain is what
  # monotonicity produces; drop monotonicity and the iterates are an arbitrary WALK, which
  # in a finite carrier OSCILLATES rather than diverges. The failure is not non-termination
  # that a cap could catch — it is a clean convergence carrying an unsupported conclusion.
  #
  # THE CHECK: at convergence, every conclusion must be an axiom (`seed ∪ frontier`) or be
  # RE-DERIVED by `step` from the converged accumulator — `acc ⊆ base ∪ step acc acc`. That
  # is ONE-STEP SUPPORT, and it is one full application of the caller's own rules against
  # the final graph. For a `step` monotone in BOTH arguments it cannot fire: every round saw
  # inputs contained in the converged accumulator, so everything it produced is produced
  # again. It fires exactly on a conclusion that the converged graph withdraws.
  #
  # AND THE OTHER INCLUSION, READ OFF THE SAME APPLICATION: `step acc acc ⊆ acc`. Support says the
  # result holds nothing it should not; this says nothing it should hold is missing. Both together
  # are `acc = base ∪ step acc acc` as sets of edges, so what is returned is a fixpoint, and for a
  # monotone `step` the least one. The frontier can empty short of it with every rule monotone: a
  # `step` that never joins the frontier with the accumulator misses a combination, and a `seed`
  # that was not closed under `step` is never re-read. `step` is an arbitrary function, so neither
  # can be refused at the call; the missed edge is what is observed, and it is refused by name. The
  # list holds what ONE more application derives, so it may be partial. A result with both faults
  # reports the unsupported edges only.
  #
  # ★★ THE RESIDUAL CLASS, WHICH IS THE SAME DEFECT CLASS ONE LAYER IN. SUPPORT IS STRICTLY
  # WEAKER THAN FOUNDEDNESS, SO PASSING THIS CHECK IS NOT EVIDENCE THAT `step` IS MONOTONE.
  # A conclusion drawn on an absence that later acquires a CIRCULAR re-derivation is
  # supported, and is returned: `p :- not r. p :- p. r :- a` has a measurably non-monotone
  # step (`step {a}` yields `p`, `step {a,r}` does not), is NOT refused, and returns `p` —
  # which the well-founded model makes FALSE. That is the supported-model / founded-model
  # gap. Closing it is ADR-0020's WELL-FOUNDED ENGINE, which that ADR puts in Phase-C
  # territory — but NOTHING NEED WAIT ON PHASE C: `gen-scope` ships one today
  # (`wellFoundedModel`, its `lib/engine.nix`), so a caller needing foundedness runs it ONE
  # LAYER UP. It is unreachable from HERE by layering rather than by absence — gen-scope's
  # flake takes `gen-graph` as an input, so consuming it would invert the dependency.
  # The ceiling is INSTRUMENTED rather than merely described:
  # `test-seeded-circular-rederivation-is-supported-and-RETURNED` asserts the wrong answer
  # is RETURNED, so the day this starts refusing it, a cell says so.
  #
  # ★ WHICH CRITERION ADR-0020 SUPPLIES, STATED SO THIS IS NOT READ AS IMPLEMENTING IT: its
  # refusal oracle is STABLE-MODEL EXISTENCE, and this check does not implement that oracle.
  # The program above HAS a stable model — `{a,r}` — and is returned as something else. What
  # is implemented here is support and closure under one step, and nothing wider.
  #
  # ★ WHY OBSERVED AND NOT MADE INEXPRESSIBLE, which is this repository's usual arm.
  # ADR-0033 rules that a stratum's in-flight output is not nameable from inside it — but
  # AS AMENDED 2026-08-19 that inexpressibility reaches SUBSTRATE-CONSTRUCTED closure only,
  # and here the knot is tied by `step`, which is the caller's arbitrary function in a host
  # language with no way to restrict what it reads. MEASURED, not assumed:
  # dropping `acc` from the signature does not make the absence read inexpressible, it only
  # moves it onto `dF` — the suite carries that oscillation as a cell. Same reading as the
  # cap refusal above: where `step` is the caller's, this binding OBSERVES.
  #
  # ★ AND SILENCE IS NOT AN OPTION FOR IT. ADR-0020 rules that a negative cycle's contested
  # atoms are UNDEFINED — a named third value, never silence — with stable-model existence
  # as the refusal oracle. An edge map has no third value to write and the well-founded
  # engine is Phase-C territory by that ADR's own text, so what is available here is the
  # refusal: the criterion is stated, and a result that fails it is refused by name rather
  # than returned as an admitted fact.
  #
  # THE PRICE, MEASURED — AND ITS AXIS IS ROUND COUNT, NOT SIZE. One extra full step per
  # call. On a DEEP instance the loop's per-round unions and differences dilute it to
  # nothing: the canonical closure over a 400-node chain runs ~399 rounds and goes
  # 45,307,630 → 45,637,203 thunks, **+0.73%**, with `cpuTime` over three runs a side
  # (25.3–29.2s against 28.2–30.2s) OVERLAPPING, so the thunk count is the instrument that
  # resolves it and the wall clock is not. ★ THAT FIGURE DOES NOT GENERALIZE. A diameter-2
  # graph converges in 2 rounds and there is nothing to dilute against: **+30% to +37%**,
  # and the ratio holds across a 4× size change (402 and 1,602 nodes), which is what
  # identifies the axis as rounds rather than nodes. Shallow dependency graphs — gen-graph's
  # own consumers — pay the high end.
  #
  # THE CLOSED HALF ADDS NO STEP, ONLY A COUNT of the edges on both sides of the support check, and
  # it grows with their sources. Thunks on Nix 2.35.6, support alone → both halves: the 400-node
  # chain 56,713,046 → 56,713,850 (+804); one root over n middles with a leaf each,
  # two edges deep, 4,568 → 4,676 at n = 50 and 31,518 → 32,326 at n = 400,
  # +2.4% to +2.6%.
  #
  # ★ AND `step` IS NOW INVOKED WHERE THE PARENT DID NOT INVOKE IT: an EMPTY frontier used
  # to return the seed without ever applying `step`, and the check applies it once. A `step`
  # that throws on inputs the empty-frontier path never used to reach now throws. Pinned by
  # `test-seeded-empty-frontier-still-applies-the-step`.
  #
  # THE OTHER PRICE: a `step` that itself differences against `acc`
  # (`differenceEdges (compose dF r) acc`) is ANTITONE in its second argument and will be
  # refused — correctly by the stated criterion, though its answer may happen to be right.
  # That subtraction is already the loop's own job below, so the fix is to drop it.
  #
  # THE NAME IS STANDARD DATALOG; THE DATAFUN COORDINATE IT USED TO CARRY IS NOT.
  # This line read "(Arntzenius 2016 §9, semi-naive evaluation.)" and cannot be
  # defended: `semi-naive` occurs exactly ONCE in that paper, in §9 Related Work,
  # about FLIX rather than about Datafun, in a sentence whose reason clause is
  # "because Flix does not extend Datalog to higher order, efficient Datalog
  # implementation strategies (such as semi-naive evaluation) continue to apply".
  # Nothing incremental there is ours to cite either — `delta`, `derivative`,
  # `difference`, `incremental` and `frontier` are each 0 (live controls in the same
  # run: `monotone` 48, `semilattice` 41). Semi-naive evaluation is folklore of the
  # Datalog literature, and the operator keeps the NAME on that basis and no other.
  # `seededFixpoint { maxIter ? 1000; } { seed; frontier; step; }` (P2, R7): the options first, then
  # the three operands as ONE open record — rule 5's record, read at the unit: `seed` and `frontier`
  # are two edge maps of one sort (their union is the base) and `step` reads both; no operand is the
  # subject the others configure, so no positional order is natural. A `maxIter` given on the record
  # is refused as misplaced (`optionsStep`), never silently dropped back to the default.
  seededFixpoint = door {
    name = "gen-graph.seededFixpoint";
    next = seededRecordSpec;
    optional = [ "maxIter" ];
  } (o: seededRecord (seededCore o));
  seededRecordSpec = {
    name = "gen-graph.seededFixpoint";
    required = [
      "seed"
      "frontier"
      "step"
    ];
    open = true;
    optionsStep = seededFixpoint;
  };
  seededRecord = door seededRecordSpec;
  seededCore =
    o:
    {
      seed,
      frontier,
      step,
      ...
    }:
    let
      maxIter = o.maxIter or 1000;
      st = callableAt "seededFixpoint" "step" "an edge map" step;
      base = edgeMaps.unionEdges seed frontier;

      # At convergence `acc` must be exactly `base` with one application of `step` to `acc`: nothing
      # in it unsupported, and nothing the step still derives missing from it.
      settled =
        acc:
        let
          derived = edgeMapOr "seededFixpoint" "on the converged accumulator" (
            let
              h0 = st acc;
              h = if builtins.isFunction h0 then h0 else (prelude.applicability h0).head;
            in
            if h != null then
              h acc
            else
              badResult "seededFixpoint" "step" "on the converged accumulator"
                "a function from the accumulator to an edge map"
                h0
          );
          pairsOf =
            m:
            builtins.concatMap (from: map (to: "${from} → ${to}") (builtins.sort builtins.lessThan m.${from})) (
              builtins.attrNames m
            );
          union = edgeMaps.unionEdges base derived;
          unsupported = pairsOf (differenceEdges acc union);
          # Read only after `unsupported` is empty: `acc` then lies inside `union`, and neither repeats a
          # target (both are `unionEdges` results), so equal counts are equal edges. The difference only
          # names what is missing; `step` may return a target twice, and each missed edge is named once.
          missed =
            if countEdges union == countEdges acc then
              [ ]
            else
              prelude.unique (pairsOf (differenceEdges derived acc));
        in
        if unsupported != [ ] then
          throw "gen-graph: seededFixpoint: the result holds ${toString (builtins.length unsupported)} conclusion(s) the converged accumulator does not support: ${builtins.concatStringsSep ", " unsupported}. Re-deriving from the converged accumulator does not produce them, so they were drawn while a fact was absent and union-accumulation never retracted them. `step` must be monotone in both arguments."
        else if missed != [ ] then
          throw "gen-graph: seededFixpoint: the frontier emptied before the result was closed: `step` still derives ${toString (builtins.length missed)} edge(s) from it: ${builtins.concatStringsSep ", " missed}. Either `step` ignores combinations of the frontier with the accumulator, or `seed` was not already closed under `step`. Join the frontier with the accumulator on both sides, or add the whole seed to the frontier."
        else
          acc;

      go =
        iter: acc: dF:
        if iter >= maxIter then
          throw "gen-graph: seededFixpoint exceeded ${toString maxIter} iterations"
        else if countEdges dF == 0 then
          acc
        else
          let
            produced = edgeMapOr "seededFixpoint" "at iteration ${toString iter}" (
              let
                h0 = st dF;
                h = if builtins.isFunction h0 then h0 else (prelude.applicability h0).head;
              in
              if h != null then
                h acc
              else
                badResult "seededFixpoint" "step" "at iteration ${toString iter}"
                  "a function from the accumulator to an edge map"
                  h0
            );
            acc' = edgeMaps.unionEdges acc produced;
            dF' = differenceEdges produced acc;
          in
          go (iter + 1) acc' dF';
    in
    settled (go 0 base frontier);

  # `who` is `within <door> "compose"` when another door reaches it (R6, `key.nix`).
  composeAs =
    who: e1: e2:
    let
      toKey = attrKey who;
    in
    prelude.mapAttrs (
      _from: targets: prelude.unique (prelude.concatMap (mid: e2.${toKey mid} or [ ]) targets)
    ) e1;
  # Relational composition is not commutative, so its two operands are ONE record whose field names
  # carry what the argument order did (P2, R7 (b)): `compose { nodes; } { first; second; }` follows
  # `first`'s edges, then `second`'s.
  #
  # `nodes` ARE THE NAMES WHOSE EDGES `second` HOLDS, AND THEY ARE REQUIRED. An edge map does not say which
  # names it covers: `unionEdges` keeps no row for a name without edges, so an absent row may be a listed
  # name with none or a name nobody listed. The first adds nothing; through the second the path is
  # unknown, so that row refuses. A row `second` holds for a name `nodes` leaves out is not believed.
  #
  # They come FIRST, as every door's settings do, so the set of them is built once per `compose { nodes; }`
  # and not once per composition: a step that composes every round holds the first application.
  compose = composeNames // {
    # The contract refuses a missing or an unknown field by its name alone. Both steps' fields in one
    # record, or no `nodes`, get the shape and what `nodes` is.
    __functor =
      _: o:
      if builtins.isAttrs o && (!(o ? nodes) || o ? first || o ? second) then
        throw (
          say "compose" "takes `{ nodes; }` first and then `{ first; second; }`. `nodes` are the names whose edges `second` holds, listed whether or not they have any: without them, a path through a name `second` was never told about would be dropped in silence. For one graph composed with itself, pass that graph's `nodes`"
        )
      else
        composeNames o;
  };
  composeNames =
    door
      {
        name = "gen-graph.compose";
        required = [ "nodes" ];
        next = composeRecordSpec;
      }
      (
        { nodes }:
        if !(builtins.isList nodes) then
          throw (say "compose" "`nodes` is a ${builtins.typeOf nodes}, not a list of node ids")
        else
          let
            toKey = attrKey "compose";
            listed = listedSet "compose" nodes;
          in
          composeRecord (
            { first, second, ... }@r:
            # `nodes` beside the maps was already given. The door's own `optionsStep` guard refuses it too, at five
            # thunks a composition; this test costs none.
            if r ? nodes then
              throw (
                say "compose" "`nodes` is given in the first step, `compose { nodes; }`, and is not a field beside `first` and `second`"
              )
            else
              prelude.mapAttrs (
                from: targets:
                prelude.unique (
                  prelude.concatMap (
                    mid:
                    if listed ? ${if builtins.isString mid && !(builtins.hasContext mid) then mid else toKey mid} then
                      second.${toKey mid} or [ ]
                    else
                      unsettled "compose" from mid "what ${renderId from} reaches through it"
                  ) targets
                )
              ) first
          )
      );
  composeRecordSpec = {
    name = "gen-graph.compose";
    required = [
      "first"
      "second"
    ];
    open = true;
  };
  composeRecord = door composeRecordSpec;

  # ── THE CLOSURE CLASS, ENUMERATED ──
  #
  # `transitiveClosure`, `dependents`, `condensationClosure` and `transitiveReduction` each
  # make one closure call, so they share one cost curve, one ceiling and one refusal, and a
  # remedy applied to one of them leaves three surfaces refusing the old way. The ENUMERATION
  # is the artefact rather than its size: a fifth closure caller is the failure a count of
  # four cannot see. `closureOf` refuses a surface that is not on this list, so a refusal can
  # never name a surface the library does not have.
  closureClass = [
    "transitiveClosure"
    "dependents"
    "condensationClosure"
    "transitiveReduction"
  ];

  # THE CLOSURE'S REFUSAL NAMES ITS CAUSE, AND THIS IS THE ONLY BINDING THAT MAY.
  #
  # `step` below is not the caller's: it is built from `unionEdges`, which since
  # its rewrite is `filterAttrs (targets != [ ]) (genAttrs allKeys (k: unique
  # ((a.k or [ ]) ++ (b.k or [ ]))))` (`edge-maps.nix`) — RELATION-PURE, dropping a row that
  # unions to empty rather than carrying it as bookkeeping. What is monotone is EDGE CONTENT,
  # not the literal key set: `current.k ⊆ step(current).k` holds for every key under the `.k
  # or [ ]` reading, and once a key is PRESENT its value can only grow — a union with a
  # non-empty set is never empty, so a key present-nonempty never disappears again. The one
  # place the literal key set can shrink is the seed itself: `materialize` still seeds every
  # sink with an explicit `[ ]` row, and that row drops on the first round, once, since
  # nothing ever unions into it — a one-time transition that carries no edge and does not
  # recur. The step is monotone on the SUBSET order of edge content, not merely on
  # cardinality, so a WITHDRAWING step cannot arise here. ★ THE REASON HAS NARROWED: `fixpoint`'s
  # own guard now tests that same subset order, so a withdrawing step cannot arise past it
  # ANYWHERE, and what the generic message must stay silent about is a step stationary in edge
  # content yet never literally equal — likewise absent here, because this one converges.
  # A monotone map on a finite lattice reaches the cap
  # only along an ascending chain that has not converged, and for reachability the height of
  # that chain IS the graph's diameter — leaving depth as the only remaining cause, which is
  # what makes naming it admissible. (Tarski 1955 for the least fixed point of a monotone map
  # on a complete lattice; the ascending-chain construction that reaches it is Kleene's.)
  #
  # ★ The READING is this binding's and the CAP is `fixpoint`'s. `refusal` receives the cap
  # that was exhausted and converts it to a diameter here, which is what lets the schedule and
  # its conversion move together at one site and at no caller. Same discipline as the shared
  # finisher in `partition.nix`: agreement by construction rather than four copies kept in step.
  #
  # ★★ THE SCHEDULE IS REPEATED SQUARING, AND THE CONVERSION IS ITS OTHER HALF. `step` squares
  # the current relation rather than composing it with the seed, so round r holds every path of
  # length ≤ 2^r instead of ≤ r and the round count falls to log₂ of the diameter. The cap
  # therefore no longer bounds the diameter by itself: reaching it means the diameter exceeds
  # 2^(cap−1), and the refusal says that instead of quoting the cap as if it were a depth.
  # Measured on both fixtures the suites use: returns iff 2^(cap−1) ≥ D, exact at every cell.
  #
  # ★ THE BOUND IS NAMED AS A POWER AND NOT COMPUTED, and that is forced rather than stylistic.
  # Nix integers are 64-bit and overflow THROWS ("integer overflow in multiplying"), so at the
  # default cap of 1000 evaluating 2^999 would replace this refusal with an arithmetic error —
  # the one path where an error must survive to be read. Naming the exponent is exact at every
  # cap, and it keeps one message SHAPE, which is what a caller's anchored pattern can match.
  #
  # ★ THE CAP IS AN OPTION (P2, R7): every closure surface is `<surface> { maxIter ? 1000; } { edges;
  # nodes; }`, and `closureOf surface` is that surface's door. The cap once rode on the caller's
  # accessor record; given there now it is refused as misplaced (`optionsStep`), never silently
  # dropped back to the default.
  closureOver =
    surface: o: mat:
    let
      square = composeAs (within surface "compose");
    in
    fixpointCore (
      # `maxIter` is passed on only when the caller set one; absent, `fixpoint`'s default applies.
      # The cap is `fixpoint`'s and is deliberately not re-declared here — a closure surface
      # holding its own copy of the constant is a copy to keep in step.
      builtins.intersectAttrs { maxIter = null; } o
      // {
        refusal =
          cap:
          "gen-graph: ${surface}: the graph's reachability diameter exceeds 2^${toString (cap - 1)}, the depth reached by the closure fixpoint's iteration cap of ${toString cap} under repeated squaring. The closure step is monotone on the subset order by construction, so an unconverged closure at the cap is depth and nothing else.";
      }
    ) (current: edgeMaps.unionEdges current (square current current)) mat;

  matOf =
    surface:
    { edges, nodes, ... }:
    edgeMaps.threaded.materialize (within surface "materialize") { inherit edges nodes; };

  # Unchecked: its callers settle, or refuse, a missing name themselves.
  closureCore =
    surface: o: accessor:
    closureOver surface o (matOf surface accessor);

  # `rows`, as they stand when every target in `mat` is listed. Otherwise each row passes `check`,
  # and each missing name gets a row that refuses: without one, `rows.${name} or [ ]` would read as
  # "reaches nothing". The scan reads `mat`, never the accessor again.
  settledRows =
    surface: mat: rows: check:
    let
      toKey = attrKey surface;
      isMissing = t: builtins.isString t && !(mat ? ${toKey t});
      missing = builtins.listToAttrs (
        builtins.concatMap (
          from:
          map (t: {
            name = toKey t;
            value = unsettled surface from t "what ${renderId t} reaches";
          }) (builtins.filter isMissing mat.${from})
        ) (builtins.attrNames mat)
      );
    in
    if builtins.any (builtins.any isMissing) (builtins.attrValues mat) then
      missing // prelude.mapAttrs (check isMissing) rows
    else
      rows;

  # The two doors every closure surface is: the options (`maxIter`), then the accessor record,
  # guarded against the options' own name.
  closureClassDoor =
    surface: core:
    let
      options = door {
        name = "gen-graph.${surface}";
        next = recordSpec;
        optional = [ "maxIter" ];
      } (o: record (core o));
      recordSpec = {
        name = "gen-graph.${surface}";
        required = [
          "edges"
          "nodes"
        ];
        open = true;
        optionsStep = options;
      };
      record = door recordSpec;
    in
    options;

  closureOf =
    surface:
    assert builtins.elem surface closureClass;
    closureClassDoor surface (
      o: accessor:
      let
        mat = matOf surface accessor;
      in
      settledRows surface mat (closureOver surface o mat) (
        isMissing: from: targets:
        let
          open = builtins.filter isMissing targets;
        in
        if open == [ ] then
          targets
        else
          unsettled surface from (builtins.head open) "what else ${renderId from} reaches"
      )
    );

  transitiveClosure = closureOf "transitiveClosure";

  transitiveReduction = closureClassDoor "transitiveReduction" (
    o: accessor:
    let
      mat = matOf "transitiveReduction" accessor;
      closure = closureOver "transitiveReduction" o mat;
      toKey = attrKey "transitiveReduction";
      keyedAttrs' = keyedAttrs "transitiveReduction";
      redundant = prelude.mapAttrs (
        _from: targets:
        let
          # Pre-convert closure lists to attrsets for O(1) membership
          closureSets = keyedAttrs' targets (
            mid:
            builtins.listToAttrs (
              map (t: {
                name = toKey t;
                value = true;
              }) (closure.${toKey mid} or [ ])
            )
          );
        in
        builtins.filter (
          to: builtins.any (mid: mid != to && (closureSets.${toKey mid} or { }) ? ${toKey to}) targets
        ) targets
      ) mat;
      reduced =
        edgeMaps.threaded.differenceEdges (within "transitiveReduction" "differenceEdges") mat
          redundant;
    in
    # A kept edge to `t` is unsettled when ANOTHER direct target leads to a missing name, which may
    # lead on to `t`. An edge already dropped stays dropped.
    settledRows "transitiveReduction" mat reduced (
      isMissing: from: kept:
      let
        beyond = mid: builtins.filter isMissing ([ mid ] ++ closure.${toKey mid} or [ ]);
        open = builtins.filter (mid: builtins.any (t: t != mid) kept && beyond mid != [ ]) mat.${from};
      in
      if open == [ ] then
        kept
      else
        unsettled "transitiveReduction" from (builtins.head (
          beyond (builtins.head open)
        )) "which edges of ${renderId from} are redundant"
    )
  );
in
{
  # The unchecked cores, for another file's internal callers (P2 §p2.3.2). Not published.
  cores = {
    closureOf = closureCore;
    inherit closureClassDoor fixpointCore;
  };
  inherit
    fixpoint
    seededFixpoint
    compose
    closureClass
    closureOf
    transitiveClosure
    transitiveReduction
    ;
}
