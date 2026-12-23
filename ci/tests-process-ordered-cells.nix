# THE SELF-REFERENTIAL SNAPSHOT — `orderedContributions`' recorded price (iii), one process per arm.
#
# A node set computed from this same application's own answer aborts with the evaluator's infinite
# recursion, which is not a named refusal and escapes `tryEval` and both test runners. So it is
# asserted here, by exit and message, beside the same fixture with the node set closed, which
# answers. A regression check: no one-construct defect of the relation stops the recursion, because
# any read forces the `nodes` spine through the sort.
#
#   oc-cycle          nodes = [ p a ] ++ (if bound a then [ ] else [ late ])   aborts
#   oc-cycle-control  nodes = [ p a late ]                                     answers 1
{
  arm,
  genPreludeSrc,
  libSrc,
}:
let
  prelude = import "${genPreludeSrc}/lib";
  graph = import "${libSrc}" { inherit prelude; };
  fixture = nodes: {
    inherit nodes;
    lessThan = builtins.lessThan;
    parent = s: if s == "a" then "p" else null;
    group = _: "g";
    decls =
      _: s:
      if s == "a" then
        [
          { "inherit" = true; }
          { push.fire = t: if t == "late" then (x: x == "a") else null; }
        ]
      else
        [ ];
    emits = _: [ { fire = t: if t == "late" then (x: x == "a") else null; } ];
    present = s: _: s == "p";
    raw =
      s: _: _:
      {
        p = [ "p#0" ];
        a = [ ];
        late = [ "late#0" ];
      }
      .${s};
    inheritArgs = _: a: a;
  };
  cyclic =
    let
      t = graph.orderedContributions (fixture nodes) "g";
      nodes = [
        "p"
        "a"
      ]
      ++ (if t.a.bound then [ ] else [ "late" ]);
    in
    t.a.read { };
  closed =
    (graph.orderedContributions (fixture [
      "p"
      "a"
      "late"
    ]) "g").a.read
      { };
in
if arm == "oc-cycle" then
  builtins.length cyclic
else if arm == "oc-cycle-control" then
  builtins.length closed
else
  throw "tests-process-ordered-cells: no arm '${arm}'"
