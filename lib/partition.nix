# SCC partitioning — the one published door and the three arms behind it: two forward–backward
# arms and Tarjan's lowlink arm.
#
# THEORY. A strongly connected component is an equivalence class of the mutual-reachability
# relation (Tarjan 1972, Lemma 9), and the condensation is the QUOTIENT of the graph by that
# relation — Mokhov 2017 §4.6 Preorders and Equivalence Relations, the quotient-graph idiom. The quotient is ACYCLIC: a cycle among
# classes would make every class on it mutually reachable, i.e. one class. Every construction
# below rests on that fact, and the finisher is where it is spent.
#
# FORWARD–BACKWARD is the decomposition both arms share. For a pivot v,
#
#   SCC(v) = { v } ∪ ( reach(v) ∩ coreach(v) )
#
# which is the mutual-reachability definition read pointwise. Fleischer, Hendrickson & Pınar
# (2000, "On Identifying Strongly Connected Components in Parallel", IPDPS) is where that
# identity is developed into an ALGORITHM: one pivot's forward and backward sets cut the
# vertex set into pieces that can be solved independently of each other. `fbWork` is that
# development, iterated over a worklist rather than recursed in parallel. `fbNode` spends a
# pivot on EVERY node and does no cutting at all, which is why it carries no accumulator —
# it is the definition, not the algorithm built on it.
#
# TARJAN'S SINGLE DFS IS THE THIRD ARM, `lowlink`, AND IT IS ITERATED RATHER THAN RECURSED.
# Neither the mutable stack nor recursion rules it out. A persistent structure holds a stack
# and a lowlink map without mutation, the way this library's own ready set is a purely
# functional heap (`lib/order.nix`). Recursion is an obstruction only to the RECURSIVE
# formulation: STRONGCONNECT written as a self-applying DFS step is closed off twice over —
# ADR-0022 makes NON-RECURSIVE SCC detection a binding constraint, and the evaluator's
# call-depth ceiling ends a step that applies itself with an uncatchable `stack overflow;
# max-call-depth exceeded`, measured on this library at ~10^4 frames (AGENTS.md's
# frame-ceiling row) and again as `coneRank`'s descent (`lib/order.nix`, its driver). The DFS
# does not need that formulation: its call stack is data, so one `builtins.genericClosure`
# loop steps it, one edge or one pop per step, over a persistent map. That is `lowlink`
# below. Its cost is Θ((n + m) · log₈ n), not Tarjan's O(V + E): the log is the persistent
# map's, paid on each index read and write. The forward–backward arms ITERATE over a worklist
# too, and remain for the shapes where they are cheaper (README, *When each arm wins*).
#
# THE DOOR CARRIES THE DEFAULT, THE ARM CARRIES THE ALGORITHM — the pattern `lib/order.nix`
# landed for ordering, applied to the concern the same reasoning assigns to this library. A
# caller whose correctness depends on WHICH algorithm answers binds the arm by name; the
# door's default is a separate decision from any arm's identity.
#
# ── WHY THE ORDERING DOOR AND THIS ONE MAY REFERENCE EACH OTHER ──
# The finisher below calls the ordering ARM (through `coneRank`) on the CONDENSATION, and the
# ordering arm calls a partition ARM on its own cycle-report branch. That is not a circle at
# evaluation: the graph the finisher hands to the ordering arm is the quotient, which is
# acyclic, so that call never reaches the cycle-report branch and never re-enters a
# partitioner. Both directions bind ARMS rather than doors, so neither default can move the
# other's meaning.
{ prelude }:
let
  inherit (import ./key.nix { inherit prelude; } "gen-graph")
    attrKey
    badResult
    callableAt
    edgesAccessor
    identifier
    keyedAttrs
    notAnIdentifier
    notEdgeList
    renderId
    say
    within
    ;
  traverse = import ./traverse.nix { inherit prelude; };
  inherit ((import ./preorder.nix { inherit prelude; }).cores) levels;
  inherit (prelude) door;
  # An accessor record is R5's data record: open, its missing fields refused by name at the door's
  # application (P2 rule 3). Every arm's accessor is closed over `nodes` too, which the finisher
  # checks once, by name.
  accessorDoor =
    name:
    door {
      name = "gen-graph.${name}";
      required = [
        "edges"
        "nodes"
      ];
      open = true;
    };
  global = import ./global.nix { inherit prelude; };
  order = import ./order.nix { inherit prelude; };
  edgeMaps = import ./edge-maps.nix { inherit prelude; };
  inherit (edgeMaps.threaded) edgesAt labelOf targetOf;
  # An internal caller of a door calls its core (P2 §p2.3.2); this one runs once per component.
  reachableFrom = traverse.threaded.reachableFrom "reachableFrom";

  # THE PERSISTENT MAP the iterated DFSs below carry: a B-ary trie of ints over ORDINALS 0..n-1,
  # every cell 0 until set. `get` folds over the digits and `set` path-copies the spine, so each
  # costs Θ(log_B n); `set` forces every node it builds (ADR-0022). B = 8 was measured against 4,
  # 16 and 32 on calls, `list.elements` and wall time, and won at 20k and 100k. Shared by
  # `lowlink` (its index map) and `cyclePaths` (its witness walk's visited set).
  trieOf =
    n:
    let
      B = 8;
      digit = k: d: builtins.bitAnd (k / d) (B - 1);
      levels = builtins.length divs;
      divs = builtins.genericClosure {
        startSet = [ { key = 1; } ];
        operator = x: if x.key * B >= n then [ ] else [ { key = x.key * B; } ];
      };
      divsDown = builtins.genList (l: (builtins.elemAt divs (levels - 1 - l)).key) levels;
      force = l: builtins.foldl' (a: x: builtins.seq x a) l l;
    in
    {
      empty = builtins.foldl' (sub: _: builtins.genList (_: sub) B) 0 divsDown;
      get = t: k: builtins.foldl' (node: d: builtins.elemAt node (digit k d)) t divsDown;
      set =
        t: k: x:
        let
          spine = builtins.foldl' (
            acc: l: acc ++ [ (builtins.elemAt (builtins.elemAt acc l) (digit k (builtins.elemAt divsDown l))) ]
          ) [ t ] (builtins.genList (l: l) (levels - 1));
        in
        builtins.foldl' (
          child: l:
          let
            node = builtins.elemAt spine l;
            d = digit k (builtins.elemAt divsDown l);
          in
          force (builtins.genList (j: if j == d then child else builtins.elemAt node j) B)
        ) x (builtins.genList (l: levels - 1 - l) levels);
    };

  # A strict cons cell, and the walk that reads a cons list out as a list of cells, head first.
  cell = h: t: builtins.seq h (builtins.seq t { inherit h t; });
  conses =
    l:
    builtins.genericClosure {
      startSet =
        if l == null then
          [ ]
        else
          [
            {
              key = 0;
              c = l;
            }
          ];
      operator =
        x:
        if x.c.t == null then
          [ ]
        else
          [
            {
              key = x.key + 1;
              c = x.c.t;
            }
          ];
    };

  # ── THE ARM-NEUTRAL FINISHER, AND IT IS PUBLISHED ──
  # Everything the door publishes beyond the tag map is a function of the tag map, so it is
  # computed HERE, from the partition, and never inside an arm. EVERY arm calls this one
  # binding — including `condensationClosure`, which lives in `lib/global.nix` and reaches it
  # by name — so "the arms return the same record" is a property of the CONSTRUCTION and not
  # of the cells that check it. An arm finishing its own record would agree with its siblings
  # exactly as long as someone kept the copies in step, which is agreement by maintenance.
  # It is exported for that reason rather than as a convenience.
  #
  # THE PRECONDITION IS THE CALLER'S: `tagOf` must be a tag map of an SCC PARTITION, total on
  # `nodes`. Hand it a map that is not one and the quotient it induces can be cyclic, and the
  # ordering pass below refuses that by name rather than answering. That is what makes the
  # published fields cost the same whichever arm produced the partition. It is also why no
  # PER-NODE measure is published: `fbNode` computes per-node reachability as its own work
  # and `fbWork` deliberately does not, so a per-node field would be free on one arm and a
  # tax on the other — and the arm it taxed would be the one kept because it does not pay
  # that price.
  #
  # PLAIN DATA, BY CONSTRUCTION. A published cross-library surface is read across a foreign
  # evaluation, where only strings, lists, integers and attrsets of those survive. So the
  # lookups are published as MAPS, not as the functions a same-evaluation caller would
  # prefer: a function's identity is minted by the build that made it and cannot cross. A
  # caller wanting a lookup builds one from the map on its own side.
  #
  # `depth` is the LONGEST PATH over the condensation DAG, and it is the only measure
  # published. Closure cardinality and the per-node and summed reach counts are all
  # determined by the partition, so a consumer derives whichever one its own cost model is
  # fitted over — and names its own domain at the point it derives it. Publishing one of
  # them here would decide that for every consumer; publishing the partition decides nothing
  # and loses nothing, because both arms must produce it to be partitioners at all.
  #
  # ★ THE DOMAIN IS CHECKED HERE, ONCE, FOR EVERY ARM: a CLOSED accessor, every target `edges`
  # returns a member of `nodes`. An edge to x ∉ `nodes` means `(nodes, edges)` is not a graph
  # (Tarjan 1972 §2: E is a set of pairs of V), so it has no SCC partition, and every field below
  # indexes `tagOf` by a target. The check is seq'd onto the record, so reading ANY field — `sccOf`
  # included — refuses by name under the arm's own name rather than answering for one arm and
  # aborting on another. Same refusal the ordering family gives a dangling target (`topoOrderCore`).
  condensationOf = accessorDoor "condensationOf" (finish "condensationOf");
  finish =
    who:
    { edges, nodes, ... }:
    tagOf:
    let
      e = edgesAccessor who edges;
      toKey = attrKey who;
      keyedAttrs' = keyedAttrs who;
      # `nodes` must be a list before it is mapped: `map` over anything else aborts uncatchably. The test
      # heads a binding that exists anyway, so it adds no thunk.
      memberSet =
        if builtins.isList nodes then
          keyedAttrs' (map (identifier who) nodes) (_: true)
        else
          throw (say who "the accessor's nodes is a ${builtins.typeOf nodes}, not a list of node ids");
      # `nodes` is validated BEFORE any target is read: the scan below short-circuits on a
      # non-string target without forcing `memberSet`, so a non-string NODE with an edge would
      # otherwise be reported as a target outside `nodes`.
      closed = builtins.seq memberSet builtins.all (
        v:
        let
          es = e v;
        in
        if !builtins.isList es then
          throw (notEdgeList who v es)
        else
          builtins.all (d: builtins.isString d && memberSet ? ${toKey d}) es
          || throw (say who "edges ${renderId v} names a target outside `nodes`")
      ) nodes;
      membersOf = prelude.mapAttrs (_: es: builtins.sort builtins.lessThan (map (e: e.n) es)) (
        builtins.groupBy (e: toKey e.r) (
          map (n: {
            r = tagOf.${toKey n};
            n = n;
          }) nodes
        )
      );
      # ★ THE DISTINCT TAGS ARE READ OFF THE GROUPING, NOT UNIQUED OUT OF A LIST — and the
      # reason is that the grouping already carries the answer, not that a dedup would be
      # quadratic. `prelude.unique` is TWO-PATH: on an all-string list it dedups through a
      # `listToAttrs`/`sort` over first-occurrence indices, Θ(n) on the LIST axis and
      # Θ(n log n) in comparisons; the `foldl' (acc: x: if elem x acc then acc else acc ++
      # [ x ])` that is Θ(n²) on both survives only as the fallback for a non-string domain.
      # Tags are strings, so uniquing one tag per node would take the sorting path — a sort
      # over a set whose distinct members `membersOf` has already grouped, i.e. redundant work
      # rather than a quadratic. Same reading `coneRank` records for the same reason.
      tags = map (ms: tagOf.${toKey (builtins.head ms)}) (builtins.attrValues membersOf);
      # Deduplicated the same way, and the targets come out SORTED rather than in accessor
      # order — so the condensation's edge lists are a function of the graph and not of the
      # order a caller's `edges` happens to enumerate.
      condEdges = keyedAttrs' tags (
        r:
        builtins.filter (t: t != r) (
          builtins.attrValues (
            keyedAttrs' (map (m: tagOf.${toKey m}) (
              prelude.concatMap (
                m:
                (
                  let
                    es = e m;
                  in
                  if builtins.isList es then es else throw (notEdgeList "condensationOf" m es)
                )
              ) (membersOf.${toKey r} or [ ])
            )) (t: t)
          )
        )
      );
      # ONE ordering pass over the quotient supplies BOTH published order-shaped fields, and
      # neither routes through a capped fixpoint. `coneRank` warms a memoized longest-path
      # recurrence along the ordering arm's order, so its rank map IS the longest-path DP and
      # its emitted order IS a reverse-topological order: a class that points at another has
      # a strictly greater rank, so it sorts strictly later. The quotient is acyclic, so the
      # cyclic-cone refusal below it is unreachable from here.
      ranked = order.cores.coneRank { edges = r: condEdges.${toKey r} or [ ]; } tags;
    in
    builtins.seq closed {
      reps = ranked.order;
      bottomUp = ranked.order;
      members = membersOf;
      sccs = map (r: membersOf.${toKey r} or [ ]) ranked.order;
      sccOf = tagOf;
      inherit condEdges;
      depth = builtins.foldl' prelude.max 0 (prelude.attrValues ranked.depth);
    };

  # The component tag: its SMALLEST member. Two shipped consumers group their OUTPUT by the
  # tag and feed the grouping to an iteration in sorted key order, so the tag is not an
  # arbitrary witness — their emitted order is a function of which member is chosen. Both
  # arms therefore choose the same one, and the choice is part of the contract rather than an
  # implementation detail.
  tagOfMembers = members: builtins.head (builtins.sort builtins.lessThan members);

  # ── ARM: PER-NODE FORWARD–BACKWARD ──
  # Two `genericClosure` calls per node — the forward set from v, and the backward set from v
  # over the transposed accessor — intersected. NO ACCUMULATOR AND NO RECURSION: the whole arm
  # is `genAttrs` over the node set, so there is no loop-carried aggregate whose forcing could
  # be deferred and no self-application spending an evaluator frame per link. The two
  # constraints that cost the other arm a discipline hold here by construction.
  #
  # PRICE, ON THE RECORD RATHER THAN ABSORBED: the pivot is spent per NODE, so one large
  # component is walked once for every member it has. `fbWork` walks it once. That is the
  # whole reason both arms exist, and it is why neither refuses the other's input.
  #
  # `reachableFrom` excludes its own start, so the class is the intersection PLUS the pivot —
  # which is also what makes an acyclic node the singleton class it is, rather than the empty
  # one its own reach set would suggest.
  #
  # BOTH ACCESSORS ARE READ ONCE RATHER THAN AT EVERY VISIT (`traverse.hoistEdges`). This arm
  # spends 2n closures over exactly two accessors, so the per-visit wrapping is loop-invariant
  # across all of them: paying it once as Θ(n + E) per direction removes a factor of n from the
  # attrset axis, taking the dense reading from Θ(n³) to Θ(n²). The hoist is admissible here for
  # the reason it is inadmissible at a single-closure caller — the price is spread over 2n
  # traversals, not over one.
  nodeTags =
    accessor@{ edges, nodes, ... }:
    let
      rev = global.cores.transposeCore accessor;
      succFwd = traverse.cores.hoistEdges accessor;
      succBwd = traverse.cores.hoistEdges rev;
      toKey = attrKey "fbNode";
      forward = keyedAttrs "fbNode" nodes (v: traverse.reachableVia succFwd v);
      backward = keyedAttrs "fbNode" nodes (
        v: prelude.genAttrs (traverse.reachableVia succBwd v) (_: true)
      );
    in
    keyedAttrs "fbNode" nodes (
      v:
      let
        bv = backward.${toKey v};
      in
      tagOfMembers (
        [ v ]
        ++ builtins.filter (
          u:
          bv
            ? ${
              if builtins.isString u then
                (if builtins.hasContext u then builtins.unsafeDiscardStringContext u else u)
              else
                throw (notAnIdentifier "fbNode" u)
            }
        ) forward.${toKey v}
      )
    );

  # ── ARM: WORKLIST FORWARD–BACKWARD ──
  # One forward–backward pass per COMPONENT rather than per node: a node already assigned is
  # skipped, and both passes are restricted to the still-unassigned set.
  #
  # THE RESTRICTION IS SOUND, and the argument is Fleischer–Hendrickson–Pınar's: a walk that
  # leaves the pivot's class and returns to it puts every node it passed through in that same
  # class, since each such node both reaches the pivot and is reached by it. So no member of
  # the pivot's class — and no node on any path witnessing that class — can have been
  # assigned by an earlier round, and cutting the assigned set away cannot cut a witness.
  #
  # THE ACCUMULATOR CANNOT CHAIN, AND THAT IS BY CONSTRUCTION RATHER THAN BY DISCIPLINE.
  # `builtins.foldl'` forces the accumulator only to weak head normal form, which for a record
  # is the record and not its fields, so a field written every round and read in none
  # accumulates one update thunk per component; forcing that chain at the end spends an
  # evaluator frame per link and ends in an abort no caller can catch. Here there is ONE
  # field, and the round's FIRST act is to read it — so the previous round's update is in
  # normal form before the current one begins, and at most one unforced update exists at any
  # moment. The two-field spelling, where the tag map is written but only the remaining set is
  # read, is the construction that does chain; it is reproduced as a live negative control in
  # `ci/bench/partition-ceiling.nix` so this claim is measured rather than asserted. Removing
  # the failure beats bounding it: nothing here refuses at a component count.
  #
  # ★ AND THIS ARM DOES NOT HOIST ITS ACCESSOR, though `fbNode` beside it does. The reason is the
  # MEMOIZATION's price against what this arm's rounds actually walk. `traverse.hoistEdges` builds
  # a whole-graph Θ(n) memo up front; `fbNode` spends it across 2n closures that each re-cover the
  # graph, but this arm's closures PARTITION it — each round walks a subgraph the previous rounds
  # have shrunk — so there is no second traversal over the same edges to spread that build cost
  # over. That is `dependentsOf`'s mechanism (pay for the graph, use part of it), and this is the
  # same negative cell one arm along. Measured 4.12x BETTER on one deep chain — the one shape whose
  # backward walk re-covers the whole unassigned tail every round, so the memo is spent many times
  # over — and 1.003–1.25x WORSE on `complete`, `fleet`, `wide`, `total` and `cycle`.
  #
  # ★ THE RESTRICTION ORDER IS NOT THE LEVER, and that is measured rather than assumed: an arm
  # that memoizes plain adjacency and applies the per-round restriction BEFORE wrapping recovers
  # none of the loss — worst of the three arms on `fleet` (108,603 sets against the shipped arm's
  # 103,803), and within 4 sets of the full hoist on `cycle` while BOTH memoizing arms sit ~2,400
  # above the shipped one. The penalty follows the memo, not the discard. So the arm stays as it
  # is. Both arms are kept in `ci/bench/cost-classes.nix` (`fbWork` against `fbWorkHoisted`) so
  # the trade is a reading rather than a recollection.
  workTags =
    accessor@{ edges, nodes, ... }:
    let
      rev = global.cores.transposeCore accessor;
      e = edgesAccessor "fbWork" edges;
      toKey = attrKey "fbWork";
      keyedAttrs' = keyedAttrs "fbWork";
      step =
        acc: v:
        if acc.tags ? ${toKey v} then
          acc
        else
          let
            live = id: !(acc.tags ? ${toKey id});
            forward = keyedAttrs' (reachableFrom {
              edges =
                id:
                builtins.filter live (
                  let
                    es = e id;
                  in
                  if builtins.isList es then es else throw (notEdgeList "fbWork" id es)
                );
            } v) (_: true);
            component = [
              v
            ]
            ++ builtins.filter (u: forward ? ${toKey u}) (
              reachableFrom { edges = id: builtins.filter live (rev.edges id); } v
            );
            tag = tagOfMembers component;
          in
          {
            tags = acc.tags // keyedAttrs' component (_: tag);
          };
    in
    (builtins.foldl' step { tags = { }; } nodes).tags;

  # ── ARM: TARJAN'S LOWLINK, ITERATED ──
  # Tarjan 1972's STRONGCONNECT: number vertices in DFS order, keep a stack of points, and pop a
  # component when a vertex's LOWLINK equals its own number (Lemma 12; Theorem 13 for the
  # procedure). One DFS, so every node and every edge is visited once.
  #
  # THE RECURSION IS DATA. The DFS call stack `cs` is a cons list of frames, each holding its
  # vertex, its successor list, the index of the next edge and its lowlink. One
  # `builtins.genericClosure` step does exactly one of four things — push a frame, examine one
  # edge, finish a frame (folding its lowlink into the parent's), or pop one member off the point
  # stack `ss` — so the loop runs O(n + m) steps. The code contains no recursion at all: every
  # loop is `genericClosure` or `foldl'`, the trie's included.
  #
  # THE INDEX MAP is a persistent 8-ary trie of ints over ORDINALS: 0 is unvisited, a positive
  # value is the DFS number while the vertex is on the point stack, −1 is assigned. `get` folds
  # over the digits, `set` path-copies the spine, so each costs Θ(log₈ n) — which is where the
  # arm's Θ((n + m) · log₈ n) comes from, and why its evaluation depth grows as Θ(log₈ n) (one
  # nesting per trie level inside a step) although nothing recurses. B = 8 was measured against
  # 4, 16 and 32 on calls, `list.elements` and wall time, and won at 20k and 100k.
  #
  # ORDINALS ARE KEY ORDER. Ordinal i is position i of the keyed node set's `attrNames`, so the
  # contract's tag — the SMALLEST member (`tagOfMembers`) — is the member of least ordinal,
  # tracked as an integer minimum during the pop with no string comparison. Tarjan names a
  # component by its ROOT; that is a different member whenever the DFS enters a component at a
  # member that is not its smallest, and `ci/tests/partition.nix`'s `lateentry` shape is the
  # fixture that tells the two apart. The tag is the caller's `nodes` entry, with its context.
  #
  # EVERY FIELD THE LOOP CARRIES IS FORCED EACH STEP, BY CONSTRUCTION (ADR-0022). Every record is
  # built by one of five strict constructors (`cell`, `frame`, `popping`, `comp`, `state`), each
  # of which `seq`s every field before returning it; `genericClosure` forces each new state to
  # read its `key`. So no field is ever an unforced thunk pointing into an earlier step, and the
  # property belongs to the constructors rather than to a list of `seq`s kept in step with them.
  #
  # ITS DOMAIN IS A CLOSED ACCESSOR. A target outside `nodes` is refused by name, as the ordering
  # family refuses a dangling target (`topoOrderCore`): an edge to x ∉ V means (V, E) is not a
  # graph, so it has no SCC partition. A `nodes` entry that is not a string is refused by name
  # too; it cannot be keyed.
  # ROOTED (the `lowlink` door's `{ root; }` option, carried here as a `root` field that only that door's
  # rooted step adds): the search starts at `root` (null: none), then at each unvisited node in key
  # order, and the result is `{ tags; order; }`. The partition, and so every tag, is the same from any
  # root; only the order in which components finish moves with it. Every other caller gets the bare tag
  # map, with nothing built for the order: the cheap `?` test runs first so a `within` name is never
  # forced, and the rooted bindings live inside the rooted branch.
  lowlinkTags =
    who:
    accessor@{ edges, nodes, ... }:
    let
      e = edgesAccessor who edges;
      toKey = attrKey who;
      byKey =
        if builtins.isList nodes then
          keyedAttrs who (map (identifier who) nodes) (v: v)
        else
          throw (say who "the accessor's nodes is a ${builtins.typeOf nodes}, not a list of node ids");
      names = builtins.attrNames byKey;
      verts = builtins.attrValues byKey;
      n = builtins.length names;
      ordOf = builtins.listToAttrs (
        builtins.genList (i: {
          name = builtins.elemAt names i;
          value = i;
        }) n
      );
      ordinal =
        from: w:
        if builtins.isString w && ordOf ? ${toKey w} then
          ordOf.${toKey w}
        else
          throw (say who "edges ${renderId from} names a target outside `nodes`");
      succOf =
        v:
        let
          id = builtins.elemAt verts v;
          es = e id;
        in
        if builtins.isList es then map (ordinal id) es else throw (notEdgeList who id es);

      inherit (trieOf n) empty get set;
      frame =
        v: es: i: low:
        builtins.seq v (
          builtins.seq es (
            builtins.seq i (
              builtins.seq low {
                inherit
                  v
                  es
                  i
                  low
                  ;
              }
            )
          )
        );
      popping =
        root: min: ms:
        builtins.seq root (builtins.seq min (builtins.seq ms { inherit root min ms; }));
      comp = tag: ms: builtins.seq tag (builtins.seq ms { inherit tag ms; });
      state =
        key: map: next: cs: ss: r: pop: out:
        builtins.seq key (
          builtins.seq map (
            builtins.seq next (
              builtins.seq cs (
                builtins.seq ss (
                  builtins.seq r (
                    builtins.seq pop (
                      builtins.seq out {
                        inherit
                          key
                          map
                          next
                          cs
                          ss
                          r
                          pop
                          out
                          ;
                      }
                    )
                  )
                )
              )
            )
          )
        );

      push =
        s: cs: r: v:
        state (s.key + 1) (set s.map v s.next) (s.next + 1) (cell (frame v (succOf v) 0
          s.next
        ) cs) (cell v s.ss) r null s.out;

      step =
        s:
        if s.pop != null then
          let
            w = s.ss.h;
            p = s.pop;
            m = if w < p.min then w else p.min;
            ms = cell w p.ms;
          in
          state (s.key + 1) (set s.map w (-1)) s.next s.cs s.ss.t s.r (
            if w == p.root then null else popping p.root m ms
          ) (if w == p.root then cell (comp m ms) s.out else s.out)
        else if s.cs == null then
          if s.r >= n then
            null
          else if get s.map s.r != 0 then
            state (s.key + 1) s.map s.next null s.ss (s.r + 1) null s.out
          else
            push s null (s.r + 1) s.r
        else
          let
            f = s.cs.h;
          in
          if f.i < builtins.length f.es then
            let
              w = builtins.elemAt f.es f.i;
              mw = get s.map w;
              f' = frame f.v f.es (f.i + 1) (if mw > 0 && mw < f.low then mw else f.low);
            in
            if mw == 0 then
              push s (cell f' s.cs.t) s.r w
            else
              state (s.key + 1) s.map s.next (cell f' s.cs.t) s.ss s.r null s.out
          else
            let
              parent = s.cs.t;
            in
            state (s.key + 1) s.map s.next (
              if parent == null then
                null
              else
                cell (frame parent.h.v parent.h.es parent.h.i (
                  if f.low < parent.h.low then f.low else parent.h.low
                )) parent.t
            ) s.ss s.r (if f.low == get s.map f.v then popping f.v n null else null) s.out;

      run = builtins.genericClosure {
        startSet = [
          (
            if !(accessor ? root && who == "lowlink") || accessor.root == null then
              state 0 empty 1 null null 0 null null
            else
              push (state 0 empty 1 null null 0 null null) null 0 (
                let
                  inherit (accessor) root;
                in
                if builtins.isString root && ordOf ? ${toKey root} then
                  ordOf.${toKey root}
                else
                  throw (say who "root ${renderId root} is not a member of `nodes`")
              )
          )
        ];
        operator =
          s:
          let
            s' = step s;
          in
          if s' == null then [ ] else [ s' ];
      };
      last = builtins.elemAt run (builtins.length run - 1);
    in
    if accessor ? root && who == "lowlink" then
      let
        out = conses last.out;
        count = builtins.length out;
      in
      {
        tags = builtins.listToAttrs (
          builtins.concatMap (
            x:
            map (y: {
              name = builtins.elemAt names y.c.h;
              value = builtins.elemAt verts x.c.h.tag;
            }) (conses x.c.h.ms)
          ) out
        );
        order = builtins.concatLists (
          builtins.genList (
            i:
            let
              ms = (builtins.elemAt out (count - 1 - i)).c.h.ms;
            in
            if ms.t == null then
              [ (builtins.elemAt verts ms.h) ]
            else
              map (y: builtins.elemAt verts y.c.h) (conses ms)
          ) count
        );
      }
    else
      builtins.listToAttrs (
        builtins.concatMap (
          x:
          map (y: {
            name = builtins.elemAt names y.c.h;
            value = builtins.elemAt verts x.c.h.tag;
          }) (conses x.c.h.ms)
        ) (conses last.out)
      );

  # ── THE ARMS, PUBLISHED BY NAME ──
  # Each is the finisher over one arm's tag map, so on a closed accessor the three differ in HOW
  # the partition is found and in nothing else a caller can observe. That is what makes them
  # complementary rather than ranked, and a caller that must have one of them can say so. All
  # three take the same input — a closed accessor, checked once in the finisher — and refuse
  # anything else under their own name.
  # `fbWork`'s tag is its component's smallest member as the BACKWARD pass returns it, and that
  # pass reads `transpose`, whose sources are text: so a representative (and `sccOf`) carrying
  # string context can come back as its text, depending on node order. `fbNode` keeps it.
  fbNode = accessorDoor "fbNode" (accessor: finish "fbNode" accessor (nodeTags accessor));
  fbWork = accessorDoor "fbWork" (accessor: finish "fbWork" accessor (workTags accessor));
  # The arm reached through another door (R6): `who` is `within <door> "lowlink"`.
  # Only the `lowlink` door's rooted step reaches the rooted record; a caller through another door (a
  # `within` name) gets the partition record whatever fields its open record carries.
  lowlinkAs =
    who: accessor:
    if accessor ? root && who == "lowlink" then
      let
        r = lowlinkTags who accessor;
        p = finish who accessor r.tags;
      in
      # The partition fields are the finisher's; `cyclic` and `order` are read off the run alone (`sccOf` is
      # the run's tag map), so reading them does not force the finisher's closed scan: the run examines
      # every edge of every node and refuses an edge outside `nodes` itself.
      {
        inherit (p)
          reps
          bottomUp
          members
          sccs
          sccOf
          condEdges
          depth
          ;
        inherit (cyclicOf who accessor r.tags) cyclic;
        inherit (r) order;
      }
    else
      finish who accessor (lowlinkTags who accessor);
  # lowlink { root? } { nodes; edges; ... }: OPTIONS FIRST, then the open graph record, as `topoOrder`
  # (a data record declares no optional field; `root` on the graph record is refused by name as an
  # option). `lowlink { } g` is the partition record. With `root` it also carries `cyclic` and `order`,
  # read off the one run that finds the partition:
  # - `cyclic` is exactly `cycles` on the same accessor (the same derivation, `cyclicOf`).
  # - `order` lists every node once, each strongly connected component's members together and each
  #   component after every component it reaches: on an acyclic graph a topological order with every
  #   node after its successors, as `topoOrder`'s `order` is after its dependencies. It is the
  #   depth-first FINISHING order of a search that starts at `root`, then at each unvisited node in key
  #   order, expanding each node's successors in its `edges` list order and skipping visited nodes.
  #   Within one component the members' order is deterministic, declared and pinned, not promised.
  # - `root = null` starts the search in key order alone; a `root` outside `nodes` is refused by name;
  #   every other refusal is the arm's own (a non-string node, an edge outside `nodes`, `edges` not a
  #   list).
  # Every field of the rooted record refuses a graph outside its domain: the partition fields through the
  # finisher's closed check, `cyclic` and `order` through the run, which examines every edge and so needs
  # no second scan. With two faults each names the first it meets: the run checks the root first, then
  # edges in search order; the finisher scans in `nodes` order. The order is this ARM's (Tarjan's
  # procedure), so it is published on the arm by name and not on `condensation`, whose default arm may
  # move.
  # The door is built when it is first used, not at import: `lowlink` is a record of the options door's
  # three fields, so loading the library forces neither door. `lowlink { }` returns the one plain
  # record door, built once.
  lowlink =
    let
      options =
        door
          {
            name = "gen-graph.lowlink";
            next = graphSpec;
            optional = [ "root" ];
          }
          (
            o:
            if o ? root then
              graph (accessor: lowlinkAs "lowlink" (accessor // { inherit (o) root; }))
            else
              plain
          );
      graphSpec = {
        name = "gen-graph.lowlink";
        required = [
          "edges"
          "nodes"
        ];
        open = true;
        optionsStep = options;
      };
      graph = door graphSpec;
      plain = graph (lowlinkAs "lowlink");
    in
    {
      inherit (options) __contract __functionArgs __functor;
    };

  # ── THE PARTITION'S CONSUMERS: WHICH NODES LIE ON A CYCLE, AND ONE WALK PER CYCLIC COMPONENT ──
  # A node lies on a cycle iff its strongly connected component has two or more members, or it
  # has an edge to itself (Tarjan 1972, Lemma 9: the SCCs are the classes of mutual reachability,
  # and a singleton class is cyclic exactly when it carries a self-loop). So membership is read
  # off the partition, and the partition is the `lowlink` ARM by name, never the door — these
  # consumers read the tag map and nothing else. Cost is the arm's, Θ((n + m) · log₈ n), plus one
  # accessor read per node for the self-loop test. They moved here from `lib/global.nix` because
  # they are partition consumers now, as `coneRank` moved to the ordering family; the export set
  # is unchanged. Their DOMAIN is the arm's: a closed accessor, refused by name otherwise.
  # The cyclic set is read off a partition's `sccOf`, the one derivation `cycles`, `cyclePaths` and a
  # rooted `lowlink` share.
  cyclicOf =
    door:
    { edges, nodes, ... }:
    sccOf:
    let
      e = edgesAccessor (within door "cycles") edges;
      toKey = attrKey (within door "cycles");
      size = builtins.mapAttrs (_: builtins.length) (
        builtins.groupBy (k: toKey sccOf.${k}) (builtins.attrNames sccOf)
      );
      onCycle = v: size.${toKey sccOf.${toKey v}} > 1 || builtins.elem v (e v);
    in
    {
      inherit sccOf;
      cyclic =
        if builtins.isList nodes then
          builtins.sort builtins.lessThan (builtins.filter onCycle nodes)
        else
          throw (say door "the accessor's nodes is a ${builtins.typeOf nodes}, not a list of node ids");
    };
  cyclesCore =
    accessor:
    (cyclicOf "cycles" accessor (lowlinkAs (within "cycles" "lowlink") accessor).sccOf).cyclic;
  cycles = accessorDoor "cycles" cyclesCore;

  # One representative simple cycle per cyclic component, as an ORDERED node list rotated to
  # begin at the component's smallest key; every consecutive pair is an edge, closing back on the
  # head. Acyclic input => [ ]. ONE per component, not all: enumerating every simple cycle is
  # Johnson 1975, exponential in its output, and deliberately not provided.
  #
  # THE WITNESS is the walk a depth-first search from the component's smallest member `u` finds:
  # search from `u` for `u`, visiting successors in `edges` order and never a node twice,
  # restricted to the component. It is the FIRST simple path from `u` back to `u` in that order —
  # the one `pathsBetween`'s enumeration yields first, which this surface used to read off it —
  # because a node a depth-first search has finished without reaching `u` reaches `u` only through
  # the search's current stack, so re-entering it along another simple path cannot find `u`
  # either. Leaving the component cannot change the answer: a node outside it does not reach `u`.
  # So the walk is the one this surface always returned, found in one pass over the component
  # rather than by enumerating simple paths — which was exponential on a strongly connected random
  # graph and refused any cycle longer than `pathsBetween`'s depth cap.
  #
  # ITERATED, as `lowlink` is: the search's stack is a cons list of frames and its visited set a
  # persistent trie over the component's ordinals, stepped by one `genericClosure` loop whose every
  # record is built by a strict constructor (ADR-0022). Θ((|C| + m_C) · log₈ |C|) per component.
  # The search itself is `witnessOf`, shared with `cycleThrough`.
  cyclePaths = accessorDoor "cyclePaths" (
    accessor@{ edges, nodes, ... }:
    let
      c = cyclicOf "cyclePaths" accessor (lowlinkAs (within "cyclePaths" "lowlink") accessor).sccOf;
      e = edgesAccessor "cyclePaths" edges;
      toKey = attrKey "cyclePaths";
      keyedAttrs' = keyedAttrs "cyclePaths";
      witness =
        members:
        let
          inC = keyedAttrs' members (_: true);
          ks = builtins.attrNames inC;
          ordOf = builtins.listToAttrs (
            builtins.genList (i: {
              name = builtins.elemAt ks i;
              value = i;
            }) (builtins.length ks)
          );
          inherit (trieOf (builtins.length ks)) empty get set;
        in
        witnessOf {
          target = builtins.head (builtins.sort builtins.lessThan members);
          succ = v: builtins.filter (w: inC ? ${toKey w}) (e v);
          inherit empty;
          has = vis: w: get vis ordOf.${toKey w} != 0;
          add = vis: w: set vis ordOf.${toKey w} 1;
        };
    in
    map witness (
      prelude.mapAttrsToList (_: g: g) (builtins.groupBy (k: toKey c.sccOf.${toKey k}) c.cyclic)
    )
  );

  # THE SEARCH BOTH WITNESSES SHARE: a depth-first search from `target` for `target`, successors in
  # `succ` order, every node pushed at most once (`empty`/`has`/`add`, the visited set). The result
  # is the stack when an edge back to `target` is met, read bottom to top — `[ target v₁ … vₖ ]`,
  # every consecutive pair an edge and `vₖ → target` — or `null` when the search exhausts, which
  # is exactly when `target` does not reach itself. Only the successors of pushed nodes are read,
  # each once, when the node is pushed. The visited set is the caller's: a trie over ordinals where
  # the domain is closed (`cyclePaths`), the open-domain `levels` set where it is not
  # (`cycleThrough`).
  witnessOf =
    {
      target,
      succ,
      empty,
      has,
      add,
    }:
    let
      frame =
        v: es: i:
        builtins.seq v (builtins.seq es (builtins.seq i { inherit v es i; }));
      state =
        key: vis: cs: done:
        builtins.seq key (
          builtins.seq vis (
            builtins.seq cs (
              builtins.seq done {
                inherit
                  key
                  vis
                  cs
                  done
                  ;
              }
            )
          )
        );
      step =
        s:
        let
          f = s.cs.h;
        in
        if f.i < builtins.length f.es then
          let
            w = builtins.elemAt f.es f.i;
            rest = cell (frame f.v f.es (f.i + 1)) s.cs.t;
          in
          if w == target then
            state (s.key + 1) s.vis rest true
          else if has s.vis w then
            state (s.key + 1) s.vis rest false
          else
            state (s.key + 1) (add s.vis w) (cell (frame w (succ w) 0) rest) false
        else
          state (s.key + 1) s.vis s.cs.t (s.cs.t == null);
      run = builtins.genericClosure {
        startSet = [ (state 0 empty (cell (frame target (succ target) 0) null) false) ];
        operator = s: if s.done then [ ] else [ (step s) ];
      };
      last = builtins.elemAt run (builtins.length run - 1);
      stack = conses last.cs;
      depth = builtins.length stack;
    in
    if last.cs == null then
      null
    else
      builtins.genList (i: (builtins.elemAt stack (depth - 1 - i)).c.h.v) depth;

  # ── A CYCLE THROUGH A REQUESTED NODE ──
  # `cycleThrough { edges, ... } start → null | [ start v₁ … vₖ ]`. `null` iff `start` does not
  # reach itself; otherwise a simple cycle in `cyclePaths`' own form — it begins at `start`, every
  # consecutive pair is an edge, and the last node has an edge back to `start` (a self-edge gives
  # `[ start ]`). Of the simple cycles through `start` it is the FIRST in successor order, by the
  # argument in `cyclePaths`' comment: `witnessOf` from `start`, unrestricted.
  #
  # The accessor is OPEN, as `selfReachable`'s is: no `nodes`, no partition and no closure of the
  # accessor, so only the successors of nodes pushed before the search ends are read, and a node
  # `start` does not reach is never asked for its edges. The visited set is therefore over an open
  # key domain, `levels` (`lib/preorder.nix`), not `cyclePaths`' ordinal trie. One pass answers
  # both questions `selfReachable` and a witness would ask separately.
  #
  # COST: Θ((|R| + m_R) · log(|R|/32)), counted in `levels` probes and values copied, R the nodes
  # pushed before the search ends — at most `start`'s reachable cone. Each edge read is one
  # `levels.member` (a `catAttrs` over Θ(log(|R|/32)) levels); the inserts copy Θ(|R| log(|R|/32))
  # values in amortised total. `ci --tests-process` pins the class on `sets.elements`. Iterated, so
  # no depth ceiling and no cap option.
  cycleThrough =
    door
      {
        name = "gen-graph.cycleThrough";
        required = [ "edges" ];
        open = true;
      }
      (
        { edges, ... }:
        start:
        let
          e = edgesAccessor "cycleThrough" edges;
          toKey = attrKey "cycleThrough";
        in
        builtins.seq (identifier "cycleThrough" start) (witnessOf {
          target = start;
          succ =
            v:
            let
              es = e v;
            in
            if builtins.isList es then es else throw (notEdgeList "cycleThrough" v es);
          inherit (levels) empty;
          has = vis: w: levels.member vis (toKey w);
          add = vis: w: levels.insert vis (toKey w);
        })
      );

  # ── THE FRONT DOOR ──
  # The default is the `lowlink` arm, reached through `lowlinkAs (within "condensation"
  # "lowlink")` rather than the bare `lowlink` binding, so the finisher's
  # own name is what a caller depending on the delegation's cost/behaviour actually sees —
  # `condensation` is a distinct binding, not an alias, but it delegates the WORK unchanged: same
  # finisher, same tag map, same accessor. Changing the default changes this line and nothing a
  # caller of an arm by name depends on.
  #
  # The default sits on an arm with no accumulator whose forcing is deferred, no recursion and
  # no capped fixpoint, so the default path has no iteration cap to inherit and no refusal that
  # names something other than the caller's graph. Of the three arms it is the one whose cost
  # is Θ((n + m) · log₈ n) on every shape; the per-node arm it replaced is quadratic in the size
  # of one large component (README, *When each arm wins*). The door refuses an open accessor
  # under ITS OWN name (R6): `gen-graph.condensation: … (in lowlink)`, which says both which arm
  # it is bound to and that the caller reached it through `condensation`.
  condensation = accessorDoor "condensation" (lowlinkAs (within "condensation" "lowlink"));

  # ── WHICH EDGES SATISFYING `p` LIE ON A CYCLE ──
  # `cyclicEdgesWhere : labeledGraph → (label → bool) → [ { from; label; to; } ]`.
  # Empty ⇒ no cycle of this graph carries an edge whose label satisfies `p`.
  #
  # It completes a family rather than opening one: `cycles` answers WHICH NODES lie on a
  # cycle, `cyclePaths` answers WHICH WALK, and this answers WHICH EDGES SATISFYING p — the
  # `Where` suffix `reachableWhere` already establishes.
  #
  # THE CONSTRUCTION IS THE COMPOSITION, and it is why the labeled contract had to become
  # total: forget the labels, partition the projection into strongly connected components,
  # then JOIN BACK onto the retained labelled edge list. Two endpoints in one component are
  # mutually reachable, so the edge between them closes a cycle; an edge to itself is one
  # already. The projection ALONE cannot answer this — it has forgotten the labels — and the
  # labelled edges alone cannot either, because being on a cycle is a global property. The
  # pair answers it exactly.
  #
  # THEORY. Apt, Blair & Walker 1988, *Towards a Theory of Declarative Knowledge*, Lemma 1:
  # a program is stratified iff its dependency graph has no cycle containing a negative
  # edge; the proof of the converse decomposes the dependency graph into strongly connected
  # components (archived text at `used/markdown/apt-1988-towards-theory-declarative-
  # knowledge.md`:522-523 and :539, papers `d7c2e73`). So `condensation` is not a
  # construction that happens to agree with the result — it is the primary's own proof
  # method, and this query is that method's graph half.
  #
  # ★ THE GRAPH HALF IS ALL THIS LIBRARY CAN SEE, WHICH IS WHY THE NAME IS WHAT IT IS.
  # Lemma 1 is a BICONDITIONAL between a program property and a graph property. gen-graph
  # has no programs, no relation symbols and no clauses; and which labels count as negative
  # arrives from the caller, so the library does not even know that much. Naming this result
  # after the program-level property would have the library assert a theorem about objects
  # it cannot observe. A caller that does have programs — the well-definedness gate,
  # ruled to gen-view (boundedWellDefinedSchedule) — names it there,
  # where the reading "this label MEANS negation" exists.
  #
  # WITNESSES, not a boolean: a caller refusing a graph has to say which edges did it, and
  # the answer is exactly the material for that message. The order is (from, label, to)
  # ascending so the answer is a function of the graph and not of accessor enumeration.
  #
  # COST: Θ((n + m) · log₈ n) for the partition, on top of one pass over the labelled edges. The
  # partition arm is `lowlink` (above), Tarjan's DFS iterated over a persistent 8-ary
  # trie, which is where the log comes from. The `&&` below short-circuits, so the partition is
  # forced only if some edge satisfies `p`, and then it is forced WHOLE by the first tag read:
  # with `p` never true the surface costs the edge pass alone. Measured in `nrFunctionCalls`
  # (`ci/bench/cost-classes.nix`, arms `cyclicEdgesWhere` / `…One` / `…None`, which bind `p` to
  # every edge / one edge / no edge), `p` on every edge, n = 1000 → 20000: `cycle` 451,095 →
  # 10,660,107, `chain` 446,045 → 10,560,053, `rand` 550,845 → 12,863,196, span exponents 1.06 /
  # 1.06 / 1.05; `nrOpUpdateValuesCopied` flat at 127 on all three. Each doubling inside one
  # trie depth reads ×2.00; the one that adds a level (4000 → 8000) reads ×2.36. Bound to
  # `fbNode` the same `cycle` cells read 10,096,051 → 40,192,051 → 160,384,051 at n = 1000 /
  # 2000 / 4000 (×3.98, ×3.99).
  # ★ THE TRADE, stated rather than absorbed: `fbNode` forced one tag per endpoint lazily, so with
  # `p` true on ONE edge of a 5000-node `cycle` it cost 420,104 calls where this surface now
  # costs 2,605,120 (×6.2). That is a constant factor on a sparse `p`, bought for a class bound on
  # every `p`: `fbNode`'s per-endpoint cost depends on reach, so no threshold on the number of
  # p-edges bounds it, and routing between arms by that count inside the binder would be a
  # second default beside the door's (README, *The partition routing contract*). `p` never true
  # costs 50,021 either way. A target outside `nodes` is refused by this door's name, `(in lowlink)`.
  # `cyclicEdgesWhere p graph` (P2, R7): the predicate configures, the labeled graph is the subject.
  cyclicEdgesWhere =
    p: graph:
    let
      toKey = attrKey "cyclicEdgesWhere";
      plain = edgeMaps.cores.forgetLabels graph;
      # The partition ARM by name, never the door: this consumer reads the tag map and
      # nothing else, so it has no stake in which algorithm the door defaults to.
      inherit (lowlinkAs (within "cyclicEdgesWhere" "lowlink") plain) sccOf;
      hits =
        if !builtins.isList plain.nodes then
          throw (
            say "cyclicEdgesWhere" "the accessor's nodes is a ${builtins.typeOf plain.nodes}, not a list of node ids"
          )
        else
          builtins.concatMap (
            from:
            map
              (e: {
                inherit from;
                label = labelOf "cyclicEdgesWhere" from e;
                to = targetOf "cyclicEdgesWhere" from e;
              })
              (
                builtins.filter (
                  e:
                  (
                    let
                      l = labelOf "cyclicEdgesWhere" from e;
                      b = p l;
                    in
                    if builtins.isBool b then
                      b
                    else
                      badResult "cyclicEdgesWhere" "p" "on the label ${builtins.toJSON l}" "a bool" b
                  )
                  && sccOf.${toKey from} == sccOf.${toKey (targetOf "cyclicEdgesWhere" from e)}
                ) (edgesAt "cyclicEdgesWhere" graph from)
              )
          ) plain.nodes;
      less =
        a: b:
        if a.from != b.from then
          a.from < b.from
        else if a.label != b.label then
          a.label < b.label
        else
          a.to < b.to;
    in
    builtins.seq (callableAt "cyclicEdgesWhere" "p" "a bool" p) (builtins.sort less hits);
in
{
  inherit
    condensation
    condensationOf
    cycles
    cyclePaths
    cycleThrough
    cyclicEdgesWhere
    fbNode
    fbWork
    lowlink
    ;
  # R6: the primitives by their `who`, for a door in another file that reaches them. NOT
  # published — `lib/default.nix` strips it from the surface.
  threaded = {
    lowlink = lowlinkAs;
    condensationOf = finish;
  };
  # The unchecked cores, for another file's internal callers (P2 §p2.3.2). Not published.
  cores = {
    cycles = cyclesCore;
    tags = lowlinkTags;
  };
}
