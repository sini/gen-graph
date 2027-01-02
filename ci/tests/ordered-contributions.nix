# `orderedContributions`: identity, the generic consumer, mixed layers, the snapshot guarantees,
# laziness and the domain refusals' catchability. The refusals' messages are on the error plane
# (`ci/tests-error.nix`, `ordered-contributions-refusals`); the self-referential snapshot, whose
# abort is the evaluator's infinite recursion and escapes every runner, is on the process plane
# (`ci/tests-process.nix`, `oc-cycle`).
#
# GATING CELLS AND REGRESSION CHECKS. A cell gates when a one-construct defect of
# `lib/ordered-contributions.nix` turns it red; the defect is named beside the cell. A cell no such
# defect reaches is a regression check, and says so: it cannot be shown to discriminate. Every
# named defect was driven against this file and its red read before the cell was written.
{ genGraph, ... }:
let
  F = import ./_fixtures/ordered-contributions.nix { inherit genGraph; };
  inherit (F) tables;
  returns = v: (builtins.tryEval (builtins.deepSeq v v)).success;
in
{
  flake.tests.ordered-contributions = {
    # ── IDENTITY: a contribution is its authored occurrence ──
    # Red under: the payloads sorted by value; the received layer before the pulls.
    test-identity-base = {
      expr = F.readA F.a;
      expected = F.wantA;
    };
    # Red under: a pull reading the source's `local` instead of its `base` (u#0 leaks in through s1).
    test-identity-unrelated-route = {
      expr = F.readA F.aRoute;
      expected = F.wantA;
    };
    # Regression check: no one-construct defect is aimed at it (an identity taken from a global
    # order position cannot change a payload-tagged output). Its aimed control is the next cell.
    test-identity-unrelated-order = {
      expr = F.readA F.aOrder;
      expected = F.wantA;
    };
    # Red under: the sort dropped, so the caller's enumeration order stands.
    test-identity-related-order-control = {
      expr = F.readA F.aOrderRelated;
      expected = [
        "r#0"
        "m2#0"
        "m2#1"
        "m1#0"
        "s1#0"
        "s2#0"
      ];
    };
    # Red under: the sort dropped.
    test-identity-enumeration-order = {
      expr = F.readA F.aEnum;
      expected = F.wantA;
    };
    # Red under: equal payloads collapsed.
    test-identity-authored-equal-stay-distinct = {
      expr = F.readA F.aEqual;
      expected = [
        "v"
        "v"
        "v"
        "v"
        "v"
        "v"
      ];
    };
    # Regression check: evaluation is pure, so no defect without an impure primop reaches it.
    test-identity-forcing-order = {
      expr =
        F.forced F.a [
          "r"
          "s1"
          "u"
          "m1"
        ] == builtins.foldl' (acc: x: [ x ] ++ acc) [ ] (
          F.forced F.a [
            "m1"
            "u"
            "s1"
            "r"
          ]
        );
      expected = true;
    };

    # ── A GENERIC NON-DEN CONSUMER ──
    # The two licence reads gate (red under: the sort dropped, `[MIT MIT BSD]`; equal payloads
    # collapsed, `[MIT BSD]`; payloads sorted). The three alert reads are regression checks: a single
    # received element, an inherited single value and a bool, which none of those defects moves.
    test-consumer-licenses-pkgs = {
      expr = (tables F.c "licenses").pkgs.read { };
      expected = [
        "MIT"
        "BSD"
        "MIT"
      ];
    };
    test-consumer-licenses-docs = {
      expr = (tables F.c "licenses").docs.read { };
      expected = [
        "CC-BY"
        "MIT"
        "BSD"
        "MIT"
      ];
    };
    test-consumer-alerts-ci = {
      expr = (tables F.c "alerts").ci.read { };
      expected = [ "pkgs/b: deprecated" ];
    };
    test-consumer-alerts-inherited = {
      expr =
        let
          x = (tables F.c "alerts")."pkgs/a";
        in
        {
          inherit (x) source;
          read = x.read { };
        };
      expected = {
        source = "pkgs";
        read = [ "pkgs-wide" ];
      };
    };
    test-consumer-alerts-fired = {
      expr = (tables F.c "alerts")."pkgs/b".fired;
      expected = true;
    };

    # ── MIXED transform, pull and receive: order, and no new duplication ──
    # Red under: the sort dropped; payloads sorted; the layer order swapped; a pull reading `local`.
    test-mixed-read = {
      expr = F.readD "R";
      expected = [
        "t(R#0)"
        "t(C2#0)"
        "t(C2#1)"
        "t(C1#0)"
        "P2#0"
        "P1#0"
        "S#0"
        "p(S#0)"
      ];
    };
    # Red under: a pull reading `local` (S#0 = 3, through P1's received). S#0 = 2 is two authored
    # routes, a pull and a push.
    test-mixed-occurrences = {
      expr = F.occurrences (F.readD "R");
      expected = {
        "C1#0" = 1;
        "C2#0" = 1;
        "C2#1" = 1;
        "P1#0" = 1;
        "P2#0" = 1;
        "R#0" = 1;
        "S#0" = 2;
        "Z#0" = 0;
      };
    };
    # A control: P1's own read holds its received copy of S, which R's pull never sees.
    test-mixed-peer-local-control = {
      expr = F.readD "P1";
      expected = [
        "P1#0"
        "S#0"
      ];
    };

    # ── THE SNAPSHOT GUARANTEES ──
    # (i) no provisional false. Red under: each guard read through `tryEval`, so "not yet decidable"
    # counts as absent (`false`).
    test-snapshot-pending-guard-refuses-false = {
      expr = returns (tables F.bTail "g").a.bound;
      expected = false;
    };
    test-snapshot-pending-route-refuses-false = {
      expr = returns (tables F.bRoute "g").a.bound;
      expected = false;
    };
    # Red under: the `received` disjunct dropped from `bound` (a's true comes only through it).
    test-snapshot-final = {
      expr = F.snap F.b1;
      expected = {
        bound = true;
        source = "a";
        read = [ "late#0" ];
      };
    };
    # L4: a true is answered before the unfinished emits tail. Red under: `fired` read first in
    # `bound`, which reaches the throwing tail.
    test-snapshot-pending-guard-true-early = {
      expr = (tables F.bTail "g").q.bound;
      expected = true;
    };
    # (ii) true is monotone. Red under: `fired` read from the last emit only, so growth by a push
    # that fires nowhere withdraws x's true.
    test-snapshot-monotone-growth = {
      expr =
        let
          x = k: (tables (F.growth k) "g").x;
        in
        {
          k0 = {
            inherit (x 0) fired bound;
          };
          k1 = {
            inherit (x 1) fired bound;
          };
        };
      expected = {
        k0 = {
          fired = true;
          bound = true;
        };
        k1 = {
          fired = true;
          bound = true;
        };
      };
    };
    # Regression check for (ii): every true at k0 comes through `present`.
    test-snapshot-monotone-true = {
      expr = {
        k0 = F.boundAll F.b0;
        k1 = F.boundAll F.b1;
      };
      expected = {
        k0 = {
          a = false;
          p = true;
        };
        k1 = {
          a = true;
          late = true;
          p = true;
        };
      };
    };
    # The documented limit, recorded and not gated: a smaller snapshot handed in answers a false
    # that the next snapshot overturns, and the relation cannot tell.
    test-snapshot-stale-is-the-documented-limit = {
      expr = F.snap F.b0;
      expected = {
        bound = false;
        source = "p";
        read = [ "p#0" ];
      };
    };

    # ── LAZINESS L1-L5 ──
    # L1: a non-inheriting read never demands `fired` (emits poisoned). Red under: `local` seqs
    # `fired`.
    test-lazy-l1-read-never-demands-fired = {
      expr = (tables F.lazy "l1").a.read { };
      expected = [ "a" ];
    };
    # L1's stated exception, live: an unbound inheriting read decides `source`, which reaches `fired`.
    test-lazy-l1-exception-inheriting-read-demands-fired = {
      expr = returns ((tables F.lazy "l1i").b.read { });
      expected = false;
    };
    # L2: `fired` never forces `raw` (every raw poisoned). Red under: `fired` seqs the node's raw.
    test-lazy-l2-fired-never-forces-raw = {
      expr = (tables F.lazy "l2").a.fired;
      expected = true;
    };
    # L3: an ineligible producer's raw is never forced. Red under: every node's raw forced when a
    # node's record is formed.
    test-lazy-l3-ineligible-producer-unforced = {
      expr = (tables F.lazy "l3").a.read { };
      expected = [
        "a"
        "b"
        "b"
      ];
    };
    # L4: `bound` short-circuits on `present` before `received`. Red under: `received` tested first.
    test-lazy-l4-bound-short-circuits = {
      expr = (tables F.lazy "l4").a.bound;
      expected = true;
    };
    test-lazy-l4-control-local-forces-the-producer = {
      expr = returns ((tables F.lazy "l4").a.local { });
      expected = false;
    };
    # L5: no survey: an unrelated reader's push guard is poisoned. Red under: every reader's push
    # guards evaluated at any read.
    test-lazy-l5-no-survey = {
      expr = (tables F.lazy "l5").a.read { };
      expected = [
        "a"
        "b"
      ];
    };
    test-lazy-l5-control-own-read-forces-the-guard = {
      expr = returns ((tables F.lazy "l5").c.read { });
      expected = false;
    };

    # ── SEVERAL PUSH SOURCES AND RULES AT ONE READER (the `crowd` fixture) ──
    # Red under: received read in enumeration order (z#0 first); received not excluding the reader
    # (r#0 appears); one source's push rules read in reverse (second(a#0) first).
    test-received-orders-sources-by-lessThan = {
      expr = F.crowdR.received;
      expected = [
        "a#0"
        "second(a#0)"
        "z#0"
      ];
    };
    # Red under: received not excluding the reader.
    test-received-excludes-the-reader = {
      expr = builtins.filter (x: x == "r#0") F.crowdR.received;
      expected = [ ];
    };
    # Red under: one source's push rules read in reverse.
    test-received-reads-push-rules-in-declaration-order = {
      expr = builtins.filter (x: x == "a#0" || x == "second(a#0)") F.crowdR.received;
      expected = [
        "a#0"
        "second(a#0)"
      ];
    };
    # Red under: a pull not excluding the reader (r#0 twice: its own base and the pull). The three
    # received defects above red it too, through the received tail of the same read.
    test-pull-excludes-the-reader = {
      expr = F.crowdR.read { };
      expected = [
        "r#0"
        "y#0"
        "a#0"
        "second(a#0)"
        "z#0"
      ];
    };

    # ── DOMAIN REFUSALS: catchable, each beside its defect-free control ──
    # Red under: the bare `listToAttrs` (an uncatchable type error); the duplicate check dropped
    # (b reads `[a#0 a#0]`); the type arm of `parentOf` dropped (an uncatchable coercion); the
    # membership arm dropped (an uncatchable missing attribute).
    test-refusal-non-string-node-is-catchable = {
      expr = returns (F.readOf F.nonString "a");
      expected = false;
    };
    test-refusal-non-string-node-control = {
      expr = F.readOf F.nonStringControl "a";
      expected = [ ];
    };
    test-refusal-duplicated-node-is-catchable = {
      expr = returns (F.readOf F.duplicated "b");
      expected = false;
    };
    test-refusal-duplicated-node-control = {
      expr = F.readOf F.duplicatedControl "b";
      expected = [ "a#0" ];
    };
    test-refusal-parent-wrong-type-is-catchable = {
      expr = returns (F.readOf F.parentWrongType "a");
      expected = false;
    };
    test-refusal-parent-outside-nodes-is-catchable = {
      expr = returns (F.readOf F.parentForeign "a");
      expected = false;
    };
    test-refusal-parent-control = {
      expr = F.readOf F.parentControl "a";
      expected = [ "p#0" ];
    };

    test-context-bearing-nodes-preserve-context-and-order = {
      expr =
        let
          ctxStr1 = s: builtins.substring 0 0 "${builtins.toFile "ctx1" "1"}" + s;
          ctxStr2 = s: builtins.substring 0 0 "${builtins.toFile "ctx2" "2"}" + s;
          p = ctxStr1 "p";
          c = ctxStr2 "c";
          q = ctxStr1 "q";
          t = F.oc {
            nodes = [
              p
              c
              q
            ];
            lessThan = a: b: a < b;
            parent = n: if n == c then p else null;
            group = _: "g";
            decls =
              _: n:
              if n == p then
                [
                  { expose = true; }
                  {
                    pull = {
                      group = "all";
                      accepts = x: x == q;
                    };
                  }
                ]
              else if n == c then
                [ { "inherit" = true; } ]
              else
                [ ];
            emits = _: [ ];
            present = _: _: false;
            raw = n: _: args: [
              {
                from = builtins.unsafeDiscardStringContext n;
                hasCtx = builtins.hasContext n;
                inherit args;
              }
            ];
            inheritArgs = src: args: {
              inheritedFromCtx = builtins.hasContext src;
              inherit args;
            };
          } "ch";
        in
        {
          keys = builtins.attrNames t;
          sourceHasCtx = builtins.hasContext t.c.source;
          read = t.c.read "a";
        };
      expected = {
        keys = [
          "c"
          "p"
          "q"
        ];
        sourceHasCtx = true;
        read = [
          {
            args = {
              args = "a";
              inheritedFromCtx = true;
            };
            from = "p";
            hasCtx = true;
          }
          {
            args = null;
            from = "c";
            hasCtx = true;
          }
          {
            args = null;
            from = "q";
            hasCtx = true;
          }
        ];
      };
    };

    test-context-bearing-same-text-refused-catchably = {
      expr =
        let
          ctxStr1 = s: builtins.substring 0 0 "${builtins.toFile "ctx1" "1"}" + s;
          ctxStr2 = s: builtins.substring 0 0 "${builtins.toFile "ctx2" "2"}" + s;
        in
        returns (
          builtins.attrNames (
            F.oc {
              nodes = [
                (ctxStr1 "x")
                (ctxStr2 "x")
              ];
              lessThan = a: b: a < b;
              parent = _: null;
              group = _: "g";
              decls = _: _: [ ];
              emits = _: [ ];
              present = _: _: false;
              raw =
                _: _: _:
                [ ];
              inheritArgs = _: args: args;
            } "ch"
          )
        );
      expected = false;
    };
  };
}
