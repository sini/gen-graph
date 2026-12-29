{ lib, genGraph, ... }:
let
  inherit (genGraph)
    fixpoint
    seededFixpoint
    compose
    closureClass
    closureOf
    transitiveClosure
    transitiveReduction
    materialize
    ;
  inherit (genGraph) fixtures mkGraph unionEdges;

  # ── THE SEEDED CLOSURE CELLS' SHARED PARTS ──
  # Edge maps as sets: `null` where the call refuses, targets sorted where it answers.
  seededAnswer =
    seed: frontier: step:
    let
      r = builtins.tryEval (
        let
          m = seededFixpoint { } { inherit seed frontier step; };
        in
        builtins.deepSeq m m
      );
    in
    if r.success then lib.mapAttrs (_: builtins.sort builtins.lessThan) r.value else null;
  joined =
    first: second:
    compose
      {
        nodes = [
          "a"
          "b"
          "c"
          "d"
        ];
      }
      {
        inherit first second;
      };
  bothSided = dF: acc: unionEdges (joined dF acc) (joined acc dF);
  oneSided =
    edges: dF: _acc:
    joined dF edges;
  # a rule that is not composition: the reverse of every accumulated edge
  reversed =
    _dF: acc:
    builtins.zipAttrsWith (_: builtins.concatLists) (
      builtins.concatMap (from: map (to: { ${to} = [ from ]; }) acc.${from}) (builtins.attrNames acc)
    );
  # a→b→c→d; the closure held before `c → d` arrived; the arrival; the closure after it
  path4 = {
    a = [ "b" ];
    b = [ "c" ];
    c = [ "d" ];
  };
  heldClosure = {
    a = [
      "b"
      "c"
    ];
    b = [ "c" ];
  };
  arrival = {
    c = [ "d" ];
  };
  path4Closure = {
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
in
{
  flake.tests.fixpoint-tests = {
    test-closure-chain = {
      expr =
        let
          closure = transitiveClosure { } fixtures.chain;
        in
        builtins.sort builtins.lessThan (closure."a" or [ ]);
      expected = [
        "b"
        "c"
        "d"
      ];
    };
    test-closure-diamond = {
      expr =
        let
          closure = transitiveClosure { } fixtures.diamond;
        in
        builtins.sort builtins.lessThan (closure."a" or [ ]);
      expected = [
        "b"
        "c"
        "d"
      ];
    };
    test-closure-leaf-empty = {
      expr =
        let
          closure = transitiveClosure { } fixtures.chain;
        in
        closure."d" or [ ];
      expected = [ ];
    };
    test-reduction-chain-unchanged = {
      expr =
        let
          red = transitiveReduction { } fixtures.chain;
        in
        builtins.sort builtins.lessThan (red."a" or [ ]);
      expected = [ "b" ];
    };
    test-reduction-removes-redundant = {
      expr =
        let
          g = mkGraph {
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
                from = "a";
                to = "c";
              }
            ];
          };
          red = transitiveReduction { } g;
        in
        builtins.sort builtins.lessThan (red."a" or [ ]);
      expected = [ "b" ];
    };
    test-compose-basic = {
      expr =
        let
          mat = materialize fixtures.chain;
          comp = compose { inherit (fixtures.chain) nodes; } {
            first = mat;
            second = mat;
          };
        in
        builtins.sort builtins.lessThan (comp."a" or [ ]);
      expected = [ "c" ];
    };
    test-compose-leaf = {
      expr =
        let
          mat = materialize fixtures.chain;
          comp = compose { inherit (fixtures.chain) nodes; } {
            first = mat;
            second = mat;
          };
        in
        comp."d" or [ ];
      expected = [ ];
    };
    test-fixpoint-converges = {
      expr =
        let
          result =
            fixpoint { }
              (
                current:
                if builtins.length (current.a or [ ]) < 3 then
                  current // { a = (current.a or [ ]) ++ [ "x" ]; }
                else
                  current
              )
              {
                a = [ ];
              };
        in
        builtins.length (result.a or [ ]);
      expected = 3;
    };
    # The closure class, pinned as a VALUE and not as a count. The four surfaces share one
    # ceiling and one refusal, and the refusal names the surface it was called through, so
    # the list is what a fifth closure caller has to join before it can refuse by name at
    # all. What each member's refusal SAYS is asserted on `./ci#testsError`, which is the
    # only runner that can read a message.
    test-closure-class-enumeration = {
      expr = closureClass;
      expected = [
        "transitiveClosure"
        "dependents"
        "condensationClosure"
        "transitiveReduction"
      ];
    };
    # A surface off the list cannot be constructed, so no refusal can name a surface the
    # library does not have. Positive control: a member constructs and answers.
    test-closureOf-refuses-a-non-member-surface = {
      expr = (builtins.tryEval (closureOf "notAClosureSurface" { } fixtures.chain)).success;
      expected = false;
    };
    test-closureOf-member-control = {
      expr = builtins.sort builtins.lessThan ((closureOf "dependents" { } fixtures.chain)."a" or [ ]);
      expected = [
        "b"
        "c"
        "d"
      ];
    };
    # "Monotonicity" is not this guard's vocabulary: what it observes is one NON-ASCENDING step,
    # and antitonicity is order-reversal, which a single withdrawal does not establish. `tryEval`
    # sees only THAT it refused; which refusal fired is asserted on the error plane
    # (`closure-refusal.test-generic-fixpoint-shrinking-step-is-refused-by-the-subset-guard`).
    test-fixpoint-withdrawing-step-is-refused = {
      expr =
        !(builtins.tryEval (
          fixpoint { } (_: { a = [ "x" ]; }) {
            a = [
              "x"
              "y"
            ];
          }
        )).success;
      expected = true;
    };
    # ★ THE ORDER THE GUARD TESTS IS EDGE CONTENT, AND THIS CELL IS WHY THE CLOSURE CELLS ARE
    # STILL GREEN. `materialize` seeds every SINK with an explicit `[ ]` row and `unionEdges`
    # drops rows that union to empty, so round 0 of every closure over a graph with a sink REMOVES
    # A KEY — `d`, here. Under the subset order on edge content that is not a withdrawal and the
    # guard is silent; under the literal edge map it is, and the guard fires on the library's own
    # happy path (measured on that arm: 17 radioactive across four suites, and 11 failing 5 radioactive on the error
    # plane). The cell names the sink so the rejected arm is not re-derived from scratch.
    test-fixpoint-guard-order-is-edge-content-not-the-literal-key-set = {
      expr = {
        seedHoldsTheSinkRow = (materialize fixtures.chain) ? d;
        closureDropsTheSinkRow = (transitiveClosure { } fixtures.chain) ? d;
        andStillReturns = builtins.sort builtins.lessThan (
          (transitiveClosure { } fixtures.chain)."a" or [ ]
        );
      };
      expected = {
        seedHoldsTheSinkRow = true;
        closureDropsTheSinkRow = false;
        andStillReturns = [
          "b"
          "c"
          "d"
        ];
      };
    };
    # LIVE CONTROL for the error plane's non-string-edge-target cell: the ceiling that cell
    # asserts is the ELEMENT TYPE and nothing wider. Same shape, string targets, straight through
    # `differenceEdges` — it returns.
    test-fixpoint-string-edge-target-control = {
      expr =
        fixpoint
          {
            maxIter = 5;
          }
          (cur: cur)
          {
            a = [
              "1"
              "2"
            ];
          };
      expected = {
        a = [
          "1"
          "2"
        ];
      };
    };
    test-fixpoint-max-iter = {
      expr =
        !(builtins.tryEval (
          fixpoint
            {
              maxIter = 5;
            }
            (current: current // { a = current.a ++ [ "x" ]; })
            {
              a = [ ];
            }
        )).success;
      expected = true;
    };
    test-compose-empty = {
      expr = compose { nodes = [ ]; } {
        first = { };
        second = { };
      };
      expected = { };
    };
    test-compose-with-empty = {
      expr = compose { nodes = [ "b" ]; } {
        first = {
          a = [ "b" ];
        };
        second = { };
      };
      expected = {
        a = [ ];
      };
    };
    test-fixpoint-already-converged = {
      expr = fixpoint { } (current: current) {
        a = [ "b" ];
        b = [ ];
      };
      expected = {
        a = [ "b" ];
        b = [ ];
      };
    };
    test-closure-self-loop = {
      expr =
        let
          g = mkGraph {
            edges = [
              {
                from = "a";
                to = "a";
              }
            ];
          };
          closure = transitiveClosure { } g;
        in
        closure."a" or [ ];
      expected = [ "a" ];
    };
    # --- seededFixpoint ---
    # Canonical semi-naive transitive-closure instance: dR = dR . R (vs naive R . R).
    test-seeded-closure-equals-transitiveClosure-chain = {
      expr =
        let
          mat = materialize fixtures.chain;
          sn = seededFixpoint { } {
            seed = mat;
            frontier = mat;
            step =
              dF: _:
              compose { inherit (fixtures.chain) nodes; } {
                first = dF;
                second = mat;
              };
          };
        in
        builtins.sort builtins.lessThan (sn."a" or [ ]);
      expected = builtins.sort builtins.lessThan ((transitiveClosure { } fixtures.chain)."a" or [ ]);
    };
    test-seeded-closure-equals-transitiveClosure-diamond = {
      expr =
        let
          mat = materialize fixtures.diamond;
          sn = seededFixpoint { } {
            seed = mat;
            frontier = mat;
            step =
              dF: _:
              compose { inherit (fixtures.diamond) nodes; } {
                first = dF;
                second = mat;
              };
          };
        in
        builtins.sort builtins.lessThan (sn."a" or [ ]);
      expected = builtins.sort builtins.lessThan ((transitiveClosure { } fixtures.diamond)."a" or [ ]);
    };
    test-seeded-empty-frontier-returns-seed = {
      expr = seededFixpoint { } {
        seed = {
          a = [ "b" ];
        };
        frontier = { };
        step =
          dF: _:
          compose
            {
              nodes = [
                "a"
                "b"
              ];
            }
            {
              first = dF;
              second = { };
            };
      };
      expected = {
        a = [ "b" ];
      };
    };
    test-seeded-max-iter-throws = {
      # A non-converging step (always produces a fresh fact) must throw at maxIter.
      expr =
        !(builtins.tryEval (
          seededFixpoint
            {
              maxIter = 5;
            }
            {
              seed = {
                a = [ "n0" ];
              };
              frontier = {
                a = [ "n0" ];
              };
              step = dF: _: lib.mapAttrs (_: ts: map (t: t + "x") ts) dF;
            }
        )).success;
      expected = true;
    };
    test-seeded-property-equals-naive-over-fixtures = {
      # property: the canonical semi-naive instance == transitiveClosure on every
      # fixture shape (gen-graph has no random-DAG generator; multiple shapes stand
      # in for the "semi-naive == naive over random DAGs" equivalence). Sorted per-node compare.
      expr =
        let
          ok =
            g:
            let
              mat = materialize g;
              sn = seededFixpoint { } {
                seed = mat;
                frontier = mat;
                step =
                  dF: _:
                  compose { inherit (g) nodes; } {
                    first = dF;
                    second = mat;
                  };
              };
              tc = transitiveClosure { } g;
            in
            builtins.all (
              n:
              builtins.sort builtins.lessThan (sn.${n} or [ ]) == builtins.sort builtins.lessThan (tc.${n} or [ ])
            ) g.nodes;
        in
        builtins.all ok [
          fixtures.chain
          fixtures.diamond
          fixtures.attributed
          fixtures.cyclic
        ];
      expected = true;
    };

    # ── THE CONVERGENCE CHECK: A CONCLUSION THE CONVERGED GRAPH WITHDRAWS ──
    #
    # A rule that fires on the ABSENCE of a fact and then produces it. Round 0 sees no
    # y-child and spawns one; round 1 sees the y-child and does not; union cannot retract,
    # so the run converges holding a conclusion the converged graph no longer supports.
    # Measured before the check: this RETURNED `root -> [ "a" "y" ]`, converged and
    # well-formed, with nothing reporting. WHICH conclusion the refusal names is asserted
    # on `./ci#testsError`, the only runner that can read a message.
    test-seeded-refuses-a-conclusion-the-converged-graph-withdraws = {
      expr =
        !(builtins.tryEval (
          seededFixpoint { } {
            seed = {
              root = [ "a" ];
            };
            frontier = {
              root = [ "a" ];
            };
            step = _dF: acc: if builtins.elem "y" (acc.root or [ ]) then { } else { root = [ "y" ]; };
          }
        )).success;
      expected = true;
    };
    # ★ THE SAME WRONG ANSWER WITH `acc` DISCARDED, which is why the remedy is a check and
    # not a narrower signature. Removing the accumulator argument would not make the
    # absence read inexpressible — it moves it onto the frontier and converges on the same
    # unsupported conclusion. The cell holds that refutation so it cannot be re-argued.
    test-seeded-refuses-the-same-oscillation-read-through-the-frontier-alone = {
      expr =
        !(builtins.tryEval (
          seededFixpoint { } {
            seed = {
              root = [ "a" ];
            };
            frontier = {
              root = [ "a" ];
            };
            step = dF: _acc: if builtins.elem "y" (dF.root or [ ]) then { } else { root = [ "y" ]; };
          }
        )).success;
      expected = true;
    };
    # ★★ THE CEILING, INSTRUMENTED — THIS CELL ASSERTS THE WRONG ANSWER IS RETURNED.
    #
    # The check is ONE-STEP SUPPORT, strictly weaker than foundedness, so the absence of a
    # refusal is NOT evidence that a step is monotone. `p :- not r. p :- p. r :- a` draws
    # `p` from the absence of `r`, and the self-loop `p :- p` then supports `p` forever
    # after `r` arrives. Its step is measurably non-monotone — `step {a}` yields `p`,
    # `step {a,r}` does not — and it is RETURNED, `p` included, which the well-founded
    # model makes FALSE. Closing the gap is ADR-0020's well-founded engine, Phase-C den
    # territory, not this binding's.
    #
    # Written against the RETURNED VALUE rather than `tryEval success`, so it pins WHAT
    # comes back and not merely that something does. When the gap closes this goes red.
    test-seeded-circular-rederivation-is-supported-and-RETURNED = {
      expr =
        let
          has = m: x: builtins.elem x (m.root or [ ]);
          answer = seededFixpoint { } {
            seed = {
              root = [ "a" ];
            };
            frontier = {
              root = [ "a" ];
            };
            step = _dF: acc: {
              root =
                (if !(has acc "r") then [ "p" ] else [ ])
                ++ (if has acc "p" then [ "p" ] else [ ])
                ++ (if has acc "a" then [ "r" ] else [ ]);
            };
          };
        in
        builtins.sort builtins.lessThan (answer.root or [ ]);
      # The well-founded model is [ "a" "r" ]; `p` is unfounded and comes back anyway.
      expected = [
        "a"
        "p"
        "r"
      ];
    };
    # The support check applies `step` once at convergence, INCLUDING on the empty-frontier
    # path, where the loop returns without ever entering a round. A step that throws on
    # inputs that path never used to reach now throws. Behaviour change against the parent
    # rev, pinned rather than left for a caller to discover.
    test-seeded-empty-frontier-still-applies-the-step = {
      expr =
        !(builtins.tryEval (
          seededFixpoint { } {
            seed = {
              root = [ "a" ];
            };
            frontier = { };
            step = _dF: _acc: throw "step reached";
          }
        )).success;
      expected = true;
    };
    # LIVE CONTROL on the same predicate in the same run: a MONOTONE step that genuinely
    # derives new facts passes the check and returns them. Without it the cells above are
    # consistent with a seededFixpoint that now refuses everything that derives anything
    # at all.
    test-seeded-monotone-step-deriving-new-facts-is-not-refused = {
      expr =
        let
          mat = materialize fixtures.chain;
        in
        (builtins.tryEval (
          seededFixpoint { } {
            seed = mat;
            frontier = mat;
            step =
              dF: _:
              compose { inherit (fixtures.chain) nodes; } {
                first = dF;
                second = mat;
              };
          }
        )).success;
      expected = true;
    };

    # ── THE CLOSED HALF: A RESULT `step` STILL ADDS TO IS REFUSED ──
    #
    # Every step here is monotone, so the support half passes them all: each refusal below is the
    # closed half's alone. The edges each names are asserted on `./ci#testsError`.
    test-seeded-refuses-a-step-joining-the-frontier-only-with-itself = {
      expr = seededAnswer (path4 // { d = [ "e" ]; }) (path4 // { d = [ "e" ]; }) (
        dF: _acc: joined dF dF
      );
      expected = null;
    };
    test-seeded-refuses-an-edge-added-to-a-held-closure-by-a-one-sided-step = {
      expr = seededAnswer heldClosure arrival (oneSided path4);
      expected = null;
    };
    test-seeded-refuses-an-empty-frontier-over-an-unclosed-seed = {
      expr = seededAnswer path4 { } bothSided;
      expected = null;
    };
    # `step {} acc` is the whole square, so the frontier's first round would have closed it; an
    # empty frontier has no first round.
    test-seeded-refuses-an-empty-frontier-whose-step-reads-only-the-accumulator = {
      expr = seededAnswer {
        a = [ "b" ];
        b = [ "c" ];
      } { } (_dF: acc: joined acc acc);
      expected = null;
    };
    test-seeded-refuses-an-empty-start-whose-step-derives-a-constant = {
      expr = seededAnswer { } { } (_dF: _acc: { a = [ "b" ]; });
      expected = null;
    };
    # `compose R R` is empty here, so a check that composed the result instead of applying the
    # caller's step would return it.
    test-seeded-refuses-an-unclosed-seed-under-a-rule-that-is-not-composition = {
      expr = seededAnswer { a = [ "b" ]; } { } reversed;
      expected = null;
    };

    # LIVE CONTROLS on the same predicate: what each refusal's remedy, or its nearest lawful call,
    # answers, as the complete edge map.
    test-seeded-edge-added-to-a-held-closure-by-a-both-sided-step-is-the-cold-closure = {
      expr = {
        warm = seededAnswer heldClosure arrival bothSided;
        cold = seededAnswer path4 path4 (oneSided path4);
      };
      expected = {
        warm = path4Closure;
        cold = path4Closure;
      };
    };
    # The refusal's second remedy, followed to the letter on the one-sided step it refused: the
    # whole seed is ADDED to the frontier. Passing the seed AS the frontier drops the arrival, and
    # nothing can refuse that: its result is closed and supported without `c → d`.
    test-seeded-adding-the-seed-to-the-frontier-is-the-cold-closure = {
      expr = {
        added = seededAnswer heldClosure (unionEdges heldClosure arrival) (oneSided path4);
        replacedLosesTheArrival = seededAnswer heldClosure heldClosure (oneSided path4);
      };
      expected = {
        added = path4Closure;
        replacedLosesTheArrival = removeAttrs path4Closure [ "c" ];
      };
    };
    # Closed under the caller's step and far from the full transitive closure.
    test-seeded-single-source-from-an-empty-seed-is-served = {
      expr = seededAnswer { } { a = [ "b" ]; } (oneSided path4);
      expected = {
        inherit (path4Closure) a;
      };
    };
    test-seeded-empty-frontier-over-a-closed-seed-is-served = {
      expr = seededAnswer path4Closure { } bothSided;
      expected = path4Closure;
    };
    # `compose R R` holds `a → c`, which this step never derives: a check that composed the result
    # instead of applying the caller's step would refuse it.
    test-seeded-step-deriving-nothing-over-a-path-is-served = {
      expr = seededAnswer path4 { } (_dF: _acc: { });
      expected = path4;
    };
    test-seeded-rule-that-is-not-composition-is-served-from-a-full-frontier = {
      expr = seededAnswer { a = [ "b" ]; } { a = [ "b" ]; } reversed;
      expected = {
        a = [ "b" ];
        b = [ "a" ];
      };
    };
  };
}
