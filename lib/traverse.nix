# Lazy graph traversal via accessor functions.
#
# Uses builtins.genericClosure (C-level BFS with native dedup) for
# reachability queries. ~4-5x faster than Nix-level BFS on large graphs.
#
# PER-VISIT COST — the factor this file creates. Every operator below re-reads `edges` at
# each visit and allocates one attrset per out-edge, so a visit is O(1 + outdeg), not O(1),
# and a traversal from `s` costs
#   Θ( Σ_{u ∈ reach s} (1 + outdeg u) )
# → O(reachable) only where out-degree is BOUNDED (a chain is the witness), but Θ(n²) on a
# complete DAG. The factor shows up in the allocation counters, not just asymptotically: the
# attrsets a traversal allocates are exactly |startSet| + Σ_{u ∈ visited} outdeg u, one per
# out-edge read. Consumers state their cost in this form, never as O(reachable).
#
# A CONSUMER RUNNING THIS SUM ONCE PER NODE MULTIPLIES IT BY n, which is where a dense figure
# one class worse than the operator's own comes from — and it is why the per-node partition arm
# (`fbNode`) no longer runs it that way. It binds the amortized dual below instead, which
# charges the out-degree factor once for the whole graph; the operators above are unchanged and
# are what a caller traversing once still wants.
#
# THE AMORTIZED DUAL IS BELOW, AND IT IS A SEPARATE PAIR OF OPERATORS RATHER THAN A CHANGE TO
# THESE. The per-visit wrapping above is loop-invariant across traversals over one graph, so a
# caller spending MANY closures on one accessor can hoist it — but the hoist buys nothing for a
# caller spending one, and costs it the whole graph's wrapping where a single traversal would
# have paid only for what it reached. The operators above therefore keep their contract (they
# never enumerate `nodes`) and the amortization is a decision the CALLER makes by binding
# `hoistEdges` once and spending the result.
#
# The traversals are `builtins` alone; gen-prelude is taken for `door` only:
# each published door is `door` over the unchecked core its sibling doors call.
#
# GIVEN `nodes`, THE FORWARD WALKS ARE `settled-walks.nix`'s. `reachableFrom`, `reachableWhere`,
# `canReach`, `selfReachable` and `pathsBetween` (and `coScc`, `global.nix`) test the record once:
# one that carries `nodes` goes to that file, imported inside the branch, which answers what the
# listed edges settle and refuses the rest. A record without `nodes` pays one environment slot for
# the test, builds nothing there, and keeps the walks written here. `ancestorsOf` takes no such
# branch. `hoistEdges` always holds `nodes`, and marks the names it does not list for `reachableVia` and
# `selfReachableVia`.
{ prelude }:
let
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
  inherit (import ./key.nix { inherit prelude; } "gen-graph")
    attrKey
    badResult
    callableAt
    renderId
    edgesAccessor
    identifier
    notAnIdentifier
    notEdgeList
    within
    ;
  # A variable, not `builtins.isString`: as an argument a select is a thunk, and `closureVia` passes
  # it once per visit.
  inherit (builtins) isString;
  # Follow edges transitively from a start node (excludes startId).
  # C-level BFS via genericClosure. Θ( Σ_{u ∈ reach startId} (1 + outdeg u) ) — the operator
  # below re-reads `edges` at every visit, so this is O(reachable) only at bounded out-degree.
  #
  # THE RELATION, STATED EXACTLY: `reachableFrom startId` is `R*(startId) \ { startId }`, the
  # reflexive-transitive closure less the start itself. The self-bit — whether `startId ∈
  # R*(startId)`, i.e. whether it lies on a cycle — is `selfReachable`'s alone; the two are
  # complementary projections of one closure, not disagreeing readings of it. (Tarjan 1972
  # defines descendant INCLUSIVELY — "every vertex is an ancestor and a descendant of itself"
  # — and its reachability idiom is reflexive, "zero or more arcs", so the strict set this
  # operator returns is unnamed at that primary; this library names it and hands the
  # reflexive bit to `selfReachable` by construction.)
  #
  # A TARGET BECOMES A CLOSURE KEY, and `genericClosure` compares keys with an abort on a type
  # mismatch (`cannot compare a set with a string`), which escapes `builtins.tryEval`. So `target`
  # sends a non-string through `identifier` before the closure sees it, here, in `canReach` and in
  # `selfReachable` (`closureVia` does the same for a `succ` result): a set, list, function, null
  # or a scalar other than a string is refused by the door's name (a node id is
  # a string). `target` is the lambda `map` already applied, so a string
  # pays one `isString` and no call; the refusal path pays `identifier`'s own retest, once, on the
  # way to a throw that never returns.
  # `who` is `within <door> "reachableFrom"` when another door reaches it (R6, `key.nix`).
  reachableFromAs =
    who:
    args@{ edges, ... }:
    if args ? nodes then
      (import ./settled-walks.nix { inherit prelude; }).reachableFrom who edges args.nodes
    else
      startId:
      builtins.seq (identifier who startId) (
        let
          e = edgesAccessor who edges;
          target = id: if builtins.isString id then { key = id; } else { key = identifier who id; };
          result = builtins.genericClosure {
            startSet = map target (
              let
                es = e startId;
              in
              if builtins.isList es then es else throw (notEdgeList who startId es)
            );
            operator =
              item:
              map target (
                let
                  es = e item.key;
                in
                if builtins.isList es then es else throw (notEdgeList who item.key es)
              );
          };
        in
        builtins.filter (id: id != startId) (map (r: r.key) result)
      );
  reachableFrom = accessorDoor "reachableFrom" [ "edges" ] (reachableFromAs "reachableFrom");

  # Follow edges transitively, filter results by predicate on id.
  reachableWhere = accessorDoor "reachableWhere" [ "edges" ] (
    args@{ edges, ... }:
    if args ? nodes then
      (import ./settled-walks.nix { inherit prelude; }).reachableWhere edges args.nodes
    else
      startId: pred:
      builtins.seq (identifier "reachableWhere" startId) (
        let
          p = callableAt "reachableWhere" "pred" "a bool" pred;
        in
        builtins.filter (
          id:
          let
            b = p id;
          in
          if builtins.isBool b then b else badResult "reachableWhere" "pred" (renderId id) "a bool" b
        ) (reachableFromAs (within "reachableWhere" "reachableFrom") { inherit edges; } startId)
      )
  );

  # Point query: can fromId reach toId? The operator STOPS EXPANDING AT THE TARGET, so the
  # walk is Θ( Σ_{u ∈ visited} (1 + outdeg u) ) over a visited set that is `reach fromId`
  # LESS the nodes toId strictly dominates — the same per-visit cost as reachableFrom, since
  # it is the same operator, over a smaller set of visits.
  #
  # WHY THAT PRESERVES THE ANSWER. toId still ENTERS the closure whenever it is reachable;
  # only its expansion is suppressed, and genericClosure admits an item before consulting the
  # operator on it. So the result contains toId exactly when it did before, and
  # `builtins.any (r: r.key == toId)` reads membership and nothing else. What drops out is
  # precisely the set of nodes every path to which runs through toId, and nothing reads it.
  #
  # WHAT IT BUYS AND WHERE IT BUYS NOTHING — the win is SCOPED to targets that dominate a
  # sub-closure. On a chain walked from the tail a one-hop query collapses from Θ(n) to Θ(1).
  # Where the target dominates nothing the exit removes one node's out-edges and no class: on
  # a complete digraph every node sits one hop from the source, so the query stays Θ(n²).
  # `ci/bench/canreach-exit.nix` is the pair that says which regime a graph is in, and its
  # `dense` cells are there to be read as parity rather than as a win.
  #
  # genericClosure is still strict, so what remains of the closure is materialized before
  # builtins.any scans it — the scan's own short-circuit is still not the traversal's. What
  # is avoided is the whole-graph transitive closure and the target's dominated sub-closure,
  # not the rest of the per-call one.
  #
  # ★ STRICTLY MORE DEFINED THAN A FULL WALK, AND NEVER DIFFERENTLY VALUED. An accessor that
  # throws for toId's out-edges is never asked for them once toId is reached, so this answers
  # where a full walk propagates the throw. It never returns the other boolean.
  # `who` is `within <door> "canReach"` when another door reaches it (R6, `key.nix`).
  canReachAs =
    who:
    args@{ edges, ... }:
    if args ? nodes then
      (import ./settled-walks.nix { inherit prelude; }).canReach who edges args.nodes
    else
      fromId: toId:
      builtins.seq (identifier who fromId) (
        builtins.seq (identifier who toId) (
          let
            e = edgesAccessor who edges;
            target = id: if builtins.isString id then { key = id; } else { key = identifier who id; };
          in
          builtins.any (r: r.key == toId) (
            builtins.genericClosure {
              startSet = map target (
                let
                  es = e fromId;
                in
                if builtins.isList es then es else throw (notEdgeList who fromId es)
              );
              operator =
                item:
                if item.key == toId then
                  [ ]
                else
                  map target (
                    let
                      es = e item.key;
                    in
                    if builtins.isList es then es else throw (notEdgeList who item.key es)
                  );
            }
          )
        )
      );
  canReach = accessorDoor "canReach" [ "edges" ] (canReachAs "canReach");

  # Is a node reachable from itself? (cycle detection for one node)
  # genericClosure naturally includes the start if it's in a cycle.
  selfReachable = accessorDoor "selfReachable" [ "edges" ] (
    args@{ edges, ... }:
    if args ? nodes then
      (import ./settled-walks.nix { inherit prelude; }).selfReachable edges args.nodes
    else
      id:
      builtins.seq (identifier "selfReachable" id) (
        let
          e = edgesAccessor "selfReachable" edges;
          target = t: if builtins.isString t then { key = t; } else { key = identifier "selfReachable" t; };
        in
        builtins.any (r: r.key == id) (
          builtins.genericClosure {
            startSet = map target (
              let
                es = e id;
              in
              if builtins.isList es then es else throw (notEdgeList "selfReachable" id es)
            );
            operator =
              item:
              map target (
                let
                  es = e item.key;
                in
                if builtins.isList es then es else throw (notEdgeList "selfReachable" item.key es)
              );
          }
        )
      )
  );

  # Walk parent chain upward (with cycle protection).
  # Silently terminates on cyclic parent chains.
  #
  # A `genericClosure` over the parent chain (the `dependentsFrontier` construction):
  # the operator applies `parent` once and emits the one parent, so the closure's element order
  # IS the chain order, and its C-level done set is the cycle guard. It keys by `==`, which
  # ignores string context — the partition `attrKey` induces — so a context-carrying id comes
  # back with its context (the key IS the value). Θ(depth) calls, no per-step copy, and no
  # evaluator ceiling: there is no recursion, so the walk takes no depth option (`preorder.nix`'s
  # header, and its recorded price: an infinite demand-generated parent chain of distinct ids
  # diverges). A bounded walk over paths is `pathsBetween { maxDepth; }`.
  #
  # `ancestorsOf { parent; } startId` (P2, R7): it has no options, so it has no options step; the
  # accessor record comes first, open, like every other accessor door here.
  ancestorsOf = accessorDoor "ancestorsOf" [ "parent" ] ancestorsCore;
  ancestorsCore =
    { parent, ... }:
    startId:
    let
      pa = callableAt "ancestorsOf" "parent" "a node id (a string) or null" parent;
      chain = builtins.genericClosure {
        startSet = [ { key = startId; } ];
        operator =
          x:
          let
            p = pa x.key;
          in
          if p == null then
            [ ]
          else if !builtins.isString p then
            badResult "ancestorsOf" "parent" (renderId x.key) "a node id (a string) or null" p
          else
            [ { key = p; } ];
      };
    in
    builtins.seq (identifier "ancestorsOf" startId) (map (x: x.key) (builtins.tail chain));

  # All acyclic paths between two nodes (DFS with visited set).
  #
  # ── ITS DEPTH CEILING, NAMED RATHER THAN REMOVED ──
  #
  # `dfs` is SELF-RECURSIVE, so the evaluator's call depth is the length of the path being
  # extended, and past the evaluator's own `max-call-depth` the failure is `stack overflow;
  # max-call-depth exceeded` — an ABORT, not a throw, invisible to `builtins.tryEval`.
  # Measured on a bare chain probe at `374b0ad`: returns at 2,497, aborts at 2,498, ≈4
  # evaluator frames per link against the 10,000 default. DEPTH-driven and not n-driven —
  # `star` at 16,000 nodes and depth 1 returns.
  #
  # ★ THE BOUNDARY IS A PROPERTY OF THE WHOLE MEASURING EXPRESSION, not of this surface, so
  # no figure quoted here is a ceiling a CALLER inherits. Measured in one run, both arms:
  # under 200 added caller frames the boundary moves 2,497 → 2,447, exactly 200/4. That is
  # why the cap is a parameter and why the default leaves ~20% of the bare-probe boundary as
  # headroom: `gen-memo`'s `lib/{build,provenance,structural}.nix` call from inside build,
  # provenance and structural stacks, so their real ceiling is strictly lower than any bare
  # figure and they lower `maxDepth` rather than reading 2,000 as a promise.
  #
  # The cap is an OPTION (ADR-0009's fourth amendment: refuse BY NAME at the ceiling; ADR-0032:
  # owed where a real ceiling exists, and only there): `pathsBetween { maxDepth ? 2000; } { edges; }
  # startId endId` (P2, R7). It once rode on the caller's accessor record; given there now it is
  # refused as misplaced (`optionsStep`), never silently dropped back to the default.
  # `preorder.nix`'s walks and `ancestorsOf` once carried the same cap; they are `genericClosure`
  # loops now, with no ceiling, so this is the one self-recursive core left in the class.
  pathsMaxDepth = 2000;

  pathsBetween = door {
    name = "gen-graph.pathsBetween";
    next = pathsRecordSpec;
    optional = [ "maxDepth" ];
  } (o: pathsRecord (pathsCore (o.maxDepth or pathsMaxDepth)));
  pathsRecordSpec = {
    name = "gen-graph.pathsBetween";
    required = [ "edges" ];
    open = true;
    optionsStep = pathsBetween;
  };
  pathsRecord = door pathsRecordSpec;
  pathsCore =
    maxDepth:
    args@{ edges, ... }:
    if args ? nodes then
      (import ./settled-walks.nix { inherit prelude; }).pathsBetween maxDepth edges args.nodes
    else
      startId: endId:
      let
        e = edgesAccessor "pathsBetween" edges;
        toKey = attrKey "pathsBetween";
        dfs =
          depth: visited: current:
          if current == endId then
            [ [ endId ] ]
          else if visited ? ${toKey current} then
            [ ]
          # After both terminating checks: neither descends, so neither can reach the evaluator's ceiling, and refusing on one would change the
          # answer for graphs that never approach the cap.
          else if depth > maxDepth then
            (import ./settled-walks.nix { inherit prelude; }).depthExceeded maxDepth
          else
            let
              newVisited = visited // {
                ${toKey current} = true;
              };
              targets = (
                let
                  es = e current;
                in
                if builtins.isList es then es else throw (notEdgeList "pathsBetween" current es)
              );
            in
            builtins.concatMap (
              next: map (path: [ current ] ++ path) (dfs (depth + 1) newVisited next)
            ) targets;
      in
      builtins.seq (identifier "pathsBetween" startId) (
        builtins.seq (identifier "pathsBetween" endId) (dfs 1 { } startId)
      );

  # ── THE AMORTIZED DUAL: WRAP ONCE, TRAVERSE MANY ──
  #
  # `hoistEdges` reads the accessor over `nodes` ONCE and keeps each node's successors already
  # in `genericClosure`'s item shape, so a visit READS a list the caller built rather than
  # allocating one. It returns the successor function itself, not the map, because the map's key set
  # is not the set of ids a traversal may meet: a lookup outside it must refuse, not read as "no edges".
  #
  # ★ EAGER IN THE NODE SET, LAZY IN EACH NODE'S EDGES. `builtins.listToAttrs` does not force
  # its values, so what is built up front is a Θ(n) SPINE of unforced thunks; a node's `edges`
  # call, and the wrapping of its successors, happen on FIRST LOOKUP. A traversal therefore
  # never reads the edges of a node it does not visit, hoisted or not — which is measurable: an
  # accessor that throws for `b` throws when `succ "b"` is forced (so the instrument fires) and
  # does not throw when only `succ "a"` is read.
  #
  # THE COST IT MOVES, and it is a move rather than a saving. Unhoisted, a traversal from `s`
  # allocates |startSet| + Σ_{u ∈ reach s} outdeg u attrsets — one per out-edge read, at every
  # VISIT. Hoisted, a node's out-edges are wrapped once, on first lookup, however many visits
  # follow. So k traversals over one accessor go from Θ(k · Σ (1 + outdeg)) to
  # Θ(n) + Θ(Σ_{u looked up} (1 + outdeg u)) + Θ(k · |reach|) on the attrset axis: a factor of k
  # removed where k is the number of closures, which is why this is worth naming at a caller
  # that runs one per node and worth nothing at a caller that runs one per call.
  #
  # ★ AND IT IS STRICTLY WORSE FOR A SINGLE CLOSURE, though the reason is the SPINE rather than
  # the edges. A caller making exactly one closure per accessor builds the whole Θ(n) spine and
  # gets no second traversal to spread it over, while the per-node wrapping it does pay is
  # wrapping the walk would have paid anyway. The penalty is therefore a per-NODE constant, flat
  # in n and independent of E — measured at 2 to 3 attrsets per node on every shape, exactly
  # 3n + 1 on `chain`/`fleet`, 3n on `cycle` and 2n + 2 on `complete`, where nothing is unreached
  # at all. So such a caller binds the operators above
  # instead: `dependentsOf` (`lib/global.nix`) is that caller and says so at its own definition.
  # ── A NAME `nodes` DOES NOT LIST ──
  # Its edges are unknown, so the published door never asks for them. An item naming one carries
  # `__unlistedFrom`, the listed node that points at it. The name is reserved: an item may carry any other
  # field, and a caller's own is ignored, as it always was. The mark travels with the item through a
  # caller's own filter, and `closureVia` stops there. Asked directly for such a name, the successor function
  # refuses. A caller that rebuilds the items drops the marks: a lookup that still goes through the successor
  # function then refuses, and a copy with its own fallback for a missing name does not, so its answer is
  # short. A mark means "not listed by the `hoistEdges` that made it": two graphs walked as one are hoisted
  # once, with both lists.
  # The partition arms take `cores.hoistEdges` below: their finisher refuses every missing name itself.
  hoistEdges =
    accessorDoor "hoistEdges"
      [
        "edges"
        "nodes"
      ]
      (
        { edges, nodes, ... }:
        let
          e = edgesAccessor "hoistEdges" edges;
          toKey = attrKey "hoistEdges";
          wrap =
            id:
            map
              (
                t:
                if
                  !(isString t)
                  || wrapped ? ${if builtins.hasContext t then builtins.unsafeDiscardStringContext t else t}
                then
                  { key = t; }
                else
                  {
                    key = t;
                    __unlistedFrom = id;
                  }
              )
              (
                let
                  es = e id;
                in
                if builtins.isList es then es else throw (notEdgeList "hoistEdges" id es)
              );
          wrapped = builtins.listToAttrs (
            map (id: {
              name = toKey id;
              value = wrap id;
            }) nodes
          );
        in
        id:
        wrapped.${
          if isString id then
            (if builtins.hasContext id then builtins.unsafeDiscardStringContext id else id)
          else
            throw (notAnIdentifier "hoistEdges" id)
        } or ((import ./settled.nix { inherit prelude; }).notListed "hoistEdges" id
          "what ${renderId id} reaches"
        )
      );
  hoistEdgesCore =
    { edges, nodes, ... }:
    let
      e = edgesAccessor "hoistEdges" edges;
      toKey = attrKey "hoistEdges";
      wrap =
        id:
        map (t: { key = t; }) (
          let
            es = e id;
          in
          if builtins.isList es then es else throw (notEdgeList "hoistEdges" id es)
        );
      wrapped = builtins.listToAttrs (
        map (id: {
          name = toKey id;
          value = wrap id;
        }) nodes
      );
    in
    id:
    wrapped.${
      if builtins.isString id then
        (if builtins.hasContext id then builtins.unsafeDiscardStringContext id else id)
      else
        throw (notAnIdentifier "hoistEdges" id)
    } or (wrap id);

  # `succ` is a hoisted successor function — `hoistEdges accessor`, or that composed with a
  # per-round restriction, which is how a caller whose accessor narrows between traversals
  # still hoists the part that does not (`lib/partition.nix`, the worklist arm).
  #
  # An item that carries `__unlistedFrom` is a name whose edges are unknown (`hoistEdges`): it enters the
  # closure and is not expanded. `atOpen startId item` is what the door does on meeting one, a refusal or `[ ]`.
  closureVia =
    who: atOpen: succ: startId:
    let
      want = "a list of { key = <node id>; }";
      s = callableAt who "succ" want succ;
      # The element shape is this library's own `succ` contract, and it is tested by primops alone,
      # so a visit costs no lambda call. A list of string keys passes on that test. Any other key
      # goes through `identifier`, which refuses a set, list, function, null or a scalar other than
      # a string by name before the closure compares it.
      notSucc =
        id: xs: ks:
        if
          builtins.isList xs && builtins.all builtins.isAttrs xs && builtins.length ks == builtins.length xs
        then
          builtins.deepSeq (map (identifier who) ks) xs
        else if builtins.isList xs then
          throw "gen-graph.${who}: succ ${renderId id} returned a list holding an element that is not { key = <node id>; }"
        else
          badResult who "succ" (renderId id) want xs;
    in
    builtins.genericClosure {
      startSet =
        let
          xs = s startId;
          ks = builtins.catAttrs "key" xs;
        in
        if
          builtins.isList xs
          && builtins.all builtins.isAttrs xs
          && builtins.length ks == builtins.length xs
          && builtins.all isString ks
        then
          xs
        else
          notSucc startId xs ks;
      operator =
        item:
        let
          xs = s item.key;
          ks = builtins.catAttrs "key" xs;
        in
        if item ? __unlistedFrom then
          atOpen startId item
        else if
          builtins.isList xs
          && builtins.all builtins.isAttrs xs
          && builtins.length ks == builtins.length xs
          && builtins.all isString ks
        then
          xs
        else
          notSucc item.key xs ks;
    };

  # The hoisted readings of `reachableFrom` and `selfReachable`: same closure, same exclusion
  # of the start, same self-reappearance test, with the wrapping lifted out of the operator.
  reachableClosure = closureVia "reachableVia" (
    startId: item: openItem "reachableVia" item "what else ${renderId startId} reaches"
  );
  reachableVia =
    succ: startId:
    builtins.seq (identifier "reachableVia" startId) (
      builtins.filter (id: id != startId) (map (r: r.key) (reachableClosure succ startId))
    );
  openItem =
    who: item: unknown:
    (import ./settled.nix { inherit prelude; }).unsettled who item.__unlistedFrom item.key unknown;

  # A yes over listed edges is sound, so it is read before the open names are: they turn a "no" into a
  # refusal and nothing else.
  selfClosure = closureVia "selfReachableVia" (_: _: [ ]);
  selfReachableVia =
    succ: id:
    builtins.seq (identifier "selfReachableVia" id) (
      let
        items = selfClosure succ id;
      in
      builtins.any (r: r.key == id) items
      || (
        builtins.catAttrs "__unlistedFrom" items != [ ]
        && (
          let
            item = builtins.head (builtins.filter (x: x ? __unlistedFrom) items);
          in
          openItem "selfReachableVia" item "whether ${renderId item.key} leads to ${renderId id}"
        )
      )
    );
in
{
  inherit
    reachableFrom
    reachableWhere
    canReach
    selfReachable
    ancestorsOf
    pathsBetween
    hoistEdges
    reachableVia
    selfReachableVia
    ;
  # R6: not published — `lib/default.nix` strips it from the surface.
  threaded = {
    reachableFrom = reachableFromAs;
    canReach = canReachAs;
  };
  # The unchecked cores, for another file's internal callers (P2 §p2.3.2: an internal caller of a
  # door calls its core, and a check never sits inside a per-node closure). Not published either.
  cores = {
    hoistEdges = hoistEdgesCore;
  };
}
