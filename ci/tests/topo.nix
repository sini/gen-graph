# Guard tests for the cone-local rank (coneRank) + direct reverse-adjacency
# (directDependents / directDependentsOf).
#
# Edge convention (consumer -> producer): `accessor.edges id = [ids id depends on]`.
# So a sound `coneRank.order` has every PRODUCER before its CONSUMER, i.e. for every
# edge { from = consumer; to = producer; } the producer precedes the consumer.
#
# coneRank is LOAD-BEARING for gen-memo's propagateEager (V-push): the worklist
# drains in producers-first rank order, byte-identical to a full build ONLY IF every
# dependency is ranked before its dependent. directDependents must be DIRECT (the
# immediate reverse neighbours) and NOT the transitive closure (dependentsOf) — the
# distinction is the whole point of the primitive (transitive would re-materialise
# O(|cone|) per move and silently defeat the minimality cutoff).
{
  lib,
  genGraph,
  genPrelude,
  ...
}:
let
  inherit (genGraph)
    mkGraph
    coneRank
    directDependents
    directDependentsOf
    dependentsOf
    condensation
    ;
  prelude = genPrelude;

  # THE PRE-REMEDIATION `coneRank`, verbatim at `f3b520f`. `coneRank` now warms its memo map
  # along the ordering arm's order, which removed a ceiling; the claim that it removed
  # NOTHING ELSE is only assertable by running both arms over the same fixtures in the same
  # cell, so the old construction is reproduced here rather than described.
  coneRankShipped =
    accessor: cone:
    let
      coneSet = prelude.genAttrs cone (_: true);
      inConeProducers = id: builtins.filter (d: coneSet ? ${d}) (accessor.edges id);
      depth = prelude.fix (
        d:
        prelude.genAttrs cone (
          id:
          let
            ps = inConeProducers id;
          in
          if ps == [ ] then 0 else 1 + prelude.foldl' (m: p: prelude.max m d.${p}) 0 ps
        )
      );
      order = builtins.sort (
        a: b: if depth.${a} == depth.${b} then a < b else depth.${a} < depth.${b}
      ) cone;
    in
    {
      inherit order depth;
    };
  reversed =
    xs: builtins.genList (i: builtins.elemAt xs (builtins.length xs - 1 - i)) (builtins.length xs);

  # --- A -> B -> X chain (edges: B deps A, X deps B). Producer A first. ---------
  chain = mkGraph {
    edges = [
      {
        from = "B";
        to = "A";
      }
      {
        from = "X";
        to = "B";
      }
    ];
  };

  # --- diamond: D deps {B,C}, B deps A, C deps A. Producer A first, D last. ------
  diamond = mkGraph {
    edges = [
      {
        from = "B";
        to = "A";
      }
      {
        from = "C";
        to = "A";
      }
      {
        from = "D";
        to = "B";
      }
      {
        from = "D";
        to = "C";
      }
    ];
  };
  diamondEdges = [
    {
      from = "B";
      to = "A";
    }
    {
      from = "C";
      to = "A";
    }
    {
      from = "D";
      to = "B";
    }
    {
      from = "D";
      to = "C";
    }
  ];

  # --- wide fan: c0..c3 each depend on a single producer p. p first. ------------
  wideFan = mkGraph {
    edges =
      map
        (c: {
          from = c;
          to = "p";
        })
        [
          "c0"
          "c1"
          "c2"
          "c3"
        ];
  };
  wideFanEdges =
    map
      (c: {
        from = c;
        to = "p";
      })
      [
        "c0"
        "c1"
        "c2"
        "c3"
      ];

  # index of x in a list (linear scan; fixtures are tiny).
  indexOf =
    xs: x:
    let
      go =
        i: rest:
        if rest == [ ] then
          -1
        else if builtins.head rest == x then
          i
        else
          go (i + 1) (builtins.tail rest);
    in
    go 0 xs;
  precedes =
    order: a: b:
    indexOf order a < indexOf order b;
  # every edge { from = consumer; to = producer; } has producer before consumer.
  producersFirst = order: edgeList: builtins.all (e: precedes order e.to e.from) edgeList;

  # ── THE GAPPED-CONE CELLS' SHARED PARTS ──
  acc = m: { edges = id: m.${id} or [ ]; };
  answer =
    v:
    let
      r = builtins.tryEval (builtins.deepSeq v v);
    in
    if r.success then r.value else null;
  orderOf =
    rank: m: cone:
    answer (rank (acc m) cone).order;
  ends = [
    "a"
    "b"
  ];
  gapped = {
    a = [ "x" ];
    x = [ "b" ];
  };
  below = last: {
    edges =
      id:
      if id == "a" then
        [ "o1" ]
      else if id == "b" then
        [ ]
      else
        let
          i = builtins.fromJSON (builtins.substring 1 (-1) id);
        in
        if i < 20000 then [ "o${toString (i + 1)}" ] else last;
  };
  # every loop-free graph on `vs`, as target lists
  graphsOn =
    vs:
    builtins.foldl' (
      gs: from:
      let
        rows = subsets (builtins.filter (v: v != from) vs);
      in
      builtins.concatMap (g: map (targets: g // { ${from} = targets; }) rows) gs
    ) [ { } ] vs;
  subsets = builtins.foldl' (acc: x: acc ++ map (s: s ++ [ x ]) acc) [ [ ] ];
  threeNodes =
    builtins.concatMap
      (
        g:
        map (cone: { inherit g cone; }) (
          builtins.filter (c: c != [ ]) (subsets [
            "a"
            "b"
            "c"
          ])
        )
      )
      (graphsOn [
        "a"
        "b"
        "c"
      ]);
  fourNodes =
    map
      (g: {
        inherit g;
        cone = ends;
      })
      (graphsOn [
        "a"
        "b"
        "x"
        "y"
      ]);
  # the nodes a path of one or more edges from `from` reaches, stepping on only through `inner`
  reached =
    g: inner: from:
    let
      grow =
        seen:
        let
          next = builtins.filter (
            v: builtins.elem v seen || builtins.any (s: inner s && builtins.elem v g.${s}) seen
          ) (builtins.attrNames g);
        in
        if next == builtins.sort builtins.lessThan seen then next else grow next;
    in
    grow g.${from};
  cyclicIn = g: cone: builtins.any (v: builtins.elem v (reached g (w: builtins.elem w cone) v)) cone;
  # The kept construction has no cycle refusal: a cyclic cone aborts it uncatchably.
  acyclic = builtins.filter ({ g, cone }: !(cyclicIn g cone));
  tally =
    rank: rows:
    let
      judged = map (
        { g, cone }:
        let
          inside = v: builtins.elem v cone;
          gap = builtins.any (
            v: builtins.any (x: !inside x && builtins.any inside (reached g (w: !inside w) x)) g.${v}
          ) cone;
          order = orderOf rank g cone;
          position = builtins.listToAttrs (
            lib.imap0 (i: name: {
              inherit name;
              value = i;
            }) order
          );
        in
        {
          served = order != null;
          wrong =
            order != null
            && builtins.any (
              v: builtins.any (d: inside d && d != v && position.${d} > position.${v}) (reached g (_: true) v)
            ) cone;
          misjudged = (order != null) != !(cyclicIn g cone || gap);
        }
      ) rows;
      count = f: builtins.length (builtins.filter f judged);
    in
    {
      rows = builtins.length rows;
      wrong = count (r: r.wrong);
      misjudged = count (r: r.misjudged);
      served = count (r: r.served);
    };
in
{
  flake.tests.topo = {
    # --- coneRank: producers-first order ---------------------------------------

    # 3-chain A->B->X: producers-first order is exactly [A B X], depths 0,1,2.
    test-conerank-chain-order = {
      expr = (coneRank chain chain.nodes).order;
      expected = [
        "A"
        "B"
        "X"
      ];
    };
    test-conerank-chain-depth = {
      expr = (coneRank chain chain.nodes).depth;
      expected = {
        A = 0;
        B = 1;
        X = 2;
      };
    };

    # diamond: every edge has its producer before its consumer in `order`.
    test-conerank-diamond-deps-first = {
      expr = producersFirst (coneRank diamond diamond.nodes).order diamondEdges;
      expected = true;
    };
    # diamond depths: A=0, B=C=1, D=2 (1 + max(depth B, depth C)).
    test-conerank-diamond-depth = {
      expr = (coneRank diamond diamond.nodes).depth;
      expected = {
        A = 0;
        B = 1;
        C = 1;
        D = 2;
      };
    };

    # wide fan: every consumer's single producer p precedes it in `order`.
    test-conerank-widefan-deps-first = {
      expr = producersFirst (coneRank wideFan wideFan.nodes).order wideFanEdges;
      expected = true;
    };
    # the producer p ranks first (depth 0); every consumer depth 1.
    test-conerank-widefan-producer-first = {
      expr = builtins.head (coneRank wideFan wideFan.nodes).order;
      expected = "p";
    };

    # cone-local: ranking a SUB-cone {B,X} (A excluded) makes B a depth-0 root —
    # the in-cone producer set of B is empty once A is out of the cone.
    test-conerank-subcone-local = {
      expr =
        (coneRank chain [
          "B"
          "X"
        ]).depth;
      expected = {
        B = 0;
        X = 1;
      };
    };

    # topological consistency: coneRank.order agrees with the whole-graph reference
    # condensation.bottomUp — for every edge the producer precedes the consumer in
    # BOTH (robust to tie-break differences).
    test-conerank-agrees-condensation = {
      expr = {
        coneRank = producersFirst (coneRank diamond diamond.nodes).order diamondEdges;
        cond = producersFirst (condensation diamond).bottomUp diamondEdges;
      };
      expected = {
        coneRank = true;
        cond = true;
      };
    };

    # --- coneRank before against after, on THIS FILE'S fixtures -----------------
    # The generated shapes are in `arms.nix`; these are the shipped guard fixtures, the
    # sub-cone among them, because the cone-local reading is what a whole-graph driver
    # could most easily have broken. Whole `order` and whole `depth` map, per fixture.
    test-conerank-pre-post-diamond = {
      expr = coneRank diamond diamond.nodes;
      expected = coneRankShipped diamond diamond.nodes;
    };
    test-conerank-pre-post-widefan = {
      expr = coneRank wideFan wideFan.nodes;
      expected = coneRankShipped wideFan wideFan.nodes;
    };
    test-conerank-pre-post-chain = {
      expr = coneRank chain chain.nodes;
      expected = coneRankShipped chain chain.nodes;
    };
    test-conerank-pre-post-subcone = {
      expr = coneRank chain [
        "B"
        "X"
      ];
      expected = coneRankShipped chain [
        "B"
        "X"
      ];
    };
    # ARMED CONTROL for the four cells above: a reversed order must not compare equal on
    # any of them, so the comparison is not agreeing with whatever it is handed.
    test-conerank-pre-post-armed-control = {
      expr = map (fx: (coneRank fx fx.nodes).order == reversed (coneRankShipped fx fx.nodes).order) [
        diamond
        wideFan
        chain
      ];
      expected = [
        false
        false
        false
      ];
    };

    # --- the ordering door against the ordering arm, on these fixtures ----------
    # `coneRank` below now takes its warming order from `topoOrderKahn`, the arm published
    # by name, so the arm's verdict on these three graphs is part of this file's subject.
    # Element-wise on the whole emitted sequence; the armed reversal control is in
    # `arms.nix`. The accessors are projected to `{ nodes; edges; }` because `mkGraph` also
    # carries `parent`/`nodeData`, which the ordering formal does not accept. These shapes
    # admit more than one order, so the agreement pins the door's pick: not a contract
    # (`lib/order.nix`, the door's clause 3); re-baseline deliberately.
    test-topo-door-agrees-with-arm-change-detector =
      let
        fxs = map (g: { inherit (g) nodes edges; }) [
          chain
          diamond
          wideFan
        ];
      in
      {
        expr = map (fx: (genGraph.topoOrder { } fx).order) fxs;
        expected = map (fx: (genGraph.topoOrderKahn { } fx).order) fxs;
      };

    # --- directDependents / directDependentsOf: DIRECT, not transitive ----------

    # On A->B->X: A's DIRECT dependent is just B; the TRANSITIVE dependents are B,X.
    test-direct-not-transitive = {
      expr = {
        direct = directDependentsOf chain "A";
        transitive = dependentsOf chain "A";
      };
      expected = {
        direct = [ "B" ];
        transitive = [
          "B"
          "X"
        ];
      };
    };

    # B's direct dependent is X (the next link).
    test-direct-mid-chain = {
      expr = directDependentsOf chain "B";
      expected = [ "X" ];
    };

    # X is a sink: no consumer reads it, so directDependentsOf returns [].
    test-direct-sink-empty = {
      expr = directDependentsOf chain "X";
      expected = [ ];
    };

    # the full reverse-adjacency map keys only producers that have a dependent.
    test-direct-full-map = {
      expr = directDependents chain;
      expected = {
        A = [ "B" ];
        B = [ "X" ];
      };
    };

    # diamond: A's direct dependents are B and C (both immediate consumers of A).
    test-direct-diamond-fan = {
      expr = builtins.sort builtins.lessThan (directDependentsOf diamond "A");
      expected = [
        "B"
        "C"
      ];
    };

    # ── A CONE WITH A GAP HAS NO RANK ──
    #
    # A gap is a path between two cone nodes, or from one back to itself, that passes only through
    # nodes outside the cone. The recurrence counts in-cone producers, so it cannot see one. Which
    # nodes the refusal names is asserted on `./ci#testsError`.
    test-conerank-gap-is-refused-on-either-field = {
      expr = {
        order = orderOf coneRank gapped ends;
        depth = answer (coneRank (acc gapped) ends).depth;
        outsideNodes = answer (coneRank (acc gapped // { nodes = ends; }) ends).order;
      };
      expected = {
        order = null;
        depth = null;
        outsideNodes = null;
      };
    };
    # The returning path is five steps long and passes a side loop.
    test-conerank-gap-of-any-length-is-refused = {
      expr = orderOf coneRank {
        a = [ "p" ];
        p = [
          "q"
          "z"
        ];
        q = [ "r" ];
        r = [
          "s"
          "p"
        ];
        s = [ "t" ];
        t = [ "b" ];
      } ends;
      expected = null;
    };
    test-conerank-gap-from-a-node-to-itself-is-refused = {
      expr = orderOf coneRank {
        a = [ "x" ];
        x = [ "a" ];
      } [ "a" ];
      expected = null;
    };
    # An accessor that cannot answer for `x` is not one that says `x` is a leaf.
    test-conerank-accessor-throwing-outside-the-cone-is-refused = {
      expr =
        answer
          (coneRank {
            edges =
              id:
              {
                a = [ "x" ];
                b = [ ];
              }
              .${id} or (throw "no node ${id}");
          } ends).order;
      expected = null;
    };
    test-conerank-ill-typed-target-outside-the-cone-is-catchable = {
      expr = orderOf coneRank {
        a = [ "x" ];
        x = [ 42 ];
      } [ "a" ];
      expected = null;
    };
    # 20,000 outside nodes below `a`: past any fixed number of steps, and past the frame ceiling of
    # a walk that recurses. The last one leads to `b` or nowhere.
    test-conerank-walks-a-long-outside-chain = {
      expr = {
        returning = answer (coneRank (below [ "b" ]) ends).order;
        ending = answer (coneRank (below [ ]) ends).order;
      };
      expected = {
        returning = null;
        ending = ends;
      };
    };

    # LIVE CONTROLS on the same predicate: the gap filled, edges that leave and do not return, an
    # outside cycle, and a cone no edge leaves over an accessor that answers for nothing else.
    test-conerank-cones-without-a-gap-are-served = {
      expr = {
        filled = orderOf coneRank gapped [
          "a"
          "x"
          "b"
        ];
        leaving = orderOf coneRank gapped [
          "a"
          "x"
        ];
        outsideCycle = orderOf coneRank {
          a = [ "x" ];
          x = [ "y" ];
          y = [ "x" ];
        } [ "a" ];
        closed =
          answer
            (coneRank {
              edges =
                id:
                {
                  a = [ "b" ];
                  b = [ ];
                }
                .${id} or (throw "read outside the cone: ${id}");
            } ends).order;
      };
      expected = {
        filled = [
          "b"
          "x"
          "a"
        ];
        leaving = [
          "x"
          "a"
        ];
        outsideCycle = [ "a" ];
        closed = [
          "b"
          "a"
        ];
      };
    };

    # EVERY loop-free graph on three nodes under every non-empty cone (448), and on four nodes under
    # the cone of two (4,096), against a definition of gap and cycle that shares nothing with the
    # library: `wrong` counts served orders that put a node before one it depends on, `misjudged`
    # counts cones served with a gap or a cycle, or refused without one. The construction this file
    # keeps reads wrong orders on both sweeps, so a zero is a reading.
    test-conerank-every-small-graph-is-ordered-or-refused = {
      expr = {
        three = tally coneRank threeNodes;
        four = tally coneRank fourNodes;
        threeShippedWrong = (tally coneRankShipped (acyclic threeNodes)).wrong > 0;
        fourShippedWrong = (tally coneRankShipped (acyclic fourNodes)).wrong > 0;
      };
      expected = {
        three = {
          rows = 448;
          wrong = 0;
          misjudged = 0;
          served = 184;
        };
        four = {
          rows = 4096;
          wrong = 0;
          misjudged = 0;
          served = 480;
        };
        threeShippedWrong = true;
        fourShippedWrong = true;
      };
    };
  };
}
