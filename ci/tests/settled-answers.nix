# A NAME `nodes` DOES NOT LIST: a query over all of `nodes` answers what the listed edges settle and
# refuses the rest by name. The sweep holds every graph over two listed names and one that may be
# missing against a model written here from the queries' definitions, which calls nothing in the
# library: an answer is settled when it is the same for every set of edges the missing name could
# have. The messages are `tests-error.nix`, `settled-answers`.
{ genGraph, ... }:
let
  G = genGraph;
  inherit (builtins)
    all
    any
    attrNames
    concatMap
    elem
    filter
    head
    length
    listToAttrs
    ;
  sorted = builtins.sort builtins.lessThan;
  attempt =
    v:
    let
      r = builtins.tryEval (builtins.deepSeq v v);
    in
    if r.success then r.value else "REFUSED";

  over = nodes: edges: {
    inherit nodes edges;
    labeledEdges =
      id:
      map (target: {
        label = "r";
        inherit target;
      }) (edges id);
  };
  graph = nodes: m: over nodes (id: m.${id} or [ ]);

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
  reach = e: n: walk e [ ] (e.${n} or [ ]);
  sourcesOf = e: t: filter (n: elem t e.${n}) (attrNames e);
  leading = e: t: filter (n: n != t && elem t (reach e n)) listed;
  frontier =
    e: t: admits:
    let
      up = listToAttrs (
        map (n: {
          name = n;
          value = if elem n admits then sourcesOf e n else [ ];
        }) names
      );
    in
    filter (n: n != t && elem n (reach up t)) listed;
  reduced =
    e: n: filter (t: !(any (m: m != t && elem t (reach e m)) (e.${n} or [ ]))) (e.${n} or [ ]);

  perName =
    f:
    listToAttrs (
      map (n: {
        name = n;
        value = f n;
      }) names
    );
  # the rows a map is asked for: the missing name's own only where an edge points at it
  perRow = m: f: perName (n: if n == "x" && !(isOpen m) then [ ] else f n);
  # one question per target and set of names `prune` admits
  perPrune =
    f:
    listToAttrs (
      concatMap (
        t:
        map (admits: {
          name = "${t} through ${toString admits}";
          value = f t admits;
        }) (subsets names)
      ) names
    );

  model = {
    direct = _: e: perName (t: filter (n: elem t e.${n}) listed);
    leading = _: e: perName (leading e);
    frontier = _: e: perPrune (frontier e);
    closure = m: e: perRow m (reach e);
    reduction = m: e: perRow m (reduced e);
    transpose = _: e: perName (sourcesOf e);
    roots = _: e: { all = filter (n: all (s: !(elem n e.${s})) (attrNames e)) listed; };
  };

  # ── WHAT EACH QUERY IS ASKED, AND THE MODEL IT IS HELD TO ──
  row = map': n: map'.${n} or [ ];
  queries = {
    dependentsOf = {
      of = "leading";
      ask = _: g: perName (G.dependentsOf g);
    };
    impactOf = {
      of = "leading";
      ask = _: g: perName (G.impactOf g);
    };
    dependents = {
      of = "leading";
      ask = _: g: perName (G.dependents { } g);
    };
    directDependentsOf = {
      of = "direct";
      ask = _: g: perName (G.directDependentsOf g);
    };
    directDependents = {
      of = "direct";
      ask = _: g: perName (row (G.directDependents g));
    };
    dependentsFrontier = {
      of = "frontier";
      ask = _: g: perPrune (t: admits: G.dependentsFrontier g t (n: elem n admits));
    };
    transitiveClosure = {
      of = "closure";
      ask = m: g: perRow m (row (G.transitiveClosure { } g));
    };
    transitiveReduction = {
      of = "reduction";
      ask = m: g: perRow m (row (G.transitiveReduction { } g));
    };
    transpose = {
      of = "transpose";
      ask = _: g: perName (G.transpose g).edges;
    };
    labeledTranspose = {
      of = "transpose";
      ask = _: g: perName (n: map (e: e.target) ((G.labeledTranspose g).labeledEdges n));
    };
    roots = {
      of = "roots";
      ask = _: g: { all = G.roots g; };
    };
  }
  // listToAttrs (
    map (s: {
      name = "closureOf-${s}";
      value = {
        of = "closure";
        ask = m: g: perRow m (row (G.closureOf s { } g));
      };
    }) G.closureClass
  );

  # each question's answer where every completion agrees, else "REFUSED"
  truth = builtins.mapAttrs (
    _: answersOf:
    map (
      m:
      let
        worlds = map (e: builtins.mapAttrs (_: sorted) (answersOf m e)) (completions m);
        first = head worlds;
      in
      builtins.mapAttrs (q: v: if all (w: w.${q} == v) worlds then v else "REFUSED") first
    ) graphs
  ) model;
  sweep =
    query:
    let
      cells = builtins.genList (
        i:
        let
          m = builtins.elemAt graphs i;
          owed = builtins.elemAt truth.${query.of} i;
          answers = builtins.mapAttrs (_: v: attempt (sorted v)) (query.ask m (graph listed m));
        in
        map (q: {
          open = isOpen m;
          at = "a:${toString m.a} b:${toString m.b} / ${q}";
          got = answers.${q};
          owed = owed.${q};
        }) (attrNames owed)
      ) (length graphs);
      onOpen = filter (c: c.open) (builtins.concatLists cells);
    in
    {
      wrong = map (c: c.at) (filter (c: c.got != c.owed) (builtins.concatLists cells));
      answered = length (filter (c: c.owed != "REFUSED") onOpen);
      refused = length (filter (c: c.owed == "REFUSED") onOpen);
    };
  # how many questions about the 48 graphs with a missing name are settled, and how many are not
  counts = {
    dependentsOf = [
      112
      32
    ];
    impactOf = [
      112
      32
    ];
    dependents = [
      112
      32
    ];
    directDependentsOf = [
      144
      0
    ];
    directDependents = [
      144
      0
    ];
    dependentsFrontier = [
      1088
      64
    ];
    transitiveClosure = [
      16
      128
    ];
    transitiveReduction = [
      52
      92
    ];
    transpose = [
      0
      144
    ];
    labeledTranspose = [
      0
      144
    ];
    roots = [
      27
      21
    ];
  };

  # ── ONE TYPO ──
  typo = graph [ "api" "db" "web" ] {
    web = [ "apii" ];
    api = [ "db" ];
  };
  # the same names, all listed; `apii` leads nowhere
  twin = typo // {
    nodes = typo.nodes ++ [ "apii" ];
  };
  two = graph [ "a" "b" ] {
    a = [
      "x"
      "y"
    ];
  };
  # s1 → p1 → p2 → s2
  fleet = graph [ "p1" "p2" "s1" "s2" ] {
    s1 = [ "p1" ];
    p1 = [ "p2" ];
    p2 = [ "s2" ];
  };
  part = nodes: fleet // { inherit nodes; };

  maps = {
    transitiveClosure = G.transitiveClosure { };
    transitiveReduction = G.transitiveReduction { };
  };
  store = builtins.toFile "gen-graph-settled-answers" "x";
  ctx = s: "${builtins.substring 0 0 store}${s}";
