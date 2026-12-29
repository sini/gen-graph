# `coneRank` WITH EVERY NAME LISTED: a cone's own edges can still put a member before one it depends on,
# through a listed node outside the cone. These are the 169 cases that found it: every loop-free graph
# over a, b and c, with every acyclic cone of two or three of them. The ranking is right in 133 and wrong
# in 36, by a model that calls nothing in the library. Each case is asked in every order of the cone,
# with the nodes and the edges each both ways round.
{ genGraph, ... }:
let
  inherit (builtins)
    all
    any
    concatMap
    elem
    elemAt
    filter
    genList
    head
    length
    listToAttrs
    map
    sort
    tail
    ;
  names = [
    "a"
    "b"
    "c"
  ];
  subsets = builtins.foldl' (acc: n: acc ++ map (s: s ++ [ n ]) acc) [ [ ] ];
  reversed = l: genList (i: elemAt l (length l - 1 - i)) (length l);
  permutations =
    l:
    if l == [ ] then
      [ [ ] ]
    else
      concatMap (x: map (p: [ x ] ++ p) (permutations (filter (y: y != x) l))) l;
  graphs = builtins.foldl' (
    acc: n: concatMap (g: map (es: g // { ${n} = es; }) (subsets (filter (t: t != n) names))) acc
  ) [ { } ] names;
  walk =
    e: seen: todo:
    if todo == [ ] then
      seen
    else if elem (head todo) seen then
      walk e seen (tail todo)
    else
      walk e (seen ++ [ (head todo) ]) (tail todo ++ e.${head todo});
  reach = e: n: walk e [ ] e.${n};
  inside =
    m: cone:
    listToAttrs (
      map (name: {
        inherit name;
        value = filter (t: elem t cone) m.${name};
      }) cone
    );
  acyclic =
    m: cone:
    let
      i = inside m cone;
    in
    !(any (n: elem n (reach i n)) cone);
  # the ranking on record: depth over the cone's own edges, then the name
  ranked =
    m: cone:
    let
      i = inside m cone;
      depth = n: builtins.foldl' (d: t: if depth t + 1 > d then depth t + 1 else d) 0 i.${n};
    in
    sort (p: q: if depth p == depth q then p < q else depth p < depth q) cone;
  # no member stands before one it depends on, by any path
  right =
    m: order:
    order == [ ]
    || (all (later: !(elem later (reach m (head order)))) (tail order) && right m (tail order));
  ask =
    nodes: edges: cone:
    let
      r = builtins.tryEval (
        let
          inherit (genGraph.coneRank { inherit nodes edges; } cone) order;
        in
        builtins.deepSeq order order
      );
    in
    if r.success then r.value else "REFUSED";
  cases = concatMap (
    m:
    map (cone: {
      right = right m (ranked m cone);
      ranked = ranked m cone;
      got = concatMap (
        c:
        concatMap
          (
            nodes:
            map (f: ask nodes (id: f m.${id}) c) [
              (l: l)
              reversed
            ]
          )
          [
            names
            (reversed names)
          ]
      ) (permutations cone);
    }) (filter (c: length c > 1 && acyclic m c) (subsets names))
  ) graphs;
  count = p: length (filter p cases);
in
{
  flake.tests.cone-order-listed.test-a-wrong-order-is-refused-and-a-right-one-served = {
    expr = {
      rightServed = count (c: c.right && all (o: o == c.ranked) c.got);
      wrongRefused = count (c: !c.right && all (o: o == "REFUSED") c.got);
      cases = length cases;
    };
    expected = {
      rightServed = 133;
      wrongRefused = 36;
      cases = 169;
    };
  };
}
