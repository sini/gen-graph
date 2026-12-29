# A NAME `nodes` DOES NOT LIST, ON THE FORWARD WALKS: given a record that carries `nodes`, the walk
# doors answer what the listed edges settle and refuse the rest by name. A record without `nodes`
# keeps today's walks. The sweep holds every graph over two listed names and one that may be missing
# against a model written here from the queries' definitions, which calls nothing in the library: an
# answer is settled when it is the same for every set of edges the missing name could have. The
# messages are `tests-error.nix`, `settled-walks`.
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
    ;
  norm = v: if builtins.isList v then builtins.sort builtins.lessThan v else v;
  attempt =
    v:
    let
      r = builtins.tryEval (builtins.deepSeq v v);
    in
    if r.success then norm r.value else "REFUSED";

  # ── THE MODEL ──
  listed = [
    "a"
    "b"
  ];
  names = listed ++ [ "x" ];
  subsets = builtins.foldl' (acc: n: acc ++ map (s: s ++ [ n ]) acc) [ [ ] ];
  graphs = concatMap (a: map (b: { inherit a b; }) (subsets names)) (subsets names);
  isOpen = m: elem "x" (m.a ++ m.b);
  # every edge set the missing name could have; `f` stands for any name nobody mentions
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
  # R+(n): what n reaches in one step or more
  reach = e: n: walk e [ ] (e.${n} or [ ]);
  paths =
    e: s: t:
    let
      dfs =
        seen: cur:
        if cur == t then
          [ [ t ] ]
        else if elem cur seen then
          [ ]
        else
          concatMap (nx: map (p: [ cur ] ++ p) (dfs (seen ++ [ cur ]) nx)) (e.${cur} or [ ]);
    in
    dfs [ ] s;

  # one cell per question: the model's answer over a set of edges, and the library's over a record
  questions = {
    canReach = concatMap (
      s:
      map (t: {
        at = "${s} ${t}";
        model = e: elem t (reach e s);
        ask = r: G.canReach r s t;
      }) names
    ) listed;
    selfReachable = map (s: {
      at = s;
      model = e: elem s (reach e s);
      ask = r: G.selfReachable r s;
    }) listed;
    reachableFrom = map (s: {
      at = s;
      model = e: filter (n: n != s) (reach e s);
      ask = r: G.reachableFrom r s;
    }) listed;
    pathsBetween = concatMap (
      s:
      map (t: {
        at = "${s} ${t}";
        model = e: paths e s t;
        ask = r: G.pathsBetween { } r s t;
      }) names
    ) listed;
    coScc = [
      {
        at = "a b";
        model = e: elem "b" (reach e "a") && elem "a" (reach e "b");
        ask = r: G.coScc r "a" "b";
      }
    ];
  };
  edgesOf = m: id: m.${id} or [ ];
  guarded = m: {
    nodes = listed;
    edges = edgesOf m;
  };
  plain = m: { edges = edgesOf m; };

  # each cell's settled answer, or "REFUSED" where the completions disagree
  owed =
    m: q:
    let
      worlds = map (e: norm (q.model e)) (completions m);
    in
    if all (w: w == head worlds) worlds then head worlds else "REFUSED";
  cellsOf =
    qs:
    concatMap (
      m:
      map (q: {
        open = isOpen m;
        at = "a:${toString m.a} b:${toString m.b} / ${q.at}";
        owed = owed m q;
        got = attempt (q.ask (guarded m));
        today = attempt (q.ask (plain m));
      }) qs
    ) graphs;
  sweep =
    qs:
    let
      cells = cellsOf qs;
      onOpen = filter (c: c.open) cells;
      onClosed = filter (c: !c.open) cells;
    in
    {
      wrong = map (c: c.at) (filter (c: c.got != c.owed) cells);
      answered = length (filter (c: c.owed != "REFUSED") onOpen);
      refused = length (filter (c: c.owed == "REFUSED") onOpen);
      # on a graph with no missing name, the answer a record without `nodes` gets
      closedAsToday = length (filter (c: c.got == c.today) onClosed);
      # what a record without `nodes` serves that no completion settles: today's silent answers
      servedToday = length (filter (c: c.owed == "REFUSED" && c.today != "REFUSED") onOpen);
    };
  counts = {
    canReach = [
      228
      60
      96
    ];
    selfReachable = [
      68
      28
      32
    ];
    reachableFrom = [
      16
      80
      32
    ];
    pathsBetween = [
      224
      64
      96
    ];
    coScc = [
      28
      20
      16
    ];
  };

  # `coScc z v` with `z` unlisted: `z`'s edges are unknown too, and `x`, where missing, may lead to it.
  unlistedCells = concatMap (
    m:
    map (
      v:
      let
        tail' = names ++ [
          "z"
          "f"
        ];
        worlds = concatMap (
          z:
          map (e: elem v (reach e "z") && elem "z" (reach e v)) (
            if isOpen m then map (x: m // { inherit x z; }) (subsets tail') else [ (m // { inherit z; }) ]
          )
        ) (subsets tail');
      in
      {
        owed = if all (w: w == head worlds) worlds then head worlds else "REFUSED";
        got = attempt (G.coScc (guarded m) "z" v);
        today = attempt (G.coScc (plain m) "z" v);
      }
    ) listed
  ) graphs;

  # ── ONE TYPO ──
  # web → apii (a typo), api → db
  typoEdges =
    id:
    {
      web = [ "apii" ];
      api = [ "db" ];
    }
    .${id} or [ ];
  typo = {
    nodes = [
      "web"
      "api"
      "db"
    ];
    edges = typoEdges;
  };
  # the same names, all listed; `apii` leads nowhere
  twin = typo // {
    nodes = typo.nodes ++ [ "apii" ];
  };
  # an accessor that throws for the unlisted start `zz` and the missing `apii`
  strict = typo // {
    edges =
      id: if id == "zz" || id == "apii" then throw "an unlisted name's edges were read" else typoEdges id;
  };
  cycle = {
    nodes = [
      "a"
      "b"
    ];
    edges =
      id:
      {
        a = [ "b" ];
        b = [ "a" ];
      }
      .${id} or [ ];
  };
  # a → x (missing), b → a
  ab = {
    nodes = [
      "a"
      "b"
    ];
    edges =
      id:
      {
        a = [ "x" ];
        b = [ "a" ];
      }
      .${id} or [ ];
  };
  store = builtins.toFile "gen-graph-settled-walks" "x";
  ctx = s: "${builtins.substring 0 0 store}${s}";

  # ── THE EDGE MAP ──
  # a → x, b; b → c; x is missing
  first = {
    nodes = [
      "a"
      "b"
      "c"
    ];
    edges =
      id:
      {
        a = [
          "x"
          "b"
        ];
        b = [ "c" ];
      }
      .${id} or [ ];
  };
  # a → x, c → d: one refusing row, one settled
  mixedGraph = {
    nodes = [
      "a"
      "c"
      "d"
    ];
    edges =
      id:
      {
        a = [ "x" ];
        c = [ "d" ];
      }
      .${id} or [ ];
  };
  mixed = G.materialize mixedGraph;
  hand = {
    c = [ "d" ];
  };
