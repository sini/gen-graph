{ prelude }@args:
let
  modules = import ./modules.nix args;
in
{
  inherit (modules.declaredEdges)
    declaredEdgesFindings
    isDeclaredEdges
    isNodeRef
    mkDeclaredEdges
    mkNodeRef
    mkSpawnedNodeRef
    nodeRefFindings
    refName
    ;
  inherit (modules.edgeMaps)
    differenceEdges
    forgetLabels
    intersectEdges
    labeledTranspose
    materialize
    materializeParents
    selectEdges
    unionEdges
    ;
  inherit (modules.endpoints)
    mkEndpointProjection
    mkProjectionFindings
    ;
  inherit (modules.enumerate)
    leaves
    roots
    select
    ;
  inherit (modules.fixpoint)
    closureClass
    closureOf
    compose
    fixpoint
    seededFixpoint
    transitiveClosure
    transitiveReduction
    ;
  inherit (modules.global)
    coScc
    condensationClosure
    dependents
    dependentsFrontier
    dependentsOf
    directDependents
    directDependentsOf
    impactOf
    transpose
    ;
  inherit (modules.order)
    coneRank
    entryAfter
    entryAnywhere
    entryBefore
    entryBetween
    phaseOrder
    topoOrder
    topoOrderKahn
    ;
  inherit (modules.orderedContributions)
    orderedContributions
    ;
  inherit (modules.partition)
    condensation
    condensationOf
    cyclePaths
    cycleThrough
    cycles
    cyclicEdgesWhere
    fbNode
    fbWork
    lowlink
    ;
  inherit (modules.preorder)
    expandPreorder
    foldPreorder
    foldReach
    ;
  inherit (modules.registry)
    field
    fields
    fixtures
    fromRegistry
    fromScan
    labeledFixtures
    mkGraph
    ;
  inherit (modules.traverse)
    ancestorsOf
    canReach
    hoistEdges
    pathsBetween
    reachableFrom
    reachableVia
    reachableWhere
    selfReachable
    selfReachableVia
    ;
  # The refusal machinery every door above applies with `"gen-graph"`: a plain
  # function of `prefix`, so another library reaches the SAME module applied to its own name
  # (`key "gen-scope"`) rather than a second key former. Unapplied here — a caller supplies its own
  # prefix; `published`'s `threaded`/`cores` strip does not apply to a function.
  key = import ./key.nix { inherit prelude; };
}
