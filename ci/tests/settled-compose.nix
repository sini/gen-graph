# `compose` AND ITS `nodes`, THE NAMES WHOSE EDGES `second` HOLDS: a row through any other name refuses.
# The sweep composes the edge maps of two graphs with their own lists of names, and holds every row
# against a model that calls nothing in the library. The messages are `tests-error.nix`,
# `settled-compose`.
{ genGraph, ... }:
let
  G = genGraph;
  inherit (builtins)
    all
    any
    concatMap
    elem
    filter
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
  unique = builtins.foldl' (acc: x: if elem x acc then acc else acc ++ [ x ]) [ ];
  listed = [
    "a"
    "b"
  ];
  names = listed ++ [ "x" ];
  subsets = builtins.foldl' (acc: n: acc ++ map (s: s ++ [ n ]) acc) [ [ ] ];
  graphsOver = builtins.foldl' (
    acc: n: concatMap (g: map (es: g // { ${n} = es; }) (subsets names)) acc
  ) [ { } ];
  mapOf =
    nodes: m:
    G.materialize {
      inherit nodes;
      edges = id: m.${id} or [ ];
    };
  # a middle name nobody lists may lead to any name at all, so its row is never settled
  owed =
    m1: nodes2: m2: n:
    if all (t: elem t nodes2) m1.${n} then
      norm (unique (concatMap (t: m2.${t}) m1.${n}))
    else
      "REFUSED";
  score = cells: {
    settled = length (filter (c: c.owed != "REFUSED") cells);
    unsettled = length (filter (c: c.owed == "REFUSED") cells);
    wrong = length (filter (c: c.got != "REFUSED" && c.got != c.owed) cells);
    refusedThoughSettled = length (filter (c: c.got == "REFUSED" && c.owed != "REFUSED") cells);
  };
  twoGraphs =
    listing:
    score (
      concatMap (
        m1:
        concatMap
          (
            nodes2:
            concatMap (
              m2:
              let
                composed = G.compose { nodes = listing nodes2; } {
                  first = mapOf listed m1;
                  second = mapOf nodes2 m2;
                };
              in
              map (n: {
                owed = owed m1 nodes2 m2 n;
                got = attempt composed.${n};
              }) listed
            ) (graphsOver nodes2)
          )
          [
            [ "a" ]
            [ "b" ]
            listed
          ]
      ) (graphsOver listed)
    );
  closed = filter (m: !(any (n: elem "x" m.${n}) listed)) (graphsOver listed);
  hand = {
    first = {
      web = [ "apii" ];
      api = [ "db" ];
    };
    second.api = [ "db" ];
  };
in
{
  flake.tests.settled-compose = {
    test-compose-given-nodes-refuses-exactly-the-unsettled-rows = {
      expr = {
        given = twoGraphs (nodes2: nodes2);
        # one graph composed with itself, given its own `nodes`
        oneGraph = score (
          concatMap (
            m:
            let
              edges = mapOf listed m;
              composed = G.compose { nodes = listed; } {
                first = edges;
                second = edges;
              };
            in
            map (n: {
              owed = owed m listed m n;
              got = attempt composed.${n};
            }) listed
          ) (graphsOver listed)
        );
        # the control: told that `second` covers every name, the same sweep serves short rows
        shortRowsWhenOverstated = (twoGraphs (_: names)).wrong;
      };
      expected = {
        given = {
          settled = 4608;
          unsettled = 5632;
          wrong = 0;
          refusedThoughSettled = 0;
        };
        oneGraph = {
          settled = 64;
          unsettled = 64;
          wrong = 0;
          refusedThoughSettled = 0;
        };
        shortRowsWhenOverstated = 1664;
      };
    };
    # `unionEdges` keeps no row for a listed name without edges: that row is empty, not unknown.
    test-a-listed-name-without-a-row-has-no-edges = {
      expr = score (
        concatMap (
          m:
          let
            edges = G.unionEdges (mapOf listed m) { };
            composed = G.compose { nodes = listed; } {
              first = edges;
              second = edges;
            };
          in
          map (n: {
            owed = owed m listed m n;
            got = attempt (composed.${n} or [ ]);
          }) listed
        ) closed
      );
      expected = {
        settled = 32;
        unsettled = 0;
        wrong = 0;
        refusedThoughSettled = 0;
      };
    };
    test-maps-built-by-hand = {
      expr = {
        # the two maps alone, or all three in one record: refused before any row is read
        withoutNodes = (builtins.tryEval (G.compose hand)).success;
        inOneRecord = (builtins.tryEval (G.compose (hand // { nodes = [ "db" ]; }))).success;
        # `nodes` beside the two maps is refused too: it was already given
        givenTwice =
          (builtins.tryEval (G.compose { nodes = [ "db" ]; } (hand // { nodes = [ "db" ]; }))).success;
        given =
          let
            over = G.compose {
              nodes = [
                "web"
                "api"
                "db"
              ];
            };
          in
          map (n: attempt (over hand).${n}) [
            "web"
            "api"
          ];
        # a row for a name `nodes` leaves out is not believed
        unlistedRow =
          attempt
            (G.compose { nodes = [ "b" ]; } {
              first.a = [ "x" ];
              second.x = [ "q" ];
            }).a;
      };
      expected = {
        withoutNodes = false;
        inOneRecord = false;
        givenTwice = false;
        given = [
          "REFUSED"
          [ ]
        ];
        unlistedRow = "REFUSED";
      };
    };
  };
}
