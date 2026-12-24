# THE FORWARD WALKS OVER A RECORD THAT CARRIES `nodes`.
#
# The terms are `settled.nix`'s. A name `nodes` does not list has unknown edges, so these walks never
# ask for them: such a name enters the closure and is not expanded. Each door answers what the
# listed edges settle and refuses the rest by name. A yes over listed edges is sound and stays.
#
# The doors in `traverse.nix` (and `coScc` in `global.nix`) enter this file only for a record that
# carries `nodes`, inside that branch, so a record without `nodes` builds nothing here and keeps
# today's walks. The listed set is bound with the accessor: a held application builds it once, not
# once per question. Internal: not on the published surface.
{ prelude }:
let
  inherit (import ./key.nix { inherit prelude; } "gen-graph")
    attrKey
    badResult
    callableAt
    edgesAccessor
    identifier
    notEdgeList
    renderId
    within
    ;
  inherit (import ./settled.nix { inherit prelude; }) listedSet notListed unsettled;

  # ── THE ONE CORE ──
  # `closure` is today's walk from a listed `startId`, with every unlisted name left unexpanded and
  # the operator still stopping at `stopAt` (`canReach`'s early exit; `null` stops nowhere). An
  # UNLISTED START is open by construction: its edges are never asked, and `closure` is `null`.
  # `target` is the caller's, bound once per application. An item's key is a string (`target`
  # refuses anything else), so membership is `attrKey`'s test written out, and never a bare
  # `listed ? key`, which aborts past `tryEval` on a string with context.
  closure =
    who: listed: e: target: stopAt: startId:
    if listed ? ${attrKey who startId} then
      builtins.genericClosure {
        startSet = map target (
          let
            es = e startId;
          in
          if builtins.isList es then es else throw (notEdgeList who startId es)
        );
        operator =
          item:
          if
            item.key == stopAt
            || !(
              listed
                ? ${if builtins.hasContext item.key then builtins.unsafeDiscardStringContext item.key else item.key}
            )
          then
            [ ]
          else
            map target (
              let
                es = e item.key;
              in
              if builtins.isList es then es else throw (notEdgeList who item.key es)
            );
      }
    else
      null;

  # The names `closure` reached that `nodes` does not list: `[ startId ]` for an unlisted start.
  openOf =
    who: listed: startId: items:
    if items == null then
      [ startId ]
    else
      builtins.filter (k: !(listed ? ${attrKey who k})) (map (r: r.key) items);

  # `canReach`'s three values over one closure: `true` when the target is reached (a yes over listed
  # edges is sound), `false` when nothing open was reached, and otherwise `null`.
  reaches =
    who: listed: toId: items:
    if items == null then
      null
    else if builtins.any (r: r.key == toId) items then
      true
    else if openOf who listed null items == [ ] then
      false
    else
      null;

  # The refusal for a closure that reached an open name, found only here: an unlisted start is
  # `notListed`; otherwise the first open name, from a listed node that points at it.
  refusal =
    who: listed: e: startId: items: unknown:
    let
      m = builtins.head (openOf who listed startId items);
    in
    if items == null then
      notListed who startId "what ${renderId startId} reaches"
    else
      unsettled who (builtins.head (
        builtins.filter (k: listed ? ${attrKey who k} && builtins.elem m (e k)) (
          [ startId ] ++ map (r: r.key) items
        )
      )) m (unknown m);

  targetOf = who: id: if builtins.isString id then { key = id; } else { key = identifier who id; };

  reachableFrom =
    who: edges: nodes:
    let
      listed = listedSet who nodes;
      e = edgesAccessor who edges;
      target = targetOf who;
    in
    startId:
    builtins.seq (identifier who startId) (
      let
        items = closure who listed e target null startId;
      in
      if openOf who listed startId items == [ ] then
        builtins.filter (id: id != startId) (map (r: r.key) items)
      else
        refusal who listed e startId items (_: "what else ${renderId startId} reaches")
    );

  # An unlisted start refuses: it may lead straight to the target. The walk and the verdict are
  # applied to the held graph here, once, so a question pays only its own two arguments.
  canReach =
    who: edges: nodes:
    let
      listed = listedSet who nodes;
      e = edgesAccessor who edges;
      walkTo = closure who listed e (targetOf who);
      verdict = reaches who listed;
    in
    fromId: toId:
    builtins.seq (identifier who fromId) (
      builtins.seq (identifier who toId) (
        let
          items = walkTo toId fromId;
          v = verdict toId items;
        in
        if v == null then
          refusal who listed e fromId items (m: "whether ${renderId m} leads to ${renderId toId}")
        else
          v
      )
    );

  # The cap's refusal, written once for both walks: `traverse.nix`'s plain walk reaches it on its
  # throw path only.
  depthExceeded =
    maxDepth:
    throw "gen-graph.pathsBetween: path depth exceeded the stated cap of ${toString maxDepth}. This DFS is self-recursive, so the evaluator's call depth is the length of the path being extended; past the evaluator's own max-call-depth the failure is an uncatchable abort, and this cap sits below it so the refusal arrives first and `builtins.tryEval` can observe it. Set the `maxDepth` option to match the stack the caller is itself nested in.";
