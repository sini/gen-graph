# NOT A SUITE. The `orderedContributions` fixtures, held once so that the suite
# (`ci/tests/ordered-contributions.nix`) and the error plane (`ci/tests-error.nix`,
# `ordered-contributions-refusals`) assert about the same records. Every payload is tagged by its
# authored occurrence, `<node>#<index>`, so an output sequence IS its identity trace.
{ genGraph }:
let
  oc = genGraph.orderedContributions;
  idx =
    l: x:
    let
      go =
        i:
        if i == builtins.length l then
          i
        else if builtins.elemAt l i == x then
          i
        else
          go (i + 1);
    in
    go 0;
  # A comparator over a priority list: the caller's order, not the ids' byte order.
  before =
    order: a: b:
    idx order a < idx order b;
  lex = builtins.lessThan;
  tables =
    fx: c:
    oc (
      {
        inheritArgs = _: a: a;
        group = fx.parent;
      }
      // fx
    ) c;

  # ── IDENTITY. Reader r exposes its children m1 and m2, pulls s1 and receives s2's push. ──
  a = {
    nodes = [
      "m1"
      "m2"
      "r"
      "s1"
      "s2"
      "u"
    ];
    lessThan = lex;
    parent = s: if s == "m1" || s == "m2" then "r" else null;
    group = _: "g";
    decls =
      _: s:
      if s == "r" then
        [
          { expose = true; }
          {
            pull = {
              group = "all";
              accepts = t: t == "s1";
            };
          }
          { push.fire = t: if t == "s2" then (x: x == "r") else null; }
        ]
      else
        [ ];
    emits = _: [ { fire = t: if t == "s2" then (x: x == "r") else null; } ];
    present = s: _: s != "u";
    raw =
      s: _: _:
      {
        m1 = [ "m1#0" ];
        m2 = [
          "m2#0"
          "m2#1"
        ];
        r = [ "r#0" ];
        s1 = [ "s1#0" ];
        s2 = [ "s2#0" ];
        u = [ "u#0" ];
      }
      .${s};
  };
