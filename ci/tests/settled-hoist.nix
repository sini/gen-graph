# A NAME `nodes` DOES NOT LIST, ON THE HOISTED WALKS: `reachableVia` and `selfReachableVia` over
# `hoistEdges g` answer what the listed edges settle and refuse the rest. The sweep holds every graph
# over two listed names and one that may be missing against a model that calls nothing in the library.
# The messages are `tests-error.nix`, `settled-hoist`.
{ genGraph, ... }:
let
  G = genGraph;
  inherit (builtins)
    all
    concatMap
    elem
    filter
    head
    length
    map
    ;
  norm = v: if builtins.isList v then builtins.sort builtins.lessThan v else v;
  attempt =
    v:
    let
      r = builtins.tryEval (builtins.deepSeq v v);
    in
    if r.success then norm r.value else "REFUSED";
  listed = [
    "a"
    "b"
  ];
  names = listed ++ [ "x" ];
  subsets = builtins.foldl' (acc: n: acc ++ map (s: s ++ [ n ]) acc) [ [ ] ];
  graphs = concatMap (a: map (b: { inherit a b; }) (subsets names)) (subsets names);
  isOpen = m: elem "x" (m.a ++ m.b);
  completions =
    m: if isOpen m then map (x: m // { inherit x; }) (subsets (names ++ [ "f" ])) else [ m ];
  walk =
    e: seen: todo:
    if todo == [ ] then
      seen
    else if elem (head todo) seen then
      walk e seen (builtins.tail todo)
    else
      walk e (seen ++ [ (head todo) ]) (builtins.tail todo ++ e.${head todo} or [ ]);
  reach = e: n: walk e [ ] (e.${n} or [ ]);
  doors = {
    reachableVia = {
      model = e: s: filter (n: n != s) (reach e s);
      ask = G.reachableVia;
    };
    selfReachableVia = {
      model = e: s: elem s (reach e s);
      ask = G.selfReachableVia;
    };
  };
  # `through` is what the caller does to the successor function before it asks
  sweep = sweepOver (_: [ ]);
  # `says` is what the accessor answers for the name that may be missing
  sweepOver =
    says: door: through:
    let
      cells = concatMap (
        m:
        let
          succ = through (
            G.hoistEdges {
              nodes = listed;
              edges = id: m.${id} or (says id);
            }
          );
          worlds = completions m;
        in
        map (
          s:
          let
            answers = map (e: norm (door.model e s)) worlds;
          in
          {
            owed = if all (v: v == head answers) answers then head answers else "REFUSED";
            got = attempt (door.ask succ s);
          }
        ) listed
      ) graphs;
      count = p: length (filter p cells);
    in
    {
      settled = count (c: c.owed != "REFUSED");
      unsettled = count (c: c.owed == "REFUSED");
      wrong = count (c: c.got != "REFUSED" && c.got != c.owed);
      refusedThoughSettled = count (c: c.got == "REFUSED" && c.owed != "REFUSED");
    };
  sweepSaying = says: builtins.mapAttrs (_: door: sweepOver says door (succ: succ)) doors;
  ring = {
    nodes = listed;
    edges =
      id:
      {
        a = [ "b" ];
        b = [ "a" ];
      }
      .${id};
  };
  under = through: builtins.mapAttrs (_: door: sweep door through) doors;
  exact = {
    reachableVia = {
      settled = 48;
      unsettled = 80;
      wrong = 0;
      refusedThoughSettled = 0;
    };
    selfReachableVia = {
      settled = 100;
      unsettled = 28;
      wrong = 0;
      refusedThoughSettled = 0;
    };
  };
in
{
  flake.tests.settled-hoist = {
    test-hoisted-walks-answer-exactly-what-is-settled = {
      expr = under (succ: succ);
      expected = exact;
    };
    # A caller's own restriction keeps the items, so it keeps the marks.
    test-a-callers-filter-keeps-the-answers = {
      expr = under (succ: id: filter (_: true) (succ id));
      expected = exact;
    };
    # A caller that rebuilds the items loses the marks. It may be refused a settled yes, and is never
    # served an unsettled answer.
    test-a-caller-that-drops-the-marks-is-refused-not-misled = {
      expr = (under (succ: id: map (i: { inherit (i) key; }) (succ id))).selfReachableVia;
      expected = exact.selfReachableVia // {
        refusedThoughSettled = 52;
      };
    };
    # THE LIMIT OF THE MARK, one side: a copy of the items that answers `[ ]` for a missing name of its own
    # accord. That is the copy's claim, and nothing here can tell it from a listed name without edges.
    test-a-rebuilt-copy-with-its-own-fallback-is-short = {
      expr =
        let
          succ = G.hoistEdges {
            nodes = listed;
            edges = id: { a = [ "x" ]; }.${id} or [ ];
          };
          copy = builtins.listToAttrs (
            map (name: {
              inherit name;
              value = map (i: { inherit (i) key; }) (succ name);
            }) listed
          );
        in
        {
          fallback = G.reachableVia (id: copy.${id} or [ ]) "a";
          throughSucc = attempt (G.reachableVia (id: copy.${id} or (succ id)) "a");
        };
      expected = {
        fallback = [ "x" ];
        throughSucc = "REFUSED";
      };
    };
    # The other side: a mark is the word of the `hoistEdges` that made it. Carried into a graph that does
    # list the name, it refuses a settled answer. Hoisted once with both lists, the two graphs answer.
    test-a-mark-carried-into-another-graph-refuses = {
      expr =
        let
          edges =
            id:
            {
              a = [ "x" ];
              x = [ "b" ];
            }
            .${id} or [ ];
          one = G.hoistEdges {
            nodes = [ "a" ];
            inherit edges;
          };
          two = G.hoistEdges {
            nodes = [
              "x"
              "b"
            ];
            inherit edges;
          };
        in
        {
          joined = attempt (G.reachableVia (id: if id == "a" then one id else two id) "a");
          once = G.reachableVia (G.hoistEdges {
            nodes = [
              "a"
              "x"
              "b"
            ];
            inherit edges;
          }) "a";
        };
      expected = {
        joined = "REFUSED";
        once = [
          "x"
          "b"
        ];
      };
    };
    # A settled yes over a cycle of listed names, by every route: nothing is missing, nothing is refused.
    test-a-settled-cycle-is-yes-by-every-route = {
      expr = map (through: G.selfReachableVia (through (G.hoistEdges ring)) "a") [
        (succ: succ)
        (succ: id: filter (_: true) (succ id))
        (succ: id: map (i: { inherit (i) key; }) (succ id))
      ];
      expected = [
        true
        true
        true
      ];
    };
    # Every answer is the same whatever the accessor says about the missing name: nothing, every listed
    # name and one more, or a throw. So it is never asked.
    test-what-the-accessor-says-of-an-unlisted-name-changes-nothing = {
      expr = map (says: sweepSaying says == sweepSaying (_: [ ])) [
        (
          _:
          listed
          ++ [
            "x"
            "f"
          ]
        )
        (_: throw "an unlisted name's edges were read")
      ];
      expected = [
        true
        true
      ];
    };
    # A name is grown on demand past every one listed, without end. The walk stops at the first unlisted
    # one: the cycle back to `a` is a yes, and the list and `m`'s cycle are open.
    test-a-graph-grown-on-demand-ends-at-the-first-unlisted-name = {
      expr =
        let
          grown = {
            nodes = [
              "a"
              "m"
            ];
            edges =
              id:
              {
                a = [
                  "kid"
                  "a"
                ];
                m = [ "kid" ];
              }
              .${id} or [ "${id}+" ];
          };
          succ = G.hoistEdges grown;
        in
        {
          cycle = G.selfReachableVia succ "a";
          open = attempt (G.selfReachableVia succ "m");
          reach = attempt (G.reachableVia succ "a");
          # the family listed to its end answers whole
          listedWhole = G.reachableVia (G.hoistEdges {
            nodes = [
              "a"
              "kid"
              "kid+"
            ];
            edges =
              id:
              {
                a = [ "kid" ];
                kid = [ "kid+" ];
              }
              .${id} or [ ];
          }) "a";
        };
      expected = {
        cycle = true;
        open = "REFUSED";
        reach = "REFUSED";
        listedWhole = [
          "kid"
          "kid+"
        ];
      };
    };
    # A part of a larger graph, a → b → c → a and d → b. Its `nodes` alone leave the rest unknown, so what
    # leads out is refused. The induced part, whose edges stay inside it, answers for itself.
    test-a-partial-graph-refuses-and-an-induced-one-answers = {
      expr =
        let
          whole =
            id:
            {
              a = [ "b" ];
              b = [ "c" ];
              c = [ "a" ];
              d = [ "b" ];
            }
            .${id} or [ ];
          part = [
            "a"
            "b"
          ];
          partial = G.hoistEdges {
            nodes = part;
            edges = whole;
          };
          induced = G.hoistEdges {
            nodes = part;
            edges = id: filter (t: elem t part) (whole id);
          };
          # the caller's own restriction of the partial one, by key
          kept = id: filter (i: elem i.key part) (partial id);
        in
        {
          partial = map attempt [
            (G.reachableVia partial "a")
            (G.selfReachableVia partial "a")
          ];
          induced = [
            (G.reachableVia induced "a")
            (G.selfReachableVia induced "a")
          ];
          kept = [
            (G.reachableVia kept "a")
            (G.selfReachableVia kept "a")
          ];
        };
      expected = {
        partial = [
          "REFUSED"
          "REFUSED"
        ];
        induced = [
          [ "b" ]
          false
        ];
        kept = [
          [ "b" ]
          false
        ];
      };
    };
    # A hand-written `succ` may carry fields of its own, `open` among them. They mean nothing here: each
    # answer is the one the bare items give, and `b` is walked past to `c` and back to `a`.
    test-a-callers-own-open-field-means-nothing = {
      expr =
        map
          (
            extra:
            let
              succ =
                id:
                map (key: extra // { inherit key; })
                  {
                    a = [ "b" ];
                    b = [ "c" ];
                    c = [ "a" ];
                  }
                  .${id};
            in
            [
              (G.reachableVia succ "a")
              (G.selfReachableVia succ "a")
            ]
          )
          [
            { }
            { open = true; }
            { open = false; }
            { open = "b"; }
            {
              open = throw "a caller's own field was read";
              r.from = "b";
            }
          ];
      expected = builtins.genList (_: [
        [
          "b"
          "c"
        ]
        true
      ]) 5;
    };
  };
}
