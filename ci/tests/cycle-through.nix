# cycleThrough — the first simple cycle through a requested node, over an OPEN accessor.
#
# THE ORDER ORACLE is a reference walk written here, independently of the library: a path-only
# depth-first search that tries `start`'s successors in order and returns the first simple path
# that comes back to `start` (a consumer's former `cycleAt`, transcribed). It enumerates, so it is
# exponential in general, but on 7-node graphs it is the definition of "first in successor order".
# `cycleThrough` does one pass with a global visited set; the two agree because a node the search
# finished without reaching `start` reaches it only through the current stack (`cyclePaths`'
# comment, `lib/partition.nix`).
#
# ★ CONTROL. The family below is 24 generated graphs × 7 starts = 168 cases, 123 of them cyclic.
# Agreement on all 168 is a claim about ORDER only if a wrong order disagrees on the same family,
# so the reversed-successor arm is run in the same evaluation and must disagree on 92 of them.
{ genGraph, ... }:
let
  inherit (genGraph) cycleThrough;
  uniq = xs: builtins.foldl' (acc: x: if builtins.elem x acc then acc else acc ++ [ x ]) [ ] xs;
  findFirst =
    p: d: xs:
    let
      f = builtins.filter p xs;
    in
    if f == [ ] then d else builtins.head f;
  # The reference, in the open form `cycleThrough` returns (the closing `start` dropped).
  cycleAt =
    edges: start:
    let
      go =
        p: n:
        if builtins.elem n p then
          (if n == start then p else null)
        else
          findFirst (x: x != null) null (map (go (p ++ [ n ])) (uniq (edges n)));
    in
    go [ ] start;
  nodesOf = n: builtins.genList (i: "n${toString i}") n;
  # Deterministic pseudo-random graphs: edge i→j kept by an arithmetic hash of (i, j, seed),
  # successor order rotated by seed + i.
  mk =
    n: seed: m: k:
    let
      h = i: j: builtins.bitAnd (i * 7 + j * 13 + seed * 5 + i * j * seed) 1023;
      keep = i: j: h i j - (h i j / m) * m < k;
      rot =
        xs: s:
        let
          l = builtins.length xs;
          r = t: builtins.bitAnd (t + s) 1023;
        in
        if l == 0 then xs else builtins.genList (t: builtins.elemAt xs (r t - (r t / l) * l)) l;
    in
    i:
    rot (builtins.filter (x: x != null) (
      builtins.genList (j: if keep i j then "n${toString j}" else null) n
    )) (seed + i);
  graphs = builtins.concatMap (
    seed:
    map (k: mk 7 seed 10 k) [
      2
      3
      4
    ]
  ) (builtins.genList (s: s) 8);
  idx = s: builtins.fromJSON (builtins.substring 1 3 s);
  rev = xs: builtins.foldl' (a: x: [ x ] ++ a) [ ] xs;
  cases = builtins.concatMap (
    adj:
    map (
      s:
      let
        e = n: adj (idx n);
      in
      {
        ref = cycleAt e s;
        arm = cycleThrough { edges = e; } s;
        reversed = cycleThrough { edges = n: rev (e n); } s;
      }
    ) (nodesOf 7)
  ) graphs;
  count = p: builtins.length (builtins.filter p cases);
  # No `nodes` anywhere: the accessor is open. `cold`'s adjacency throws and nothing reaches it;
  # `dag` reaches the a–b cycle without lying on it.
  fix = {
    a = [ "b" ];
    b = [
      "a"
      "z"
    ];
    z = [ "b" ];
    own = [ "own" ];
    dag = [ "a" ];
    cold = throw "cold: an adjacency outside the cone was demanded";
  };
  open = {
    edges = n: fix.${n};
  };
  caught = v: builtins.tryEval (builtins.deepSeq v v);
in
{
  flake.tests.cycle-through = {
    test-cycleThrough-equals-the-reference-on-168-cases = {
      expr = {
        total = builtins.length cases;
        cyclic = count (c: c.ref != null);
        disagree = count (c: c.arm != c.ref);
      };
      expected = {
        total = 168;
        cyclic = 123;
        disagree = 0;
      };
    };
    # The positive control for the cell above, same family, same evaluation.
    test-cycleThrough-reversed-successor-order-disagrees-on-92 = {
      expr = count (c: c.reversed != c.ref);
      expected = 92;
    };
    test-cycleThrough-open-accessor-fixture = {
      expr = map (cycleThrough open) [
        "z"
        "a"
        "own"
        "dag"
      ];
      expected = [
        [
          "z"
          "b"
        ]
        [
          "a"
          "b"
        ]
        [ "own" ]
        null
      ];
    };
    test-cycleThrough-null-on-an-acyclic-cone = {
      expr =
        map
          (cycleThrough {
            edges =
              n:
              {
                x = [ "y" ];
                y = [ "w" ];
              }
              .${n} or [ ];
          })
          [
            "x"
            "y"
            "w"
          ];
      expected = [
        null
        null
        null
      ];
    };
    # Laziness: `cold` is outside every cone above, and here `boom` is INSIDE `s`'s cone but after
    # the edge that closes the cycle, so the search ends before pushing it.
    test-cycleThrough-demands-only-pushed-adjacencies = {
      expr = [
        (caught (cycleThrough open "z"))
        (caught (
          cycleThrough {
            edges =
              n:
              {
                s = [
                  "t"
                  "boom"
                ];
                t = [ "s" ];
                boom = throw "boom: the search read past the closing edge";
              }
              .${n};
          } "s"
        ))
      ];
      expected = [
        {
          success = true;
          value = [
            "z"
            "b"
          ];
        }
        {
          success = true;
          value = [
            "s"
            "t"
          ];
        }
      ];
    };
  };
}
