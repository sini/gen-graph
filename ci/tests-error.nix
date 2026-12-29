# THE SECOND TEST OUTPUT — cells whose subject is an ERROR, and the runner that reads them.
#
# `coneRank` refuses a cyclic cone by name and NAMES THE CYCLE. That it refuses is a boolean
# and `tryEval` can assert it; WHICH cycle it named is a claim about the message, and the
# only assertion available for that is nix-unit's `expectedError`.
#
# ★ WHY A SECOND OUTPUT RATHER THAN A SECOND SUITE. `gen.lib.mkCi` builds `checks.default`
# from a homegrown asserter that evaluates `t.expr == t.expected` UNCONDITIONALLY, and it
# quantifies over `config.flake.tests` and nothing else. A cell with no `expected` and a
# throwing `expr` therefore CRASHES that batch gate rather than failing it — measured: with
# these cells inside `flake.tests`, `nix flake check ./ci` died with this file's own refusal
# message. Hosting them on `flake.testsError` puts them out of the asserter's quantifier
# while keeping them live on the nix-unit path, which is exactly what the spec's
# "nix-unit-path-only" clause asks for, expressed structurally instead of as a known break.
#
# ★ AND THE SPLIT IS STRUCTURAL, NOT CONVENTIONAL. This file is NOT under `./tests`, which is
# the whole of `testModules`, so nothing about which cells land in which output depends on a
# filter predicate or on an ignore convention that a dependency bump could redefine. It
# reaches the flake through `mkCi`'s `extraModules`.
#
# BOTH OUTPUTS NEED RUNNING, so both get a hook — and `gen-harness`'s shared flake module wires
# both, beside each other, off the same read-roots guard. `ci` hard-codes `./ci#tests` and cannot
# be pointed at this one; `ci-error` is its counterpart and this file supplies only its cells.
#
#   nix-unit --flake ./ci#tests        # the suite
#   nix-unit --flake ./ci#testsError   # these cells
#
# The consultation-order discriminator that says WHY the refusal works — one construction, a
# single switch on whether the driver's verdict is read before the memo map is entered —
# cannot live in either runner: the wrong order produces an uncatchable `infinite recursion`
# that kills the runner rather than failing a cell. It is an exit-code sweep,
# `ci/bench/cone-consultation.sh`.
{
  genGraph,
  genPrelude,
  ...
}:
let
  # gen-prelude's refusal text, composed with this library's own literal door, field and accepted
  # set: every assertion kept, none of gen-prelude's wording copied.
  inherit (genPrelude) refusals;
  exactly = m: "^" + genPrelude.escapeRegex m + "$";
  inherit (genGraph) mkGraph coneRank;
  rankOver =
    nodes: rel:
    coneRank {
      inherit nodes;
      edges = id: rel.${id};
    };

  # a -> b -> c -> a, read as dependencies: a cone with no producers-first rank at all.
  cyclic = mkGraph {
    edges = [
      {
        from = "a";
        to = "b";
      }
      {
        from = "b";
        to = "c";
      }
      {
        from = "c";
        to = "a";
      }
    ];
  };
  # `cycshort` — a 2-cycle at the HEAD of a chain, which is the shape that shows the abort it
  # replaces arrives at depth 2 rather than at any bound. `ci/bench/cone-consultation.nix` builds
  # the same shape under the same name, so its figure and this refusal are about one graph.
  cycshort = mkGraph {
    edges = [
      {
        from = "a";
        to = "b";
      }
      {
        from = "b";
        to = "a";
      }
      {
        from = "c";
        to = "b";
      }
      {
        from = "d";
        to = "c";
      }
    ];
  };
  acyclic = mkGraph {
    edges = [
      {
        from = "q";
        to = "p";
      }
    ];
  };

  # ── THE CLOSURE CLASS'S FIXTURE ──
  # A 25-node chain PLUS the fork n000000 → n000002. The chain supplies the DEPTH (the
  # closure needs 23 rounds), and the fork supplies the out-degree: `transitiveReduction`
  # shares one closure binding behind a `mid != to` guard, so on a graph whose every node has
  # out-degree ≤ 1 that binding is never forced and the surface would not reach the ceiling
  # at all. One node with two successors puts all four members on the same path — measured:
  # under the squared schedule all four have the same cap boundary on this fixture.
  #
  # ★★ ITS DIAMETER IS 23, NOT 24, AND THE FORK EDGE IS WHY. `n000000 → n000002` is a
  # SHORTCUT: it skips `n000001`, so the longest shortest path is one hop shorter than the
  # bare chain's. Measured by BFS — this fixture 23, the same chain WITHOUT the fork edge 24,
  # a 50-node bare chain 49 as the control that the instrument reads a chain correctly. The
  # "23 rounds" above is therefore right, and the naive schedule's own boundary confirms it
  # from the other side: it returns iff the cap ≥ the diameter, and on this fixture that is
  # cap ≥ 23 rather than 24. Worth stating because the fork reads like added depth and is
  # subtracted depth, and a reader who counts chain links gets 24.
  pad =
    i:
    let
      s = toString i;
    in
    builtins.substring 0 (6 - builtins.stringLength s) "000000" + s;
  key = i: "n" + pad i;
  chainLen = 25;
  fork = mkGraph {
    edges =
      map (i: {
        from = key i;
        to = key (i + 1);
      }) (builtins.genList (i: i) (chainLen - 1))
      ++ [
        {
          from = key 0;
          to = key 2;
        }
      ];
  };
  # A closure-class surface forwards a `maxIter` set on its own argument record. Lowering it
  # is what makes the ceiling reachable in a cell at all: under repeated squaring the shipped
  # cap of 1,000 stands for a diameter of 2^999, and no fixture reaches that.
  # ★ ONE BINDING, because the cap and the bound the cells assert must move together. The
  # refusal pattern derives its bound from this number; a second copy is a copy to keep in step.
  #
  # ★★ THE MARGIN IS FOUR ROUNDS, AND IT IS STATED HERE BECAUSE IT USED TO BE ONE. These cells
  # assert a THROW, so they go vacuously green the moment the cap reaches the boundary at which
  # the closure converges — and the squared schedule moved that boundary from 23 rounds to 6.
  # At the previous cap of 5 the margin was a SINGLE round: one fixture or cap edit from a cell
  # that passes by converging rather than by refusing, with nothing in the file saying so. The
  # cap is 2 and the measured boundary on this fixture is 6, on all four surfaces, so the
  # margin is four rounds. Lowering the cap is the right lever rather than deepening the
  # fixture, because the shipped-cap controls below are themselves a cell about the SCHEDULE
  # and a deeper fixture would move their answers for an unrelated reason.
  cappedIter = 2;
  # The cap is each closure surface's OPTION (P2): `<surface> { maxIter; } fork`.
  capped = {
    maxIter = cappedIter;
  };
  # One round below the measured boundary of 6: the tightest cap at which this fixture must
  # still refuse. It is the margin's tripwire, and it is derived from the boundary rather than
  # written beside it so that moving one moves the other.
  boundaryIter = 6;
  marginProbeIter = boundaryIter - 1;
  marginProbe = {
    maxIter = marginProbeIter;
  };

  # ONE DRIVER PER CLASS MEMBER, keyed by the name its refusal must carry. The cells below
  # are GENERATED from `genGraph.closureClass`, so a fifth closure caller cannot join that
  # enumeration without a driver and a cell arriving with it — which is the failure a count
  # of four cannot see. Each driver forces the shared closure and returns something small.
  drive = {
    transitiveClosure =
      o: builtins.sort builtins.lessThan ((genGraph.transitiveClosure o fork)."n000022" or [ ]);
    dependents = o: genGraph.dependents o fork "n000001";
    condensationClosure = o: builtins.length (genGraph.condensationClosure o fork).sccs;
    transitiveReduction = o: (genGraph.transitiveReduction o fork)."n000000" or [ ];
  };
  # What each driver answers at the SHIPPED cap on the SAME fixture — the live control that
  # the refusals above pin the CAP and not the fixture.
  shipped = {
    transitiveClosure = [
      "n000023"
      "n000024"
    ];
    dependents = [ "n000000" ];
    condensationClosure = 25;
    transitiveReduction = [ "n000001" ];
  };

  # The refusal text, raised once at the closure binding and inherited by the four. Anchored
  # at both ends: an unanchored pattern would go green on a message that had grown a cause it
  # cannot support, and the whole point of the split is which causes may be named where.
  # ★ The bound is DERIVED FROM THE CONVERSION rather than written down beside the cap. Under
  # repeated squaring round r holds every path of length ≤ 2^r, so exhausting a cap of c means
  # the diameter exceeds 2^(c−1); this expression re-derives that the moment the cap moves,
  # where a literal would go on asserting a bound the library no longer states.
  closureRefusal =
    surface: cap:
    "^gen-graph: ${surface}: the graph's reachability diameter exceeds 2\\^${toString (cap - 1)}, the depth reached by the closure fixpoint's iteration cap of ${toString cap} under repeated squaring\\. The closure step is monotone on the subset order by construction, so an unconverged closure at the cap is depth and nothing else\\.$";

  # The antitone mode: removes one edge and adds another, so the edge COUNT is constant and a
  # cardinality test is blind to it — which is what made this step worth pinning, and what the
  # carrier grieved: non-convergence used to surface `maxIter` rounds later, under a message that
  # names no cause. The subset guard is not blind to it. It refuses at the FIRST step, naming the
  # edge withdrawn, and the saving is linear in the cap: at the shipped default of 1,000 rounds
  # this fixture goes 9,015 → 38 `nrFunctionCalls`.
  antitoneStep = cur: if (cur.a or [ ]) == [ "x" ] then { a = [ "y" ]; } else { a = [ "x" ]; };

  # ASCENDS FOR THREE ROUNDS AND THEN WITHDRAWS, size-preserving across the withdrawal so a
  # cardinality test is blind to that too. This is the step that discriminates the guard from one
  # refusing too eagerly: naming `e0` proves the three ascending rounds were ADMITTED and only the
  # first non-ascending one was refused. A guard that fired on round 1 would not reach it.
  ascendThenWithdrawStep =
    cur:
    let
      n = builtins.length cur.a;
    in
    if n < 4 then
      { a = cur.a ++ [ "e${toString n}" ]; }
    else
      { a = builtins.filter (x: x != "e0") cur.a ++ [ "e9" ]; };

  # INFLATIONARY BUT NOT MONOTONE: it only ever appends, so the subset guard never fires; it reads
  # the ABSENCE of `b`, so it is not monotone. The second construction that genuinely reaches the
  # cap once the guard lands, and the reason the cap's pair below is still ASSERTED rather than
  # argued — the antitone half is now refused before the cap and can no longer stand in it.
  inflationaryNonMonotoneStep = cur: {
    a = cur.a ++ (if cur ? b then [ ] else [ "n${toString (builtins.length cur.a)}" ]);
  };

  # The WITHDRAWAL refusal, raised once at the generic `fixpoint` binding and inherited by the
  # three cells that assert it. Anchored at both ends, for the same reason `closureRefusal` is:
  # what the split is about is which causes may be named where, so a pattern that could absorb a
  # grown message asserts nothing. ★ The count is DERIVED FROM THE PAIRS rather than written down
  # beside them, so a fixture withdrawing a second edge cannot leave the two disagreeing.
  notAscending =
    pairs:
    "^gen-graph: fixpoint step is not ascending: it withdrew ${toString (builtins.length pairs)} edge\\(s\\) the accumulator already held: ${builtins.concatStringsSep ", " pairs}\\. The iterates of a step that retracts are a walk, not an ascending chain, and a walk in a finite carrier cycles rather than converging\\. `step` must not withdraw an edge the accumulator holds\\.$";