in
{
  flake.tests.settled-walks =
    builtins.listToAttrs (
      map (n: {
        name = "test-${n}-answers-exactly-what-the-listed-edges-settle";
        value = {
          expr = sweep questions.${n};
          expected = {
            wrong = [ ];
            answered = builtins.elemAt counts.${n} 0;
            refused = builtins.elemAt counts.${n} 1;
            closedAsToday = builtins.elemAt counts.${n} 2;
            servedToday = builtins.elemAt counts.${n} 1;
          };
        };
      }) (builtins.attrNames questions)
    )
    // {
      # An unlisted first argument refuses nothing by itself: the second probe may settle `false`.
      test-coScc-with-an-unlisted-start-answers-exactly-what-is-settled = {
        expr = {
          wrong = length (filter (c: c.got != c.owed) unlistedCells);
          settled = length (filter (c: c.owed != "REFUSED") unlistedCells);
          refused = length (filter (c: c.owed == "REFUSED") unlistedCells);
          servedToday = length (filter (c: c.owed == "REFUSED" && c.today != "REFUSED") unlistedCells);
        };
        expected = {
          wrong = 0;
          settled = 48;
          refused = 80;
          servedToday = 80;
        };
      };

      test-canReach-on-a-typo = {
        expr =
          map (q: attempt (G.canReach (builtins.elemAt q 0) (builtins.elemAt q 1) (builtins.elemAt q 2)))
            [
              [
                typo
                "api"
                "db"
              ]
              [
                typo
                "db"
                "web"
              ]
              [
                twin
                "web"
                "db"
              ]
              [
                typo
                "db"
                "zz"
              ]
              [
                typo
                "web"
                "apii"
              ]
              [
                typo
                "web"
                "db"
              ]
              [
                typo
                "zz"
                "db"
              ]
              [
                typo
                "zz"
                "zz"
              ]
              [
                { inherit (typo) edges; }
                "web"
                "db"
              ]
            ];
        expected = [
          true
          false
          false
          false
          true
          "REFUSED"
          "REFUSED"
          "REFUSED"
          false
        ];
      };
      test-selfReachable-on-a-typo = {
        expr = map (q: attempt (G.selfReachable (builtins.elemAt q 0) (builtins.elemAt q 1))) [
          [
            cycle
            "a"
          ]
          [
            typo
            "db"
          ]
          [
            typo
            "web"
          ]
          [
            typo
            "zz"
          ]
        ];
        expected = [
          true
          false
          "REFUSED"
          "REFUSED"
        ];
      };
      test-reachableFrom-on-a-typo = {
        expr = map (s: attempt (G.reachableFrom typo s)) [
          "api"
          "web"
          "zz"
        ];
        expected = [
          [ "db" ]
          "REFUSED"
          "REFUSED"
        ];
      };
      # An unlisted start's edges are never asked: the refusal is the library's, not the accessor's.
      test-an-unlisted-starts-edges-are-never-read = {
        expr = map attempt [
          (G.reachableFrom strict "api")
          (G.canReach strict "web" "apii")
          (G.pathsBetween { } strict "web" "apii")
          (G.coScc strict "zz" "db")
        ];
        expected = [
          [ "db" ]
          true
          [
            [
              "web"
              "apii"
            ]
          ]
          false
        ];
      };
      test-reachableWhere-on-a-typo = {
        expr = map attempt [
          (G.reachableWhere typo "api" (_: true))
          (G.reachableWhere typo "web" (_: true))
          (G.reachableWhere typo "zz" (_: true))
        ];
        expected = [
          [ "db" ]
          "REFUSED"
          "REFUSED"
        ];
      };
      test-pathsBetween-on-a-typo = {
        expr = map (q: attempt (G.pathsBetween { } typo (builtins.elemAt q 0) (builtins.elemAt q 1))) [
          [
            "api"
            "db"
          ]
          [
            "web"
            "apii"
          ]
          [
            "zz"
            "zz"
          ]
          [
            "web"
            "db"
          ]
          [
            "zz"
            "db"
          ]
        ];
        expected = [
          [
            [
              "api"
              "db"
            ]
          ]
          [
            [
              "web"
              "apii"
            ]
          ]
          [ [ "zz" ] ]
          "REFUSED"
          "REFUSED"
        ];
      };
      test-coScc-on-a-typo = {
        expr = map attempt [
          (G.coScc typo "web" "api")
          (G.coScc typo "zz" "db")
          (G.coScc cycle "a" "b")
          (G.coScc typo "zz" "zz")
          (G.coScc ab "a" "b")
          (G.coScc typo "web" "zz")
        ];
        expected = [
          false
          false
          true
          true
          "REFUSED"
          "REFUSED"
        ];
      };

      # A name is compared by its text: context on a listed node leaves the answer as it is, and a
      # missing name with context refuses catchably.
      test-a-name-with-context = {
        expr = {
          listed = map attempt [
            (G.canReach (
              typo
              // {
                nodes = [
                  "web"
                  "api"
                  (ctx "db")
                ];
              }
            ) "api" (ctx "db"))
            (G.reachableFrom {
              nodes = [
                (ctx "api")
                "db"
              ];
              edges = id: typoEdges (builtins.unsafeDiscardStringContext id);
            } (ctx "api"))
          ];
          missing =
            (builtins.tryEval (
              G.canReach (
                typo
                // {
                  edges =
                    id: if id == "web" then [ (ctx "apii") ] else typoEdges (builtins.unsafeDiscardStringContext id);
                }
              ) "web" "db"
            )).success;
        };
        expected = {
          listed = [
            true
            [ "db" ]
          ];
          missing = false;
        };
      };

      # ── THE EDGE MAP ──
      test-materialize-gives-a-missing-name-a-refusing-row = {
        expr = {
          x = attempt ((G.materialize first).x or "ABSENT");
          a = attempt (G.materialize first).a;
          closed = attempt (G.materialize twin);
        };
        expected = {
          x = "REFUSED";
          a = [
            "b"
            "x"
          ];
          closed = {
            api = [ "db" ];
            apii = [ ];
            db = [ ];
            web = [ "apii" ];
          };
        };
      };
      test-compose-over-materialize-refuses-only-the-row-the-gap-leaves-open = {
        expr = map attempt [
          (G.compose {
            first = G.materialize first;
            second = G.materialize first;
            inherit (first) nodes;
          }).a
          (G.compose {
            first = G.materialize first;
            second = G.materialize first;
            inherit (first) nodes;
          }).b
          (G.compose {
            first = G.materialize twin;
            second = G.materialize twin;
            inherit (twin) nodes;
          })
        ];
        expected = [
          "REFUSED"
          [ ]
          {
            api = [ ];
            apii = [ ];
            db = [ ];
            web = [ ];
          }
        ];
      };
      # Finding the missing names reads every row, so one row's read forces every node's edges.
      test-a-materialize-row-reads-every-nodes-edges = {
        expr = map attempt [
          (G.materialize {
            nodes = [
              "a"
              "b"
            ];
            edges = id: { a = [ "x" ]; }.${id} or [ ];
          }).a
          (G.materialize {
            nodes = [
              "a"
              "b"
            ];
            edges = id: if id == "b" then throw "b's edges" else { a = [ "x" ]; }.${id} or [ ];
          }).a
        ];
        expected = [
          [ "x" ]
          "REFUSED"
        ];
      };
      # A map that carries a refusing row is refused whole by the operators that force every row.
      test-a-refusing-row-and-the-edge-map-operators = {
        expr = map attempt [
          (G.intersectEdges mixed hand)
          (G.compose {
            first = mixed;
            second = mixed;
            inherit (mixedGraph) nodes;
          }).c
          (G.unionEdges mixed hand)
          (G.differenceEdges hand mixed)
          (G.differenceEdges mixed hand)
          # the README's two closure examples, over `materialize`
          (G.fixpoint { } (
            current:
            G.unionEdges current (
              G.compose {
                first = current;
                second = mixed;
                inherit (mixedGraph) nodes;
              }
            )
          ) mixed)
          (G.seededFixpoint { } {
            seed = mixed;
            frontier = mixed;
            step =
              dF: _acc:
              G.compose {
                first = dF;
                second = mixed;
                inherit (mixedGraph) nodes;
              };
          })
          (G.transitiveClosure { } mixedGraph).c
        ];
        expected = [
          { c = [ "d" ]; }
          [ ]
          "REFUSED"
          "REFUSED"
          "REFUSED"
          "REFUSED"
          "REFUSED"
          [ "d" ]
        ];
      };
    };
}