in
rec {
  inherit
    oc
    before
    lex
    tables
    a
    ;
  readA = fx: (tables fx "c").r.read { };
  wantA = [
    "r#0"
    "m1#0"
    "m2#0"
    "m2#1"
    "s1#0"
    "s2#0"
  ];
  # An unrelated route: u pulls s1 and receives from s1, and s1 receives from u. r reads s1's BASE, so
  # s1's inbound is not r's.
  aRoute = a // {
    decls =
      c: s:
      if s == "u" then
        [
          {
            pull = {
              group = "all";
              accepts = t: t == "s1";
            };
          }
          { push.fire = t: if t == "s1" then (x: x == "u") else null; }
        ]
      else if s == "s1" then
        [ { push.fire = t: if t == "u" then (x: x == "s1") else null; } ]
      else
        a.decls c s;
    emits =
      c:
      a.emits c
      ++ [
        { fire = t: if t == "s1" then (x: x == "u") else null; }
        { fire = t: if t == "u" then (x: x == "s1") else null; }
      ];
  };
  # An unrelated order change: u, which has no route to r, orders first.
  aOrder = a // {
    lessThan = before [
      "u"
      "m1"
      "m2"
      "r"
      "s1"
      "s2"
    ];
  };
  # The aimed control: a RELATED order change (m2 before m1) moves r's exposed blocks.
  aOrderRelated = a // {
    lessThan = before [
      "m2"
      "m1"
      "r"
      "s1"
      "s2"
      "u"
    ];
  };
  # Evaluation order: the caller enumerates `nodes` in another order, `lessThan` unchanged.
  aEnum = a // {
    nodes = [
      "u"
      "s2"
      "s1"
      "r"
      "m2"
      "m1"
    ];
  };
  # Authored-equal contributions: equal values within one sequence and across sequences.
  aEqual = a // {
    raw =
      s: _: _:
      {
        m1 = [ "v" ];
        m2 = [
          "v"
          "v"
        ];
        r = [ "v" ];
        s1 = [ "v" ];
        s2 = [ "v" ];
        u = [ "v" ];
      }
      .${s};
  };
  forced =
    fx: order:
    let
      t = tables fx "c";
      vs = map (s: t.${s}.read { }) order;
    in
    builtins.deepSeq vs vs;

  # ── SNAPSHOT. a inherits from p and receives from `late`, which arrives in the second snapshot. ──
  b0 = {
    nodes = [
      "p"
      "a"
    ];
    lessThan = lex;
    parent = s: if s == "a" then "p" else null;
    decls =
      _: s:
      if s == "a" then
        [
          { "inherit" = true; }
          { push.fire = t: if t == "late" then (x: x == "a") else null; }
        ]
      else
        [ ];
    emits = _: [ { fire = t: if t == "late" then (x: x == "a") else null; } ];
    present = s: _: s == "p";
    raw =
      s: _: _:
      {
        p = [ "p#0" ];
        a = [ ];
        late = [ "late#0" ];
      }
      .${s};
  };
  b1 = b0 // {
    nodes = [
      "p"
      "a"
      "late"
    ];
  };
  snap =
    fx:
    let
      x = (tables fx "g").a;
    in
    {
      inherit (x) bound source;
      read = x.read { };
    };
  boundAll =
    fx:
    let
      t = tables fx "g";
    in
    builtins.listToAttrs (
      map (s: {
        name = s;
        value = t.${s}.bound;
      }) fx.nodes
    );
  # A push rule not yet declared (the emits tail is still growing): a false needs it, so it is forced.
  bTail = b0 // {
    nodes = [
      "p"
      "a"
      "q"
    ];
    parent = s: if s == "a" || s == "q" then "p" else null;
    decls = _: s: if s == "a" then [ { "inherit" = true; } ] else [ ];
    emits = _: [
      { fire = _: null; }
      { fire = _: throw "not-yet-declared"; }
    ];
    present = s: _: s == "p" || s == "q";
    raw = s: _: _: [ s ];
  };
  # A route not yet decidable at a source of a's own push rule.
  bRoute = b1 // {
    decls =
      _: s:
      if s == "a" then
        [
          { "inherit" = true; }
          { push.fire = t: if t == "late" then throw "not-yet-routed" else null; }
        ]
      else
        [ ];
    emits = _: [ ];
  };
  # Growth adds a node and a push that fires nowhere; x's true comes only through `fired`.
  growth = k: {
    nodes = [
      "x"
      "y"
    ]
    ++ (if k == 0 then [ ] else [ "z" ]);
    lessThan = lex;
    parent = _: null;
    group = _: "g";
    decls = _: _: [ ];
    present = _: _: false;
    raw =
      _: _: _:
      [ ];
    emits =
      _:
      [ { fire = s: if s == "x" then (_: true) else null; } ]
      ++ (if k == 0 then [ ] else [ { fire = _: null; } ]);
  };

  # ── A GENERIC NON-DEN CONSUMER: a monorepo's licence and alert roll-up, its own priority order. ──
  c = {
    nodes = [
      "ci"
      "docs"
      "pkgs"
      "pkgs/a"
      "pkgs/b"
      "repo"
    ];
    lessThan = before [
      "repo"
      "ci"
      "pkgs"
      "pkgs/b"
      "pkgs/a"
      "docs"
    ];
    parent =
      s:
      if s == "repo" then
        null
      else if s == "pkgs/a" || s == "pkgs/b" then
        "pkgs"
      else
        "repo";
    decls =
      ch: s:
      if ch == "licenses" then
        (
          if s == "pkgs" then
            [ { expose = true; } ]
          else if s == "docs" then
            [
              {
                pull = {
                  group = "peers";
                  accepts = t: t == "pkgs";
                };
              }
            ]
          else
            [ ]
        )
      else if s == "ci" then
        [
          {
            push = {
              fire = t: if t == "pkgs/b" then (x: x == "ci") else null;
              transform = t: (m: "${t}: ${m}");
            };
          }
        ]
      else if s == "pkgs/a" then
        [ { "inherit" = true; } ]
      else
        [ ];
    emits =
      ch:
      if ch == "alerts" then [ { fire = t: if t == "pkgs/b" then (x: x == "ci") else null; } ] else [ ];
    present = s: ch: (c.raw s ch { }) != [ ];
    raw =
      s: ch: _:
      {
        licenses = {
          "pkgs/a" = [ "MIT" ];
          "pkgs/b" = [
            "MIT"
            "BSD"
          ];
          docs = [ "CC-BY" ];
        };
        alerts = {
          "pkgs/b" = [ "deprecated" ];
          pkgs = [ "pkgs-wide" ];
        };
      }
      .${ch}.${s} or [ ];
    inheritArgs = _: a: a;
  };

  # ── MIXED transform, pull and receive, under a custom order, every occurrence counted. ──
  d = {
    nodes = [
      "C1"
      "C2"
      "P1"
      "P2"
      "R"
      "S"
      "Z"
    ];
    lessThan = before [
      "S"
      "P2"
      "R"
      "P1"
      "C2"
      "C1"
      "Z"
    ];
    parent = s: if s == "C1" || s == "C2" then "R" else null;
    group = s: if s == "S" || s == "Z" then "h" else "g";
    decls =
      _: s:
      if s == "R" then
        [
          { transform = _: (x: "t(${x})"); }
          { expose = true; }
          {
            pull = {
              group = "peers";
              accepts = t: t == "P1" || t == "P2";
            };
          }
          {
            push = {
              fire = t: if t == "S" then (x: x == "R" || x == "P1") else null;
              transform = _: (x: "p(${x})");
            };
          }
          {
            pull = {
              group = "all";
              accepts = t: t == "S";
            };
          }
        ]
      else if s == "P1" then
        [ { push.fire = t: if t == "S" then (x: x == "R" || x == "P1") else null; } ]
      else if s == "P2" then
        [ { transform = _: (x: "q(${x})"); } ]
      else
        [ ];
    emits = _: [ { fire = t: if t == "S" then (x: x == "R" || x == "P1") else null; } ];
    present = _: _: true;
    raw =
      s: _: _:
      {
        C1 = [ "C1#0" ];
        C2 = [
          "C2#0"
          "C2#1"
        ];
        P1 = [ "P1#0" ];
        P2 = [ "P2#0" ];
        R = [ "R#0" ];
        S = [ "S#0" ];
        Z = [ "Z#0" ];
      }
      .${s};
  };
  readD = s: (tables d "c").${s}.read { };
  # Occurrences in a read, with every transform wrapper `x(…)` stripped.
  occurrences =
    l:
    let
      strip =
        x:
        let
          m = builtins.match "[a-z]\\((.*)\\)" x;
        in
        if m == null then x else strip (builtins.head m);
      stripped = map strip l;
    in
    builtins.listToAttrs (
      map
        (o: {
          name = o;
          value = builtins.length (builtins.filter (y: y == o) stripped);
        })
        [
          "C1#0"
          "C2#0"
          "C2#1"
          "P1#0"
          "P2#0"
          "R#0"
          "S#0"
          "Z#0"
        ]
    );

  # ── LAZINESS: one poisoned element per clause, each in its own channel. ──
  lazy = {
    nodes = [
      "a"
      "b"
      "c"
      "p"
    ];
    lessThan = lex;
    parent = s: if s == "p" then null else "p";
    decls =
      ch: s:
      if ch == "l1i" && s == "b" then
        [ { "inherit" = true; } ]
      else if ch == "l3" && s == "a" then
        [
          {
            pull = {
              group = "all";
              accepts = t: t == "b";
            };
          }
          { push.fire = t: if t == "b" then (s': s' == "a") else null; }
        ]
      else if ch == "l4" && s == "a" then
        [ { push.fire = t: if t == "c" then (s': s' == "a") else null; } ]
      else if ch == "l5" && s == "a" then
        [ { push.fire = t: if t == "b" then (s': s' == "a") else null; } ]
      else if ch == "l5" && s == "c" then
        [ { push.fire = _: throw "guard-poison"; } ]
      else
        [ ];
    emits =
      ch:
      if ch == "l1" || ch == "l1i" then
        [ { fire = _: throw "fired-poison"; } ]
      else if ch == "l2" then
        [ { fire = t: if t == "a" then (_: true) else null; } ]
      else
        [ ];
    present = s: ch: if ch == "l1i" then s != "b" else true;
    raw =
      s: ch: _:
      if ch == "l2" then
        throw "raw-poison"
      else if ch == "l3" && s == "c" then
        throw "ineligible-poison"
      else if ch == "l4" && s == "c" then
        throw "producer-poison"
      else
        [ s ];
  };

  # ── SEVERAL PUSH SOURCES AND RULES AT ONE READER. `nodes` enumerates z before a, `lessThan` puts a
  # first; r's first push rule fires at z, a and r itself, its second at a only (with a transform); its
  # pull accepts y and r itself. So the received layer orders sources by `lessThan`, excludes the
  # reader, and reads one source's rules in declaration order, and the pull excludes the reader. ──
  crowd = {
    nodes = [
      "z"
      "r"
      "y"
      "a"
    ];
    lessThan = lex;
    parent = _: null;
    group = _: "g";
    decls =
      _: s:
      if s == "r" then
        [
          { push.fire = t: if t == "z" || t == "a" || t == "r" then (x: x == "r") else null; }
          {
            push = {
              fire = t: if t == "a" then (x: x == "r") else null;
              transform = _: x: "second(${x})";
            };
          }
          {
            pull = {
              group = "all";
              accepts = t: t == "y" || t == "r";
            };
          }
        ]
      else
        [ ];
    emits = _: [ ];
    present = _: _: true;
    raw =
      s: _: _:
      {
        z = [ "z#0" ];
        r = [ "r#0" ];
        y = [ "y#0" ];
        a = [ "a#0" ];
      }
      .${s};
    inheritArgs = _: a: a;
  };
  crowdR = (oc crowd "ch").r;

  # ── DOMAIN REFUSALS, each beside its defect-free control. ──
  refusal = {
    lessThan = lex;
    group = _: "g";
    emits = _: [ ];
    present = _: _: false;
    inheritArgs = _: a: a;
  };
  nonString = refusal // {
    nodes = [
      "a"
      1
    ];
    parent = _: null;
    decls = _: _: [ ];
    raw =
      _: _: _:
      [ ];
  };
  nonStringControl = nonString // {
    nodes = [
      "a"
      "b"
    ];
  };
  duplicated = refusal // {
    nodes = [
      "a"
      "a"
      "b"
    ];
    parent = _: null;
    decls =
      _: s:
      if s == "b" then
        [
          {
            pull = {
              group = "all";
              accepts = t: t == "a";
            };
          }
        ]
      else
        [ ];
    raw =
      s: _: _:
      if s == "a" then [ "a#0" ] else [ ];
  };
  duplicatedControl = duplicated // {
    nodes = [
      "a"
      "b"
    ];
  };
  # `a` inherits and is unbound, so its read reaches `parent a`.
  parentControl = refusal // {
    nodes = [
      "a"
      "p"
    ];
    parent = s: if s == "a" then "p" else null;
    decls = _: s: if s == "a" then [ { "inherit" = true; } ] else [ ];
    raw =
      s: _: _:
      if s == "p" then [ "p#0" ] else [ ];
  };
  parentWrongType = parentControl // {
    parent = s: if s == "a" then 1 else null;
  };
  parentForeign = parentControl // {
    parent = s: if s == "a" then "ghost" else null;
  };
  readOf = fx: s: (oc fx "g").${s}.read { };
}