in
{
  inherit reachableFrom canReach depthExceeded;

  selfReachable =
    edges: nodes:
    let
      c = canReach "selfReachable" edges nodes;
    in
    id: c id id;

  # It refuses whenever `reachableFrom` would, before `pred` is called: sound, not exact, since a
  # `pred` that rejects every open name would settle the answer.
  reachableWhere =
    edges: nodes:
    let
      reach = reachableFrom (within "reachableWhere" "reachableFrom") edges nodes;
    in
    startId: pred:
    builtins.seq (identifier "reachableWhere" startId) (
      let
        p = callableAt "reachableWhere" "pred" "a bool" pred;
      in
      builtins.filter (
        id:
        let
          b = p id;
        in
        if builtins.isBool b then b else badResult "reachableWhere" "pred" (renderId id) "a bool" b
      ) (reach startId)
    );

  # The walk refuses on reaching a name `nodes` does not list, which it would have to expand. The
  # guard sits after the end test and the visited test, so a path may end on an unlisted `endId`,
  # and before the depth cap (`traverse.nix`'s order). `startId == endId` is `[ [ endId ] ]` with no
  # read; an unlisted `startId` otherwise refuses (`notListed`). `from` is the node expanded to reach
  # `current`, for the message.
  pathsBetween =
    maxDepth: edges: nodes:
    let
      listed = listedSet "pathsBetween" nodes;
      e = edgesAccessor "pathsBetween" edges;
      toKey = attrKey "pathsBetween";
    in
    startId: endId:
    let
      unknown = "which paths lead from ${renderId startId} to ${renderId endId}";
      dfs =
        depth: visited: from: current:
        if current == endId then
          [ [ endId ] ]
        else if visited ? ${toKey current} then
          [ ]
        else if !(listed ? ${toKey current}) then
          if from == null then
            notListed "pathsBetween" current unknown
          else
            unsettled "pathsBetween" from current unknown
        else if depth > maxDepth then
          depthExceeded maxDepth
        else
          let
            newVisited = visited // {
              ${toKey current} = true;
            };
            targets = (
              let
                es = e current;
              in
              if builtins.isList es then es else throw (notEdgeList "pathsBetween" current es)
            );
          in
          builtins.concatMap (
            next: map (path: [ current ] ++ path) (dfs (depth + 1) newVisited current next)
          ) targets;
    in
    builtins.seq (identifier "pathsBetween" startId) (
      builtins.seq (identifier "pathsBetween" endId) (dfs 1 { } null startId)
    );

  # The two probes are COMBINED, NOT CHAINED. Either one settling `false` settles the pair `false`,
  # both `true` settle it `true`, and only otherwise does the first open probe refuse. So an
  # unlisted `u` refuses nothing by itself: when `v` settles that it cannot reach `u`, the answer is
  # a settled `false`.
  coScc =
    edges: nodes:
    let
      who = within "coScc" "canReach";
      listed = listedSet who nodes;
      e = edgesAccessor who edges;
      target = targetOf who;
    in
    u: v:
    builtins.seq (identifier "coScc" u) (
      builtins.seq (identifier "coScc" v) (
        if u == v then
          true
        else
          let
            uv = closure who listed e target v u;
            vu = closure who listed e target u v;
            p = reaches who listed v uv;
            q = reaches who listed u vu;
          in
          if p == false || q == false then
            false
          else if p == true && q == true then
            true
          else if p == null then
            refusal who listed e u uv (m: "whether ${renderId m} leads to ${renderId v}")
          else
            refusal who listed e v vu (m: "whether ${renderId m} leads to ${renderId u}")
      )
    );
}
