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

  # --- cones an edge leaves. `rankOf nodes rel cone` is the order, or null where it is refused; `nodes`
  # null passes a record without them, and `rel` answers for its own names alone.
  rankOf =
    nodes: rel: cone:
    let
      r = builtins.tryEval (
        let
          o =
            (coneRank ({ edges = id: rel.${id}; } // (if nodes == null then { } else { inherit nodes; })) cone)
            .order;
        in
        builtins.deepSeq o o
      );
    in
    if r.success then r.value else null;
  ab = [
    "a"
    "b"
  ];
  abx = ab ++ [ "x" ];
  componentNodes = [
    "b"
    "p"
    "q"
    "z"
    "x1"
    "x2"
  ];
  componentRel = {
    b = [ "x1" ];
    x1 = [ "x2" ];
    x2 = [ "p" ];
    p = [ ];
    q = [ "x2" ];
    z = [ ];
  };

  # Every graph over a, b, x and the unlisted u, and what is certain in it by brute force: an order is
  # certain when it is right for every choice of u's edges. It shares nothing with the library.
  oracle =
    let
      bit = n: i: builtins.bitAnd (n / (builtins.elemAt powers i)) 1 == 1;
      powers = [
        1
        2
        4
        8
        16
        32
        64
        128
        256
      ];
      pick =
        n: from: names:
        builtins.concatLists (prelude.imap0 (i: x: if bit n (from + i) then [ x ] else [ ]) names);
      reaches =
        m: from: to:
        builtins.any (x: x.key == to) (
          builtins.genericClosure {
            startSet = map (key: { inherit key; }) m.${from};
            operator = x: map (key: { inherit key; }) m.${x.key};
          }
        );
      # `a` or `b` stands first; it must not depend on the other.
      right = m: order: !(reaches m (builtins.elemAt order 0) (builtins.elemAt order 1));
      certain =
        m: order: builtins.all (n: right (m // { u = pick n 0 abx; }) order) (builtins.genList (n: n) 8);
      row =
        n:
        let
          m = {
            a = pick n 0 [
              "b"
              "x"
              "u"
            ];
            b = pick n 3 [
              "a"
              "x"
              "u"
            ];
            x = pick n 6 [
              "a"
              "b"
              "u"
            ];
          };
          served = rankOf abx m ab;
          shipped =
            let
              r = builtins.tryEval (coneRankShipped { edges = id: m.${id}; } ab).order;
            in
            if builtins.elem "b" m.a && builtins.elem "a" m.b then null else r.value;
        in
        {
          served = served != null;
          uncertain = served != null && !(certain m served);
          certainRefused = served == null && shipped != null && certain m shipped;
          moved = served != null && served != shipped;
          shippedUncertain = shipped != null && !(certain m shipped);
        };
      rows = builtins.genList row 512;
      count = f: builtins.length (builtins.filter (r: r.${f}) rows);
    in
    builtins.mapAttrs (f: _: count f) (builtins.head rows);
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

    # --- an edge that leaves the cone -------------------------------------------
    # A dependency through a name outside the cone, which the recurrence cannot see. Every arm has a member
    # with a later one: the listed path back, the unlisted name that may lead there, a member that is not
    # listed itself, a record without `nodes`, and a path only the components show (b → x1 → x2 → p, where
    # x2 was reached first from q).
    test-conerank-an-order-that-is-not-certain-is-refused = {
      expr = {
        pathBack = rankOf abx {
          a = [ "x" ];
          x = [ "b" ];
          b = [ ];
        } ab;
        unlisted = rankOf ab {
          a = [ "x" ];
          b = [ ];
        } ab;
        memberNotListed = rankOf [ "b" ] {
          a = [ ];
          b = [ ];
        } ab;
        withoutNodes = rankOf null {
          a = [ "x" ];
          b = [ ];
        } ab;
        onlyTheComponentsShow = rankOf componentNodes componentRel [
          "b"
          "p"
          "q"
          "z"
        ];
      };
      expected = {
        pathBack = null;
        unlisted = null;
        memberNotListed = null;
        withoutNodes = null;
        onlyTheComponentsShow = null;
      };
    };
    # CONTROLS on the same reads: nothing here is out of place, so each order is the ranking's own.
    test-conerank-a-certain-order-is-served = {
      expr = {
        noWayBack = rankOf abx {
          a = [ "x" ];
          x = [ ];
          b = [ ];
        } ab;
        alreadyFirst = rankOf abx {
          a = [
            "b"
            "x"
          ];
          x = [ "b" ];
          b = [ ];
        } ab;
        backToItself = rankOf abx {
          a = [ "x" ];
          x = [ "a" ];
          b = [ ];
        } ab;
        lastLeadsAnywhere = rankOf ab {
          b = [
            "x"
            "a"
          ];
          a = [ ];
        } ab;
        closedWithoutNodes = rankOf null {
          a = [ "b" ];
          b = [ ];
        } ab;
        repeated =
          rankOf abx
            {
              a = [ "x" ];
              x = [ ];
              b = [ ];
            }
            [
              "b"
              "a"
              "b"
              "a"
            ];
        empty = rankOf [ ] { } [ ];
        # x generates names without end; without `nodes` it is not asked, and `a` is the last member.
        endless = (coneRank { edges = id: if id == "a" then [ "x" ] else [ "${id}x" ]; } [ "a" ]).order;
      };
      expected = {
        noWayBack = ab;
        alreadyFirst = [
          "b"
          "a"
        ];
        backToItself = ab;
        lastLeadsAnywhere = ab;
        closedWithoutNodes = [
          "b"
          "a"
        ];
        repeated = [
          "a"
          "a"
          "b"
          "b"
        ];
        empty = [ ];
        endless = [ "a" ];
      };
    };
    # All 512 graphs: no uncertain order served, no certain one refused, none changed. The construction
    # this file keeps serves uncertain ones, so the zeros are a reading.
    test-conerank-against-brute-force = {
      expr = oracle;
      expected = {
        served = 120;
        uncertain = 0;
        certainRefused = 0;
        moved = 0;
        shippedUncertain = 264;
      };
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
  };
}