in
{
  config = {
    flake.testsError.cone-refusal = {
      # The message NAMES THE CYCLE. A refusal that only said "cyclic" would leave the caller
      # to re-derive which cycle, on a graph the library has already decomposed.
      test-conerank-cyclic-refuses-naming-the-cycle = {
        expr = (coneRank cyclic cyclic.nodes).order;
        expectedError = {
          type = "ThrownError";
          msg = ".*cyclic cone.*\\[\\[\"a\",\"b\",\"c\"\\]\\].*";
        };
      };
      # The 2-cycle at the head of a chain: the component is named, and the acyclic tail is
      # not — the report is the cycle, not the cone.
      test-conerank-cycshort-refuses-naming-the-component = {
        expr = (coneRank cycshort cycshort.nodes).depth;
        expectedError = {
          type = "ThrownError";
          msg = ".*cyclic cone.*\\[\\[\"a\",\"b\"\\]\\].*";
        };
      };
      # ── THE ILL-TYPED CLASSES, NAMED ──
      # That these refuse AT ALL is a boolean, and it is asserted beside the arm's own
      # halves in `ci/tests/arms.nix`, which is where the door-against-arm parity claim
      # belongs. What only this output can assert is that the refusal NAMES the class and
      # the type it found: the two sites abort identically, so a caller handed a cone built
      # from keys it did not check cannot tell them apart from the failure alone and is
      # sent back to bisect its own fixture. Anchored at both ends for the reason the
      # closure refusals are — an unanchored pattern goes green on a message that has grown
      # a cause it cannot support.
      test-conerank-non-string-cone-id-names-the-class-and-the-type = {
        expr = (coneRank { edges = _: [ ]; } [ 42 ]).order;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.coneRank: cone entry is a non-string key \\(type int\\); cone ids must be strings$";
        };
      };
      # The other site. It names the NODE the target hangs off, which is the only locator
      # the door has: the cone is a list the caller supplied and the edges come out of a
      # function, so there is no index to give and the producing node is what there is.
      test-conerank-non-string-edge-target-names-the-class-and-the-node = {
        expr = (coneRank { edges = _: [ 42 ]; } [ "a" ]).order;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.coneRank: edge target of type int on node \"a\" is not a string; cone membership needs a string target$";
        };
      };
      # The type is READ OFF THE VALUE rather than a fixed word: the same site with a list
      # target says `list`. Without this the two cells above are consistent with a message
      # that hard-codes `int`, which is the shape a copied refusal takes.
      test-conerank-non-string-edge-target-reports-the-type-it-found = {
        expr = (coneRank { edges = _: [ [ "x" ] ]; } [ "a" ]).depth;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.coneRank: edge target of type list on node \"a\" is not a string; cone membership needs a string target$";
        };
      };
      # ── AN ORDER THAT IS NOT CERTAIN, NAMED ──
      # Which orders refuse is asserted in `ci/tests/topo.nix`; here, that each refusal names the member
      # and the name that leave the order open.
      test-conerank-a-path-back-through-the-outside-names-both-members = {
        expr =
          (rankOver [ "a" "b" "x" ]
            {
              a = [ "x" ];
              x = [ "b" ];
              b = [ ];
            }
            [
              "a"
              "b"
            ]
          ).order;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.coneRank: \"a\" depends on \"b\" through nodes outside the cone, and the cone's own edges put it first; add the nodes between them to the cone$";
        };
      };
      # `q` reached x2 before `b` did, so no single walk goes from `b` to `p`: the components show it.
      test-conerank-a-path-only-the-components-show-names-both-members = {
        expr =
          (rankOver [ "b" "p" "q" "z" "x1" "x2" ]
            {
              b = [ "x1" ];
              x1 = [ "x2" ];
              x2 = [ "p" ];
              p = [ ];
              q = [ "x2" ];
              z = [ ];
            }
            [
              "b"
              "p"
              "q"
              "z"
            ]
          ).order;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.coneRank: \"b\" depends on \"p\" through nodes outside the cone, and the cone's own edges put it first; add the nodes between them to the cone$";
        };
      };
      test-conerank-an-unlisted-name-is-named-with-the-member-that-leads-to-it = {
        expr =
          (rankOver [ "a" "b" ]
            {
              a = [ "x" ];
              b = [ ];
            }
            [
              "a"
              "b"
            ]
          ).order;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.coneRank: \"a\" leads to \"x\", which is not in `nodes`, so whether another member of the cone must stand before \"a\" is not known$";
        };
      };
      test-conerank-a-member-that-is-not-listed-is-named = {
        expr =
          (rankOver [ "b" ]
            {
              a = [ ];
              b = [ ];
            }
            [
              "a"
              "b"
            ]
          ).depth;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.coneRank: \"a\" is not in `nodes`, so whether another member of the cone must stand before it is not known$";
        };
      };
      test-conerank-nodes-that-are-no-list-name-the-type = {
        expr =
          (rankOver { }
            {
              a = [ ];
              b = [ ];
            }
            [
              "a"
              "b"
            ]
          ).order;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.coneRank: the accessor's nodes is a set, not a list of node ids$";
        };
      };
      # LIVE CONTROL, same run: an acyclic cone through the same accessor does not refuse.
      # Without it, the cells above are consistent with a surface that refuses everything.
      # It is an `expected` cell in an `expectedError` output on purpose — the control has to
      # run in the same invocation as the thing it controls, or it controls nothing.
      test-conerank-acyclic-control = {
        expr = (coneRank acyclic acyclic.nodes).order;
        expected = [
          "p"
          "q"
        ];
      };
    };

    # ── THE CLOSURE CLASS REFUSES BY NAME, AND ONLY IT MAY ──
    #
    # The closure's step is fixed and monotone on the subset order, so a cap it did not reach
    # convergence within IS the graph's diameter and the refusal says so. The exported generic
    # `fixpoint` takes the caller's step, where two unrelated causes still produce the same state
    # — an ascent (monotone, or merely inflationary) longer than the cap, and a step stationary in
    # edge content that is never literally equal — and there the message names no cause. The
    # discriminator cells below are what keep the two apart: without them the suite is green for a
    # construction that tells every caller with a non-converging step that their graph is deep.
    # ★ THE THIRD CAUSE IS NO LONGER ONE OF THEM. A step that WITHDRAWS an edge used to arrive
    # here indistinguishable from depth; it is now refused at the step it withdraws, by a binding
    # that has observed the withdrawal and may therefore name it.
    flake.testsError.closure-refusal =
      builtins.listToAttrs (
        map (surface: {
          # (a) + (b) + (d): the refusal names the diameter it could not reach and the surface
          # the caller called, at every member of the enumeration.
          name = "test-closure-${surface}-refuses-naming-diameter-and-surface";
          value = {
            expr = drive.${surface} capped;
            expectedError = {
              type = "ThrownError";
              msg = closureRefusal surface cappedIter;
            };
          };
        }) genGraph.closureClass
        # ★ THE MARGIN, ASSERTED RATHER THAN LEFT FOR A READER TO COMPUTE. The cells above pass
        # by REFUSING, so they go vacuously green the moment the closure starts converging
        # inside the cap. `marginProbe` is one round BELOW the measured boundary: it must still
        # throw. If a cheaper schedule ever moves the boundary down onto the cap, this cell goes
        # red first and says so, where the cells above would simply stop testing anything.
        ++ map (surface: {
          name = "test-closure-${surface}-still-refuses-one-round-below-the-boundary";
          value = {
            expr = drive.${surface} marginProbe;
            expectedError = {
              type = "ThrownError";
              msg = closureRefusal surface marginProbeIter;
            };
          };
        }) genGraph.closureClass
        ++ map (surface: {
          # (c) LIVE CONTROL, same run, same fixture, shipped cap: it returns. Without this
          # the four cells above are consistent with a fixture that cannot be closed at all.
          name = "test-closure-${surface}-shipped-cap-control";
          value = {
            expr = drive.${surface} { };
            expected = shipped.${surface};
          };
        }) genGraph.closureClass
      )
      // {
        # The enumeration is the checked artefact. A member with no driver takes this cell red
        # before it can reach a refusal cell that would report the wrong message.
        test-closure-class-drivers-cover-the-enumeration = {
          expr = builtins.attrNames drive;
          expected = builtins.sort builtins.lessThan genGraph.closureClass;
        };

        # ★ THE DISCRIMINATOR. An antitone caller-supplied step through the exported
        # `fixpoint` gets the CAUSE-FREE message; the anchors are what make this an assertion
        # that the diameter text is ABSENT rather than an assertion that some text is present.
        test-generic-fixpoint-antitone-step-is-refused-naming-the-withdrawn-edge = {
          expr =
            genGraph.fixpoint
              {
                maxIter = 7;
              }
              antitoneStep
              {
                a = [ "x" ];
              };
          expectedError = {
            type = "ThrownError";
            msg = notAscending [ "a → x" ];
          };
        };
        # ★ AND IT FIRES AT THE FIRST NON-ASCENDING STEP, NOT AT THE CAP AND NOT ON EVERY STEP.
        # The cell above admits one withdrawal at round 0, where the guard has nothing to be
        # eager about; this one ascends for three rounds first and is size-preserving across the
        # withdrawal, so the round the guard names is the one piece of evidence that the
        # admitted rounds really were admitted. `maxIter` is the shipped default: reaching the
        # cap here would take 1,000 rounds and a different message.
        test-generic-fixpoint-refuses-at-the-first-non-ascending-step = {
          expr = genGraph.fixpoint { } ascendThenWithdrawStep {
            a = [ "e0" ];
          };
          expectedError = {
            type = "ThrownError";
            msg = notAscending [ "a → e0" ];
          };
        };
        # The other cause, same binding, same message form: a MONOTONE step under its cap —
        # the closure's own construction, driven through the generic surface where the binding
        # cannot know that is what it is holding. The pair is the reason (ii) may not name a
        # cause, and it is asserted rather than argued.
        #
        # ★ THE SECOND HALF OF THE PAIR IS THE CELL BELOW IT, NOT THE ANTITONE ONE ANY MORE.
        # The antitone step is now refused before the cap, so without a second construction that
        # genuinely reaches it this comment would be arguing the pair instead of exhibiting it.
        test-generic-fixpoint-monotone-under-cap-names-no-cause = {
          expr =
            genGraph.fixpoint
              {
                maxIter = 5;
              }
              (
                cur:
                genGraph.unionEdges cur (
                  genGraph.compose { inherit (fork) nodes; } {
                    first = cur;
                    second = (genGraph.materialize fork);
                  }
                )
              )
              (genGraph.materialize fork);
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph: fixpoint exceeded 5 iterations: the step neither converged nor shrank\\. `step` is the caller's, so this binding reports what it observed and names no cause\\.$";
          };
        };
        # The pair's second half: INFLATIONARY BUT NOT MONOTONE, so the subset guard passes it
        # (nothing is ever withdrawn) and it reaches the cap on its own account rather than by
        # being a monotone step in disguise. Byte-identical message to the cell above — which is
        # the assertion: two unrelated constructions, one cause-free text.
        test-generic-fixpoint-inflationary-non-monotone-under-cap-names-no-cause = {
          expr =
            genGraph.fixpoint
              {
                maxIter = 5;
              }
              inflationaryNonMonotoneStep
              {
                a = [ "x" ];
              };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph: fixpoint exceeded 5 iterations: the step neither converged nor shrank\\. `step` is the caller's, so this binding reports what it observed and names no cause\\.$";
          };
        };
        # ★ THE CEILING THE SUBSET GUARD ADDS. `differenceEdges` keys an attrset by the target
        # list's ELEMENTS, so `fixpoint`'s accumulator is an attrset of lists of STRINGS where the
        # cardinality test was total over attrsets of lists. This fixture got Nix's own type error
        # until the key former refused a non-string by name; it is now a named,
        # catchable refusal, and it names `differenceEdges`, the door whose former it reached. A
        # door called inside another keeps its own name; re-pinning it to `fixpoint` belongs to the
        # door-name migration (R6), and this cell reds the day that lands.
        test-generic-fixpoint-non-string-edge-target-is-refused-by-name = {
          expr =
            genGraph.fixpoint
              {
                maxIter = 5;
              }
              (cur: { a = cur.a ++ [ 3 ]; })
              {
                a = [
                  1
                  2
                ];
              };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.differenceEdges: got int, expected a node identifier \\(a string\\)$";
          };
        };
        # LIVE CONTROL on the claim the cause-free message makes: the step "never shrank" is an
        # observation, not a tautology — a step that DOES shrink is refused by the subset guard,
        # by its own name, before the cap is reached. ★ A SHRINK IS SUBSUMED rather than tested
        # separately: `current ⊆ next` implies `|current| ≤ |next|`, so this fixture is caught by
        # the same predicate that catches the size-preserving withdrawal above, and it is caught
        # with a better answer — `a → y` names the edge where `(2 → 1)` named an arithmetic
        # difference the caller then had to locate.
        test-generic-fixpoint-shrinking-step-is-refused-by-the-subset-guard = {
          expr =
            genGraph.fixpoint
              {
                maxIter = 7;
              }
              (_: { a = [ "x" ]; })
              {
                a = [
                  "x"
                  "y"
                ];
              };
          expectedError = {
            type = "ThrownError";
            msg = notAscending [ "a → y" ];
          };
        };
        # LIVE CONTROL, same run: the generic binding converges and returns. Without it the
        # three cells above are consistent with a `fixpoint` that refuses everything.
        test-generic-fixpoint-converging-control = {
          expr =
            genGraph.fixpoint
              {
                maxIter = 7;
              }
              (cur: cur)
              {
                a = [ "x" ];
              };
          expected = {
            a = [ "x" ];
          };
        };
      };

    # ── THE SEEDED FIXPOINT REFUSES BY NAMING THE CONCLUSIONS, NOT ONLY BY NAMING A CAUSE ──
    #
    # Unlike the cap, this refusal HAS observed its cause — it re-derived from the converged
    # accumulator and the caller's own rules did not produce these facts — so it is entitled
    # to name one, and the shipped message does (`step` must be monotone in both arguments).
    # What these cells assert is the part a cause cannot supply: a refusal that said ONLY
    # "not monotone" would leave the caller to find which of its conclusions the converged
    # graph withdrew, on an accumulation the library already has in hand.
    flake.testsError.seeded-support-refusal = {
      test-seeded-refusal-names-the-unsupported-conclusion = {
        expr = genGraph.seededFixpoint { } {
          seed = {
            root = [ "a" ];
          };
          frontier = {
            root = [ "a" ];
          };
          step = _dF: acc: if builtins.elem "y" (acc.root or [ ]) then { } else { root = [ "y" ]; };
        };
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph: seededFixpoint: the result holds 1 conclusion\\(s\\) the converged accumulator does not support: root → y\\. Re-deriving from the converged accumulator does not produce them, so they were drawn while a fact was absent and union-accumulation never retracted them\\. `step` must be monotone in both arguments\\.$";
        };
      };
      # The count and the enumeration are asserted together, on a rule withdrawing TWO
      # conclusions: a message that named one of them, or that ordered them by evaluation
      # accident, fails here and passes the cell above.
      test-seeded-refusal-enumerates-every-unsupported-conclusion = {
        expr = genGraph.seededFixpoint { } {
          seed = {
            root = [ "a" ];
          };
          frontier = {
            root = [ "a" ];
          };
          step =
            _dF: acc:
            if builtins.elem "y" (acc.root or [ ]) then
              { }
            else
              {
                root = [ "y" ];
                extra = [ "z" ];
              };
        };
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph: seededFixpoint: the result holds 2 conclusion\\(s\\) the converged accumulator does not support: extra → z, root → y\\..*";
        };
      };
      # LIVE CONTROL, same run, same binding: a monotone step deriving new facts returns
      # them. Without it the two cells above are consistent with a binding that refuses
      # every seeded run.
      test-seeded-support-check-monotone-control = {
        expr =
          let
            mat = genGraph.materialize fork;
            sn = genGraph.seededFixpoint { } {
              seed = mat;
              frontier = mat;
              step =
                dF: _:
                genGraph.compose { inherit (fork) nodes; } {
                  first = dF;
                  second = mat;
                };
            };
            tc = genGraph.transitiveClosure { } fork;
            sorted = m: n: builtins.sort builtins.lessThan (m.${n} or [ ]);
          in
          builtins.all (n: sorted sn n == sorted tc n) fork.nodes;
        expected = true;
      };
    };

    # ── AND A RESULT THAT IS NOT CLOSED IS REFUSED BY NAMING WHAT ONE MORE STEP DERIVES ──
    #
    # The list is what ONE application of `step` to the result adds, so it is not always every edge
    # the closure lacks: over an empty frontier `a → d` is missing too, and is derived only from an
    # edge that is itself missing. The whole message is asserted once per cell because its second
    # remedy is load-bearing: the seed is ADDED to the frontier, and a wording that let it REPLACE
    # the frontier would lose the arriving edge with no refusal (`ci/tests/fixpoint.nix`,
    # `test-seeded-adding-the-seed-to-the-frontier-is-the-cold-closure`).
    flake.testsError.seeded-closed-refusal =
      let
        joined =
          first: second:
          genGraph.compose
            {
              nodes = [
                "a"
                "b"
                "c"
                "d"
                "e"
              ];
            }
            {
              inherit first second;
            };
        bothSided = dF: acc: genGraph.unionEdges (joined dF acc) (joined acc dF);
        path4 = {
          a = [ "b" ];
          b = [ "c" ];
          c = [ "d" ];
        };
        path5 = path4 // {
          d = [ "e" ];
        };
        heldClosure = {
          a = [
            "b"
            "c"
          ];
          b = [ "c" ];
        };
      in
      {
        test-seeded-closed-refusal-names-a-step-joining-the-frontier-only-with-itself = {
          expr = genGraph.seededFixpoint { } {
            seed = path5;
            frontier = path5;
            step = dF: _acc: joined dF dF;
          };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph: seededFixpoint: the frontier emptied before the result was closed: `step` still derives 2 edge\\(s\\) from it: a → d, b → e\\. Either `step` ignores combinations of the frontier with the accumulator, or `seed` was not already closed under `step`\\. Join the frontier with the accumulator on both sides, or add the whole seed to the frontier\\.$";
          };
        };
        test-seeded-closed-refusal-names-the-edges-a-one-sided-step-missed = {
          expr = genGraph.seededFixpoint { } {
            seed = heldClosure;
            frontier = {
              c = [ "d" ];
            };
            step = dF: _acc: joined dF path4;
          };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph: seededFixpoint: the frontier emptied before the result was closed: `step` still derives 2 edge\\(s\\) from it: a → d, b → d\\. Either `step` ignores combinations of the frontier with the accumulator, or `seed` was not already closed under `step`\\. Join the frontier with the accumulator on both sides, or add the whole seed to the frontier\\.$";
          };
        };
        test-seeded-closed-refusal-names-one-more-step-over-an-empty-frontier = {
          expr = genGraph.seededFixpoint { } {
            seed = path4;
            frontier = { };
            step = bothSided;
          };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph: seededFixpoint: the frontier emptied before the result was closed: `step` still derives 2 edge\\(s\\) from it: a → c, b → d\\. Either `step` ignores combinations of the frontier with the accumulator, or `seed` was not already closed under `step`\\. Join the frontier with the accumulator on both sides, or add the whole seed to the frontier\\.$";
          };
        };
        # The step derives `b → a` twice; the edge is counted and named once.
        test-seeded-closed-refusal-names-a-rule-that-is-not-composition-once = {
          expr = genGraph.seededFixpoint { } {
            seed = {
              a = [ "b" ];
            };
            frontier = { };
            step = _dF: acc: {
              b =
                if builtins.elem "b" (acc.a or [ ]) then
                  [
                    "a"
                    "a"
                  ]
                else
                  [ ];
            };
          };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph: seededFixpoint: the frontier emptied before the result was closed: `step` still derives 1 edge\\(s\\) from it: b → a\\. Either `step` ignores combinations of the frontier with the accumulator, or `seed` was not already closed under `step`\\. Join the frontier with the accumulator on both sides, or add the whole seed to the frontier\\.$";
          };
        };
        # Both faults at once: `y` was drawn while `y` was absent and is unsupported, and `z` is still
        # derived. The unsupported conclusion is reported and the missed edge is not.
        test-seeded-refusal-with-both-faults-names-the-unsupported-conclusion = {
          expr = genGraph.seededFixpoint { } {
            seed.root = [ "a" ];
            frontier.root = [ "a" ];
            step =
              dF: acc:
              if !(builtins.elem "y" (acc.root or [ ])) then
                { root = [ "y" ]; }
              else if builtins.elem "a" (dF.root or [ ]) then
                { root = [ "z" ]; }
              else
                { };
          };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph: seededFixpoint: the result holds 1 conclusion\\(s\\) the converged accumulator does not support: root → y\\. .*";
          };
        };
        # LIVE CONTROL, same run, same fixtures: the one-sided step's both-sided twin is served.
        test-seeded-closed-refusal-both-sided-control = {
          expr = builtins.mapAttrs (_: builtins.sort builtins.lessThan) (
            genGraph.seededFixpoint { } {
              seed = heldClosure;
              frontier.c = [ "d" ];
              step = bothSided;
            }
          );
          expected = {
            a = [
              "b"
              "c"
              "d"
            ];
            b = [
              "c"
              "d"
            ];
            c = [ "d" ];
          };
        };
      };

    # ── THE DEPTH-CAP REFUSAL NAMES THE SURFACE THE CALLER CALLED ──
    #
    # `pathsBetween`'s `dfs` is still self-recursive, so it keeps a stated cap and its refusal.
    # That the guard FIRES catchably is asserted in `ci/tests/traverse.nix`; what only this
    # output can assert is the ADR-0009 amendment's demand that the refusal names its surface.
    #
    # The four walks `foldPreorder`, `expandPreorder`, `foldReach` and `ancestorsOf` are
    # `genericClosure` loops with no depth ceiling (`lib/preorder.nix`'s header), so they take no
    # depth option; what a former `maxDepth` meets is pinned in `former-depth-option` below.
    #
    # Anchored at the front, for the reason the closure refusals are: an unanchored pattern goes
    # green on a message that has grown a cause it cannot support.
    flake.testsError.depth-refusal =
      let
        chain =
          n:
          let
            key = i: "n" + pad i;
            m = builtins.listToAttrs (
              map (i: {
                name = key i;
                value = if i == 0 then [ ] else [ (key (i - 1)) ];
              }) (builtins.genList (i: i) n)
            );
          in
          {
            top = key (n - 1);
            bottom = key 0;
            edges = k: m.${k} or [ ];
          };
        # `pathsBetween`'s boundary is `maxDepth + 1` nodes, its terminating check being
        # consulted before the guard: `c9` returns under a cap of 8 and `c10` refuses.
        c9 = chain 9;
        c10 = chain 10;
        c = c9;

        # `ancestorsOf` walks a `parent` accessor, not `edges` — same numbering, reversed
        # into a single-parent function. `ancestorsChain n`'s `top` has `n - 1` ancestors.
        ancestorsChain =
          n:
          let
            key = i: "n" + pad i;
            m = builtins.listToAttrs (
              map (i: {
                name = key i;
                value = if i == 0 then null else key (i - 1);
              }) (builtins.genList (i: i) n)
            );
          in
          {
            top = key (n - 1);
            parent = k: m.${k} or null;
          };
        ac9 = ancestorsChain 9;
      in
      {
        test-pathsbetween-refusal-names-the-surface = {
          expr =
            genGraph.pathsBetween
              {
                maxDepth = 8;
              }
              {
                inherit (c10) edges;
              }
              c10.top
              c10.bottom;
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.pathsBetween: path depth exceeded the stated cap of 8\\..*";
          };
        };
        # LIVE CONTROL, same run, same accessors: `pathsBetween` under its cap returns, and the
        # four walks return. Without it every cell here and in `former-depth-option` is
        # consistent with a surface that refuses every call, which a refusal-only output cannot
        # otherwise see.
        test-depth-refusal-under-the-cap-control = {
          expr = {
            paths = builtins.length (
              builtins.head (
                genGraph.pathsBetween
                  {
                    maxDepth = 8;
                  }
                  {
                    inherit (c9) edges;
                  }
                  c9.top
                  c9.bottom
              )
            );
            expandPreorder = builtins.attrNames (
              (genGraph.expandPreorder { } {
                roots = [ c.top ];
                key = f: f;
                inherit (c) edges;
              }).seen
            );
            foldReach = builtins.length (
              builtins.attrNames
                (genGraph.foldReach { } {
                  roots = [ c.top ];
                  edges = t: c.edges t;
                  target = e: e;
                  project = e: [ e ];
                  itemKey = i: i;
                }).visited
            );
            foldPreorder =
              (genGraph.foldPreorder
                {
                  surface = "forwardExpand";
                }
                {
                  roots = [ c.top ];
                  key = f: f;
                  acc = 0;
                  expand = acc: frame: {
                    acc = acc + 1;
                    children = c.edges frame;
                  };
                }
              ).acc;
            ancestors = builtins.length (
              genGraph.ancestorsOf {
                inherit (ac9) parent;
              } ac9.top
            );
          };
          expected = {
            paths = 9;
            expandPreorder = builtins.genList (i: "n" + pad i) 9;
            foldReach = 9;
            foldPreorder = 9;
            ancestors = 8;
          };
        };
      };

    # ── A FORMER `maxDepth` MEETS THE ORDINARY DISPOSITION OF ITS POSITION ──
    #
    # The walks take no depth option, so `maxDepth` is nothing to them: at a walk's options step
    # it is an unknown option, refused by name by the closed options check, which names the
    # accepted set; at `ancestorsOf`, whose first step is its accessor record, the former options
    # call `ancestorsOf { maxDepth; }` is refused for its missing `parent`. Each is catchable and
    # raised when the step is applied. The control is `depth-refusal`'s
    # `test-depth-refusal-under-the-cap-control`. Anchored at both ends, so that a refusal which
    # grew a clause about the former option goes red.
    flake.testsError.former-depth-option = {
      test-foldpreorder-refuses-maxdepth-as-an-unknown-option = {
        expr = genGraph.foldPreorder { maxDepth = 3; };
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.foldPreorder: 'maxDepth' is not an option of this door; the options are closed \\(accepted: 'visited', 'surface'\\) \\(in prelude\\.checkOptions\\)$";
        };
      };
      test-expandpreorder-refuses-maxdepth-as-an-unknown-option = {
        expr = genGraph.expandPreorder { maxDepth = 3; };
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.expandPreorder: 'maxDepth' is not an option of this door; the options are closed \\(accepted: 'resolve', 'emit', 'seen0', 'nodes0'\\) \\(in prelude\\.checkOptions\\)$";
        };
      };
      test-foldreach-refuses-maxdepth-as-an-unknown-option = {
        expr = genGraph.foldReach { maxDepth = 3; };
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.foldReach: 'maxDepth' is not an option of this door; the options are closed \\(accepted: 'visited0', 'seen0', 'nodes0'\\) \\(in prelude\\.checkOptions\\)$";
        };
      };
      test-ancestorsof-former-options-call-is-refused-for-its-missing-parent = {
        expr = genGraph.ancestorsOf { maxDepth = 3; };
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.ancestorsOf: required field 'parent' is missing \\(required: 'parent'\\) \\(in prelude\\.checkRequired\\)$";
        };
      };
    };
    # The key projection is GUARDED. `unsafeDiscardStringContext` coerces, so an
    # unguarded key would admit a forged `outPath` set as the node "b" silently. It is refused, and
    # now by name and catchably, where it met a TypeError before.
    flake.testsError.context-node-names = {
      test-a-forged-endpoint-is-not-coerced-into-a-node = {
        expr =
          (genGraph.mkGraph {
            edges = [
              {
                from = "a";
                to = {
                  outPath = "b";
                };
              }
            ];
          }).nodes;
        expectedError = {
          type = "ThrownError";
          msg = "^gen-graph\\.mkGraph: edges element 0: 'to' is a set, not a node identifier \\(a string\\)$";
        };
      };
    };

    # The construction family refuses malformed caller data by name. Catchability,
    # and what the guards leave answering, is `ci/tests/construction.nix` over the same
    # constructions; these pin WHICH refusal, anchored. Each cell first evaluates the construction's
    # well-formed twin under `tryEval`: a build refusing everything would throw the pinned text for
    # the twin too, so the twin must answer before the subject is read.
    flake.testsError.construction =
      let
        F = import ./tests/_fixtures/construction.nix { inherit genGraph; };
        esc =
          builtins.replaceStrings
            [
              "\\"
              "."
              "("
              ")"
              "["
              "]"
              "{"
              "}"
              "?"
              "*"
              "+"
              "|"
              "^"
              "$"
            ]
            [
              "\\\\"
              "\\."
              "\\("
              "\\)"
              "\\["
              "\\]"
              "\\{"
              "\\}"
              "\\?"
              "\\*"
              "\\+"
              "\\|"
              "\\^"
              "\\$"
            ];
      in
      builtins.listToAttrs (
        map (
          k:
          let
            r = F.refusals.${k};
          in
          {
            name = "test-${k}";
            value = {
              expr =
                if (builtins.tryEval (builtins.deepSeq r.good true)).success then
                  builtins.deepSeq r.bad r.bad
                else
                  throw "construction cell: the well-formed twin refused";
              expectedError = {
                type = "ThrownError";
                msg = "^gen-graph\\.${r.door}: ${esc r.text}$";
              };
            };
          }
        ) (builtins.attrNames F.refusals)
      );

    # A labeled graph's `labeledEdges` result is refused BY NAME where a surface
    # reads it. Where these cells assert a message, the unguarded read met interpreter text
    # (`expected a set but found a string`, `attribute 'label' missing`, …) or no error at all.
    # Catchability across every mode and surface is `ci/tests/labeled-door.nix`; these pin WHICH
    # refusal, anchored, because a refusal naming the wrong surface or field is the defect.
    flake.testsError.labeled-door =
      let
        inherit (genGraph)
          cyclicEdgesWhere
          forgetLabels
          labeledTranspose
          ;
        on = es: {
          nodes = [
            "a"
            "b"
          ];
          labeledEdges = id: if id == "a" then es else [ ];
        };
        # The label read: a `p` that reads its label and is never true makes `cyclicEdgesWhere` read
        # every edge's label and leave the targets unread, so the refusal is the label read's.
        walk = cyclicEdgesWhere (l: l == "none");
        refusal = surface: tail: "^gen-graph\\.${surface}: labeledEdges \"a\" returned ${tail}$";
        labelTail = "an edge whose label is of type int; a label is a letter of the query alphabet, a string";
        datumTail = "an edge whose target is of type set; a target is a node id, a string";
        datum = on [
          {
            label = "x";
            target = "b";
          }
          {
            label = "r";
            target = {
              x = 1;
            };
          }
        ];
      in
      {
        test-a-result-that-is-not-a-list-is-refused-by-name = {
          expr = walk (on {
            label = "x";
            target = "b";
          });
          expectedError = {
            type = "ThrownError";
            msg = refusal "cyclicEdgesWhere" "a set, not a list of \\{ label; target; \\}";
          };
        };
        test-an-element-that-is-not-an-edge-is-refused-by-name = {
          expr = walk (on [ "b" ]);
          expectedError = {
            type = "ThrownError";
            msg = refusal "cyclicEdgesWhere" "an element of type string, not an edge \\{ label; target; \\}";
          };
        };
        test-an-edge-with-no-label-is-refused-by-name = {
          expr = walk (on [ { target = "b"; } ]);
          expectedError = {
            type = "ThrownError";
            msg = refusal "cyclicEdgesWhere" "an edge with no label";
          };
        };
        test-an-edge-with-no-target-is-refused-by-name = {
          expr = (forgetLabels (on [ { label = "x"; } ])).edges "a";
          expectedError = {
            type = "ThrownError";
            msg = refusal "forgetLabels" "an edge with no target";
          };
        };
        test-a-non-string-label-is-refused-by-name = {
          expr = walk (on [
            {
              label = 1;
              target = "b";
            }
          ]);
          expectedError = {
            type = "ThrownError";
            msg = refusal "cyclicEdgesWhere" labelTail;
          };
        };
        # A surface that reads every target at a node refuses the datum a walk leaves unread.
        # At base both aborted uncatchably (`expected a string but found a set`).
        test-labeledTranspose-refuses-a-datum-target-by-name = {
          expr = (labeledTranspose datum).labeledEdges "b";
          expectedError = {
            type = "ThrownError";
            msg = refusal "labeledTranspose" datumTail;
          };
        };
        test-forgetLabels-refuses-a-datum-target-by-name = {
          expr = (forgetLabels datum).edges "a";
          expectedError = {
            type = "ThrownError";
            msg = refusal "forgetLabels" datumTail;
          };
        };
        # A non-string id is rendered by its type: coercing it into the message would abort
        # in the act of refusing.
        test-a-refusal-renders-a-non-string-id-by-type = {
          expr =
            (forgetLabels {
              nodes = [ ];
              labeledEdges = _: "b";
            }).edges
              { f = _: 1; };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.forgetLabels: labeledEdges <a set> returned a string, not a list of \\{ label; target; \\}$";
          };
        };

        # ── THE ACCESSOR ITSELF (a door or a falsifier per input) ──
        test-an-accessor-that-is-not-a-function-is-refused-by-name = {
          expr = walk {
            nodes = [ "a" ];
            labeledEdges = [ ];
          };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.cyclicEdgesWhere: the graph's labeledEdges is a list, not a function from a node id to a list of \\{ label; target; \\}$";
          };
        };
        # FALSIFIER, not a door: a pattern formal is a function, and what a function does with a
        # node id is not decidable before applying it. This pins the interpreter's abort — UNANCHORED,
        # because the text is Nix's — so the day a door covers this input, the cell reds and says so.
        test-a-pattern-formal-accessor-still-aborts-on-a-node-id = {
          expr = walk {
            nodes = [ "a" ];
            labeledEdges = { x }: [ x ];
          };
          expectedError = {
            type = "TypeError";
            msg = "expected a set but found a string";
          };
        };
        # ABSENCE IS A DECISION (`lib/edge-maps.nix`, THE LABELED RECORD): at the two
        # surfaces taking the labeled record, `labeledEdges` stays a required field of their door,
        # so its omission reports itself at the call, by name and catchably (P2), rather than
        # answering from `nodes` alone.
        test-forgetLabels-keeps-labeledEdges-required = {
          expr = (forgetLabels { nodes = [ "a" ]; }).nodes;
          expectedError = {
            type = "ThrownError";
            msg = exactly (
              refusals.missingField "gen-graph.forgetLabels" [
                "labeledEdges"
                "nodes"
              ] "labeledEdges"
            );
          };
        };
        test-labeledTranspose-keeps-labeledEdges-required = {
          expr = (labeledTranspose { nodes = [ "a" ]; }).nodes;
          expectedError = {
            type = "ThrownError";
            msg = exactly (
              refusals.missingField "gen-graph.labeledTranspose" [
                "labeledEdges"
                "nodes"
              ] "labeledEdges"
            );
          };
        };
      };

    # Every other caller function's RESULT is refused by name where it is read,
    # and a caller function that is not callable is refused at its surface's door. Catchability
    # across every mode is `ci/tests/caller-results.nix`; these pin WHICH refusal, anchored.
    flake.testsError.caller-results =
      let
        inherit (genGraph)
          cyclicEdgesWhere
          forgetLabels
          ;
        graph = {
          nodes = [
            "a"
            "b"
          ];
          labeledEdges =
            id:
            if id == "a" then
              [
                {
                  label = "x";
                  target = "b";
                }
              ]
            else
              [ ];
        };
        edgesOf = g: (forgetLabels g).edges "a";
        refusal = surface: tail: {
          type = "ThrownError";
          msg = "^gen-graph\\.${surface}: ${tail}$";
        };
      in
      {
        # a set whose `__functor` is not a function is not applicable (gen-prelude `isApplicable`)
        test-a-non-function-functor-labeledEdges-is-refused-by-name = {
          expr = edgesOf (
            graph
            // {
              labeledEdges = {
                __functor = 1;
              };
            }
          );
          expectedError = refusal "forgetLabels" "the graph's labeledEdges is a set, not a function from a node id to a list of \\{ label; target; \\}";
        };
        test-a-non-bool-p-is-refused-by-name = {
          expr = cyclicEdgesWhere (_: 1) graph;
          expectedError = refusal "cyclicEdgesWhere" "p on the label \"x\" returned a int, not a bool";
        };
      };

    # THE IDENTIFIER DOORS (ADR-0025 item 1): a node VALUE where a door takes a node
    # id is refused under THAT door's name. A door whose body keys the id says "a string"; a door
    # whose body only hands it to the accessor and `genericClosure` keeps every scalar and says so.
    # What the refusal must not change, and its catchability, are `tests/identifier-doors.nix`.
    flake.testsError.identifier-refusal =
      let
        es = {
          a = [ "b" ];
          b = [ ];
        };
        g = {
          edges = id: es.${id} or [ ];
          nodes = [
            "a"
            "b"
          ];
          parent = id: if id == "b" then "a" else null;
        };
        X = {
          name = "a";
        };
        str = who: "^gen-graph\\.${who}: got set, expected a node identifier \\(a string\\)$";
        cell = msg: expr: {
          inherit expr;
          expectedError = {
            type = "ThrownError";
            inherit msg;
          };
        };
      in
      {
        test-reachableFrom = cell (str "reachableFrom") (genGraph.reachableFrom g X);
        test-reachableWhere = cell (str "reachableWhere") (genGraph.reachableWhere g X (_: true));
        test-canReach-from = cell (str "canReach") (genGraph.canReach g X "b");
        test-canReach-to = cell (str "canReach") (genGraph.canReach g "a" X);
        test-selfReachable = cell (str "selfReachable") (genGraph.selfReachable g X);
        test-ancestorsOf = cell (str "ancestorsOf") (genGraph.ancestorsOf g X);
        test-pathsBetween = cell (str "pathsBetween") (genGraph.pathsBetween { } g X "b");
        test-dependents = cell (str "dependents") (genGraph.dependents { } g X);
        test-dependentsOf = cell (str "dependentsOf") (genGraph.dependentsOf g X);
        test-dependentsFrontier = cell (str "dependentsFrontier") (
          genGraph.dependentsFrontier g X (_: false)
        );
        test-impactOf = cell (str "impactOf") (genGraph.impactOf g X);
        test-directDependentsOf = cell (str "directDependentsOf") (genGraph.directDependentsOf g X);
        test-coScc = cell (str "coScc") (genGraph.coScc g X "b");
        test-reachableVia = cell (str "reachableVia") (genGraph.reachableVia (genGraph.hoistEdges g) X);
        test-selfReachableVia = cell (str "selfReachableVia") (
          genGraph.selfReachableVia (genGraph.hoistEdges g) X
        );
      };

    # THE KEY FORMER (ADR-0025 item 1): a non-string reaching a site that KEYS an
    # attribute set is refused under the door's name, where it used to meet Nix's uncatchable
    # "expected a string but found an integer". Catchability and the string controls are
    # `tests/key-former.nix`.
    flake.testsError.key-former-refusal =
      let
        cell = msg: expr: {
          inherit expr;
          expectedError = {
            type = "ThrownError";
            inherit msg;
          };
        };
        node = who: type: "^gen-graph\\.${who}: got ${type}, expected a node identifier \\(a string\\)$";
      in
      {
        test-directDependents-non-string-edge-target = cell (node "directDependents" "int") (
          genGraph.directDependents {
            nodes = [
              "a"
              "b"
              "c"
            ];
            edges =
              id:
              if id == "a" then
                [ "b" ]
              else if id == "b" then
                [ 1 ]
              else
                [ ];
          }
        );
        test-hoistEdges-lookup-non-string = cell (node "hoistEdges" "int") (
          genGraph.hoistEdges {
            nodes = [ "a" ];
            edges = _: [ ];
          } 1
        );
      };

    # THE PARTITION FAMILY'S DOMAIN IS A CLOSED ACCESSOR (ADR-0025 item 1). An edge to x ∉ `nodes`
    # means `(nodes, edges)` is not a graph, so it has no SCC partition. The shared finisher
    # (`lib/partition.nix`, `finish`) checks it once for every arm, so every surface built on the
    # partition refuses by name, catchably — under the arm's name, or `lowlink`'s for the door and
    # the partition's consumers, or `condensationOf`'s for the closure arm, which reaches the
    # finisher by that public name. Before the check was shared, the forward–backward arms, the door
    # and the closure arm aborted uncatchably (`attribute 'x' missing`) and `cycles` answered. The
    # seeded traversals keep the open convention and are not in this group.
    #
    # A `nodes` entry that is not a string is refused as such, BEFORE any target is read: a
    # non-string node with an edge must not be reported as "a target outside `nodes`". The fixture
    # gives every node an edge, because a node with none passes whichever check runs first.
    # THE ROOTED STEP'S OWN REFUSALS. A `root` outside `nodes` is refused by name, catchably, on every
    # field of the rooted record; a non-string root names its type, never its value. `root` on the
    # GRAPH record is an option left in the wrong place and is refused as such (G10). With two faults
    # each field names the first it meets: `order` and `cyclic` (the run's) meet the root first, then
    # edges in search order; the partition fields (the finisher's) scan edges in `nodes` order.
    # A `nodes` that is not a list is refused by name, catchably, on every partition surface:
    # `map` over it used to abort uncatchably (`expected a list but found a string`).
    flake.testsError.partition-nodes-not-a-list =
      let
        bad = {
          nodes = "a";
          edges = _: [ ];
        };
        msg =
          who:
          "^gen-graph\\.${who}: the accessor's nodes is a string, not a list of node ids( \\(in lowlink\\))?$";
        cell = who: expr: {
          expr = builtins.deepSeq expr expr;
          expectedError = {
            type = "ThrownError";
            msg = msg who;
          };
        };
      in
      {
        test-lowlink = cell "lowlink" (genGraph.lowlink { } bad).sccOf;
        test-lowlink-rooted-order = cell "lowlink" (genGraph.lowlink { root = null; } bad).order;
        test-lowlink-rooted-cyclic = cell "lowlink" (genGraph.lowlink { root = null; } bad).cyclic;
        test-fbNode = cell "fbNode" (genGraph.fbNode bad).sccOf;
        test-fbWork = cell "fbWork" (genGraph.fbWork bad).sccOf;
        test-condensation = cell "condensation" (genGraph.condensation bad).reps;
        test-cycles = cell "cycles" (genGraph.cycles bad);
        test-cyclePaths = cell "cyclePaths" (genGraph.cyclePaths bad);
        test-condensationClosure = {
          expr = builtins.deepSeq (genGraph.condensationClosure { } bad).reps null;
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.condensationClosure: the accessor's nodes is a string, not a list of node ids \\(in condensationOf\\)$";
          };
        };
        test-cyclicEdgesWhere = cell "cyclicEdgesWhere" (
          genGraph.cyclicEdgesWhere (_: true) {
            nodes = "a";
            labeledEdges = _: [ ];
          }
        );
        test-catchable = {
          expr = (builtins.tryEval (builtins.deepSeq (genGraph.lowlink { } bad).sccOf true)).success;
          expected = false;
        };
      };

    flake.testsError.lowlink-root =
      let
        diamond = {
          nodes = [
            "a"
            "b"
            "c"
            "d"
          ];
          edges =
            id:
            {
              a = [
                "b"
                "c"
              ];
              b = [ "d" ];
              c = [ "d" ];
              d = [ ];
            }
            .${id};
        };
        rooted = root: genGraph.lowlink { inherit root; };
        cell = msg: expr: {
          expr = builtins.deepSeq expr expr;
          expectedError = {
            type = "ThrownError";
            inherit msg;
          };
        };
        nonMember = r: "^gen-graph\\.lowlink: root ${r} is not a member of `nodes`$";
      in
      {
        test-nonmember-root-order = cell (nonMember "\"zz\"") (rooted "zz" diamond).order;
        test-nonmember-root-cyclic = cell (nonMember "\"zz\"") (rooted "zz" diamond).cyclic;
        test-nonmember-root-sccOf = cell (nonMember "\"zz\"") (rooted "zz" diamond).sccOf;
        test-int-root = cell (nonMember "<a int>") (rooted 1 diamond).order;
        test-list-root = cell (nonMember "<a list>") (rooted [ "a" ] diamond).order;
        test-root-on-empty-nodes =
          cell (nonMember "\"a\"")
            (rooted "a" {
              nodes = [ ];
              edges = _: [ ];
            }).order;
        test-root-on-the-graph-record =
          cell
            "^gen-graph\\.lowlink: 'root' is an option of gen-graph\\.lowlink, not a field of this record \\(in prelude\\.checkGuarded\\)$"
            (genGraph.lowlink { } (diamond // { root = "a"; })).sccOf;
        # two faults: the run's fields meet the root first, the finisher's fields the edge
        test-bad-root-with-a-dangling-edge-order-reports-the-root =
          cell (nonMember "\"zz\"")
            (rooted "zz" {
              nodes = [ "a" ];
              edges = _: [ "zz" ];
            }).order;
        test-bad-root-with-a-dangling-edge-sccOf-reports-the-edge =
          cell "^gen-graph\\.lowlink: edges \"a\" names a target outside `nodes`$"
            (rooted "zz" {
              nodes = [ "a" ];
              edges = _: [ "zz" ];
            }).sccOf;
        # two dangling edges: the run names the one its search from the root meets first (b's), the finisher
        # the first in `nodes` (a's)
        test-two-dangling-edges-order-reports-the-search-first =
          cell "^gen-graph\\.lowlink: edges \"b\" names a target outside `nodes`$"
            (rooted "b" {
              nodes = [
                "a"
                "b"
              ];
              edges = k: if k == "a" then [ "x" ] else [ "y" ];
            }).order;
        test-two-dangling-edges-sccOf-reports-the-nodes-first =
          cell "^gen-graph\\.lowlink: edges \"a\" names a target outside `nodes`$"
            (rooted "b" {
              nodes = [
                "a"
                "b"
              ];
              edges = k: if k == "a" then [ "x" ] else [ "y" ];
            }).sccOf;
        test-bad-root-with-a-dangling-edge-cyclic-reports-the-root =
          cell (nonMember "\"zz\"")
            (rooted "zz" {
              nodes = [ "a" ];
              edges = _: [ "zz" ];
            }).cyclic;
        test-two-dangling-edges-cyclic-reports-the-search-first =
          cell "^gen-graph\\.lowlink: edges \"b\" names a target outside `nodes`$"
            (rooted "b" {
              nodes = [
                "a"
                "b"
              ];
              edges = k: if k == "a" then [ "x" ] else [ "y" ];
            }).cyclic;
        test-bad-root-with-a-non-string-node-reports-the-node =
          cell "^gen-graph\\.lowlink: got int, expected a node identifier \\(a string\\)$"
            (rooted "zz" {
              nodes = [ 1 ];
              edges = _: [ ];
            }).order;
        test-root-refusals-are-catchable = {
          expr = map (v: (builtins.tryEval (builtins.deepSeq v true)).success) [
            (rooted "zz" diamond).order
            (rooted 1 diamond).order
            (genGraph.lowlink { } (diamond // { root = "a"; })).sccOf
          ];
          expected = [
            false
            false
            false
          ];
        };
      };

    flake.testsError.lowlink-domain =
      let
        # a -> x -> b -> a, x outside `nodes`: the off-node target is ON the cycle
        offNode = {
          nodes = [
            "a"
            "b"
          ];
          edges =
            id:
            {
              a = [ "x" ];
              x = [ "b" ];
              b = [ "a" ];
            }
            .${id};
        };
        # a <-> b, c -> x, x outside `nodes`: the off-node target is on no cycle
        offUnrelated = {
          nodes = [
            "a"
            "b"
            "c"
          ];
          edges =
            id:
            {
              a = [ "b" ];
              b = [ "a" ];
              c = [ "x" ];
            }
            .${id} or [ ];
        };
        # a -> x, acyclic
        offSink = {
          nodes = [ "a" ];
          edges = id: { a = [ "x" ]; }.${id} or [ ];
        };
        # b -> x -> b, only b in `nodes`: a cycle that exists only through an off-node vertex
        offLoop = {
          nodes = [ "b" ];
          edges =
            id:
            {
              b = [ "x" ];
              x = [ "b" ];
            }
            .${id};
        };
        # every accessor above is total where it is read, so an abort would be gen-graph's
        fixtures = {
          offNode = "a";
          offUnrelated = "c";
          offSink = "a";
          offLoop = "b";
        };
        # 1 <-> 2: every node has an edge
        intNode = {
          nodes = [
            1
            2
          ];
          edges = n: [ (if n == 1 then 2 else 1) ];
        };
        lab = g: {
          inherit (g) nodes;
          labeledEdges =
            id:
            map (x: {
              label = "l";
              target = x;
            }) (g.edges id);
        };
        # surface -> the name its refusal carries, and the primitive it names after the message when
        # it is reached through another door (R6: `gen-graph.<door>: … (in <prim>)`)
        surfaces = {
          fbNode = {
            who = "fbNode";
            f = g: genGraph.fbNode g;
          };
          fbWork = {
            who = "fbWork";
            f = g: genGraph.fbWork g;
          };
          lowlink = {
            who = "lowlink";
            f = g: genGraph.lowlink { } g;
          };
          fbNode-sccOf = {
            who = "fbNode";
            f = g: (genGraph.fbNode g).sccOf;
          };
          fbWork-sccOf = {
            who = "fbWork";
            f = g: (genGraph.fbWork g).sccOf;
          };
          lowlink-sccOf = {
            who = "lowlink";
            f = g: (genGraph.lowlink { } g).sccOf;
          };
          # the rooted step: its domain refusal is the record's, on every field, `order` included
          lowlink-rooted-order = {
            who = "lowlink";
            f = g: (genGraph.lowlink { root = null; } g).order;
          };
          lowlink-rooted-cyclic = {
            who = "lowlink";
            f = g: (genGraph.lowlink { root = builtins.head g.nodes; } g).cyclic;
          };
          # the door names the arm it is bound to, so these cells are the binding's discriminator
          condensation = {
            who = "condensation";
            prim = "lowlink";
            f = g: genGraph.condensation g;
          };
          condensationClosure = {
            who = "condensationClosure";
            prim = "condensationOf";
            f = g: genGraph.condensationClosure { } g;
          };
          cycles = {
            who = "cycles";
            prim = "lowlink";
            f = g: genGraph.cycles g;
          };
          cyclePaths = {
            who = "cyclePaths";
            prim = "lowlink";
            f = g: genGraph.cyclePaths g;
          };
          cyclicEdgesWhere = {
            who = "cyclicEdgesWhere";
            prim = "lowlink";
            f = g: genGraph.cyclicEdgesWhere (_: true) (lab g);
          };
        };
        inPrim = sv: if sv ? prim then " \\(in ${sv.prim}\\)" else "";
        outside =
          sv: from: "^gen-graph\\.${sv.who}: edges \"${from}\" names a target outside `nodes`${inPrim sv}$";
        notString =
          sv: "^gen-graph\\.${sv.who}: got int, expected a node identifier \\(a string\\)${inPrim sv}$";
        cell = msg: expr: {
          expr = builtins.deepSeq expr expr;
          expectedError = {
            type = "ThrownError";
            inherit msg;
          };
        };
        refused = v: !(builtins.tryEval (builtins.deepSeq v true)).success;
        open = {
          inherit
            offNode
            offUnrelated
            offSink
            offLoop
            ;
        };
        # one entry per (surface, open fixture)
        grid =
          f:
          builtins.listToAttrs (
            builtins.concatMap (
              s: map (fx: f s surfaces.${s} fx fixtures.${fx}) (builtins.attrNames fixtures)
            ) (builtins.attrNames surfaces)
          );
      in
      grid (
        s: sv: fx: from: {
          name = "test-${s}-${fx}";
          value = cell (outside sv from) (sv.f open.${fx});
        }
      )
      // builtins.listToAttrs (
        map (s: {
          name = "test-${s}-non-string-node-with-an-edge";
          value = cell (notString surfaces.${s}) (surfaces.${s}.f intNode);
        }) (builtins.attrNames surfaces)
      )
      // {
        test-refusals-are-catchable = {
          expr = grid (
            s: sv: fx: _: {
              name = "${s}-${fx}";
              value = refused (sv.f open.${fx});
            }
          );
          expected = grid (
            s: _: fx: _: {
              name = "${s}-${fx}";
              value = true;
            }
          );
        };
      };

    # A plain accessor's `edges` result is refused by name where it is read. The
    # surfaces pinned here are the ones whose text names themselves under any reading of which name
    # a shared primitive's refusal carries; `ci/tests/edges-results.nix` asserts the
    # rest refuse catchably.
    flake.testsError.edges-results =
      let
        good =
          id:
          if id == "a" then
            [ "b" ]
          else if id == "b" then
            [ "c" ]
          else
            [ ];
        bad = id: if id == "b" then 1 else good id;
        nodes = [
          "a"
          "b"
          "c"
        ];
        acc = e: {
          edges = e;
          inherit nodes;
        };
        acyclic = e: if builtins.isFunction e then (id: if id == "a" then [ ] else e id) else e;
        res = who: "^gen-graph\\.${who}: edges \"b\" returned a int, not a list of node ids$";
        nf =
          who:
          "^gen-graph\\.${who}: the accessor's edges is a int, not a function from a node id to a list of node ids$";
        cell = msg: expr: {
          inherit expr;
          expectedError = {
            type = "ThrownError";
            inherit msg;
          };
        };
        # the walk surfaces are started at "b", so the refusal is read at the first application
        surfaces = e: {
          reachableFrom = genGraph.reachableFrom (acc e) "b";
          canReach = genGraph.canReach (acc e) "b" "c";
          selfReachable = genGraph.selfReachable (acc e) "b";
          pathsBetween = genGraph.pathsBetween { } (acc e) "a" "c";
          dependentsOf = genGraph.dependentsOf (acc e) "c";
          dependentsFrontier = genGraph.dependentsFrontier (acc e) "c" (_: true);
          directDependents = genGraph.directDependents (acc e);
          roots = genGraph.roots (acc e);
          leaves = genGraph.leaves (acc e);
          lowlink = (genGraph.lowlink { } (acc e)).sccOf;
          condensationOf = genGraph.condensationOf (acc e) {
            a = "a";
            b = "b";
            c = "c";
          };
          topoOrder = genGraph.topoOrder { } (acc (acyclic e));
          coneRank = genGraph.coneRank (acc (acyclic e)) nodes;
          expandPreorder = genGraph.expandPreorder { } {
            roots = [ "b" ];
            key = f: f;
            edges = e;
          };
        };
        cells = pin: e: builtins.mapAttrs (who: v: cell (pin who) (builtins.deepSeq v v)) (surfaces e);
      in
      builtins.listToAttrs (
        map (n: {
          name = "test-${n}-result";
          value = (cells res bad).${n};
        }) (builtins.attrNames (surfaces bad))
        ++ map (n: {
          name = "test-${n}-non-function";
          value = (cells nf 1).${n};
        }) (builtins.attrNames (surfaces 1))
      )
      // {
        test-fromRegistry-non-function =
          cell
            "^gen-graph\\.fromRegistry: edges is a int, not a function from a node id and its registry entry to a list of node ids$"
            (
              genGraph.reachableFrom (genGraph.fromRegistry { } 1 {
                a = { };
              }) "a"
            );
        # A missing `edges` is the accessor record's own door (P2 rule 3: refused by name,
        # catchably, where it was once the arity class); a pattern-formal `edges` is still a
        # FALSIFIER, the caller's own destructuring.
        test-a-missing-edges-is-refused-by-the-door = {
          expr = genGraph.reachableFrom { inherit nodes; } "a";
          expectedError = {
            type = "ThrownError";
            msg = exactly (refusals.missingField "gen-graph.reachableFrom" [ "edges" ] "edges");
          };
        };
        test-a-pattern-formal-edges-aborts-in-the-callers-destructuring = {
          expr = genGraph.reachableFrom (acc ({ x }: [ ])) "a";
          expectedError = {
            type = "TypeError";
            msg = "expected a set but found a string";
          };
        };
        # A functor whose `__functor` returns a non-function is not applicable (gen-prelude
        # `isApplicable`): refused at the door, by name, where it aborted on application
        test-a-functor-returning-a-non-function-edges-is-refused-by-name = {
          expr = genGraph.reachableFrom (acc { __functor = _self: 1; }) "a";
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.reachableFrom: the accessor's edges is a set, not a function from a node id to a list of node ids$";
          };
        };
      };

    # Every other caller function's result, its callability, and a binary function's
    # first application are refused by name where the library applies them. Catchability is
    # `ci/tests/caller-functions.nix`, over the same constructions; these pin WHICH refusal, anchored.
    # Not pinned, because the text depends on which name a shared core's refusal carries:
    # foldReach's `target` (reads `key`), `nodeRefFindings`' result (`mkNodeRef`),
    # `mkProjectionFindings`' isNode result (`mkEndpointProjection`), `topoOrderKahn` (`topoOrder`),
    # and fromRegistry's `parent` result (read and refused downstream, by `ancestorsOf`).
    flake.testsError.caller-functions =
      let
        F = import ./tests/_fixtures/caller-functions.nix { inherit genGraph; };
        G = genGraph;
        esc =
          builtins.replaceStrings
            [
              "\\"
              "."
              "("
              ")"
              "["
              "]"
              "{"
              "}"
              "?"
              "*"
              "+"
              "|"
              "^"
              "$"
            ]
            [
              "\\\\"
              "\\."
              "\\("
              "\\)"
              "\\["
              "\\]"
              "\\{"
              "\\}"
              "\\?"
              "\\*"
              "\\+"
              "\\|"
              "\\^"
              "\\$"
            ];
        cell = surface: tail: expr: {
          expr = builtins.deepSeq expr expr;
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.${surface}: ${esc tail}$";
          };
        };
        res = k: F.surfaces.${k} F.malformed.${k};
        nf = k: F.surfaces.${k} 1;
      in
      {
        test-binary-expandPreorder-emit =
          cell "expandPreorder" "emit on a frame returned a int, not a function from a payload to a witness"
            (F.binary.expandPreorder-emit);
        test-binary-foldPreorder-expand =
          cell "foldPreorder"
            "expand on the accumulator returned a set, not a function from a frame to { acc; children ? [ ]; }"
            (F.binary.foldPreorder-expand);
        test-binary-fromRegistry-edges =
          cell "fromRegistry"
            "edges \"a\" returned a list, not a function from a registry entry to a list of node ids"
            (F.binary.fromRegistry-edges);
        test-binary-fromRegistry-parent =
          cell "fromRegistry"
            "parent \"b\" returned a null, not a function from a registry entry to a node id or null"
            (F.binary.fromRegistry-parent);
        test-binary-seededFixpoint =
          cell "seededFixpoint"
            "step at iteration 0 returned a set, not a function from the accumulator to an edge map"
            (F.binary.seededFixpoint);
        test-binary-seededFixpoint-support =
          cell "seededFixpoint"
            "step on the converged accumulator returned a set, not a function from the accumulator to an edge map"
            (F.binary.seededFixpoint-support);
        test-binary-selectEdges =
          cell "selectEdges"
            "pred on the source \"a\" returned a bool, not a function from a target to a bool"
            (F.binary.selectEdges);
        test-binary-topoOrder-lessThan =
          cell "topoOrder" "lessThan on the key \"b\" returned a bool, not a function from a key to a bool"
            (F.binary.topoOrder-lessThan);
        test-nf-ancestorsOf =
          cell "ancestorsOf" "parent is a int, not a function returning a node id (a string) or null"
            (nf "ancestorsOf");
        # ONE SOURCE: `callableAt` throws exactly the published `notA` text;
        # the literal cell above pins its wording.
        test-nf-ancestorsOf-throws-the-published-refusal = {
          expr = builtins.deepSeq (nf "ancestorsOf") null;
          expectedError = {
            type = "ThrownError";
            msg =
              "^"
              + esc (
                (G.key "gen-graph").notA "ancestorsOf" "parent" "a function returning a node id (a string) or null"
                  1
              )
              + "$";
          };
        };
        test-nf-dependentsFrontier =
          cell "dependentsFrontier" "prune is a int, not a function returning a bool"
            (nf "dependentsFrontier");
        test-nf-expandPreorder-key =
          cell "expandPreorder" "key is a int, not a function returning a node id (a string) or null"
            (nf "expandPreorder-key");
        test-nf-fixpoint-refusal = cell "fixpoint" "refusal is a int, not a function returning a string" (
          nf "fixpoint-refusal"
        );
        test-nf-fixpoint-step = cell "fixpoint" "step is a int, not a function returning an edge map" (
          nf "fixpoint-step"
        );
        test-nf-foldPreorder-expand =
          cell "foldPreorder" "expand is a int, not a function returning { acc; children ? [ ]; }"
            (nf "foldPreorder-expand");
        test-nf-foldPreorder-key =
          cell "foldPreorder" "key is a int, not a function returning a node id (a string) or null"
            (nf "foldPreorder-key");
        test-nf-foldReach-itemKey =
          cell "foldReach" "itemKey is a int, not a function returning a string or null"
            (nf "foldReach-itemKey");
        test-nf-foldReach-project =
          cell "foldReach" "project is a int, not a function returning a list of items"
            (nf "foldReach-project");
        test-nf-fromRegistry-parent =
          cell "fromRegistry" "parent is a int, not a function returning a node id or null"
            (nf "fromRegistry-parent");
        test-nf-fromScan-project =
          cell "fromScan" "project is a int, not a function returning a node id (a string)"
            (nf "fromScan-project");
        test-nf-fromScan-scan =
          cell "fromScan" "scan is a int, not a function returning a list of references"
            (nf "fromScan-scan");
        test-nf-materializeParents =
          cell "materializeParents" "parent is a int, not a function returning a node id or null"
            (nf "materializeParents");
        test-nf-mkEndpointProjection-childBearing =
          cell "mkEndpointProjection" "childBearing is a int, not a function returning a bool"
            (nf "mkEndpointProjection-childBearing");
        test-nf-mkEndpointProjection-isNode =
          cell "mkEndpointProjection" "isNode is a int, not a function returning a bool"
            (nf "mkEndpointProjection-isNode");
        test-nf-mkEndpointProjection-structuralAttributesOf =
          cell "mkEndpointProjection"
            "structuralAttributesOf is a int, not a function returning a set of structural attributes"
            (nf "mkEndpointProjection-structuralAttributesOf");
        test-nf-mkNodeRef = cell "mkNodeRef" "isRegistered is a int, not a function returning a bool" (
          nf "mkNodeRef"
        );
        test-nf-mkProjectionFindings-childBearing =
          cell "mkProjectionFindings" "childBearing is a int, not a function returning a bool"
            (nf "mkProjectionFindings-childBearing");
        test-nf-mkProjectionFindings-isNode =
          cell "mkProjectionFindings" "isNode is a int, not a function returning a bool"
            (nf "mkProjectionFindings-isNode");
        test-nf-mkProjectionFindings-structuralAttributesOf =
          cell "mkProjectionFindings"
            "structuralAttributesOf is a int, not a function returning a set of structural attributes"
            (nf "mkProjectionFindings-structuralAttributesOf");
        test-nf-nodeRefFindings =
          cell "nodeRefFindings" "isRegistered is a int, not a function returning a bool"
            (nf "nodeRefFindings");
        test-nf-reachableVia =
          cell "reachableVia" "succ is a int, not a function returning a list of { key = <node id>; }"
            (nf "reachableVia");
        test-nf-reachableWhere = cell "reachableWhere" "pred is a int, not a function returning a bool" (
          nf "reachableWhere"
        );
        test-nf-seededFixpoint =
          cell "seededFixpoint" "step is a int, not a function returning an edge map"
            (nf "seededFixpoint");
        test-nf-select = cell "select" "pred is a int, not a function returning a bool" (nf "select");
        test-nf-selectEdges = cell "selectEdges" "pred is a int, not a function returning a bool" (
          nf "selectEdges"
        );
        test-nf-selfReachableVia =
          cell "selfReachableVia" "succ is a int, not a function returning a list of { key = <node id>; }"
            (nf "selfReachableVia");
        test-nf-topoOrder-lessThan = cell "topoOrder" "lessThan is a int, not a function returning a bool" (
          nf "topoOrder-lessThan"
        );
        test-pass-expandPreorder-emit =
          cell "expandPreorder"
            "emit is a int, not a function returning a function from a payload to a witness"
            (F.passThrough.expandPreorder-emit 1);
        test-pass-expandPreorder-resolve =
          cell "expandPreorder" "resolve is a int, not a function returning a payload"
            (F.passThrough.expandPreorder-resolve 1);
        test-pass-select-nodeData =
          cell "select" "nodeData is a int, not a function returning a node's data"
            (F.passThrough.select-nodeData 1);
        test-res-ancestorsOf =
          cell "ancestorsOf" "parent \"c\" returned a set, not a node id (a string) or null"
            (res "ancestorsOf");
        test-res-dependentsFrontier = cell "dependentsFrontier" "prune \"c\" returned a int, not a bool" (
          res "dependentsFrontier"
        );
        test-res-expandPreorder-key =
          cell "expandPreorder" "key on a frame returned a set, not a node id (a string) or null"
            (res "expandPreorder-key");
        test-res-fixpoint-refusal = cell "fixpoint" "refusal on the cap 0 returned a int, not a string" (
          res "fixpoint-refusal"
        );
        test-res-fixpoint-step =
          cell "fixpoint" "step at iteration 0 returned a int, not an edge map { from = [ to … ]; }"
            (res "fixpoint-step");
        test-res-foldPreorder-expand =
          cell "foldPreorder" "expand on a frame returned a int, not { acc; children ? [ ]; }"
            (res "foldPreorder-expand");
        test-res-foldPreorder-key =
          cell "foldPreorder" "key on a frame returned a set, not a node id (a string) or null"
            (res "foldPreorder-key");
        test-res-foldReach-itemKey =
          cell "foldReach" "itemKey on an item returned a set, not a string or null"
            (res "foldReach-itemKey");
        test-res-foldReach-project =
          cell "foldReach" "project on an edge returned a int, not a list of items"
            (res "foldReach-project");
        test-res-fromScan-project =
          cell "fromScan" "project on a reference of the item \"a\" returned a set, not a node id (a string)"
            (res "fromScan-project");
        test-res-fromScan-scan =
          cell "fromScan" "scan on the item \"a\" returned a int, not a list of references"
            (res "fromScan-scan");
        test-res-materializeParents =
          cell "materializeParents" "parent \"a\" returned a set, not a node id or null"
            (res "materializeParents");
        test-res-mkEndpointProjection-childBearing =
          cell "mkEndpointProjection" "childBearing \"deps\" returned a int, not a bool"
            (res "mkEndpointProjection-childBearing");
        test-res-mkEndpointProjection-isNode =
          cell "mkEndpointProjection" "isNode \"b\" returned a int, not a bool"
            (res "mkEndpointProjection-isNode");
        test-res-mkEndpointProjection-structuralAttributesOf =
          cell "mkEndpointProjection"
            "structuralAttributesOf \"a\" returned a int, not a set of structural attributes"
            (res "mkEndpointProjection-structuralAttributesOf");
        test-res-mkNodeRef = cell "mkNodeRef" "isRegistered \"a\" returned a int, not a bool" (
          res "mkNodeRef"
        );
        test-res-mkProjectionFindings-childBearing =
          cell "mkProjectionFindings" "childBearing \"deps\" returned a int, not a bool"
            (res "mkProjectionFindings-childBearing");
        test-res-mkProjectionFindings-structuralAttributesOf =
          cell "mkProjectionFindings"
            "structuralAttributesOf \"a\" returned a int, not a set of structural attributes"
            (res "mkProjectionFindings-structuralAttributesOf");
        test-res-reachableVia =
          cell "reachableVia" "succ \"a\" returned a int, not a list of { key = <node id>; }"
            (res "reachableVia");
        test-res-reachableWhere = cell "reachableWhere" "pred \"b\" returned a int, not a bool" (
          res "reachableWhere"
        );
        test-res-seededFixpoint =
          cell "seededFixpoint" "step at iteration 0 returned a int, not an edge map { from = [ to … ]; }"
            (res "seededFixpoint");
        test-res-select = cell "select" "pred on the node \"a\" returned a int, not a bool" (res "select");
        test-res-selectEdges =
          cell "selectEdges" "pred on the edge \"a\" -> \"b\" returned a int, not a bool"
            (res "selectEdges");
        test-res-selfReachableVia =
          cell "selfReachableVia" "succ \"a\" returned a int, not a list of { key = <node id>; }"
            (res "selfReachableVia");
        test-res-topoOrder-lessThan =
          cell "topoOrder" "lessThan on the keys \"b\" and \"a\" returned a int, not a bool"
            (res "topoOrder-lessThan");
        test-shape-ancestorsOf-scalar =
          cell "ancestorsOf" "parent \"c\" returned a int, not a node id (a string) or null"
            (F.shapes.ancestorsOf-scalar);
        test-shape-dependentsFrontier-operator =
          cell "dependentsFrontier" "prune \"b\" returned a int, not a bool"
            (F.shapes.dependentsFrontier-operator);
        test-shape-fixpoint-step-empty-seed =
          cell "fixpoint" "step at iteration 0 returned a int, not an edge map { from = [ to … ]; }"
            (F.shapes.fixpoint-step-empty-seed);
        test-shape-fixpoint-step-entry =
          cell "fixpoint"
            "step at iteration 0 returned an edge map whose entry \"a\" is a int, not a list of node ids"
            (F.shapes.fixpoint-step-entry);
        test-shape-foldPreorder-expand-children =
          cell "foldPreorder" "expand on a frame returned a int, not children as a list"
            (F.shapes.foldPreorder-expand-children);
        test-shape-foldPreorder-expand-no-acc =
          cell "foldPreorder" "expand on a frame returned a set, not { acc; children ? [ ]; }"
            (F.shapes.foldPreorder-expand-no-acc);
        test-shape-foldPreorder-key-scalar =
          cell "foldPreorder" "key on a frame returned a int, not a node id (a string) or null"
            (F.shapes.foldPreorder-key-scalar);
        test-shape-mkEndpointProjection-child-value =
          cell "mkEndpointProjection"
            "structuralAttributesOf \"a\", at its child-bearing attribute \"kids\", returned a int, not a set of children"
            (F.shapes.mkEndpointProjection-child-value);
        test-shape-reachableVia-element-int =
          cell "reachableVia" "succ \"a\" returned a list holding an element that is not { key = <node id>; }"
            (F.shapes.reachableVia-element-int);
        test-shape-reachableVia-element-no-key =
          cell "reachableVia" "succ \"a\" returned a list holding an element that is not { key = <node id>; }"
            (F.shapes.reachableVia-element-no-key);
        test-shape-reachableVia-operator =
          cell "reachableVia" "succ \"b\" returned a int, not a list of { key = <node id>; }"
            (F.shapes.reachableVia-operator);
        test-shape-reachableVia-operator-element =
          cell "reachableVia" "succ \"b\" returned a list holding an element that is not { key = <node id>; }"
            (F.shapes.reachableVia-operator-element);
        test-shape-seededFixpoint-entry =
          cell "seededFixpoint"
            "step at iteration 0 returned an edge map whose entry \"a\" is a int, not a list of node ids"
            (F.shapes.seededFixpoint-entry);
        test-shape-seededFixpoint-support =
          cell "seededFixpoint"
            "step on the converged accumulator returned a int, not an edge map { from = [ to … ]; }"
            (F.shapes.seededFixpoint-support);
        # FALSIFIERS, not doors. UNANCHORED, because the text is Nix's: the day a door covers one of
        # these inputs, its cell reds and says so.
        # A pattern formal is a function, and what it does with its argument is not decidable
        # before applying it.
        test-a-pattern-formal-pred-aborts-in-the-callers-destructuring = {
          expr = G.select F.g ({ x }: true);
          expectedError = {
            type = "TypeError";
            msg = "called without required argument 'x'";
          };
        };
        # A functor whose `__functor` returns a non-function is refused at the door.
        test-a-functor-returning-a-non-function-is-refused-by-name = {
          expr = G.select F.g { __functor = _self: 1; };
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.select: pred is a set, not a function returning a bool$";
          };
        };
        # The same at a BINARY caller-function's PARTIAL-RESULT position: the
        # first application returns a functor that reaches no function, so its head is null and it is
        # refused by name before the second application.
        test-a-functor-partial-returning-a-non-function-is-refused-by-name = {
          expr = G.selectEdges (_: { __functor = _s: 1; }) F.E;
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.selectEdges: pred on the source \"a\" returned a set, not a function from a target to a bool$";
          };
        };
        # `succ`'s element is checked for `{ key; }`, and a key that is never a node id is refused
        # by the door's name before the closure compares it.
        test-a-non-scalar-succ-key-is-refused-by-name = {
          expr = G.reachableVia (_: [ { key = { }; } ]) "a";
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.reachableVia: got set, expected a node identifier \\(a string\\)$";
          };
        };
      };

    # ── THE ORDERING DOORS NAME THEMSELVES ──
    # `topoOrder` and `topoOrderKahn` are one binding, and a refusal from it names the door the
    # caller invoked (R6). The same refusal through the two doors is the pair:
    # each cell is the other's control that the name is read off the door, not written in.
    flake.testsError.topo-order-doors =
      let
        cell = msg: expr: {
          inherit expr;
          expectedError = {
            type = "ThrownError";
            inherit msg;
          };
        };
        nonStringKey = {
          nodes = [ 1 ];
          edges = _: [ ];
        };
        keyMsg =
          door:
          "^gen-graph\\.${door}: keyOf returned a non-string key \\(type int\\) for the node at index 0; ordering keys must be strings$";
        # The graph record is a door (P2): a non-attrset is refused by `checkRequired`, naming the door.
        notAGraph =
          door:
          exactly (
            refusals.recordNotASet "gen-graph.${door}"
              [
                "nodes"
                "edges"
              ]
              [ ]
          );
      in
      {
        test-kahn-refusal-names-topoOrderKahn = cell (keyMsg "topoOrderKahn") (
          genGraph.topoOrderKahn { } nonStringKey
        );
        test-door-refusal-names-topoOrder = cell (keyMsg "topoOrder") (genGraph.topoOrder { } nonStringKey);
        # A graph argument that is not an attrset used to abort on the formals, uncatchably; it is
        # refused at the graph record's own door now (P2).
        test-a-graph-that-is-not-a-record-refuses-by-name = cell (notAGraph "topoOrder") (
          genGraph.topoOrder { } [ ]
        );
        test-kahn-a-graph-that-is-not-a-record-refuses-by-name = cell (notAGraph "topoOrderKahn") (
          genGraph.topoOrderKahn { } [ ]
        );
      };

    # ── A CLOSURE TARGET THAT IS NEVER A NODE ID IS REFUSED BY NAME ──
    # The genericClosure doors send a non-string target through `identifier` before the closure
    # compares it. A door reached through another keeps the inner door's name: `reachableWhere` and
    # `fromRegistryDown` walk with `reachableFrom`, `coScc` with `canReach`. `ci/tests/closure-targets.nix`
    # asserts the list, function, null and scalar-other-than-string targets refuse catchably too.
    #
    # ★ THE SCALAR RESIDUE IS CLOSED. A ruling (2026-09-26) settled that a node id
    # is a string: an int, bool or float target is refused by name, the same as a set/list/function/
    # null target, and no longer reaches the closure at all. What were the `…-pending-OQ13` cells
    # (asserting the old `EvalError "cannot compare … with a string"` abort) are renamed below to
    # assert the refusal instead.
    flake.testsError.closure-targets =
      let
        good =
          id:
          if id == "a" then
            [ "b" ]
          else if id == "b" then
            [
              "a"
              "c"
            ]
          else
            [ ];
        acc = e: {
          edges = e;
          nodes = [
            "a"
            "b"
            "c"
          ];
        };
        at = v: id: if id == "b" then [ v ] else good id;
        surfaces = e: {
          reachableFrom = genGraph.reachableFrom (acc e) "a";
          reachableWhere = genGraph.reachableWhere (acc e) "a" (_: true);
          canReach = genGraph.canReach (acc e) "a" "c";
          selfReachable = genGraph.selfReachable (acc e) "a";
          reachableVia = genGraph.reachableVia (genGraph.hoistEdges (acc e)) "a";
          selfReachableVia = genGraph.selfReachableVia (genGraph.hoistEdges (acc e)) "a";
          coScc = genGraph.coScc (acc e) "a" "c";
          fromRegistryDown = genGraph.reachableFrom (genGraph.fromRegistry { } (id: _entry: e id) {
            a = { };
            b = { };
            c = { };
          }) "a";
        };
        # the name the refusal carries where it is not the surface's own; `prim` is the primitive a
        # door reaches (R6: `gen-graph.<door>: … (in <prim>)`)
        door = {
          fromRegistryDown = "reachableFrom";
        };
        prim = {
          reachableWhere = "reachableFrom";
          coScc = "canReach";
        };
        named = s: v: {
          expr = builtins.deepSeq (surfaces (at v)).${s} true;
          expectedError = {
            type = "ThrownError";
            msg = "^gen-graph\\.${door.${s} or s}: got ${builtins.typeOf v}, expected a node identifier \\(a string\\)${
              if prim ? ${s} then " \\(in ${prim.${s}}\\)" else ""
            }$";
          };
        };
        # The scalar residue OQ13 closed: int, bool and float are refused the same way as the
        # set-target cells above, by the same `named` helper — there is no separate expected shape
        # left to state.
        scalars = {
          int = 1;
          bool = true;
          float = 1.5;
        };
        names = builtins.attrNames (surfaces good);
      in
      builtins.listToAttrs (
        map (s: {
          name = "test-${s}-set-target-is-refused-by-name";
          value = named s { };
        }) names
        ++ builtins.concatMap (
          s:
          map (k: {
            name = "test-${s}-${k}-target-is-refused-by-name";
            value = named s scalars.${k};
          }) (builtins.attrNames scalars)
        ) names
      );

    # ── THE DOORS (`prelude.door`) ──
    # Every published step taking a record is a door: a RECORD step (open past its required set, R5)
    # or an OPTIONS step (closed). Each refusal names the door, the field and the accepted set; a
    # record step guarded by its options step (`optionsStep`, G10) names the option and that door.
    # The shared cases are `tests/_fixtures/doors.nix`; `ci/tests/doors.nix` asserts the same
    # refusals catchable.
    flake.testsError.door-refusals =
      let
        F = import ./tests/_fixtures/doors.nix { inherit genGraph; };
        # the door, field and accepted set are this library's literals, the frame is gen-prelude's
        # published text: an anchored match, so a grown or reordered accepted set turns the cell red
        cell = step: r: m: {
          expr = builtins.seq (step r) true;
          expectedError = {
            type = "ThrownError";
            msg = exactly m;
          };
        };
        nameOf = n: d: "gen-graph.${d.name or n}";
        missing =
          n: d:
          cell d.step (builtins.removeAttrs d.good [ d.drop ]) (
            refusals.missingField (nameOf n d) d.required d.drop
          );
        unknown =
          n: d:
          cell d.door {
            ${F.unknown} = 1;
          } (refusals.unknownOption (nameOf n d) d.optional F.unknown);
        misplaced =
          n: d:
          cell d.step (d.good // { ${d.misplaced} = 1; }) (
            refusals.guardedField (nameOf n d) (nameOf n d) d.misplaced
          );
        family =
          suffix: f: doors:
          builtins.listToAttrs (
            map (n: {
              name = "test-${n}-${suffix}";
              value = f n doors.${n};
            }) (builtins.attrNames doors)
          );
      in
      family "missing-field-is-refused-by-name" missing F.records
      // family "unknown-option-is-refused-by-name" unknown F.options
      // family "misplaced-option-is-refused-by-name" misplaced (
        builtins.removeAttrs F.records (
          builtins.filter (n: !(F.records.${n} ? misplaced)) (builtins.attrNames F.records)
        )
      );

    # ── R6: A PRIMITIVE REACHED THROUGH A DOOR REFUSES UNDER THE DOOR'S NAME ──
    # `gen-graph.<door>: … (in <primitive>)` (spec R6 construction; cell 5 is `cycles`). Each door is
    # driven on an accessor whose `edges` returns an int, or (`-on-a-target`) an int target, so the
    # primitive's own check refuses.
    flake.testsError.door-naming =
      let
        F = import ./tests/_fixtures/doors.nix { inherit genGraph; };
        esc = builtins.replaceStrings [ "." "(" ")" ] [ "\\." "\\(" "\\)" ];
        cells =
          table: input: says:
          map (
            n:
            let
              r = table.${n};
            in
            {
              name = "test-${n}-names-itself-in-${r.prim}";
              value = {
                expr = builtins.deepSeq (r.run input) true;
                expectedError = {
                  type = "ThrownError";
                  msg = "^" + esc "gen-graph.${n}: ${says} (in ${r.prim})" + "$";
                };
              };
            }
          ) (builtins.attrNames table);
      in
      builtins.listToAttrs (
        cells F.reached F.bad F.says
        ++ map (c: c // { name = c.name + "-on-a-target"; }) (
          cells F.reachedByTarget F.badTarget F.saysTarget
        )
      );

    # AN ANSWER A MISSING NAME LEAVES OPEN: the refusal names the door the caller applied, a listed
    # node that leads to the missing name, and that name. The pattern holds those three and leaves
    # the sentence free. Which answers are refused is `tests/settled-answers.nix`.
    flake.testsError.settled-answers =
      let
        G = genGraph;
        nodes = [
          "a"
          "b"
          "c"
        ];
        graph = m: {
          inherit nodes;
          edges = id: m.${id} or [ ];
          labeledEdges =
            id:
            map (target: {
              label = "r";
              inherit target;
            }) (m.${id} or [ ]);
        };
        # the node that leads out is neither the first listed nor the one asked about
        open = graph {
          a = [ "b" ];
          c = [ "x" ];
        };
        fork = graph {
          a = [ "b" ];
          c = [
            "a"
            "x"
          ];
        };
        names = who: expr: {
          expr = builtins.deepSeq expr true;
          expectedError = {
            type = "ThrownError";
            msg = "gen-graph\\.${who}: .*\"c\".*\"x\"";
          };
        };
      in
      {
        test-dependentsOf-names-the-gap = names "dependentsOf" (G.dependentsOf open "b");
        test-impactOf-names-the-gap = names "impactOf" (G.impactOf open "b");
        test-dependents-names-the-gap = names "dependents" (G.dependents { } open "b");
        test-dependentsFrontier-names-the-gap = names "dependentsFrontier" (
          G.dependentsFrontier open "b" (_: true)
        );
        test-roots-names-the-gap = names "roots" (G.roots open);
        test-transpose-names-the-gap = names "transpose" ((G.transpose open).edges "b");
        test-labeledTranspose-names-the-gap = names "labeledTranspose" (
          (G.labeledTranspose open).labeledEdges "b"
        );
        test-transitiveReduction-names-the-gap = names "transitiveReduction" (
          (G.transitiveReduction { } fork).c
        );
        test-transitiveReduction-names-the-gap-in-its-own-row = names "transitiveReduction" (
          (G.transitiveReduction { } open).x or [ ]
        );
      }
      // builtins.listToAttrs (
        builtins.concatMap (s: [
          {
            name = "test-closureOf-${s}-names-the-gap";
            value = names s (G.closureOf s { } open).c;
          }
          {
            name = "test-closureOf-${s}-names-the-gap-in-its-own-row";
            value = names s ((G.closureOf s { } open).x or [ ]);
          }
        ]) G.closureClass
      );

    # `compose`'S FIRST STEP refuses before anything is composed: the two maps without `nodes`, all three
    # in one record, an empty record, and `nodes` that is no list.
    flake.testsError.settled-compose.test-compose-refuses-the-two-maps-without-nodes = {
      expr = genGraph.compose {
        first = { };
        second = { };
      };
      expectedError = {
        type = "ThrownError";
        msg = "^gen-graph\\.compose: takes `\\{ nodes; \\}` first and then `\\{ first; second; \\}`\\. .*";
      };
    };
    flake.testsError.settled-compose.test-compose-refuses-the-three-in-one-record = {
      expr = genGraph.compose {
        first = { };
        second = { };
        nodes = [ ];
      };
      expectedError = {
        type = "ThrownError";
        msg = "^gen-graph\\.compose: takes `\\{ nodes; \\}` first and then `\\{ first; second; \\}`\\. .*";
      };
    };
    flake.testsError.settled-compose.test-compose-refuses-an-unknown-field-beside-nodes = {
      expr = genGraph.compose {
        nodes = [ ];
        node = [ ];
      };
      expectedError = {
        type = "ThrownError";
        msg = "^gen-graph\\.compose: 'node' is not an option of this door; .*accepted: 'nodes'.*";
      };
    };
    flake.testsError.settled-compose.test-compose-refuses-nodes-beside-the-maps = {
      expr = genGraph.compose { nodes = [ ]; } {
        first = { };
        second = { };
        nodes = [ ];
      };
      expectedError = {
        type = "ThrownError";
        msg = "^gen-graph\\.compose: `nodes` is given in the first step, .*";
      };
    };
    flake.testsError.settled-compose.test-compose-without-nodes-says-what-they-are = {
      expr = genGraph.compose { };
      expectedError = {
        type = "ThrownError";
        msg = "^gen-graph\\.compose: .* `nodes` are the names whose edges `second` holds, listed whether or not they have any: .* For one graph composed with itself, pass that graph's `nodes`$";
      };
    };
    flake.testsError.settled-compose.test-compose-refuses-nodes-that-are-no-list = {
      expr = genGraph.compose { nodes = 1; };
      expectedError = {
        type = "ThrownError";
        msg = "^gen-graph\\.compose: `nodes` is a int, not a list of node ids$";
      };
    };
    # The refusal names the row and the middle name.
    flake.testsError.settled-compose.test-compose-names-the-row-and-the-gap = {
      expr = builtins.deepSeq (genGraph.compose
        {
          nodes = [
            "api"
            "db"
          ];
        }
        {
          first.web = [ "apii" ];
          second.api = [ "db" ];
        }
      ) true;
      expectedError = {
        type = "ThrownError";
        msg = "gen-graph\\.compose: \"web\" leads to \"apii\", which is not in `nodes`";
      };
    };

    # THE HOISTED WALKS: the same refusals, from the mark `hoistEdges` puts on an item.
    flake.testsError.settled-hoist =
      let
        G = genGraph;
        succ = G.hoistEdges {
          nodes = [
            "web"
            "api"
            "db"
          ];
          edges =
            id:
            if id == "apii" || id == "zz" then
              throw "an unlisted name's edges were read"
            else
              {
                web = [ "apii" ];
                api = [ "db" ];
              }
              .${id} or [ ];
        };
        refused = msg: expr: {
          expr = builtins.deepSeq expr true;
          expectedError = {
            type = "ThrownError";
            inherit msg;
          };
        };
      in
      {
        test-reachableVia-names-the-gap = refused "gen-graph\\.reachableVia: \"web\" leads to \"apii\", which is not in `nodes`" (
          G.reachableVia succ "web"
        );
        test-selfReachableVia-names-the-gap = refused "gen-graph\\.selfReachableVia: \"web\" leads to \"apii\", which is not in `nodes`" (
          G.selfReachableVia succ "web"
        );
        test-hoistEdges-names-an-unlisted-lookup = refused "gen-graph\\.hoistEdges: \"zz\" is not in `nodes`" (
          G.reachableVia succ "zz"
        );
      };

    # THE FORWARD WALKS, GIVEN `nodes`: the refusal names the door the caller applied, a listed node
    # that leads to the missing name, and that name; an unlisted start is named alone. Which answers
    # are refused is `tests/settled-walks.nix`.
    flake.testsError.settled-walks =
      let
        G = genGraph;
        # web → apii (a typo), api → db; an accessor that throws for a name nobody listed
        edges =
          id:
          if id == "zz" || id == "apii" then
            throw "an unlisted name's edges were read"
          else
            {
              web = [ "apii" ];
              api = [ "db" ];
            }
            .${id} or [ ];
        typo = {
          nodes = [
            "web"
            "api"
            "db"
          ];
          inherit edges;
        };
        # a → x (missing), b → a
        ab = {
          nodes = [
            "a"
            "b"
          ];
          edges =
            id:
            {
              a = [ "x" ];
              b = [ "a" ];
            }
            .${id} or [ ];
        };
        names = who: from: missing: expr: {
          expr = builtins.deepSeq expr true;
          expectedError = {
            type = "ThrownError";
            msg = "gen-graph\\.${who}: \"${from}\" leads to \"${missing}\", which is not in `nodes`";
          };
        };
        unlisted = who: expr: {
          expr = builtins.deepSeq expr true;
          expectedError = {
            type = "ThrownError";
            msg = "gen-graph\\.${who}: \"zz\" is not in `nodes`";
          };
        };
      in
      {
        test-canReach-names-the-gap = names "canReach" "web" "apii" (G.canReach typo "web" "db");
        test-selfReachable-names-the-gap = names "selfReachable" "web" "apii" (G.selfReachable typo "web");
        test-reachableFrom-names-the-gap = names "reachableFrom" "web" "apii" (G.reachableFrom typo "web");
        # `pred` is never called on the refusal path, so its own throw for the missing name is not seen
        test-reachableWhere-names-the-gap-before-pred = names "reachableWhere" "web" "apii" (
          G.reachableWhere typo "web" (id: if id == "apii" then throw "pred was called" else true)
        );
        test-pathsBetween-names-the-gap = names "pathsBetween" "web" "apii" (
          G.pathsBetween { } typo "web" "db"
        );
        test-coScc-names-the-gap = names "coScc" "a" "x" (G.coScc ab "a" "b");
        test-materialize-names-the-gap-in-its-own-row = names "materialize" "web" "apii" (
          (G.materialize typo).apii
        );
        test-compose-over-materialize-names-the-gap = names "compose" "web" "apii" (
          (G.compose { inherit (typo) nodes; } {
            first = G.materialize typo;
            second = G.materialize typo;
          }).web
        );
        # An unlisted start's edges are never asked: the refusal is the library's, not the accessor's.
        test-canReach-names-an-unlisted-start = unlisted "canReach" (G.canReach typo "zz" "db");
        test-selfReachable-names-an-unlisted-start = unlisted "selfReachable" (G.selfReachable typo "zz");
        test-reachableFrom-names-an-unlisted-start = unlisted "reachableFrom" (G.reachableFrom typo "zz");
        test-reachableWhere-names-an-unlisted-start = unlisted "reachableWhere" (
          G.reachableWhere typo "zz" (_: true)
        );
        test-pathsBetween-names-an-unlisted-start = unlisted "pathsBetween" (
          G.pathsBetween { } typo "zz" "db"
        );
        test-coScc-names-an-unlisted-start = unlisted "coScc" (G.coScc typo "zz" "web");
        # a `mkGraph` record lists its nodes, so an id it does not list is an unlisted start
        test-reachableFrom-names-an-unlisted-start-of-a-registry-graph = {
          expr = builtins.deepSeq (G.reachableFrom G.fixtures.chain "zzz") true;
          expectedError = {
            type = "ThrownError";
            msg = "gen-graph\\.reachableFrom: \"zzz\" is not in `nodes`, so what \"zzz\" reaches is not known";
          };
        };
      };

    # A caller function is admitted by what Nix can apply (gen-prelude
    # `isApplicable`, the fuelled `__functor` walk), at a `callableAt` door and at a per-application
    # partial result, whose reached head is what is applied. A functor Nix cannot apply is refused
    # by the door's name, catchably; one whose walk exhausts the bound is refused naming it; what Nix
    # applies is served as its lambda twin.
    flake.testsError.applicable-doors =
      let
        G = genGraph;
        chain = n: leaf: if n == 0 then leaf else { __functor = _: chain (n - 1) leaf; };
        self =
          let
            s = {
              __functor = self: self;
            };
          in
          s;
        five = {
          __functor = _: 5;
        };
        # what Nix applies as `leaf`: nested, a functor-valued `__functor`, 32 steps, stacked
        # `setFunctionArgs` (nixpkgs' encoding, written out)
        applicable = leaf: [
          { __functor = _: { __functor = _: leaf; }; }
          {
            __functor = {
              __functor = _: _: leaf;
            };
          }
          (chain 32 leaf)
          {
            __functor = _: {
              __functor = _: leaf;
              __functionArgs = { };
            };
            __functionArgs = { };
          }
        ];
        bound = "a functor that reaches no function within 32 `__functor` steps";
        refused = expr: msg: {
          expr = builtins.deepSeq expr true;
          expectedError = {
            type = "ThrownError";
            msg = exactly msg;
          };
        };
        caught = expr: {
          expr = (builtins.tryEval (builtins.deepSeq expr true)).success;
          expected = false;
        };
        pred = G.reachableWhere { edges = id: if id == "a" then [ "b" ] else [ ]; } "a";
        order =
          lt:
          G.topoOrder { lessThan = lt; } {
            nodes = [
              "a"
              "b"
              "c"
            ];
            edges = _: [ ];
          };
        registry =
          e:
          G.reachableFrom (G.fromRegistry { } e {
            a = { };
            b = { };
          }) "a";
      in
      {
        test-a-pred-functor-returning-a-non-function-is-refused-by-name = refused (pred five) "gen-graph.reachableWhere: pred is a set, not a function returning a bool";
        test-a-pred-functor-returning-a-non-function-is-catchable = caught (pred five);
        test-a-self-returning-pred-is-refused-naming-the-bound = refused (pred self) "gen-graph.reachableWhere: pred is ${bound}, not a function returning a bool";
        test-a-33-level-pred-is-refused-naming-the-bound = refused (pred (
          chain 33 (_: true)
        )) "gen-graph.reachableWhere: pred is ${bound}, not a function returning a bool";
        test-applicable-preds-are-served-as-their-lambda = {
          expr = map pred (applicable (_: true));
          expected = builtins.genList (_: pred (_: true)) 4;
        };

        test-a-comparator-partial-functor-returning-a-non-function-is-refused-by-name =
          refused (order (_: five))
            "gen-graph.topoOrder: lessThan on the key \"b\" returned a set, not a function from a key to a bool";
        test-a-comparator-partial-functor-returning-a-non-function-is-catchable = caught (order (_: five));
        test-a-self-returning-comparator-partial-is-refused-naming-the-bound =
          refused (order (_: self))
            "gen-graph.topoOrder: lessThan on the key \"b\" returned ${bound}, not a function from a key to a bool";
        test-a-33-level-comparator-partial-is-refused-naming-the-bound =
          refused (order (a: chain 33 (b: a < b)))
            "gen-graph.topoOrder: lessThan on the key \"b\" returned ${bound}, not a function from a key to a bool";
        test-applicable-comparator-partials-are-served-as-their-lambda = {
          expr = builtins.genList (i: order (a: builtins.elemAt (applicable (b: a < b)) i)) 4;
          expected = builtins.genList (_: order (a: b: a < b)) 4;
        };

        test-a-registry-edges-partial-functor-returning-a-non-function-is-refused-by-name =
          refused (registry (_: five))
            "gen-graph.fromRegistry: edges \"a\" returned a set, not a function from a registry entry to a list of node ids";
        test-a-registry-edges-partial-functor-returning-a-non-function-is-catchable = caught (
          registry (_: five)
        );
        test-a-self-returning-registry-edges-partial-is-refused-naming-the-bound =
          refused (registry (_: self))
            "gen-graph.fromRegistry: edges \"a\" returned ${bound}, not a function from a registry entry to a list of node ids";
        test-a-33-level-registry-edges-partial-is-refused-naming-the-bound =
          refused (registry (_: chain 33 (_: [ ])))
            "gen-graph.fromRegistry: edges \"a\" returned ${bound}, not a function from a registry entry to a list of node ids";
        test-applicable-registry-edges-partials-are-served-as-their-lambda = {
          expr = map (v: registry (_: v)) (applicable (_: [ "b" ]));
          expected = builtins.genList (_: registry (_: _: [ "b" ])) 4;
        };
      };

    # ── orderedContributions: THE DOMAIN REFUSALS, BY MESSAGE ──
    # Each read below is refused by name under the door, catchably (`ci/tests/ordered-contributions.nix`
    # asserts the catchability and each defect-free control). The type arm's text is `badResult`'s own
    # rendering of the value's kind (`a int`), read off the landed file. Anchored at both ends.
    flake.testsError.ordered-contributions-refusals =
      let
        F = import ./tests/_fixtures/ordered-contributions.nix { inherit genGraph; };
        refused = expr: m: {
          inherit expr;
          expectedError = {
            type = "ThrownError";
            msg = exactly "gen-graph.orderedContributions: ${m}";
          };
        };
      in
      {
        test-a-non-string-node-is-refused-by-name = refused (F.readOf F.nonString "a") "got int, expected a node identifier (a string)";
        test-a-duplicated-node-is-refused-by-name = refused (F.readOf F.duplicated "b") "node \"a\" appears twice in nodes";
        test-a-parent-of-the-wrong-type-is-refused-by-name = refused (F.readOf F.parentWrongType "a") "parent \"a\" returned a int, not a node id (a string) or null";
        test-a-parent-outside-nodes-is-refused-by-name = refused (F.readOf F.parentForeign "a") "parent \"a\" returned \"ghost\", which is not in nodes";
      };
  };
}
