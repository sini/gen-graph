# An ordered-contribution relation over an EXPLICIT accessor record.
#
# THE GRAPH INPUT IS THE CALLER'S: a finite, closed node list (`nodes`), a strict total order over
# it (`lessThan`), a containment edge (`parent`, well-founded; its converse gives the exposed
# children) and a peer key (`group`, separate from `parent`). Nothing here builds, reads or
# presumes a scope graph: the only structure this file forms is `table`, a per-channel result memo
# over `nodes` with no edges.
#
# THE CONTRIBUTIONS ARE THE CALLER'S TOO: per channel and node, an ordered declaration list
# (`decls`), the closed set of push rules as their sources see them (`emits`), a payload-independent
# presence bit (`present`) and the raw pool (`raw`, whose `null` args mean "read from another
# node"). `emits` is the caller's SOURCE-SIDE closure of its readers' push declarations: `fired`
# reads `emits` and `received` reads the readers' `push` declarations, and no agreement between the
# two is checked. Deriving `fired` from every reader's `decls` instead would be the eager survey the
# laziness contract forbids (L5).
#
# Declaration forms (generic; the caller translates its own vocabulary into these):
#   { expose = true; }                                   base also holds each child's raw pool, in order
#   { pull = { group = "peers" | "all"; accepts; }; }    each accepted other node's BASE, in order
#   { push = { fire; transform ? null; }; }              inbound: fire src = null | (rcv -> bool); the
#                                                        source's RAW pool, mapped by transform src
#   { transform = node -> null | (x -> x'); }            reader-local element map over its base
#   { "inherit" = true; }                                read the parent's result while unbound
#
# Result per channel and node: { base; local; received; fired; bound; source; read; }. Nothing is
# sorted beyond the one sort of `nodes` by `lessThan`, nothing is deduplicated, and no payload is
# compared: a contribution is identified only by coordinates the caller authored (its layer, its
# source node, the index of the declaration at the reader, its index in the source's raw pool). A
# pull reads `base` and a push reads `raw`, so no lateral read reaches back and no fixpoint is
# needed. The layer order (base, then pulls, then received) is a convention, not a theorem.
#
# THE ORDER IS A CONSTRUCTION. `ordered = sort lessThan nodes` is a permutation of `nodes`, so no
# dropped, duplicated or foreign id can reach `table` from the ordering. `lessThan` must be a strict
# total order on distinct ids: a documented precondition, not a refusal, as at `topoOrder` (checking
# totality costs Ω(S²) comparisons on every call).
#
# THE DOMAIN REFUSALS (gen-graph's law for a surface returning a structure over `nodes`), each a
# catchable throw under this door's name:
#   - a non-string node, where `table` is keyed (`keyedAttrs`);
#   - a node listed twice, on the same spine force (the duplicate is named on the failure path only);
#   - a `parent` result that is neither null nor a string (`badResult`);
#   - a `parent` result outside `nodes`.
# A `parent` result is checked by the read that reaches it (`parentOf`, used by the expose filter
# and by `source`), never eagerly: a read that never reaches a bad parent does not depend on it, and
# an eager check would survey every node's closure (L5). Every exposing reader's read reaches every
# node's `parent`, through the filter.
#
# THE SNAPSHOT PRECONDITION. The relation is defined only over the caller's closed snapshot: `nodes`
# is final, and `decls`, `emits`, `present` and `raw` are final for every node in it. A smaller
# snapshot handed in cannot be detected. Within it: any read forces the whole `nodes` spine, and a
# `false` from `bound` forces every `emits` entry and every ordered source's push guard, so no
# provisional false is answered; `true` may be answered early and is monotone. A node or declaration
# set computed from this same application's own answer aborts with the evaluator's infinite
# recursion, not a named refusal.
{ prelude }:
let
  inherit (builtins)
    any
    attrNames
    concatMap
    filter
    foldl'
    head
    isString
    length
    map
    sort
    ;
  inherit (import ./key.nix { inherit prelude; } "gen-graph")
    attrKey
    badResult
    keyedAttrs
    renderId
    say
    ;
  who = "orderedContributions";
  mapped =
    tr: at: xs:
    let
      f = if tr == null then null else tr at;
    in
    if f == null then xs else map f xs;
  relation =
    {
      nodes,
      lessThan,
      parent,
      group,
      decls,
      emits,
      present,
      raw,
      inheritArgs,
      ...
    }:
    channel:
    let
      toKey = attrKey who;
      ordered = sort lessThan nodes;
      declsAt = decls channel;
      pushSet = emits channel;
      keyed = keyedAttrs who nodes at;
      table =
        if length (attrNames keyed) == length nodes then
          keyed
        else
          let
            d = head (filter (n: length (filter (m: m == n) nodes) > 1) nodes);
          in
          throw (say who "node ${renderId d} appears twice in nodes");
      parentOf =
        s:
        let
          p = parent s;
        in
        if p == null then
          null
        else if !isString p then
          badResult who "parent" (renderId s) "a node id (a string) or null" p
        else if table ? ${toKey p} then
          p
        else
          throw (say who "parent ${renderId s} returned ${renderId p}, which is not in nodes");
      at =
        s:
        let
          rs = declsAt s;
          base =
            args:
            raw s channel args
            ++ (
              if any (r: r ? expose) rs then
                concatMap (t: raw t channel null) (filter (t: parentOf t == s) ordered)
              else
                [ ]
            );
          pulls = concatMap (
            r:
            if r ? pull then
              concatMap (t: table.${toKey t}.base null) (
                filter (t: t != s && (r.pull.group == "all" || group t == group s) && r.pull.accepts t) ordered
              )
            else
              [ ]
          ) rs;
          pushes = filter (r: r ? push) rs;
          received =
            if pushes == [ ] then
              [ ]
            else
              concatMap (
                t:
                concatMap (
                  r:
                  let
                    p = r.push.fire t;
                  in
                  if p != null && p s then mapped (r.push.transform or null) t (raw t channel null) else [ ]
                ) pushes
              ) (filter (t: t != s) ordered);
          transforms = filter (r: r ? transform) rs;
          fired = any (e: e.fire s != null) pushSet;
          bound =
            present s channel
            || any (r: r ? expose || r ? pull) rs
            || any (r: r.transform s != null) transforms
            || received != [ ]
            || fired;
          local = args: foldl' (xs: r: mapped r.transform s xs) (base args) transforms ++ pulls ++ received;
          source =
            let
              p = parentOf s;
            in
            if p != null && any (r: r ? "inherit") rs && !bound then table.${toKey p}.source else s;
        in
        {
          inherit
            base
            local
            received
            fired
            bound
            source
            ;
          read =
            args: if source == s then local args else table.${toKey source}.local (inheritArgs source args);
        };
    in
    table;
in
{
  orderedContributions = prelude.door {
    name = "gen-graph.${who}";
    required = [
      "nodes"
      "lessThan"
      "parent"
      "group"
      "decls"
      "emits"
      "present"
      "raw"
      "inheritArgs"
    ];
    open = true;
  } relation;
}
