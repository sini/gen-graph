{ prelude }@args:
let
  modules = import ./modules.nix args;
in
{
  declaredEdgesFindings = modules.declaredEdges.declaredEdgesFindings;
  isDeclaredEdges = modules.declaredEdges.isDeclaredEdges;
  isNodeRef = modules.declaredEdges.isNodeRef;
  mkDeclaredEdges = modules.declaredEdges.mkDeclaredEdges;
  mkNodeRef = modules.declaredEdges.mkNodeRef;
  mkSpawnedNodeRef = modules.declaredEdges.mkSpawnedNodeRef;
  nodeRefFindings = modules.declaredEdges.nodeRefFindings;
  refName = modules.declaredEdges.refName;
  differenceEdges = modules.edgeMaps.differenceEdges;
  forgetLabels = modules.edgeMaps.forgetLabels;
  intersectEdges = modules.edgeMaps.intersectEdges;
  labeledTranspose = modules.edgeMaps.labeledTranspose;
  materialize = modules.edgeMaps.materialize;
  materializeParents = modules.edgeMaps.materializeParents;
  selectEdges = modules.edgeMaps.selectEdges;
  unionEdges = modules.edgeMaps.unionEdges;
  mkEndpointProjection = modules.endpoints.mkEndpointProjection;
  mkProjectionFindings = modules.endpoints.mkProjectionFindings;
  leaves = modules.enumerate.leaves;
  roots = modules.enumerate.roots;
  select = modules.enumerate.select;
  closureClass = modules.fixpoint.closureClass;
  closureOf = modules.fixpoint.closureOf;
  compose = modules.fixpoint.compose;
  fixpoint = modules.fixpoint.fixpoint;
  seededFixpoint = modules.fixpoint.seededFixpoint;
  transitiveClosure = modules.fixpoint.transitiveClosure;
  transitiveReduction = modules.fixpoint.transitiveReduction;
  coScc = modules.global.coScc;
  condensationClosure = modules.global.condensationClosure;
  dependents = modules.global.dependents;
  dependentsFrontier = modules.global.dependentsFrontier;
  dependentsOf = modules.global.dependentsOf;
  directDependents = modules.global.directDependents;
  directDependentsOf = modules.global.directDependentsOf;
  impactOf = modules.global.impactOf;
  transpose = modules.global.transpose;
  coneRank = modules.order.coneRank;
  entryAfter = modules.order.entryAfter;
  entryAnywhere = modules.order.entryAnywhere;
  entryBefore = modules.order.entryBefore;
  entryBetween = modules.order.entryBetween;
  phaseOrder = modules.order.phaseOrder;
  topoOrder = modules.order.topoOrder;
  topoOrderKahn = modules.order.topoOrderKahn;
  orderedContributions = modules.orderedContributions.orderedContributions;
  condensation = modules.partition.condensation;
  condensationOf = modules.partition.condensationOf;
  cyclePaths = modules.partition.cyclePaths;
  cycleThrough = modules.partition.cycleThrough;
  cycles = modules.partition.cycles;
  cyclicEdgesWhere = modules.partition.cyclicEdgesWhere;
  fbNode = modules.partition.fbNode;
  fbWork = modules.partition.fbWork;
  lowlink = modules.partition.lowlink;
  expandPreorder = modules.preorder.expandPreorder;
  foldPreorder = modules.preorder.foldPreorder;
  foldReach = modules.preorder.foldReach;
  field = modules.registry.field;
  fields = modules.registry.fields;
  fixtures = modules.registry.fixtures;
  fromRegistry = modules.registry.fromRegistry;
  fromScan = modules.registry.fromScan;
  labeledFixtures = modules.registry.labeledFixtures;
  mkGraph = modules.registry.mkGraph;
  ancestorsOf = modules.traverse.ancestorsOf;
  canReach = modules.traverse.canReach;
  hoistEdges = modules.traverse.hoistEdges;
  pathsBetween = modules.traverse.pathsBetween;
  reachableFrom = modules.traverse.reachableFrom;
  reachableVia = modules.traverse.reachableVia;
  reachableWhere = modules.traverse.reachableWhere;
  selfReachable = modules.traverse.selfReachable;
  selfReachableVia = modules.traverse.selfReachableVia;
  # The refusal machinery every door above applies with `"gen-graph"`: a plain
  # function of `prefix`, so another library reaches the SAME module applied to its own name
  # (`key "gen-scope"`) rather than a second key former. Unapplied here — a caller supplies its own
  # prefix; `published`'s `threaded`/`cores` strip does not apply to a function.
  key = import ./key.nix { inherit prelude; };
}
