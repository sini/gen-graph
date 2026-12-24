# AN ANSWER THE LISTED EDGES DO NOT SETTLE.
#
# A MISSING name is one an edge points at and `nodes` does not list. Its own edges are unknown, so a
# query over all of `nodes` serves an answer only when it is the same whatever that name leads to,
# and otherwise refuses through `unsettled`. Which answers those are is each query's own rule, stated
# at the query. The partition family asks for more, a complete graph, and checks it in its finisher
# (`partition.nix`). Internal: not on the published surface.
{ prelude }:
let
  inherit (import ./key.nix { inherit prelude; } "gen-graph") attrKey renderId say;
  unsettled =
    who: from: missing: unknown:
    throw (
      say who "${renderId from} leads to ${renderId missing}, which is not in `nodes`, so ${unknown} is not known"
    );
in
{
  inherit unsettled;

  # The missing names, read off an index keyed by target, which the reverse queries already hold. A
  # non-string node is no edge's target, so it is skipped rather than refused.
  missingFrom =
    who: nodes: index:
    let
      plain = builtins.all builtins.isString nodes && !(builtins.any builtins.hasContext nodes);
      listed = if plain then nodes else map (attrKey who) (builtins.filter builtins.isString nodes);
    in
    builtins.attrNames (builtins.removeAttrs index listed);

  # A start `nodes` does not list: its edges are unknown, so it may lead straight to any name.
  notListed =
    who: id: unknown:
    throw (say who "${renderId id} is not in `nodes`, so ${unknown} is not known");

  # The listed names as a set keyed by `attrKey`, for a membership test that is one lookup. Built
  # once per held application. A non-string node is skipped, as in `missingFrom`.
  listedSet =
    who: nodes:
    let
      plain = builtins.all builtins.isString nodes && !(builtins.any builtins.hasContext nodes);
    in
    builtins.listToAttrs (
      map (k: {
        name = k;
        value = true;
      }) (if plain then nodes else map (attrKey who) (builtins.filter builtins.isString nodes))
    );

  # `mat`, an edge map, with a refusing row for each missing name: without one,
  # `mat.${name} or [ ]` reads as "points at nothing". `unknown t` words what that row would have
  # said. The test reads every row's targets, so it forces the whole map, and every node's edges.
  withMissingRows =
    who: mat: unknown:
    let
      toKey = attrKey who;
      isMissing = t: builtins.isString t && !(mat ? ${toKey t});
    in
    if builtins.any (builtins.any isMissing) (builtins.attrValues mat) then
      builtins.listToAttrs (
        builtins.concatMap (
          from:
          map (t: {
            name = toKey t;
            value = unsettled who from t (unknown t);
          }) (builtins.filter isMissing mat.${from})
        ) (builtins.attrNames mat)
      )
      // mat
    else
      mat;
}
