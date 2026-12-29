# THE PER-PROCESS CELLS — one counted evaluation per process, read by the runner in
# `tests-process.nix` from the evaluator's own statistics.
#
# WHY THESE CANNOT BE SUITE CELLS. The verdicts are COSTS (thunks and bytes allocated), and a cost
# is a property of one whole evaluator process: a suite cell shares its process with every other
# cell, so its counters are not its own.
#
# THE FIXTURE is gen-merge's bipartite caller-built relation (gen-merge `lib/modules.nix`
# `entryNodes` / `depMap`): e entries, entry i touching locations l_i and l_(i+1); a location's
# edges are the entries touching it, an entry's are none. Every entry is a seed, which is
# gen-merge's warm verdict and gen-memo's multi-seed sites: `unique (seeds ++ concatMap (door acc)
# seeds)`, ONE partial application of the door held across every target. The relation is forced
# for every node first, so what grows with e beyond it is the cone. The answer is the cone's
# size, hand-derived: every entry and every location, 2e + 1.
#
# Arms `<door>-<e>`, e ∈ { 8, 16, 32 }:
#   cone      dependentsOf
#   impact    impactOf (the same helper under its own name)
#   frontier  dependentsFrontier, `prune = _: true`
#   direct    directDependentsOf
#   perapp    dependentsOf RE-APPLIED to the accessor per seed: the live control, whose index is
#             built once per target by construction, so its counters must read the quadratic class.
#   composed  `compose { nodes; }` held across 2e + 1 compositions of one row each, over 2e + 1 listed
#             names. e ∈ { 64, 128, 256 }.
#   composedeach  the same with the first step re-applied per composition: the live control for
#             `composed`, same e.
#   rank      `coneRank` where 2e − 1 members each leave the cone into one outside chain of e names,
#             which leads back to a member that stands first. The answer is the cone, 2e + 1 members.
#             e ∈ { 256, 512, 1024 }.
#   rankwalks the same cone with one walk of the chain per member: the live control for `rank`,
#             e ∈ { 64, 128, 256 }.
#
# Arm `through-<e>`, e ∈ { 1024, 2048 }, is a different fixture: the back-edged chain
# v0 → v1 → … → v(e−1) → v0 over an OPEN accessor, and `cycleThrough` from v0, whose answer is the
# whole chain, length e. It reads the visited set's growth class (`tests-process.nix`).
#
# Arms `seeded-<n>` and `seededtwice-<n>` count CALLS, not allocations: `seededFixpoint` closing the
# n-node chain under the both-sided step, which prints STEP each time it is applied. The answer is
# the closure's edge count, n(n − 1) / 2. `seededtwice` is the live control: its step applies itself
# to the same arguments a second time, so a counter that reads calls must read double.
{
  arm,
  genPreludeSrc,
  libSrc,
}:
let
  prelude = import "${genPreludeSrc}/lib";
  graph = import "${libSrc}" { inherit prelude; };
  inherit (builtins) genList listToAttrs;
  parsed = builtins.match "([a-z]+)-([0-9]+)" arm;
  door = builtins.elemAt parsed 0;
  e = builtins.fromJSON (builtins.elemAt parsed 1);
  ent = i: "entry:${toString i}";
  loc = i: "l${toString i}";
  depMap = listToAttrs (
    genList (j: {
      name = loc j;
      value = (if j > 0 then [ (ent (j - 1)) ] else [ ]) ++ (if j < e then [ (ent j) ] else [ ]);
    }) (e + 1)
  );
  acc = {
    nodes = genList ent e ++ genList loc (e + 1);
    edges = nid: depMap.${nid} or [ ];
  };
  seeds = genList ent e;
  relation = builtins.deepSeq (map acc.edges acc.nodes) null;
  v = i: "v${toString i}";
  chain =
    id:
    let
      i = builtins.fromJSON (builtins.substring 1 9 id);
    in
    [ (v (if i + 1 == e then 0 else i + 1)) ];
  cone = xs: prelude.unique (seeds ++ prelude.concatMap xs seeds);
  arms = {
    cone = cone (graph.dependentsOf acc);
    impact = cone (graph.impactOf acc);
    frontier =
      let
        f = graph.dependentsFrontier acc;
      in
      cone (s: f s (_: true));
    direct = cone (graph.directDependentsOf acc);
    perapp = cone (s: graph.dependentsOf acc s);
    composed = map (rowOver (graph.compose { nodes = listed; })) listed;
    composedeach = map (row: rowOver (graph.compose { nodes = listed; }) row) listed;
    through = graph.cycleThrough { edges = chain; } (v 0);
    rank = (graph.coneRank outside members).order;
    rankwalks = builtins.filter (
      m: builtins.deepSeq (graph.reachableFrom { inherit (outside) edges; } m) true
    ) members;
    seeded = closing stepped;
    seededtwice = closing (dF: r: builtins.seq (stepped dF r) (stepped dF r));
  };
  # one row composed per listed name, each over a map without rows
  listed = genList loc (2 * e + 1);
  rowOver =
    join: name:
    join {
      first.s = [ name ];
      second = { };
    };
  path = listToAttrs (
    genList (i: {
      name = loc i;
      value = [ (loc (i + 1)) ];
    }) (e - 1)
  );
  # `0` leaves harmlessly and stands before `b`, so the walk back to `b` passes the first leaving member
  # and the components are read.
  members = [
    "0"
    "b"
  ]
  ++ genList (i: "p${toString i}") (2 * e - 1);
  outsideRel = {
    "0" = [ "y" ];
    y = [ ];
    b = [ ];
  }
  // listToAttrs (
    genList (i: {
      name = "n${toString i}";
      value = [ (if i + 1 == e then "b" else "n${toString (i + 1)}") ];
    }) e
    ++ genList (i: {
      name = "p${toString i}";
      value = [
        "b"
        "n0"
      ];
    }) (2 * e - 1)
  );
  outside = {
    nodes = builtins.attrNames outsideRel;
    edges = id: outsideRel.${id};
  };
  over = graph.compose { nodes = genList loc e; };
  joined = first: second: over { inherit first second; };
  stepped = dF: r: builtins.trace "STEP" (graph.unionEdges (joined dF r) (joined r dF));
  closing =
    step:
    builtins.concatLists (
      builtins.attrValues (
        graph.seededFixpoint { } {
          seed = path;
          frontier = path;
          inherit step;
        }
      )
    );
in
if parsed == null || !(arms ? ${door}) then
  throw "tests-process-cells: no arm '${arm}'"
else if door == "through" then
  builtins.length (builtins.deepSeq arms.through arms.through)
else
  builtins.seq relation (builtins.length (builtins.deepSeq arms.${door} arms.${door}))
