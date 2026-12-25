# Ordering — the one ordering front door for the gen ecosystem, plus the
# home-manager-style DAG entry constructors (before/after) layered on top of it.
#
# THEORY: `topoOrderKahn` is A. B. Kahn's algorithm (1962, "Topological sorting of large
# networks", CACM 5(11)) — indegree over the dependency relation, a ready set of
# indegree-zero nodes, and the residual-emptiness check for cycles. This is A. B. Kahn
# 1962, NOT Gilles Kahn 1974 (KPN, cited in preorder.nix for the lazy accessor pattern):
# a different author and a different result. `topoOrder` is the DOOR over it, and it SELECTS:
# a second arm answers wherever a checked certificate proves that the order it returns is the
# ONLY topological order the graph has, which is the one condition under which the two arms
# cannot be told apart from outside. The arm keeps its own name, so a caller whose correctness
# depends on which algorithm answers binds `topoOrderKahn` (see its comment) and a caller who
# needs only the order binds the door. `entry*`/`phaseOrder` are the home-manager
# dag idiom (generalized strings-with-deps) expressed over it, absorbing what
# gen-dispatch's dag.nix used to own so gen-dispatch can be the pure dispatch STEP.
#
# EDGE DIRECTION, stated once and shared by every surface in this library:
# `edges u ∋ v` means "u DEPENDS ON v" (consumer → producer). An ordering is therefore
# producers-first: a node is emitted only after everything it depends on. `coneRank`,
# `condensation.bottomUp`, `dependentsOf` and `reachableFrom` all read the accessor this
# way, and callers that build their own accessor (gen-vars) do too.
#
# COST: this header prices THE KAHN ARM, which is what the door answers with wherever its
# certificate does not admit. The certificate's own price is at its comment below: it is Θ(n)
# allocation on top of the accessor read the door already owes, and on a graph it admits none
# of the terms below are reached at all — measured on the dense total order at n = 2000, the
# door allocates 2.010 `list` elements per edge net of the fixture against this arm's 10.04.
# Building the reverse index and the indegree map is O(n + E) via groupBy; the loop
# performs exactly E decrements. What the loop ALLOCATES is a separate question from what it
# computes, and in a language whose only aggregate update is a whole-value copy it is the
# larger one: a step that appends to a vector or updates an attrset pays the size of the
# whole thing. Both loop-carried aggregates are therefore held in shapes that pay their
# UPDATE rather than their SIZE — the emitted sequence as a numerical representation and the
# indegree map as a residue over a rebuilt base, each argued where it is built below.
# The residual is min-extraction over the ready set, which a priority queue makes O(log m) at
# m live nodes — and pure Nix CAN express one. A persistent
# priority queue with O(log m) worst-case merge and delete-min does not require mutation:
# leftist heaps (Crane 1972; Knuth, TAOCP vol. 3 §5.2.3), skew heaps (Sleator & Tarjan 1986)
# and pairing heaps (Fredman, Sedgewick, Sleator & Tarjan 1986) are all purely functional,
# and Okasaki (*Purely Functional Data Structures*, 1998, §3.1) takes exactly this substrate
# restriction as its subject. The ready set here is a leftist heap, so the loop's ready-set
# term is Θ(n log n); holding it as a sorted array instead costs Θ(n²), because every arrival
# rebuilds the unconsumed residue and re-sorts it. ★ The absence of a mutable heap was once
# also the reason the partition gave for having no Tarjan arm. It was not a bound there either:
# Tarjan's DFS is the `lowlink` arm (`lib/partition.nix`), its stack and index map persistent,
# and its recursion stepped by one `genericClosure` loop.
# The floor: emitting the ready set in min-key order under a caller-supplied comparator sorts
# that set, so the loop inherits the comparison-sorting bound of Ω(m log m) comparisons. The
# heap attains it, and no comparison-based container beats it without changing the ARM's
# min-key discipline — the arm's contract, not the door's (the door's pick is declared and not
# normative, stated at `topoOrder` below).
# The loop is driven by a bounded iteration over the key list, so its EVALUATOR FRAME cost
# is constant in n — a self-applying step spends one frame per node, which caps ordering at
# the interpreter's call depth with an abort no caller can catch. Cost is the only bound on
# the ordering surface; there is no size at which it declines.
# The CYCLE path is deliberately not derived from the Kahn residual — a residual knows
# only THAT nodes went unemitted, not which cycles they form — so it costs a `partition.cycles`
# call PLUS a PARTITION call, and it runs only on a CYCLIC graph. Both terms are
# `partition.lowlink`, Tarjan's DFS iterated, bound by name below: `cycles` is read off that
# arm's tag map, and the report reads the tag map again for `sccOf`. So the report runs the arm
# twice — a 2× constant on the `ok = false` path only, kept so the cyclic predicate has one
# definition — and is Θ((n + m) · log₈ n) as a whole. It is NOT the closure construction, and
# the difference is the whole cost story here. The guard used to be per-node self-reachability,
# Θ(Σ_v |reach⁺ v|), quadratic in the size of one large component; README's `topoOrderKahn`
# cost row carries the figures (`ci/bench/cost-classes.nix`, arm `topoOrderKahn`).
# ★ THE SURFACE THAT IS SUPER-QUADRATIC IS THE CLOSURE, AND IT IS NOT ON THIS PATH: reaching
# the same partition through `condensationClosure` instead is exponent 2.93 on `list` over the
# same k and 2.97 on `sets`, while `nrLookups` sits a full exponent below both at 1.88. The
# closure's round schedule is repeated squaring, so its round count is the LOGARITHM of the
# diameter while the work inside a round is not — and the per-round map reads therefore fall
# away much faster than the allocation does. The three axes are not interchangeable here and a
# single-axis budget still picks the wrong class, a different wrong one than the two-exponent
# spread this note used to record. At k = 200 that is 26,050,421 against this path's 406,205,
# a factor of 64. A cost claim about ordering-on-a-cycle that cites the closure is citing a
# surface this door stopped calling.
# Ordering succeeds or it REPORTS: `topoOrder` returns `ok = false` with the cycles on a cyclic
# graph and does not throw for one — `phaseOrder` is the layer that throws. The expensive
# analysis is on the way out either way.
{ prelude }:
let
  inherit (import ./key.nix { inherit prelude; } "gen-graph")
    attrKey
    badResult
    callableAt
    renderId
    edgesAccessor
    keyedAttrs
    notEdgeList
    say
    ;
  global = import ./global.nix { inherit prelude; };
  partition = import ./partition.nix { inherit prelude; };
  inherit (import ./settled.nix { inherit prelude; }) listedSet notListed unsettled;

  inherit (prelude) door;
  # An entry's two name lists are of one sort, so `entryBetween` takes them as ONE record whose
  # field names say which is which (P2, R7 (b)): `entryBetween { before; after; }`.
  mkEntry = before: after: { inherit before after; };
  entryBetween = door {
    name = "gen-graph.entryBetween";
    required = [
      "before"
      "after"
    ];
    open = true;
  } (r: mkEntry r.before r.after);
  entryAnywhere = mkEntry [ ] [ ];
  entryAfter = after: mkEntry [ ] after;
  entryBefore = before: mkEntry before [ ];

  # topoOrder { keyOf ? id; lessThan ? builtins.lessThan } { nodes; edges; ... }
  #   => { ok = true; order = [ node ]; } | { ok = false; cycles = [ [ node ] ]; }
  #
  # ── WHAT THE DOOR PROMISES (ADR-0009 as amended) ──
  # (1) TOPOLOGICALITY — PROMISED. `ok = true` carries a linear extension of the dependency
  #     relation: every node is emitted after everything it depends on.
  # (2) PERMUTATION-INDEPENDENCE — PROMISED while `lessThan` is a strict total order on distinct
  #     keys: the order is a function of the node set, the edges, `keyOf` and `lessThan`, and
  #     never of the `nodes` list's permutation (scoped at `keyOf` below).
  # (3) WHICH LINEAR EXTENSION — DECLARED AND PINNED, NOT NORMATIVE. Among the orders (1) and (2)
  #     admit, the door answers with the Kahn arm's pick, the smallest ready key under `lessThan`
  #     taken globally; the cells that pin it carry `change-detector` in their name and are not a
  #     contract, re-baselined deliberately. ADR-0009's ruled default flip to the rank recurrence
  #     moves it. A consumer whose value depends on the order among incomparable nodes declares
  #     that order itself, as edges, rather than inheriting this one. `lessThan` is thereby not
  #     promised to order an antichain: its promised role is canonicity, (2). The owner's reading
  #     (2026-08-19) and the premise it rests on (OPEN 4.A, 2026-08-05: "a pinned,
  #     DECLARED order — not one specific order") are the basis.
  # `topoOrderKahn` is outside (3): it is the named algorithm, and its ready discipline is the
  # arm's own, stated at `step` and pinned by the cells that bind the arm by name.
  #
  # OPTIONS FIRST, THEN THE GRAPH (the options-first order and the open data
  # record are owner-ruled). Both steps are doors (P2,
  # `prelude.door`). The options set is CLOSED: an unknown option is refused by name, catchably,
  # when `topoOrder opts` is formed. The graph record is OPEN: an accessor record carrying more
  # than `nodes` and `edges` — a gen-product pgraph's `parent`, `nodeData`, `product` — is ordered
  # as it stands, and that width is lawful (ADR-0012 as amended); a record that is not an attrset,
  # or that lacks `nodes` or `edges`, is refused by name at its own application.
  # ★ AN OPTION WRITTEN ON THE GRAPH RECORD IS IGNORED, not refused — the price of an open record
  # (owner-ruled). The misplaced-option guard (`optionsStep`) is wired where P2 moved an
  # option OFF a record, so a caller's unmigrated call cannot drop it silently; these options were
  # never on the graph record (they come first), so no such call exists here.
  #
  # NON-THROWING on a cycle: the consumers that drove this shape build their own diagnostic
  # from the cycle set (gen-pipe named the channels and the operators; gen-edge named the
  # (target, channel) chain), so a front door that throws first denies them the material.
  # Both of those libraries retired under ADR-0010 §3 and their materialization is gen-view's
  # now, which reaches this arm through `accumulatorOrder`; the requirement outlived them
  # because it is about what a cycle report has to carry, not about who asked for it.
  # `phaseOrder` below is the throwing convenience layer for callers that want one.
  #
  # `keyOf` projects a node to its STRING identity, which is also its tie-break key. It
  # admits node values that are not themselves strings — gen-edge ordered edge RECORDS by
  # a canonical sort key — and it is what makes the tie-break caller-supplied: ordering
  # incomparable nodes by a frozen key is what makes an ordering a pure function of the
  # node SET rather than of the input permutation — SCOPED to the precondition stated next:
  # while `lessThan` is a strict total order on distinct keys. Off that precondition the
  # claim is false, not merely weaker — the same node set and edges, differing only in the
  # `nodes` list permutation, can emit different (both valid) orders; `lessThan` orders
  # those keys, so a caller wanting a different tie-break over the same identities supplies
  # it there.
  #
  # `lessThan` must be a STRICT TOTAL ORDER on distinct keys — a PRECONDITION, and the one
  # place this library documents a requirement instead of refusing by name. The ready set is
  # a heap, and a heap is not stable, so a comparator that is not a strict total order can
  # separate this ordering from the one a stable whole-array sort would produce. Keys are
  # distinct by construction (`collisions` below refuses the rest). A guard is not available
  # at an acceptable cost: establishing totality of a caller-supplied comparator means
  # exercising it on every pair, Ω(m²) comparisons — asymptotically worse than the quadratic
  # the heap removes, and paid on every call including the overwhelming majority whose
  # comparator is `builtins.lessThan`. Recorded with its reason so it is not re-proposed as a
  # missing check.
  #
  # A `keyOf` output that is not a string, two nodes sharing a key, and an edge naming a
  # node outside `nodes` are all REFUSALS BY NAME. Each would otherwise reach `genAttrs`
  # or the indegree map and either abort with a type error that `tryEval` cannot catch,
  # or — worse — silently merge two nodes / report a phantom cycle.
  #
  # ── THE ARM, PUBLISHED BY NAME ──
  # This binding is the ordering ARM — A. B. Kahn 1962, the algorithm the header names —
  # and it is exported under its own name beside the front door, which today delegates to
  # it and to nothing else. The name is not decoration. A caller that must have THIS
  # algorithm cannot express that requirement through a front door whose default is a
  # separate decision, and `coneRank` is such a caller: it warms its memo map in a
  # topological order, so if it took that order from the front door, a default answering
  # with the rank recurrence would make the rank recurrence call itself. Binding the arm by
  # name is non-circular whatever the door defaults to.
  #
  # The door keeps the door's obligations — a default lives there, and a selection between
  # arms would be expressed there. The arm keeps the algorithm's: whoever calls
  # `topoOrderKahn` gets indegrees, a ready set and the residual cycle check, by name.
  # `gated` is the DOOR'S decision, threaded rather than duplicated: both public names below
  # are this one binding, so the certificate reads the same `rawDepsOf` the refusal cascade
  # already forced and nothing is computed twice. With `gated = false` the conjunction in
  # `routed` short-circuits before `degRaw`, so the ARM does not evaluate one binding of the
  # certificate — it is not merely unused there, it is unreached.
  # `who` is the published name the caller invoked, and every refusal below names it.
  topoOrderDoor =
    who: gated:
    let
      options = door {
        name = "gen-graph.${who}";
        next = graphSpec;
        optional = [
          "keyOf"
          "lessThan"
        ];
      } (o: graph (topoOrderBody who gated (o.keyOf or (node: node)) (o.lessThan or builtins.lessThan)));
      # `keyOf` / `lessThan` on the graph record are refused by name (G10): an accessor value can
      # carry a `keyOf` of its own (gen-view's `accumulatorRelation`), which the open record would
      # otherwise admit and never read.
      graphSpec = {
        name = "gen-graph.${who}";
        required = [
          "nodes"
          "edges"
        ];
        open = true;
        optionsStep = options;
      };
      graph = door graphSpec;
    in
    options;

  topoOrderBody =
    door: gated: keyOf: lessThan:
    { nodes, edges, ... }:
    let
      kf = callableAt door "keyOf" "a string" keyOf;
      lt = callableAt door "lessThan" "a bool" lessThan;
      toKey = attrKey door;
      keyedAttrs' = keyedAttrs door;
      notLessBool =
        a: b: badResult door "lessThan" "on the keys ${renderId a} and ${renderId b}" "a bool";
      # a comparator is applied one key at a time, so its first application must return a function
      notLessFn =
        a: badResult door "lessThan" "on the key ${renderId a}" "a function from a key to a bool";
      keyed = prelude.imap0 (i: node: {
        inherit i node;
        key = kf node;
      }) nodes;
      keys = map (k: k.key) keyed;

      # ── refusals, in the order that makes each one's own check safe to run ──
      # `builtins.isString` first: every later check indexes an attrset by the key, and a
      # non-string attribute name is the uncatchable abort this whole guard exists for.
      nonString = builtins.filter (k: !builtins.isString k.key) keyed;
      keySet = keyedAttrs' keys (_: true);
      byKey = builtins.groupBy (k: toKey k.key) keyed;
      collisions = builtins.filter (g: builtins.length g > 1) (prelude.mapAttrsToList (_: g: g) byKey);
      nodeOf = prelude.mapAttrs (_: g: (builtins.head g).node) byKey;
      e = edgesAccessor door edges;
      rawDepsOf = keyedAttrs' keys (
        k:
        let
          node = nodeOf.${toKey k};
          es = e node;
        in
        if builtins.isList es then map kf es else throw (notEdgeList door node es)
      );

      # ── THE CERTIFICATE-GATED ARM ──
      # A second arm behind this door, reached only where it can be PROVEN to answer exactly what
      # the Kahn loop below would have answered. It exists because Kahn's algorithm needs a
      # REVERSE INDEX — who to decrement when a node is emitted — and on a graph whose edge count
      # is Θ(n²) that index, plus the emission loop over it, IS the cost: measured on the total
      # order at n = 2000, the reverse index is 4.00 `list` elements per edge and the loop a
      # further 2.03, against a whole-door constant of 10.04 per edge net of the fixture. Neither
      # term is reachable from the forward accessor alone, and this arm builds neither.
      #
      # It reads `rawDepsOf` and stops there: the dedup below is not needed, because a repeated
      # dependency is verified twice and changes no verdict. So the arm sits ABOVE the dedup, the
      # reverse index, the indegree map, the heap and the loop — every pass but the accessor read
      # and the refusal cascade, which the door owes anyway.
      #
      # ORDER IDENTITY, and it is a PROOF rather than a measurement — which is what makes a second
      # arm admissible behind a door at all. `candValid` says every edge points strictly backwards
      # in `cand`; `candPos` is a bijection, keys being distinct because `collisions` above refuses
      # otherwise, so `cand` is a topological order AND the graph is acyclic — a cycle cannot
      # satisfy a strictly decreasing chain returning to itself. `candLinked` says each candidate
      # is a DEPENDENCY of its successor, so every topological order must place those two in that
      # order, and by transitivity must place the whole sequence in it. There is exactly one such
      # sequence. ⇒ WHERE THE GATE ADMITS, THE TOPOLOGICAL ORDER IS UNIQUE, so this arm returns
      # what the arm below returns, necessarily and at every index.
      #
      # The gate is what buys that, and it is not a formality: the same candidate emitted UNGATED
      # diverges from this door on 1,990 of 2,000 positions on a fleet-shaped graph, and on a
      # chain whose keys descend with depth it is not a topological order at all. Both arms stay
      # correct where they differ — only this door's ANSWER is pinned, which is why the gate is a
      # certificate and not a heuristic.
      #
      # The gate is total and refuses cheaply. It rejects on the first incomparable adjacent pair,
      # so a shape it cannot serve pays 2n−1 `list` elements and n `sets` elements and nothing
      # that grows with E — measured on every rejected shape, the dense ones included. ★ A caller
      # supplying a `lessThan` that is not a strict total order — the one precondition this door
      # documents and cannot afford to check — can only produce a candidate the gate REJECTS. It
      # cannot produce a wrong answer here, which is the one place that precondition is guarded.
      #
      # THEORY: A. B. Kahn 1962 is the arm below and is unchanged. This one is a comparison sort
      # under a degree comparator plus a checked witness, and the uniqueness argument above is
      # self-contained: it cites nothing because it needs nothing.
      degRaw = prelude.mapAttrs (_: ds: builtins.length ds) rawDepsOf;

      # (1) THE CANDIDATE — ascending (out-degree, key). Distinct keys make this a strict total
      #     order, so `builtins.sort` is exact and allocates one n-element list.
      cand = builtins.sort (
        a: b:
        if degRaw.${toKey a} == degRaw.${toKey b} then
          (
            let
              h0 = lt a;
              h = if builtins.isFunction h0 then h0 else (prelude.applicability h0).head;
              r = h b;
            in
            if h == null then
              notLessFn a h0
            else if builtins.isBool r then
              r
            else
              notLessBool a b r
          )
        else
          degRaw.${toKey a} < degRaw.${toKey b}
      ) keys;
      candPos = builtins.listToAttrs (
        prelude.imap0 (i: k: {
          name = toKey k;
          value = i;
        }) cand
      );

      candN = builtins.length cand;

      # (2) THE LINKAGE WITNESS — n-1 membership scans, ALLOCATION-FREE, short-circuiting on the
      #     first failure. Consecutive candidates are DIRECTLY linked, which forces the order and
      #     is therefore the UNIQUENESS witness.
      #     ★ COST IS O(Σ|deps|), NOT Θ(n): `builtins.elem` walks the dependency LIST, so the
      #     bound is Θ(n) when the linking predecessor is early in it and Θ(E) worst case when it
      #     is last. The three allocation axes cannot see the difference — R§4.6.
      candLinked = builtins.all (
        i: builtins.elem (builtins.elemAt cand i) rawDepsOf.${toKey (builtins.elemAt cand (i + 1))}
      ) (builtins.genList (i: i) (if candN == 0 then 0 else candN - 1));

      # (3) THE CERTIFICATE — Θ(E) lookups, allocation-free. Every edge points strictly backwards.
      #     Validity over a total position map is ALSO the acyclicity proof.
      candValid = builtins.all (
        k: builtins.all (d: candPos.${toKey d} < candPos.${toKey k}) rawDepsOf.${toKey k}
      ) keys;

      routed = gated && candLinked && candValid;
      dangling = builtins.filter (d: !(builtins.isString d) || !(keySet ? ${toKey d})) (
        prelude.concatMap (k: rawDepsOf.${toKey k}) keys
      );

      refusal =
        if nonString != [ ] then
          let
            bad = builtins.head nonString;
          in
          "keyOf returned a non-string key (type ${builtins.typeOf bad.key}) for the node at "
          + "index ${toString bad.i}; ordering keys must be strings"
        else if collisions != [ ] then
          let
            g = builtins.head collisions;
          in
          "key ${builtins.toJSON (builtins.head g).key} names ${toString (builtins.length g)} nodes "
          + "(indices ${builtins.toJSON (map (k: k.i) g)}); ordering keys must be unique"
        else if dangling != [ ] then
          let
            d = builtins.head dangling;
          in
          "edge target ${
            if builtins.isString d then builtins.toJSON d else "of type ${builtins.typeOf d}"
          } is not in nodes"
        else
          null;

      # ── Kahn 1962 ──
      # An edge SET, so a repeated dependency counts once: `genAttrs` collapses duplicate
      # names, and an indegree that counts an arc the decrement only pays once would
      # never reach zero.
      depsOf = prelude.mapAttrs (_: ds: builtins.attrNames (keyedAttrs' ds (_: true))) rawDepsOf;
      # Reverse index — the pick's successors, the only indegrees a pick may touch.
      # Θ(|keys| + E): the concatMap visits every key, so a key with no deps still costs its visit.
      dependentsOf = prelude.mapAttrs (_: es: map (e: e.value) es) (
        builtins.groupBy (e: e.name) (
          prelude.concatMap (
            k:
            map (d: {
              name = d;
              value = k;
            }) depsOf.${toKey k}
          ) keys
        )
      );

      indeg0 = prelude.mapAttrs (_: ds: builtins.length ds) depsOf;
      nodeCount = builtins.length keys;

      # ── the ready set: a leftist heap ──
      # `null | { k; l; r; rank; }`, where `rank` is the length of the right spine and the
      # LEFTIST INVARIANT is `rank l >= rank r` at every node, which bounds that spine at
      # O(log m). `mergeH` walks the two right spines and rebuilds them, so merge — and with
      # it insert (merge against a singleton) and delete-min (merge the root's two children)
      # — is O(log m) worst case. Crane 1972; Knuth, TAOCP vol. 3 §5.2.3; Okasaki, *Purely
      # Functional Data Structures* 1998 §3.1.
      #
      # Immutability is paid in PATH COPYING, not in asymptotics: no node is overwritten, so
      # each merge allocates one attrset per node on the spine walk it rebuilds, and n
      # inserts with n delete-mins allocate Θ(n log n) attrsets. That is the trade — Θ(n log n)
      # on the set axis for the Θ(n²) list allocation a rebuilt-and-re-sorted array pays. It
      # is an achieved upper bound, not a proven optimum.
      rankOf = h: if h == null then 0 else h.rank;
      mergeH =
        a: b:
        if a == null then
          b
        else if b == null then
          a
        else if
          (
            let
              h0 = lt b.k;
              h = if builtins.isFunction h0 then h0 else (prelude.applicability h0).head;
              r = h a.k;
            in
            if h == null then
              notLessFn b.k h0
            else if builtins.isBool r then
              r
            else
              notLessBool b.k a.k r
          )
        then
          mergeH b a
        else
          let
            r = mergeH a.r b;
            rl = rankOf a.l;
            rr = rankOf r;
          in
          if rl >= rr then
            {
              inherit (a) k;
              l = a.l;
              r = r;
              rank = rr + 1;
            }
          else
            {
              inherit (a) k;
              l = r;
              r = a.l;
              rank = rl + 1;
            };
      singleton = k: {
        inherit k;
        l = null;
        r = null;
        rank = 1;
      };
      insertAll = builtins.foldl' (h: k: mergeH h (singleton k));

      # ── the emitted sequence: a numerical representation ──
      # A Nix list is a VECTOR, so `emitted ++ [ pick ]` allocates a fresh k-element vector at
      # step k and recording an answer of size n costs Θ(n²). Prepending is not an escape —
      # `[ pick ] ++ emitted` copies exactly the same k+1 elements — and neither is a cons
      # chain, which trades the copy for an O(k) walk at every read. There is no O(1) append
      # in the substrate to reach for, so the accumulator has to stop being ONE list.
      #
      # THEORY: a NUMERICAL REPRESENTATION (Okasaki, *Purely Functional Data Structures* 1998
      # §9.1; §9.2.1 builds binary random-access lists from exactly this correspondence). The
      # sequence is held as RUNS whose lengths are the binary representation of the number of
      # nodes emitted, newest run first. Appending is then the INCREMENT of a binary counter:
      # prepend a one-element run, then carry while the low bit is set, each carry
      # concatenating the two equal-length runs at the front. An element is copied once per
      # carry it survives and no element survives more than ⌊log₂ n⌋ of them, so the loop
      # allocates Θ(n log n) in place of Θ(n²). The carry reads the COUNTER rather than
      # measuring the runs, which is the representation's whole point — the number is the
      # shape — and it is why the count is loop-carried rather than recovered at the end.
      # ★ The untouched runs are carried over by `tail`/`++`, which copy element POINTERS, and
      # NOT by a `genList` of `elemAt` — which allocates the same number of list cells but
      # makes each carried run a fresh indirection onto the previous list. Those indirections
      # compose: a run untouched for k carries is an `elemAt` chain k deep, and forcing it at
      # the end descends that chain, one evaluator frame per link. So the `genList` spelling of
      # this same function aborts with `error: stack overflow; max-call-depth exceeded` on a
      # chain of 8,000 nodes while returning correctly at 4,000. The bound is the evaluator's
      # CALL-DEPTH COUNTER, not the C stack, and the way to tell is to raise it: under
      # `--option max-call-depth 100000000` that same spelling returns correctly at 8,000,
      # 12,000 and 20,000, which an exhausted C stack would not do. The cost axis is identical
      # between the two spellings; only the sharing is.
      mergeRuns = rs: [ (builtins.elemAt rs 1 ++ builtins.head rs) ] ++ builtins.tail (builtins.tail rs);
      carryRuns = c: rs: if c - 2 * (c / 2) == 1 then carryRuns (c / 2) (mergeRuns rs) else rs;
      pushRun =
        c: rs: x:
        carryRuns c ([ [ x ] ] ++ rs);
      # Runs are newest-first and each run holds its own elements in emission order, so the
      # sequence is the runs reversed and concatenated — one pass over ⌊log₂ n⌋ + 1 runs.
      flushRuns =
        rs:
        let
          m = builtins.length rs;
        in
        prelude.concatLists (builtins.genList (i: builtins.elemAt rs (m - 1 - i)) m);

      # ── the indegree map: a residue over a base that is rebuilt, not rewritten ──
      # `indeg // genAttrs succs …` copies the WHOLE map at every step: Θ(n) allocated to
      # record |succs| decrements, Θ(n²) over the loop, and the map is n wide whether or not
      # the step touches two entries. The map is therefore split in two — a `base` that is not
      # rewritten, and a `residue` carrying only the nodes whose count has been decremented
      # and has NOT yet reached zero. A node enters the residue when one of its dependencies
      # is emitted and leaves it when its last one is, so where every indegree is one the
      # residue is empty at every step and the loop allocates nothing for it at all. A read is
      # the residue first and the base behind it.
      #
      # The residue alone is not enough, and the shape that breaks it is ordinary: a graph
      # that satisfies many nodes PARTIALLY and leaves them waiting carries a wide residue for
      # many steps, which is the same quadratic in a smaller font. So the residue is folded
      # back into the base — AMORTIZED REBUILDING (Overmars, *The Design of Dynamic Data
      # Structures*, 1983; Bentley & Saxe 1980 for the static-to-dynamic decomposition it
      # generalizes) — once carrying it has cost about what rebuilding costs. A residue `w`
      # wide costs ~w per step and took ~w steps to reach that width, so `w² ≥ n` is the point
      # where the two meet; that comparison IS the trigger, and no tuning constant enters,
      # because the balance is derived from the two costs rather than picked.
      #
      # ★ Amortized bounds do not survive PERSISTENT re-use of a structure's old versions —
      # Okasaki 1998 §5 makes that the objection to naive amortization in this setting. The
      # bound holds here because the loop is a fold: `iterateBounded` threads one state, every
      # version is consumed exactly once, and no step reaches back to an earlier one.
      #
      # The pick is the heap's root, which — WHILE `lessThan` IS A STRICT TOTAL ORDER ON
      # DISTINCT KEYS, the precondition stated at the header above — IS the minimum key under
      # `lessThan`, so the emitted order is the same greedy min-key sequence a sorted array
      # consumed by cursor produces: distinct keys make that minimum unique, and the two agree
      # element for element. Off that precondition BOTH steps fail, and distinctness rescues
      # neither — a comparator that is never true leaves every key vacuously minimal, so the
      # minimum is not unique, and a non-transitive one leaves no minimum at all and the root
      # has a key strictly below it. The heap then emits an order the array does not: five
      # independent nodes under `_: _: false` give `n0 n2 n3 n4 n1` against the array's
      # `n0 n1 n2 n3 n4`, both valid. Pinned by
      # `test-topo-heap-root-min-key-needs-total-lessThan`.
      step =
        st:
        if st.ready == null then
          st
        else
          let
            pick = st.ready.k;
            succs = dependentsOf.${toKey pick} or [ ];
            # Read each loop-carried field once per step rather than once per successor.
            base = st.base;
            residue = st.residue;
            dropped = keyedAttrs' succs (s: (residue.${toKey s} or base.${toKey s}) - 1);
            newly = builtins.filter (s: dropped.${toKey s} == 0) succs;
            waiting = builtins.filter (s: dropped.${toKey s} != 0) succs;
            entering = builtins.filter (s: !(residue ? ${toKey s})) waiting;
            satisfied = builtins.filter (s: residue ? ${toKey s}) newly;
            # The residue's width EXACTLY, maintained incrementally: `entering` is what this
            # step adds to the residue and `satisfied` what it removes, the two are disjoint,
            # and nothing else changes the key set — so the count needs no pass over the
            # residue. That is the point of maintaining it rather than asking: the obvious
            # spelling, `length (attrNames residue)`, is O(w) per step, which is exactly the
            # cost the residue exists to avoid. The exact count costs one membership test per
            # node the step decrements, i.e. O(E) over the whole loop.
            #
            # ★ It must count DISTINCT NODES and not DECREMENTS, and the difference is not a
            # rounding error. The trigger prices the residue's WIDTH: a residue `w` wide costs
            # ~w to carry per step AND took ~w steps to reach that width, which is what makes
            # `w² ≥ n` the point where carrying and rebuilding meet. Counting decrements
            # reaches the same number in ~w/d steps at out-degree d, so the rebuild's Θ(n)
            # amortizes against a d-th of the work the derivation assumed and folds fire with
            # no warrant. Measured on three shapes built to separate the two counts, one arm
            # against the other with only this line different: where every waiting node is
            # decremented exactly once the two are BIT-IDENTICAL on both allocation axes and
            # the exact count costs `n` extra lookups, nothing more; where each node waits on
            # eight producers the decrement count costs +4.8% / +8.4% / +15.3% of
            # `sets.elements` at n = 1,000 / 4,000 / 16,000, climbing with n; and on a driver
            # chain whose waiters are re-decremented at every step it moves the `sets`
            # exponent from 1.49 — E-linear, the floor for that shape — to 1.90, a factor of
            # 5.15 at n = 4,000, which is enough to put that shape BEHIND the whole-map copy
            # this residue replaced. PRODUCER: those three shapes are in no arm of
            # `ci/bench/cost-classes.nix`; they are recorded with the remedy spec in
            # `den-architecture`, `specs/2026-08-09-gen-graph-accumulator-remedies-spec.md`.
            width = st.width + builtins.length entering - builtins.length satisfied;
            fold = width * width >= nodeCount;
          in
          {
            # ★ The two branches build DIFFERENT THINGS, and neither builds the other's. A
            # fold discards the residue, so on a shape that folds at every step — a total
            # order does — spelling this as "rebuild the residue, then throw it away" pays a
            # `removeAttrs` over the whole residue per step for a value nothing reads. The
            # fold absorbs `dropped` directly instead, and it may: `dropped` carries the new
            # count for every successor, `residue` the older partial counts for everything
            # else, and a node left at zero is one whose dependencies are all emitted, so it
            # is never decremented again and the zero is never read.
            base = if fold then base // residue // dropped else base;
            residue =
              if fold then
                { }
              else if waiting == [ ] && satisfied == [ ] then
                residue
              else
                removeAttrs (residue // keyedAttrs' waiting (s: dropped.${toKey s})) (map toKey satisfied);
            width = if fold then 0 else width;
            ready = insertAll (mergeH st.ready.l st.ready.r) newly;
            emitted = pushRun st.count st.emitted pick;
            count = st.count + 1;
          };

      # The loop-carried fields, for the driver to force at every step: WHNF on the state
      # record reaches none of them, and every one of them accumulates. `base` and `residue`
      # accumulate `//` and `removeAttrs`; `width` and `count` accumulate arithmetic; the runs
      # accumulate a chain of pending carries. ★ The last of those is not covered by forcing
      # the count, and the difference is an abort rather than a slowdown: with `count` forced
      # and the runs left alone, `deepSeq` over the answer dies with `error: stack overflow;
      # max-call-depth exceeded` on a chain of 2,000 nodes, because the carries are one
      # `mergeRuns` thunk deep per step. `builtins.length` on the runs forces the spine each
      # step, which is what keeps that chain one carry deep instead of n.
      #
      # WHNF on `ready` is enough, and that is a property of the heap rather than a shortcut.
      # A ready set the loop rebuilds lazily layers one thunk per step and overflows the C
      # stack when it is finally forced — a distinct abort from `max-call-depth`, and one the
      # array implementation was silently insured against because `builtins.sort` must force
      # every element to compare it. `mergeH` supplies that barrier structurally: reaching
      # WHNF runs the comparison at the root, which forces both operands' keys, and the rank
      # test forces both children to WHNF before the node is built. So a heap node in WHNF has
      # its children in WHNF, and forcing the root leaves no layer behind it.
      carried =
        st:
        builtins.seq st.base (
          builtins.seq st.residue (
            builtins.seq st.width (builtins.seq st.ready (builtins.seq st.count (builtins.length st.emitted)))
          )
        );

      # The loop is DRIVEN, not recursed. A step that applies itself costs one evaluator frame
      # per node — Nix does not reuse the frame of a tail call — so the descent depth is the
      # node count and ordering a large graph aborts with a stack overflow that `tryEval`
      # cannot contain; a bounded iteration's frame cost is constant in n. `keys` is the bound
      # on two counts: it has exactly the right length, and it is already materialized, so the
      # driver allocates nothing. n steps suffice — each productive step emits exactly one
      # node, `emitted` draws distinct keys from `keys`, and the step is the identity once the
      # ready set is exhausted, so every surplus step idles. A cyclic graph emits fewer than n
      # and the residual check below reads that unchanged.
      final = prelude.iterateBounded carried step {
        base = indeg0;
        residue = { };
        width = 0;
        # Heapified by repeated insert, Θ(m log m). Not sorted first: the heap orders what it
        # holds, so a sort feeding it would be discarded work.
        ready = insertAll null (builtins.filter (k: indeg0.${toKey k} == 0) keys);
        emitted = [ ];
        count = 0;
      } keys;

      # The cycle report is SCC MEMBERSHIP, named by `cycles` and by a partition arm rather
      # than read off the residual: every node in a cycle, grouped by its component, sorted
      # within each group. `cycles` is self-reachability, so a self-loop is reported as
      # the singleton it is — a component the partition alone cannot distinguish from an
      # acyclic node.
      #
      # ★ THE PARTITION ARM IS BOUND BY NAME, never the partition front door — the same rule
      # `coneRank` follows for this door. The door's own default finishes its result with an
      # ordering pass, so an ordering arm reading the door would be ordering through a
      # surface that orders through it. Binding the arm is non-circular whatever either
      # door defaults to, and this consumer needs only the tag map.
      keyAccessor = {
        nodes = keys;
        edges = k: depsOf.${toKey k} or [ ];
      };
      cyclicKeys = partition.cores.cycles keyAccessor;
      sccOf = (partition.threaded.lowlink "lowlink" keyAccessor).sccOf;
      cycles = prelude.mapAttrsToList (_: g: map (k: nodeOf.${toKey k}) g) (
        builtins.groupBy (k: toKey sccOf.${toKey k}) cyclicKeys
      );
    in
    if refusal != null then
      throw "gen-graph.${door}: ${refusal}"
    else if routed then
      {
        ok = true;
        order = map (k: nodeOf.${toKey k}) cand;
      }
    else if final.count < nodeCount then
      {
        ok = false;
        inherit cycles;
      }
    else
      {
        ok = true;
        order = map (k: nodeOf.${toKey k}) (flushRuns final.emitted);
      };

  # ── THE ARM, and it is STILL exactly the algorithm its name promises ──
  # `gated = false`. The certificate above is unreachable from here, so a caller that binds
  # this name because correctness depends on WHICH algorithm answers gets indegrees, a ready
  # set and the residual cycle check — the contract stated at the arm's own header, unchanged
  # by the door gaining a second arm.
  topoOrderKahn = topoOrderDoor "topoOrderKahn" false;

  # The FRONT DOOR, and it is no longer an identity. It selects: the certificate answers where
  # it can PROVE the answer is the arm's own, and the arm answers everywhere else. That is the
  # split this file already described before there was a second arm — "a default lives there,
  # and a selection between arms would be expressed there" — and it is expressed here rather
  # than inside the arm, so that binding the arm by name still means what it has always meant.
  topoOrder = topoOrderDoor "topoOrder" true;

  # Cone-local producers-first rank: depth id = 1 + max(depth of in-cone producers).
  # O(|cone| + edges_in_cone) via prelude.fix memoization; NOT whole-graph condensation.
  # THE MECHANISM ON ITS OWN TERMS: longest-incoming-path topological rank over the cone —
  # depth = 1 + max over producers — restricted to a dependent cone. (cf. Tarjan 1983, *Data
  # Structures and Network Algorithms* — UNHELD, cite unverified: the recurrence is standard
  # and nothing here is claimed from that text.)
  #
  # ── WHY THERE IS A DRIVER ──
  # The recurrence memoizes, which is what makes it linear, and memoization is also what
  # made it a DESCENT: reading the deepest node first walks the whole chain one evaluator
  # frame per link, and the interpreter's call-depth counter ends that walk with a
  # `stack overflow; max-call-depth exceeded` no caller can catch. Measured on the shipped
  # surface: `.order` returns at a 3,997-node chain and aborts at 3,998, and a whole-map
  # `.depth` read is clean to 32,000 on a chain whose keys ascend with depth while dying
  # between 1,999 and 2,000 on the SAME chain with the edges reversed — nothing changed but
  # the orientation, because `genAttrs` forces in sorted key order and that order is
  # topological in one direction and anti-topological in the other. The ceiling was never a
  # property of the accessor; it was a property of the ORDER the map was forced in.
  #
  # So the map is forced in a topological order taken in-library, and the descent flattens:
  # every node's producers are already forced when it is reached, so each entry costs one
  # frame instead of a chain of them. No ceiling found to 32,000 on `chain` or on
  # `deepwide` (`ci/bench/cone-ceiling.sh`), so per the ordering law this surface states
  # that and refuses nothing at a size. The recurrence, the memo and the `(depth, id)` sort
  # are untouched — the emitted order is identical element for element, which is the
  # oracle the remediation is held to, and it is why this is a removal rather than a
  # re-implementation. The price is one ordering pass, filed in `ci/bench/cost-classes.nix`
  # (arm `coneRank`) rather than accepted silently.
  #
  # ★ THE DRIVER IS THE ARM, BY NAME. `topoOrderKahn`, never the front door: if the door's
  # default ever becomes the rank recurrence, a `coneRank` warming from the door would be
  # the rank recurrence calling itself. Binding the arm is non-circular either way.
  #
  # ★★ THE VERDICT IS CONSULTED BEFORE THE MEMO MAP IS ENTERED, and that ordering is the
  # requirement — not merely that a driver exists. A cyclic cone makes the recurrence
  # self-referential, so the first re-entry of a thunk fires the black-hole detector: an
  # uncatchable `infinite recursion encountered`, reached after traversing the cycle exactly
  # once and therefore long before any bound. Measured: the same construction with the
  # driver COMPUTED but the memo read first aborts exactly that way, while reading the
  # verdict first refuses by name. An implementer who keeps the driver and moves the read
  # ahead of it has the remedy nominally in place and the black hole back.
  #
  # The refusal is therefore a BY-PRODUCT of the construction rather than a guard bolted on:
  # the ordering call that supplies the warming order is the same call that reports the
  # cycle, and it names it. Two consumers were answering this precondition two different
  # ways — one guarding by hand, one documenting it and not guarding — and neither had to.
  #
  # ★★ THE ILL-TYPED CLASSES ARE THE DOOR'S OWN REFUSALS, AND THEY ARE NOT A BY-PRODUCT.
  # The cycle above is the one precondition the driver can answer for this door. The two
  # ill-typed ones — a non-string cone id, a non-string edge target — it cannot, and the
  # door was strictly WEAKER than the arm it drives on exactly the inputs the arm refuses
  # cleanly: both sites in the preamble below index an attrset by a caller-supplied value,
  # so a non-string reaching either is an evaluator TYPE ERROR, an abort `tryEval` cannot
  # catch, raised strictly BEFORE the driver runs and therefore before the arm's
  # `nonString` and `dangling` guards can see the value. Every consumer of this surface
  # inherited that abort on a class its own substrate names one layer down, which is what
  # the refusal discipline forbids: an operation returns a value or a NAMED refusal.
  #
  # ★ AND THE EDGE-TARGET CLASS CANNOT BE DELEGATED DOWNWARD even with the preamble made
  # total, so the guard below is not a duplicate of `dangling`. `inConeProducers` FILTERS
  # to in-cone targets: under any total membership test a non-string is out-of-cone, so it
  # is DROPPED before the driver could report it, and this is the only place the class is
  # visible at all.
  #
  # ── THE ORDER IS SERVED ONLY WHEN IT IS CERTAIN ──
  # The recurrence reads the edges between members, so a path that leaves the cone and comes back is a
  # dependency it cannot see. The order is CERTAIN when no member stands before one it depends on,
  # whatever a name the record does not list leads to. The door serves the ranking's own order when it is
  # certain and refuses by name otherwise; it never answers with another order. A missing name is not
  # asked for its edges, and without `nodes` every name outside the cone is one, so the walk below ends
  # over a graph that generates names on demand.
  #   (a) A member with another one after it must be listed, where the record lists names, and must not
  #       reach a missing name through the outside: that name may lead to the later member.
  #   (b) Add to the edges found one from each member to the member before it. The order is right iff no
  #       strongly connected component (Tarjan 1972) then holds two members. The added edges only go down
  #       the order, so such a component holds a path outside the cone that goes up it; and that path and
  #       the added edges close one.
  # (b) is one linear pass, run only where the walk comes back past the first member that leaves. The last
  # member may lead anywhere, and a path from a member back to itself puts nothing in the wrong place.
  #
  # The accessor record is R5's data record (P2 rule 3): a door, open, `edges` required.
  coneRank =
    door
      {
        name = "gen-graph.coneRank";
        required = [ "edges" ];
        open = true;
      }
      (
        accessor: cone:
        let
          toKey = attrKey "coneRank";
          coneSet = keyedAttrs "coneRank" cone (_: true);
          e = edgesAccessor "coneRank" accessor.edges;
          targetsOf =
            id:
            let
              es = e id;
            in
            if builtins.isList es then es else throw (notEdgeList "coneRank" id es);
          inCone = id: d: if builtins.isString d then coneSet ? ${toKey d} else throw (badTarget id d);
          # Each member's targets, read once: `right` holds its producers, `wrong` the targets outside.
          split = keyedAttrs "coneRank" cone (id: builtins.partition (inCone id) (targetsOf id));
          ranking = rankOf cone coneSet (id: split.${toKey id}.right);
          inherit (ranking) order;

          last = builtins.elemAt order (builtins.length order - 1);
          leaving = builtins.filter (id: split.${toKey id}.wrong != [ ] && id != last) order;
          listed =
            if !(accessor ? nodes) then
              { }
            else if builtins.isList accessor.nodes then
              listedSet "coneRank" accessor.nodes
            else
              throw (
                say "coneRank" "the accessor's nodes is a ${builtins.typeOf accessor.nodes}, not a list of node ids"
              );
          isMember = x: coneSet ? ${toKey x.key};
          # What the exits of `ids` reach through listed names, up to the first member on each way. `from` is
          # the member whose exit reached the name first.
          walkFrom =
            ids:
            builtins.genericClosure {
              startSet = builtins.concatMap (
                from: map (key: { inherit key from; }) split.${toKey from}.wrong
              ) ids;
              operator =
                { key, from }:
                if coneSet ? ${toKey key} || !(listed ? ${toKey key}) then
                  [ ]
                else
                  map (
                    d:
                    builtins.seq (inCone key d) {
                      key = d;
                      inherit from;
                    }
                  ) (targetsOf key);
            };
          walk = walkFrom leaving;
          back = builtins.filter isMember walk;
          missing = builtins.filter (x: !(isMember x) && !(listed ? ${toKey x.key})) walk;

          # The distinct members in the order's own sequence, each with its place.
          members = builtins.sort (a: b: a.pos < b.pos) (
            builtins.attrValues (
              builtins.mapAttrs (_: builtins.head) (
                builtins.groupBy (m: toKey m.id) (prelude.imap0 (pos: id: { inherit pos id; }) order)
              )
            )
          );
          posOf = builtins.listToAttrs (
            map (m: {
              name = toKey m.id;
              value = m.pos;
            }) members
          );
          before = builtins.listToAttrs (
            prelude.imap0 (i: m: {
              name = toKey m.id;
              value = if i == 0 then [ ] else [ (builtins.elemAt members (i - 1)).id ];
            }) members
          );
          after = pos: x: posOf.${toKey x.key} > pos;
          climbs = builtins.filter (x: after posOf.${toKey x.from} x) back;
          tagOf = partition.cores.tags "coneRank" {
            nodes = map (m: m.id) members ++ map (x: x.key) (builtins.filter (x: !(isMember x)) walk);
            edges =
              id:
              if coneSet ? ${toKey id} then
                before.${toKey id} ++ (if id == last then [ ] else split.${toKey id}.wrong)
              else
                targetsOf id;
          };
          # The members of a component that holds two, in the order's own sequence.
          tied =
            let
              held = builtins.groupBy (m: toKey tagOf.${toKey m.id}) members;
            in
            builtins.filter (m: builtins.length held.${toKey tagOf.${toKey m.id}} > 1) members;
          misplaced =
            if back == [ ] || !(builtins.any (after posOf.${toKey (builtins.head leaving)}) back) then
              null
            else if climbs != [ ] then
              builtins.head climbs
            else if tied == [ ] then
              null
            else
              # The first tied member goes up: its one added edge leaves the component.
              let
                m = builtins.head tied;
              in
              builtins.head (builtins.filter (x: isMember x && after m.pos x) (walkFrom [ m.id ]));
          unlisted =
            if accessor ? nodes && order != [ ] && builtins.head order != last then
              builtins.filter (id: id != last && !(listed ? ${toKey id})) order
            else
              [ ];
          certain =
            if unlisted != [ ] then
              notListed "coneRank" (builtins.head unlisted)
                "whether another member of the cone must stand before it"
            else if order == [ ] || leaving == [ ] then
              true
            else if missing != [ ] then
              let
                m = builtins.head missing;
              in
              unsettled "coneRank" m.from m.key
                "whether another member of the cone must stand before ${renderId m.from}"
            else if misplaced != null then
              throw "gen-graph.coneRank: ${renderId misplaced.from} depends on ${renderId misplaced.key} through nodes outside the cone, and the cone's own edges put it first; add the nodes between them to the cone"
            else
              true;
        in
        builtins.seq certain ranking
      );
  badTarget =
    id: d:
    "gen-graph.coneRank: edge target of type ${builtins.typeOf d} on node ${builtins.toJSON id} is not a string; cone membership needs a string target";

  # The ranking alone, for a cone no edge can leave: `condensationOf` hands over every node of a quotient
  # it closed itself, so there is nothing to judge and it reads no exit.
  coneRankCore =
    accessor: cone:
    let
      toKey = attrKey "coneRank";
      coneSet = keyedAttrs "coneRank" cone (_: true);
      e = edgesAccessor "coneRank" accessor.edges;
      # The membership test is TOTAL: a target that cannot be tested for cone membership
      # refuses by name AT THE SITE that used to abort on it. Guarding the predicate rather
      # than pre-scanning the edge lists is what keeps the accessor read where it already
      # was — a `dangling`-shaped eager pass would be a THIRD call into a caller-supplied
      # accessor that the driver and the memo map both read already — and it refuses
      # exactly the targets the old spelling died on, no earlier and no later.
      inConeProducers =
        id:
        builtins.filter (d: if builtins.isString d then coneSet ? ${toKey d} else throw (badTarget id d)) (
          let
            es = e id;
          in
          if builtins.isList es then es else throw (notEdgeList "coneRank" id es)
        );
    in
    rankOf cone coneSet inConeProducers;

  # The recurrence, its driver and their refusals, over the producers a caller of it reads.
  rankOf =
    cone: coneSet: inConeProducers:
    let
      toKey = attrKey "coneRank";
      # `all` rather than the arm's `filter`: the arm keeps its filtered list because it
      # reports the offending index and reuses `keyed` for four later passes, while this
      # check has no second reader — so it takes the allocation-free, short-circuiting
      # spelling and recovers the offending entry lazily on the refusal path, which is
      # about to throw and can afford a scan.
      idsAreStrings = builtins.all builtins.isString cone;
      badId = builtins.head (builtins.filter (id: !builtins.isString id) cone);

      # The driver ranges over the DISTINCT ids: the memo map is keyed by id, so a repeated
      # cone entry is one memo cell and one warming step, and ordering keys must be unique
      # or the arm refuses the duplicate by name. `cone` itself is left alone — `order`
      # sorts what the caller handed over, as it always did.
      # ★ The distinct ids come from `coneSet`, which is already built. `prelude.unique` is
      # TWO-PATH: ids are strings, so a dedup here would take its sorting path and cost Θ(n)
      # on the LIST axis — 36,003 list elements, exactly 9n + 3, on 4,000 distinct strings,
      # against 16,016,001 on that same fixture for the `foldl'`/`elem` fallback the
      # non-string domain still takes, both measured. So a dedup here is no longer a
      # quadratic; it is a sort over a set the membership map already holds, which is
      # redundant work rather than a cost class. The ceiling this arm was removing was a depth
      # problem in either case. Reading the keys off the membership set is the same answer for
      # the cost of the `attrNames` list.
      # The arm's core, with the options' defaults (P2 §p2.3.2: an internal caller calls the core).
      driver = topoOrderBody "topoOrderKahn" false (node: node) builtins.lessThan {
        nodes = builtins.attrNames coneSet;
        edges = inConeProducers;
      };

      # prelude.fix binds `depth` once, so each node's depth is forced at most once
      # (a plain recursive `let` would re-expand shared producers, blowing up to
      # exponential) — this is what delivers the O(|cone| + edges_in_cone) bound.
      depth = prelude.fix (
        d:
        keyedAttrs "coneRank" cone (
          id:
          let
            ps = inConeProducers id;
          in
          if ps == [ ] then 0 else 1 + prelude.foldl' (m: p: prelude.max m d.${toKey p}) 0 ps
        )
      );

      # `builtins.foldl'` forces its accumulator at every step, so each step forces exactly
      # one memo cell, in the driver's order, and the fold carries no aggregate of its own:
      # iterative, no accumulator, no recursion added.
      warmed = builtins.foldl' (acc: id: builtins.seq depth.${id} acc) true driver.order;
      # Every read of the map goes through the warming pass, so no caller can reach an
      # unwarmed cell by reading `depth` directly.
      warmDepth = builtins.seq warmed depth;

      order = builtins.sort (
        a: b:
        if warmDepth.${toKey a} == warmDepth.${toKey b} then
          a < b
        else
          warmDepth.${toKey a} < warmDepth.${toKey b}
      ) cone;
    in
    # ── refusals, in the order that makes each one's own check safe to run ──
    # The id check first, and for the same reason the arm puts `isString` first: `driver`
    # forces `coneSet`, which is `genAttrs` over these very ids, so consulting the verdict
    # ahead of this check reinstates the abort it exists to replace. Reading it first costs
    # one `isString` per id and forces nothing else.
    if !idsAreStrings then
      throw "gen-graph.coneRank: cone entry is a non-string key (type ${builtins.typeOf badId}); cone ids must be strings"
    else if !driver.ok then
      throw "gen-graph.coneRank: cyclic cone has no producers-first rank; cycles ${builtins.toJSON driver.cycles}"
    else
      {
        inherit order;
        depth = warmDepth;
      };

  # after=[d] on n => n depends on d (edge n->d); before=[t] on n => t depends on n
  # (edge t->n). Both readings are the library direction stated in the header, so the
  # order comes straight off the front door with nothing to compensate for.
  #
  # An undeclared name must refuse BY NAME regardless of which arity names it. Left to
  # `topoOrder`'s own dangling-edge check, the two arities are NOT symmetric: `after`
  # puts the ghost name on the TARGET side of an arc whose SOURCE is a real, declared
  # node, so `rawDepsOf` reads it and the dangling check catches it — but `before`
  # puts the ghost name on the SOURCE side, and `edges` is only ever called for
  # declared names (`nodes = names`), so an arc keyed by an undeclared source is never
  # read at all and is silently dropped, at any phase count. Checking every referenced
  # name against `names` up front, before any arc is built, makes both arities refuse
  # the same way.
  phaseOrder =
    entries:
    let
      toKey = attrKey "phaseOrder";
      names = builtins.attrNames entries;
      nameSet = prelude.genAttrs names (_: true);
      referenced = prelude.concatMap (
        n: (entries.${n}.after or [ ]) ++ (entries.${n}.before or [ ])
      ) names;
      undeclared = builtins.filter (d: !(nameSet ? ${toKey d})) referenced;
      arcs = prelude.concatMap (
        n:
        map (d: {
          from = n;
          to = d;
        }) (entries.${n}.after or [ ])
        ++ map (t: {
          from = t;
          to = n;
        }) (entries.${n}.before or [ ])
      ) names;
      grouped = builtins.groupBy (x: toKey x.from) arcs;
      result = topoOrderBody "topoOrder" true (node: node) builtins.lessThan {
        nodes = names;
        edges = id: map (x: x.to) (grouped.${id} or [ ]);
      };
    in
    if undeclared != [ ] then
      throw "gen-graph.phaseOrder: undeclared name ${builtins.toJSON (builtins.head undeclared)} referenced in before/after; every referenced name must be a declared entry"
    # Throw-on-cycle preserves the contract gen-dispatch's dag.nix had.
    else if result.ok then
      result.order
    else
      throw "gen-graph.phaseOrder: cyclic ordering constraints: ${builtins.toJSON result.cycles}";
in
{
  # The unchecked cores, for another file's internal callers (P2 §p2.3.2). Not published.
  cores = {
    coneRank = coneRankCore;
  };
  inherit
    entryAnywhere
    entryAfter
    entryBefore
    entryBetween
    topoOrder
    topoOrderKahn
    phaseOrder
    coneRank
    ;
}