in
{
  flake.tests.settled-answers =
    listToAttrs (
      map (n: {
        name = "test-${n}-answers-exactly-what-the-listed-edges-settle";
        value =
          let
            c = counts.${n} or counts.transitiveClosure;
          in
          {
            expr = sweep queries.${n};
            expected = {
              wrong = [ ];
              answered = head c;
              refused = builtins.elemAt c 1;
            };
          };
      }) (attrNames queries)
    )
    // {
      test-the-sweep-is-48-graphs-with-a-missing-name-and-16-without = {
        expr = map (p: length (filter p graphs)) [
          isOpen
          (m: !(isOpen m))
        ];
        expected = [
          48
          16
        ];
      };
      # The partition is over a complete graph, so its family asks for one.
      test-the-partition-family-refuses-every-graph-with-a-missing-name = {
        expr = map (read: length (filter (m: attempt (read (graph listed m)) == "REFUSED") graphs)) [
          G.cycles
          G.cyclePaths
          G.condensation
          (G.condensationClosure { })
        ];
        expected = [
          48
          48
          48
          48
        ];
      };

      test-a-typo-refuses-who-leads-to-and-answers-who-names = {
        expr = {
          leads = map (id: attempt (G.dependentsOf typo id)) [
            "db"
            "web"
            "apii"
          ];
          names = map (G.directDependentsOf typo) [
            "db"
            "web"
            "apii"
          ];
          map = G.directDependents typo;
        };
        expected = {
          leads = [
            "REFUSED"
            [ ]
            [ "web" ]
          ];
          names = [
            [ "api" ]
            [ ]
            [ "web" ]
          ];
          map = {
            db = [ "api" ];
            apii = [ "web" ];
          };
        };
      };
      test-the-listed-twin-answers = {
        expr = map (G.dependentsOf twin) [
          "db"
          "web"
          "apii"
        ];
        expected = [
          [ "api" ]
          [ ]
          [ "web" ]
        ];
      };

      # Without a row of its own the missing name reads as "reaches nothing", which nobody knows.
      test-the-missing-names-row-refuses = {
        expr = builtins.mapAttrs (_: read: {
          missing = attempt ((read typo).apii or [ ]);
          isARow = (read typo) ? apii;
          settled = (read typo).api;
        }) maps;
        expected = builtins.mapAttrs (_: _: {
          missing = "REFUSED";
          isARow = true;
          settled = [ "db" ];
        }) maps;
      };
      test-the-listed-names-row-reads-as-empty = {
        expr = builtins.mapAttrs (_: read: (read twin).apii or [ ]) maps;
        expected = builtins.mapAttrs (_: _: [ ]) maps;
      };

      # y may name x too, so the one path the listed edges show is not known to be the only one.
      test-a-transpose-with-two-missing-names-gives-no-path = {
        expr = {
          paths = attempt (G.pathsBetween { } (G.transpose two) "x" "a");
          labeled = attempt ((G.labeledTranspose two).labeledEdges "x");
          direct = G.directDependentsOf two "x";
          nodes = [
            (G.transpose two).nodes
            (G.labeledTranspose two).nodes
          ];
        };
        expected = {
          paths = "REFUSED";
          labeled = "REFUSED";
          direct = [ "a" ];
          nodes = [
            two.nodes
            two.nodes
          ];
        };
      };

      test-the-missing-names-own-edges-are-never-read = {
        expr =
          let
            g = over [ "a" "b" ] (
              id:
              if id == "x" then
                abort "the missing name was read"
              else if id == "a" then
                [ "x" ]
              else
                [ ]
            );
          in
          {
            leads = map (id: attempt (G.dependentsOf g id)) [
              "x"
              "b"
            ];
            row = attempt ((G.transitiveClosure { } g).x or [ ]);
            reducedRow = attempt ((G.transitiveReduction { } g).x or [ ]);
            roots = attempt (G.roots g);
            reversed = attempt ((G.transpose g).edges "b");
          };
        expected = {
          leads = [
            [ "a" ]
            "REFUSED"
          ];
          row = "REFUSED";
          reducedRow = "REFUSED";
          roots = "REFUSED";
          reversed = "REFUSED";
        };
      };
      test-a-read-that-needs-no-edge-reads-none = {
        expr =
          let
            g = over [ "a" "b" ] (_: abort "an edge was read");
          in
          {
            transpose = (G.transpose g).nodes;
            labeledTranspose = (G.labeledTranspose g).nodes;
            frontier = G.dependentsFrontier g "b" (_: false);
          };
        expected = {
          transpose = listed;
          labeledTranspose = listed;
          frontier = [ ];
        };
      };

      # A name is compared by its text, so context on either side leaves it listed.
      test-a-name-with-context-is-listed-by-its-text = {
        expr =
          map
            (nodes: attempt (G.dependentsOf (over nodes (id: if id == "a" then [ (ctx "x") ] else [ ])) "b"))
            [
              [
                "a"
                "b"
                (ctx "x")
              ]
              [
                "a"
                "b"
                "x"
              ]
              [
                "a"
                "b"
              ]
            ];
        expected = [
          [ ]
          [ ]
          "REFUSED"
        ];
      };
      # A non-string node is no edge's target. Leading to a missing name it has no answer to be in,
      # and the refusal is still a catchable one.
      test-a-non-string-node = {
        expr =
          map
            (
              target: attempt (G.dependentsOf (over [ 1 "a" "b" ] (id: if id == 1 then [ target ] else [ ])) "a")
            )
            [
              "b"
              "x"
            ];
        expected = [
          [ ]
          "REFUSED"
        ];
      };

      # Fewer nodes over the same edges: what leaves the part is seen, what enters it is not.
      test-a-part-of-a-graph = {
        expr = {
          ends =
            map
              (
                read:
                attempt (
                  read (part [
                    "s1"
                    "s2"
                  ])
                )
              )
              [
                (g: G.dependentsOf g "s2")
                G.roots
              ];
          middle = G.dependentsOf (part [
            "p1"
            "p2"
          ]) "s2";
          entered = G.roots (part [ "s2" ]);
        };
        expected = {
          ends = [
            "REFUSED"
            "REFUSED"
          ];
          middle = [
            "p1"
            "p2"
          ];
          entered = [ "s2" ];
        };
      };
    };
}
