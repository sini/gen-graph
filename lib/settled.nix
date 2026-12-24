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
in
{
  # The missing names, read off an index keyed by target, which the reverse queries already hold. A
  # non-string node is no edge's target, so it is skipped rather than refused.
  missingFrom =
    who: nodes: index:
    let
      plain = builtins.all builtins.isString nodes && !(builtins.any builtins.hasContext nodes);
      listed = if plain then nodes else map (attrKey who) (builtins.filter builtins.isString nodes);
    in
    builtins.attrNames (builtins.removeAttrs index listed);

  unsettled =
    who: from: missing: unknown:
    throw (
      say who "${renderId from} leads to ${renderId missing}, which is not in `nodes`, so ${unknown} is not known"
    );
}
