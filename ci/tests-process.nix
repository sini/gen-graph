# THE PER-PROCESS RUNNER — a program that evaluates each cell in `tests-process-cells.nix` in its
# OWN evaluator process and asserts on its exit, its printed value and the process's own counters.
#
# ★ WHY A PROGRAM AND NOT A CHECK. A thunk or byte count is evidence only for the evaluator that
# computed it. Inside a build sandbox that evaluator is a derivation input — one drvPath, one count,
# in every CI column. As `apps.<system>.tests-process` the cells call the
# `nix-instantiate` on PATH, and gen-harness's `ci --tests-process` runs it in every column of
# `evaluators.yml` (its `process plane (ci --tests-process)` step, keyed on this file's name),
# refusing a program whose closure carries an evaluator — so none may enter it. Locally:
#   nix develop ./ci --command ci --tests-process
#
# ★ THE CELLS: A HELD PARTIAL APPLICATION BUILDS ONE REVERSE INDEX. The reverse
# doors bind their Θ(n + E) index at the ACCESSOR application, so `concatMap (dependentsOf acc)
# seeds` builds one index for every seed, and the multi-seed cone grows linearly in the entries.
# Bound per target, the same read built one index per seed and grew quadratically. With t_e the
# process's count at e entries, (t32 − t16) / (t16 − t8) must stay under 2.5, on thunks AND on
# bytes (envs + list + sets + values): linear reads 2, quadratic 4. Measured on upstream Nix
# 2.35.6, thunks: 2.00 with the binding at the accessor, 3.59 with it under the target.
#
# ★ THE CELL: `compose { nodes; }` HELD ACROSS COMPOSITIONS BUILDS ONE LISTED SET, by the same ratio on
# thunks and on bytes. The set is Θ(n), so built per composition it is Θ(n) for every row composed, and
# the control `composedeach` must read so on bytes: `listToAttrs` allocates it without a thunk per name.
#
# ★ THE CELL: `coneRank` JUDGES ITS ORDER IN LINEAR TIME. 2e − 1 members that each leave the cone into
# one shared chain of e names are held to the same ratio, on thunks and on bytes; one walk per member
# is quadratic, and the control `rankwalks` must read so.
#
# ★ THE CELL: `cycleThrough`'s OPEN-DOMAIN VISITED SET STAYS NEAR-LINEAR. On the back-edged chain
# (`through-<e>`, every node pushed once) the process's `sets.elements` at e = 2048 over e = 1024
# must stay under 2.8. The `levels` set copies Θ(e log(e/32)) values: 2.065 on Nix 2.36.0 and
# Determinate 3.24.3, 2.046 on Lix 2.96.0. An attrset-`//` visited set copies Θ(e²): 3.560, 3.560
# and 3.936. Calls and thunks do not separate the two (both ≈ 2 at any size), and below ~1024
# Nix's `//` layering hides the copies, so the counter is elements and the sizes are these.
#
# ★ AND ONE CALL COUNT: `seededFixpoint` checks a converged result both ways, support and closure,
# off ONE application of the caller's step. Over the 5-node chain that is 3 rounds and the check, 4
# calls; a check applying the step once per direction reads 5 and returns the same answer.
{ inputs, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      apps.tests-process.program = pkgs.writeShellScriptBin "tests-process" (
        ''
          set -e
          # The tools the body calls, declared rather than ambient — and never an evaluator.
          export PATH=${
            pkgs.lib.makeBinPath [
              pkgs.coreutils
              pkgs.gnugrep
              pkgs.gnused
            ]
          }:$PATH
          export cells=${./tests-process-cells.nix} ocCells=${./tests-process-ordered-cells.nix} libSrc=${../lib}
          export genPreludeSrc=${inputs.gen-prelude}
          TMPDIR=$(mktemp -d) out=$(mktemp)
          export TMPDIR out
          trap 'rm -rf "$TMPDIR" "$out"' EXIT
          cd "$TMPDIR"
          # The evaluator the cells run under, from this process and the binary they call.
          echo "evaluator: $(nix-instantiate --version | sed -n 1p)"
          # A thunk count is defined only for a serial run, so every cell here, all of them counted,
          # carries gen-harness `lib.serialEval`'s options; `evalArm` keys them on NIX_SHOW_STATS.
          # shellcheck disable=SC1091
          source ${inputs.gen-harness.lib.serialEval { inherit pkgs; }}
          serialEvalOptions "$(command -v nix-instantiate)" || {
            echo "tests-process: CONTROL FAILED: the serial options of $(command -v nix-instantiate) could not be resolved" >&2
            exit 2
          }
          echo "tests-process: serial options: ''${SERIAL_EVAL[*]:-(none)}"
        ''
        + ''
          export NIX_STATE_DIR=$TMPDIR/nix-state NIX_LOG_DIR=$TMPDIR/nix-log
          ran=0
          die() {
            echo "tests-process: FAILED at cell $1: $2" >&2
            exit 1
          }
          # evalArm <arm>: runs one cell in its own process; leaves rc/val set. The value variable is
          # `val`, never `out`.
          evalArm() {
            rc=0
            val=$(nix-instantiate ''${NIX_SHOW_STATS:+"''${SERIAL_EVAL[@]}"} --eval --strict --readonly-mode \
              --argstr arm "$1" \
              --argstr genPreludeSrc "$genPreludeSrc" \
              --argstr libSrc "$libSrc" \
              "$cells" 2> "$TMPDIR/err") || rc=$?
            ran=$((ran + 1))
          }
          # <arm> <value>: one cell with the evaluator's statistics on, exit 0 and the hand-derived
          # value required. Every count below is read from that ONE stats file.
          statsRun() {
            export NIX_SHOW_STATS=1 NIX_SHOW_STATS_PATH="$TMPDIR/stats"
            rm -f "$TMPDIR/stats"
            evalArm "$1"
            unset NIX_SHOW_STATS NIX_SHOW_STATS_PATH
            [ "$rc" -eq 0 ] || die "$1" "expected exit 0, got $rc: $(cat "$TMPDIR/err")"
            [ "$val" = "$2" ] || die "$1" "expected value $2, got '$val'"
            statArm=$1
          }
          # Zero matches or more than one is a broken instrument, and dies as one — never a zero.
          oneMatch() { # <what> <matches>
            m=$(printf '%s\n' "$2" | grep -c . || true)
            [ "$m" = 1 ] || die "$statArm" "the stats hold $m match(es) for $1, wanted exactly 1: cannot measure"
          }
          topStat() {
            stat=$(tr -d ' \n' < "$TMPDIR/stats" | grep -o "\"$1\":[0-9]*" | cut -d: -f2 || true)
            oneMatch "$1" "$stat"
          }
          nestedStat() {
            obj=$(tr -d ' \n' < "$TMPDIR/stats" | grep -o "\"$1\":{[^{}]*}" || true)
            oneMatch "$1" "$obj"
            stat=$(printf '%s' "$obj" | grep -o "\"$2\":[0-9]*" | cut -d: -f2 || true)
            oneMatch "$1.$2" "$stat"
          }
          # <door> [scale]: the arm at scale times e = 8, 16, 32 (scale 1), each answering twice its size
          # + 1; leaves c_thunks_<e> and c_bytes_<e> (envs + list + sets + values), and prints them so
          # their spread is visible.
          sized() {
            scale=''${2:-1}
            for e in 8 16 32; do
              statsRun "$1-$((scale * e))" $((2 * scale * e + 1))
              topStat nrThunks
              eval "c_thunks_$e=$stat"
              b=0
              for o in envs list sets values; do
                nestedStat "$o" bytes
                b=$((b + stat))
              done
              eval "c_bytes_$e=$b"
            done
            echo "$1 (x$scale): thunks $c_thunks_8 $c_thunks_16 $c_thunks_32; bytes $c_bytes_8 $c_bytes_16 $c_bytes_32"
          }
          # <counter>: (c32 − c16) / (c16 − c8) < 2.5.
          linear() {
            eval "a=\$c_$1_8 b=\$c_$1_16 c=\$c_$1_32"
            [ $((2 * (c - b))) -lt $((5 * (b - a))) ]
          }
          for d in cone impact frontier direct; do
            sized "$d"
            linear thunks || die "$d" "thunks grow faster than linear in the seeds: $c_thunks_8 / $c_thunks_16 / $c_thunks_32 (a reverse index built per target)"
            linear bytes || die "$d" "bytes grow faster than linear in the seeds: $c_bytes_8 / $c_bytes_16 / $c_bytes_32 (a reverse index built per target)"
          done
          # The live control: the same cone with the door re-applied per seed builds one index per
          # target, so both counters must read the quadratic class here, or they do not discriminate.
          sized perapp
          linear thunks && die perapp "the control's thunks read linear ($c_thunks_8 / $c_thunks_16 / $c_thunks_32): the counter does not discriminate"
          linear bytes && die perapp "the control's bytes read linear ($c_bytes_8 / $c_bytes_16 / $c_bytes_32): the counter does not discriminate"
          # compose's listed set is built once per `compose { nodes; }`, however many maps it then composes.
          sized composed 8
          linear thunks || die composed "thunks grow faster than linear in the compositions: $c_thunks_8 / $c_thunks_16 / $c_thunks_32 (a listed set built per composition)"
          linear bytes || die composed "bytes grow faster than linear in the compositions: $c_bytes_8 / $c_bytes_16 / $c_bytes_32 (a listed set built per composition)"
          sized composedeach 8
          linear bytes && die composedeach "the control's bytes read linear ($c_bytes_8 / $c_bytes_16 / $c_bytes_32): the counter does not discriminate"
          # coneRank judges its order in one pass over what the exits reach, however many members leave.
          # The sizes hold one depth of the component pass's 8-way trie, whose next level is a step of its own.
          sized rank 32
          linear thunks || die rank "thunks grow faster than linear in the leaving members: $c_thunks_8 / $c_thunks_16 / $c_thunks_32 (the outside walked once per member)"
          linear bytes || die rank "bytes grow faster than linear in the leaving members: $c_bytes_8 / $c_bytes_16 / $c_bytes_32 (the outside walked once per member)"
          sized rankwalks 8
          linear thunks && die rankwalks "the control's thunks read linear ($c_thunks_8 / $c_thunks_16 / $c_thunks_32): the counter does not discriminate"
          linear bytes && die rankwalks "the control's bytes read linear ($c_bytes_8 / $c_bytes_16 / $c_bytes_32): the counter does not discriminate"
          # cycleThrough's visited set: sets.elements at 2048 over 1024 < 2.8.
          for e in 1024 2048; do
            statsRun "through-$e" "$e"
            nestedStat sets elements
            eval "c_elements_$e=$stat"
          done
          echo "through: sets.elements $c_elements_1024 $c_elements_2048"
          [ $((5 * c_elements_2048)) -lt $((14 * c_elements_1024)) ] || die through "sets.elements grow faster than e log e: $c_elements_1024 / $c_elements_2048 (a visited set that copies itself per insert)"
          # orderedContributions' self-referential snapshot aborts with the evaluator's infinite
          # recursion (no runner can catch it), beside the closed snapshot, which answers.
          # The arms run through `evalArm`, over this file's cells in place of the counted ones; neither
          # exports the stats, so neither carries the serial options.
          ocArm() {
            countedCells=$cells
            cells=$ocCells
            evalArm "$1"
            cells=$countedCells
          }
          ocArm oc-cycle-control
          [ "$rc" -eq 0 ] || die oc-cycle-control "expected exit 0, got $rc: $(cat "$TMPDIR/err")"
          [ "$val" = "1" ] || die oc-cycle-control "expected value 1, got '$val'"
          ocArm oc-cycle
          [ "$rc" -ne 0 ] || die oc-cycle "expected the evaluation to abort, got exit 0 and '$val'"
          grep -q "infinite recursion" "$TMPDIR/err" || die oc-cycle "expected an infinite-recursion abort, got exit $rc: $(cat "$TMPDIR/err")"
          echo "oc-cycle: exit $rc, infinite recursion; control: exit 0, 1"
          # <arm> <edges> <calls>: the step's applications, read from the lines it traces.
          stepCalls() {
            evalArm "$1"
            [ "$rc" -eq 0 ] || die "$1" "expected exit 0, got $rc: $(cat "$TMPDIR/err")"
            [ "$val" = "$2" ] || die "$1" "expected value $2, got '$val'"
            calls=$(grep -c '^trace: STEP$' "$TMPDIR/err" || true)
            echo "$1: $calls step calls"
            [ "$calls" = "$3" ] || die "$1" "expected $3 calls of the caller's step, counted $calls"
          }
          stepCalls seeded-5 10 4
          stepCalls seededtwice-5 10 8
          # 0/0 is a false pass: the runner must have executed every cell above.
          [ "$ran" = "33" ] || die runner "expected 33 evaluations, ran $ran"
          echo "tests-process: 33 cells, every exit read unpiped, every count read from its own process" > "$out"
        ''
        + ''
          cat "$out"
        ''
      );
    };
}
