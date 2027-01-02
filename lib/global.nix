# Global graph analysis — operations requiring full graph knowledge.
#
# cycles / cyclePaths: read off the SCC partition, so they live with it in `lib/partition.nix`.
# dependents/dependentsOf: gen-graph's own, claimed from no paper. These cited
#   "Arntzenius 2016 (Datafun reverse reachability)" and no longer do — `reverse`
#   occurs 0 times in Datafun, and `reachability` once, in a motivating aside (live
#   controls in the same run: `monotone` 48, `semilattice` 41). The construction is
#   stated on its own terms below.
#   dependents uses full transitive closure (amortized for multi-target).
#   dependentsOf uses reverse traversal — Θ( Σ_{u ∈ reach⁻ t} (1 + indeg u) ) for single-target,
#   i.e. O(reachable) only where IN-degree is bounded, since the reversed operator re-reads the
#   index at every visit.
# transpose: Mokhov 2017 §5.2 Graph Transpose — the law is that transpose flips
#   the arguments of `connect` and leaves `overlay` unchanged, so direction is
#   REVERSED, not erased.
{ prelude }:
let
  inherit (import ./key.nix { inherit prelude; } "gen-graph")
    attrKey
    badResult
    callableAt
    renderId
    keyedAttrs
    edgesAccessor
    identifier
    notEdgeList
    within
    ;
  inherit (import ./settled.nix { inherit prelude; }) missingFrom unsettled;
  edgeMaps = import ./edge-maps.nix { inherit prelude; };
  fp = import ./fixpoint.nix { inherit prelude; };
  traverse = import ./traverse.nix { inherit prelude; };
  partition = import ./partition.nix { inherit prelude; };
  inherit (prelude) door;
  # An accessor record is R5's data record: open, its missing fields refused by name at the door's
  # application (P2 rule 3).
  accessorDoor =
    name: required:
    door {
      name = "gen-graph.${name}";
      inherit required;
      open = true;
    };

  # Shared reverse-edge index: id -> [ids with an edge to id].
  # Extracted from dependentsOf so dependentsFrontier reuses it.
  # Θ(n + E) via groupBy instead of O(E²) via foldl'+// — the concatMap below visits every
  # node to read its out-edges, so a node with no out-edges still costs its visit.
  _reverseIndex =
    who:
    { edges, nodes, ... }:
    let
      e = edgesAccessor who edges;
      toKey = attrKey who;
      allEdges = prelude.concatMap (
        from:
        map
          (to: {
            name = to;
            value = from;
          })
          (
            let
              es = e from;
            in
            if builtins.isList es then es else throw (notEdgeList who from es)
          )
      ) nodes;
      grouped = builtins.groupBy (e: toKey e.name) allEdges;
    in
    builtins.mapAttrs (_: es: map (e: e.value) es) grouped;

  # Transpose a materialized edge map: reverse all edges.
  # Θ(|mat| + E) via groupBy instead of O(E²) via foldl'+// — the concatMap below visits every
  # key of `mat`, so a key with no targets still costs its visit.
  _transposeMat =
    who: mat:
    let
      toKey = attrKey who;
      allEdges = prelude.concatMap (
        from:
        map (to: {
          name = to;
          value = from;
        }) (mat.${from} or [ ])
      ) (builtins.attrNames mat);
      grouped = builtins.groupBy (e: toKey e.name) allEdges;
    in
    builtins.mapAttrs (_: es: map (e: e.value) es) grouped;

  # ── WHEN A REVERSE ANSWER IS SETTLED ──
  # A missing name may lead to the target, and then so does every listed node that leads to that
  # name. The answer is therefore certain exactly when each such node is already in it or is the
  # target itself. The answer is about LISTED nodes: a missing name is never reported.
  # `leading` holds those nodes as `{ key; missing; }`, each with one missing name it leads to.
  _settled =
    who: leading: targetId: answer:
    let
      inAnswer = keyedAttrs who answer (_: true);
      open = builtins.filter (i: i.key != targetId && !(inAnswer ? ${attrKey who i.key})) leading;
      first = builtins.head open;
    in
    if leading == [ ] || open == [ ] then
      answer
    else
      unsettled who first.key first.missing
        "whether ${renderId first.missing} leads to ${renderId targetId}";

  # `leading`, walked over the reversed edges `rev` from every missing name at once.
  _leadingTo =
    who: missing: rev:
    if missing == [ ] then
      [ ]
    else
      builtins.filter (i: i.key != i.missing) (
        builtins.genericClosure {
          startSet = map (m: {
            key = m;
            missing = m;
          }) missing;
          operator =
            i:
            map (k: {
              key = identifier who k;
              inherit (i) missing;
            }) (rev i.key);
        }
      );

  # Reverse reachability: who can reach targetId?
  # Uses full transitive closure + transpose, so it carries the CLOSURE-CLASS cost
  # shared with `condensationClosure` (super-quadratic on every shape measured;
  # `ci/bench/cost-classes.nix`) — NOT with `condensation`, which is the partition front
  # door and is an UNCONDITIONAL ALIAS for `fbNode` (`partition.nix`), an arm that reaches
  # no closure at all — then O(1) lookup.
  # `transitiveReduction` makes the same
  # closure call but does not always FORCE it, so it is not super-quadratic on every
  # shape: see README's closure-class note for the graph-global carve-out.
  # Amortized: if querying multiple targets, compute once and reuse.
  # For single-target queries, prefer `dependentsOf`.
  # The answer is read off the transposed closure's KEYS, so a dependent whose name carries string
  # context comes back as its text; `dependentsOf` and `directDependents` read the reverse index,
  # which carries the original, and keep it.
  # `dependents { maxIter ? 1000; } { edges; nodes; } targetId` (P2): the closure's cap is an option
  # (`fixpoint.nix`, `closureOf`).
  dependents = fp.cores.closureClassDoor "dependents" (
    o:
    args@{ edges, nodes, ... }:
    targetId:
    let
      # The closure class by name, so the ceiling refuses under THIS surface's name rather
      # than under the one it borrows the construction from (`fixpoint.nix`, `closureOf`).
      closure = fp.cores.closureOf "dependents" o args;
      reversed = _transposeMat "dependents" closure;
      # a closure row already names every missing name its node leads to, so there is nothing to walk
      leading = prelude.concatMap (missing: map (key: { inherit key missing; }) reversed.${missing}) (
        missingFrom "dependents" nodes reversed
      );
    in
    builtins.seq (identifier "dependents" targetId) (
      _settled "dependents" leading targetId (
        builtins.sort builtins.lessThan (
          builtins.filter (id: id != targetId) (reversed.${attrKey "dependents" targetId} or [ ])
        )
      )
    )
  );

  # Single-target reverse reachability via reverse traversal (this library's own; the
  # Arntzenius 2016 attribution that stood here is withdrawn — see the file header).
  # Θ(n + E) to build the reverse index — it reads every node's out-edges — once per ACCESSOR
  # application, then per target a C-level BFS
  # over that index costing
  #   Θ( Σ_{u ∈ reach⁻ targetId} (1 + indeg u) )
  # because `traverse.reachableFrom`'s operator re-reads the index at every visit, and in the
  # reversed graph a node's out-degree IS its forward in-degree. So this is O(reachable) only
  # where in-degree is bounded, and Θ(n²) on a complete DAG.
  # Much faster than `dependents` for single-target queries on large graphs.
  #
  # ★ THE INDEX BINDS ABOVE `targetId`. It is a function of the accessor alone,
  # so `dependentsOf acc` held across K targets builds one index, where a binding under the target
  # built K: gen-memo's multi-seed sites and gen-merge's warm verdict, `concatMap (dependentsOf acc)
  # seeds`, were quadratic in the seeds for that reason alone. A single application costs what it
  # did, the identifier is still checked before the index is read, and the index stays an unforced
  # thunk until the first walk. The sharing is per APPLICATION, not per accessor: re-applying the
  # door per target, `map (t: dependentsOf acc t) targets`, still builds one index per target.
  # RETENTION: holding the closure `dependentsOf acc` can retain its index for as long as the
  # closure is held, not only for one target's walk.
  #
  # ★ AND IT DELIBERATELY DOES NOT HOIST THE ACCESSOR, which is the same decision `cycles` and
  # the partition arms make in the other direction. Hoisting (`traverse.hoistEdges`) builds a Θ(n)
  # SPINE over the whole node set up front; this surface makes exactly ONE closure, so there is no
  # second traversal to spread that spine over. It is not the unreached EDGES that are paid for —
  # the spine's values are unforced thunks, so a node the walk never reaches never has its edges
  # read — it is the spine itself, one entry per node whether or not the node is visited.
  # Measured as a required negative cell in `ci/bench/cost-classes.nix` (`dependentsOf` against
  # `dependentsOfHoisted`): the margin is 3n + 1 attrsets on `chain` and `fleet`, 3n on `cycle` and
  # 2n + 2 on `complete`, exact at every n measured — 2 to 3 allocations per node, FLAT IN n on
  # every shape and independent of E, which is what says it is the spine. `complete` is the
  # discriminator: nothing there is outside the cone, so an unreached-edges account predicts no
  # margin at all, and the margin is still 2n + 2.
  # Bound by the door's name, so `impactOf` below refuses a non-identifier under its own.
  _dependentsOfAs =
    who:
    { edges, nodes, ... }:
    let
      reverseIndex = _reverseIndex who { inherit edges nodes; };
      toKey = attrKey who;
      revEdges = id: reverseIndex.${toKey id} or [ ];
      # bound here with the index, so a held application walks to the missing names once
      leading = _leadingTo who (missingFrom who nodes reverseIndex) revEdges;
      nothingMissing = leading == [ ];
    in
    targetId:
    builtins.seq (identifier who targetId) (
      if nothingMissing then
        builtins.sort builtins.lessThan (
          traverse.threaded.reachableFrom "reachableFrom" { edges = revEdges; } targetId
        )
      else
        _settled who leading targetId (
          builtins.sort builtins.lessThan (
            traverse.threaded.reachableFrom "reachableFrom" { edges = revEdges; } targetId
          )
        )
    );
  dependentsOf = accessorDoor "dependentsOf" [
    "edges"
    "nodes"
  ] (_dependentsOfAs "dependentsOf");

  # Reverse-reachability cone of targetId with an early cutoff: a node's own dependents are
  # descended into only when `prune node` is true. A pruned node is still included (it was
  # reached) but is not expanded.
  #
  # ★ THAT CUTOFF IS EXPRESSIBLE IN `genericClosure`, AND IS EXPRESSED IN IT. Inclusion and
  # expansion are two separate moments: a node enters the closure when its PARENT emits it,
  # and the operator runs on it only afterwards. So an operator returning `[ ]` for a pruned
  # node INCLUDES that node and does not EXPAND it, which is precisely the early-cutoff stop.
  # The C-level done set is the cycle guard, and it subsumes both the visited attrset and the
  # `unique` a hand-rolled level walk needs on its seeds.
  # Reduces to `dependentsOf` when `prune = _: true`, and inherits the operator's cost law in
  # that limit: Θ(n + E) for the reverse index, then Θ( Σ_{u ∈ expanded} (1 + indeg u) ) over
  # what `prune` admits — a pruned node is reached without paying its in-degree — and NO
  # accumulator term, because there is no accumulator to copy. The index binds at the accessor
  # application, as `dependentsOf`'s does: a held `dependentsFrontier acc` shares one index across
  # targets, a per-target re-application rebuilds it, and the held closure can retain it.
  dependentsFrontier = accessorDoor "dependentsFrontier" [ "edges" "nodes" ] (
    { edges, nodes, ... }:
    let
      reverseIndex = _reverseIndex "dependentsFrontier" { inherit edges nodes; };
      toKey = attrKey "dependentsFrontier";
      revOf = id: reverseIndex.${toKey id} or [ ];
      missing = missingFrom "dependentsFrontier" nodes reverseIndex;
      nothingMissing = missing == [ ];
    in
    targetId: prune:
    let
      keyed = map (k: {
        key = k;
      });
      pr = callableAt "dependentsFrontier" "prune" "a bool" prune;
      expands =
        id:
        let
          b = pr id;
        in
        if builtins.isBool b then b else badResult "dependentsFrontier" "prune" (renderId id) "a bool" b;
      follow = id: if expands id then revOf id else [ ];
      reached = builtins.genericClosure {
        startSet = keyed (follow targetId);
        operator = item: keyed (follow item.key);
      };
    in
    builtins.seq (identifier "dependentsFrontier" targetId) (
      # Stopped at the target, the answer is empty and no edge is read.
      if !expands targetId then
        [ ]
      else if nothingMissing then
        builtins.sort builtins.lessThan (
          builtins.filter (id: id != targetId) (map (item: item.key) reached)
        )
      else
        _settled "dependentsFrontier" (_leadingTo "dependentsFrontier" missing follow) targetId (
          builtins.sort builtins.lessThan (
            builtins.filter (id: id != targetId) (map (item: item.key) reached)
          )
        )
    )
  );

  # Reverse all edge directions, return new accessor set. Mokhov 2017 §5.2 Graph
  # Transpose: transpose flips the arguments of `connect` and leaves `overlay`
  # unchanged — direction is reversed, not erased. The law is scoped to `edges`
  # (the `connect` relation); `parent` is a separate containment dimension
  # `registry.mkGraph` builds from its own edge list, and `nodeData` is per-node
  # data — neither is part of the algebra transpose realises, so both carry
  # through UNCHANGED, the same way `overlay`/`nodes` does. They are ACCESSOR-RECORD fields (P2
  # rule 3, treatment C), read off the open record when it carries them and defaulted when it does
  # not, so a caller composing transpose over a bare `{ edges; nodes; }` accessor (no
  # containment/data dimension in play) keeps working. P2 does not reshape this door
  # (the row's options split would drop a carried `parent`/`nodeData` silently, so the row is
  # held at its shape for a ruling); only its form changes, to a door over the open record.
  # The reversed edges' TARGETS are the forward map's keys, so a name carrying string context
  # comes back as its text; `directDependents` answers the same question with the original kept.
  # A missing name refuses every edge read, its own included: it may point at any node, so no
  # reversed list is known to be whole. `nodes` still answers.
  transpose = accessorDoor "transpose" [
    "edges"
    "nodes"
  ] (_transposeAs true);
  # Unchecked: the partition arms reverse through it, and their finisher checks the domain.
  transposeCore = _transposeAs false;
  _transposeAs =
    checked:
    args@{ edges, nodes, ... }:
    let
      parent = args.parent or (_id: null);
      nodeData = args.nodeData or (_id: { });
      mat = edgeMaps.threaded.materialize (within "transpose" "materialize") { inherit edges nodes; };
      rev = _transposeMat "transpose" mat;
      toKey = attrKey "transpose";
      missing = if checked then missingFrom "transpose" nodes rev else [ ];
      m = builtins.head missing;
    in
    {
      edges =
        id:
        if missing == [ ] then
          rev.${toKey id} or [ ]
        else
          unsettled "transpose" (builtins.head rev.${m}) m "whether ${renderId m} points at ${renderId id}";
      inherit nodes parent nodeData;
    };

  # Co-SCC predicate: are u and v in the same strongly connected component? canReach-backed
  # and single-pair. Each probe stops expanding at ITS OWN target, so what it materializes is
  # its start's closure less the sub-closure that target dominates — DOMINATES IN THE DIRECTED
  # SENSE, with respect to that probe's own source: the nodes every directed path from the
  # source runs through the target to reach. What decides how much a probe saves is therefore
  # that dominator relation, not membership of the same component, and it is asymmetric — the
  # two probes of one pair generally save different amounts. Where the target dominates
  # nothing the probe still covers the start's whole reachable set. The whole-graph closure is
  # avoided either way. u == v handles an acyclic node, which cannot reach itself.
  #
  # ★ SCOPE — AN EXPORT-ONLY SURFACE, AND SO IS THE PROBE IT RIDES ON. Nothing in `lib/` calls
  # `coScc`. The partition arm below decides co-SCC from its own materialized closure through
  # `coSccPair`, a separate local binding that only reads like this name. And `coScc` is in turn
  # `canReach`'s ONLY caller in `lib/`, so the pair is reachable from outside the library and
  # from nowhere inside it — no internal path pays the two probes.
  # ⇒ THE PER-PAIR DOUBLE-`canReach` COST IS THE CALLER'S TO PRICE, against its own call pattern.
  # This surface owes no cost claim of its own: there is no in-library caller to owe one to, and
  # no bench arm prices it. A caller probing many pairs re-materializes BOTH closures at every
  # pair, and wants `transitiveClosure` or a `condensation` record held once instead.
  #
  # Given `nodes`, it is `settled-walks.nix`'s: the two probes are combined, so either one settling
  # `false` answers `false` even when the other cannot be settled.
  coScc = accessorDoor "coScc" [ "edges" ] (
    args@{ edges, ... }:
    if args ? nodes then
      (import ./settled-walks.nix { inherit prelude; }).coScc edges args.nodes
    else
      u: v:
      builtins.seq (identifier "coScc" u) (
        builtins.seq (identifier "coScc" v) (
          let
            canReach = traverse.threaded.canReach (within "coScc" "canReach") { inherit edges; };
          in
          (u == v) || (canReach u v && canReach v u)
        )
      )
  );

  # ── PARTITION ARM: THE CLOSURE CONSTRUCTION, PUBLISHED BY NAME ──
  # An arm of the partition front door (`condensation`, `lib/partition.nix`), not the door:
  # u and v are co-SCC iff each reaches the other, decided here by materializing the whole
  # transitive closure and asking it. The door is an unconditional alias for the
  # forward–backward arm (`condensation = fbNode`, `lib/partition.nix`) instead;
  # a caller whose correctness depends on THIS construction answering binds this name.
  # Tarjan's single DFS is a sibling arm, `lowlink` (`lib/partition.nix`), not this one. What
  # rules out the RECURSIVE formulation of that DFS is recursion itself — ADR-0022 makes
  # non-recursive SCC detection a binding constraint, and the evaluator's call-depth ceiling ends
  # a self-applying step with an uncatchable `max-call-depth exceeded` — and `lowlink` removes it
  # by stepping the DFS as one `genericClosure` loop over a persistent map, at Θ((n + m) · log₈ n).
  # `lib/partition.nix`'s header carries the full account.
  #
  # COST is the CLOSURE-CLASS cost shared with `dependents`/`transitiveReduction` —
  # SUPER-QUADRATIC and shape-dependent, not O(n²). The closure callers measure as ONE
  # curve on `list.elements`, so do not quote a figure here that the siblings do not carry:
  # `ci/bench/cost-classes.nix`. `transitiveReduction` leaves that curve on graphs whose
  # every node has out-degree <= 1, where its shared closure is never forced (README's
  # note); the closure below is always forced, so no such carve-out applies here.
  #
  # ★ AND IT HAS A REAL CEILING THE OTHER ARMS DO NOT: the closure is a CAPPED fixpoint, so
  # it returns iff the fixpoint's iteration cap is at least the graph's diameter and throws
  # otherwise. The throw names THIS surface and the diameter it could not reach, which it may
  # because the closure's step is monotone on the subset order by construction and so has no
  # other way to reach the cap (`fixpoint.nix`, `closureOf`). The ceiling itself is unchanged
  # and is the standing difference between this arm and the forward–backward pair, which is
  # why the door does not default here.
  #
  # ★ THIS ARM COMPUTES A TAG MAP AND NOTHING ELSE. Everything past it — the member lists,
  # the quotient's edges, `bottomUp` and `depth` — is the SHARED FINISHER's, called here by
  # name (`partition.condensationOf`). That is what makes "every arm returns the same record"
  # a property of the CONSTRUCTION rather than of the cells that check it: an arm that
  # finished its own record would agree with its siblings only for as long as someone kept
  # three copies in step. The closure this arm is named for is spent on the PARTITION; a
  # second closure over the quotient is not needed to order it, and it would put the capped
  # fixpoint's ceiling on the result of every arm rather than on this one.
  # (Tarjan 1972, Lemma 9 for SCCs; Mokhov 2017 §4.6 Preorders and Equivalence Relations
  # for the quotient-graph idiom — a condensation is the quotient by the co-SCC equivalence.)
  condensationClosure = fp.cores.closureClassDoor "condensationClosure" (
    o:
    args@{ edges, nodes, ... }:
    let
      # The closure class by name (`fixpoint.nix`, `closureOf`): the ceiling below is this
      # arm's, and its refusal says so.
      closure = fp.cores.closureOf "condensationClosure" o args;
      toKey = attrKey "condensationClosure";
      keyedAttrs' = keyedAttrs "condensationClosure";
      # O(1) membership (mirrors transitiveReduction's closureSets) → O(n²), not O(n³).
      closSets = prelude.mapAttrs (_: ts: keyedAttrs' ts (_: true)) closure;
      reaches = u: v: (closSets.${toKey u} or { }) ? ${toKey v};
      # A cyclic node's closure includes itself; an acyclic node's does not, so the
      # u == v case is required to make every node co-SCC with itself.
      coSccPair = u: v: (u == v) || (reaches u v && reaches v u);
      repOf = keyedAttrs' nodes (
        n: builtins.head (builtins.sort builtins.lessThan (builtins.filter (m: coSccPair n m) nodes))
      );
    in
    partition.threaded.condensationOf (within "condensationClosure" "condensationOf") {
      inherit edges nodes;
    } repOf
  );

  # Impact analysis alias (uses efficient single-target path).
  impactOf = accessorDoor "impactOf" [
    "edges"
    "nodes"
  ] (_dependentsOfAs "impactOf");

  # `coneRank` used to live here. It is an ORDERING surface — it emits an order, and it now
  # takes its warming order from the ordering arm by name — so it lives with the ordering
  # family in `lib/order.nix`. The export set is unchanged: `lib/default.nix` merges both.

  # DIRECT reverse-adjacency (full map) — the public face of _reverseIndex.
  # DIRECT (immediate dependents), in contrast to dependentsOf's TRANSITIVE closure.
  # The question is which LISTED nodes name an id, and the listed edges settle that whatever a
  # missing name leads to, so neither read refuses one.
  directDependents = accessorDoor "directDependents" [ "edges" "nodes" ] (
    { edges, nodes, ... }: _reverseIndex "directDependents" { inherit edges nodes; }
  );
  # The index binds at the accessor application, as `dependentsOf`'s does: a held
  # `directDependentsOf acc` reads one index across targets, a per-target re-application rebuilds
  # it, and the held closure can retain it.
  directDependentsOf = accessorDoor "directDependentsOf" [ "edges" "nodes" ] (
    accessor:
    let
      reverseIndex = _reverseIndex (within "directDependentsOf" "directDependents") accessor;
    in
    id:
    builtins.seq (identifier "directDependentsOf" id) (
      reverseIndex.${attrKey "directDependentsOf" id} or [ ]
    )
  );
in
{
  # The unchecked cores, for another file's internal callers (P2 §p2.3.2). Not published.
  cores = {
    inherit transposeCore;
  };
  inherit
    dependents
    dependentsOf
    dependentsFrontier
    transpose
    impactOf
    condensationClosure
    coScc
    directDependents
    directDependentsOf
    ;
}
