#!/bin/bash
# Compare the PETSc/SLEPc installs of build_petsc_slepc.sh on OpenBLAS and MKL: the same
# MUMPS factorizations and solves (tools/lu_bench.py: petsc4py and mpi4py only)
# run with each install, then a table of the times and their ratio.
set -euo pipefail

# ---- defaults: the installs of build_petsc_slepc.sh -----------------------------------
# shellcheck source=tools/install_root.sh
source "$(dirname "${BASH_SOURCE[0]}")/install_root.sh"
INSTALL_ROOT=""
INSTALLS=""         # <install root>/petsc-slepc: the loaded modulefile's, else default_install_root's
[ -z "${PETSC_SLEPC_PREFIX:-}" ] || INSTALLS=$(dirname "$(dirname "$PETSC_SLEPC_PREFIX")")
SOCLE_NAME=${PETSC_SLEPC_TOOLCHAIN:-socle7}
OPENBLAS_PREFIX=""
MKL_PREFIX=""
ENV_FILES=()
NP=4
MATRIX=""
NI=256
NJ=128
NV=5
REACH=2
FREQUENCIES="0 0.1 1"
SOLVES=20
REPEATS=2
OUT=blas_comparison
MPIRUN=mpirun
DRY_RUN=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Run tools/lu_bench.py (MUMPS's LU through petsc4py) with the OpenBLAS and the
MKL installs of PETSc/SLEPc (tools/build_petsc_slepc.sh), alternately, REPEATS
times each, on the same ranks, and compare the best of the repeats: MUMPS's analyses
(MatLUFactorSym), factorizations (MatLUFactorNum), solves (MatSolve) and the wall time; the
solutions of both must agree. One thread per rank (OMP/MKL/OPENBLAS_NUM_THREADS=1). Needs
python3 with numpy and mpi4py, and MKL's libraries: load the MKL install's modulefile first
(petsc-slepc/socle7/<version>-complex-mkl), each run puts its own install before it. Run on a compute node (salloc/sbatch).

Installs:
  --openblas-prefix DIR  the OpenBLAS install (default:
                           INSTALL_ROOT/petsc-slepc/SOCLE_NAME/<version>-complex-openblas)
  --mkl-prefix DIR       the MKL install (default: <version>-complex-mkl, there too)
  --install-root DIR     (default: the loaded modulefile's, else
                           \$PETSC_SLEPC_INSTALL_ROOT, else \$HOME/Public/INSTALL)
  --socle-name NAME      (default: $SOCLE_NAME)
  --env FILE             a file to source first (repeatable)

Benchmark (lu_bench.py's options):
  --np N                 MPI ranks (default: $NP)
  --matrix FILE          a PETSc binary matrix, e.g. a Jacobian saved by a solver
                           (default: the synthetic one below)
  --ni N, --nj N         the synthetic grid's cells (default: $NI x $NJ)
  --nv N                 variables a cell, the blocks' size (default: $NV)
  --reach N              the stencil's reach along each direction (default: $REACH)
  --frequencies "F..."   the shifts i 2 pi f, a factorization each (default: "$FREQUENCIES")
  --solves N             solves with each factorization (default: $SOLVES)
  --repeats N            runs of each install (default: $REPEATS)
  --mpirun CMD           the MPI launcher (default: $MPIRUN; "srun" takes -n)
  --out DIR              the runs and the comparison (default: $OUT)
  -n, --dry-run          print the settings and the commands, run nothing
  -h, --help             this help

Examples (on a compute node):
  salloc -N 1 -n 8 -t 01:00:00
  $(basename "$0") --np 8 --ni 512 --nj 256
  $(basename "$0") --np 8 --matrix /path/to/jacobian.bin
EOF
}

die() { echo "$(basename "$0"): $*" >&2; exit 1; }
need() { [ -n "${2:-}" ] || die "$1 needs a value"; }

while [ $# -gt 0 ]; do
    case "$1" in
        --openblas-prefix) need "$1" "${2:-}"; OPENBLAS_PREFIX=$2; shift 2 ;;
        --mkl-prefix)      need "$1" "${2:-}"; MKL_PREFIX=$2; shift 2 ;;
        --install-root)    need "$1" "${2:-}"; INSTALL_ROOT=$2; INSTALLS=""; shift 2 ;;
        --socle-name)      need "$1" "${2:-}"; SOCLE_NAME=$2; shift 2 ;;
        --env)             need "$1" "${2:-}"; ENV_FILES+=("$2"); shift 2 ;;
        --np)              need "$1" "${2:-}"; NP=$2; shift 2 ;;
        --matrix)          need "$1" "${2:-}"; MATRIX=$2; shift 2 ;;
        --ni)              need "$1" "${2:-}"; NI=$2; shift 2 ;;
        --nj)              need "$1" "${2:-}"; NJ=$2; shift 2 ;;
        --nv)              need "$1" "${2:-}"; NV=$2; shift 2 ;;
        --reach)           need "$1" "${2:-}"; REACH=$2; shift 2 ;;
        --solves)          need "$1" "${2:-}"; SOLVES=$2; shift 2 ;;
        --frequencies)     need "$1" "${2:-}"; FREQUENCIES=$2; shift 2 ;;
        --repeats)         need "$1" "${2:-}"; REPEATS=$2; shift 2 ;;
        --mpirun)          need "$1" "${2:-}"; MPIRUN=$2; shift 2 ;;
        --out)             need "$1" "${2:-}"; OUT=$2; shift 2 ;;
        -n|--dry-run)      DRY_RUN=1; shift ;;
        -h|--help)         usage; exit 0 ;;
        *)                 usage >&2; die "unknown argument '$1'" ;;
    esac
done

for v in NP NI NJ NV REACH SOLVES REPEATS; do
    [[ "${!v}" =~ ^[1-9][0-9]*$ ]] || die "--${v,,} must be a positive number, not '${!v}'"
done
BENCH=$(cd "$(dirname "$0")" && pwd)/lu_bench.py
[ -f "$BENCH" ] || die "no lu_bench.py next to this script"
if [ -n "$MATRIX" ]; then
    [ -f "$MATRIX" ] || die "no matrix file $MATRIX"
    case "$MATRIX" in /*) ;; *) MATRIX=$PWD/$MATRIX ;; esac
fi
if [ -z "$OPENBLAS_PREFIX" ] || [ -z "$MKL_PREFIX" ]; then
    [ -n "$INSTALLS" ] || INSTALLS=$(default_install_root "$INSTALL_ROOT")
    openblas=$(install_version openblas)
    mkl=$(install_version mkl)
    OPENBLAS_PREFIX=${OPENBLAS_PREFIX:-$INSTALLS/$SOCLE_NAME/$openblas}
    MKL_PREFIX=${MKL_PREFIX:-$INSTALLS/$SOCLE_NAME/$mkl}
fi
case "$OUT" in /*) ;; *) OUT=$PWD/$OUT ;; esac

echo "openblas:  $OPENBLAS_PREFIX"
echo "mkl:       $MKL_PREFIX"
if [ -n "$MATRIX" ]; then
    echo "matrix:    $MATRIX, frequencies $FREQUENCIES, $SOLVES solves each"
else
    echo "matrix:    synthetic ${NI} x ${NJ} cells x $NV, reach $REACH, frequencies $FREQUENCIES, $SOLVES solves each"
fi
echo "runs:      $REPEATS x each, $MPIRUN -np $NP, one thread a rank"
echo "out:       $OUT"

set +u                                  # environment files often read unset variables
for f in "${ENV_FILES[@]+"${ENV_FILES[@]}"}"; do
    # shellcheck disable=SC1090
    source "$f"
done
set -u
if [ "$DRY_RUN" = 0 ]; then
    for p in "$OPENBLAS_PREFIX" "$MKL_PREFIX"; do
        { [ -d "$p/lib/petsc4py" ] && [ -d "$p/lib/slepc4py" ]; } || die "no petsc4py/slepc4py in $p/lib"
    done
    python3 -c "import numpy, mpi4py" 2>/dev/null \
        || die "python3 has no numpy or mpi4py: load an install's modulefile (or --env)"
    mkdir -p "$OUT"
fi

export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
# shellcheck disable=SC2206
frequencies=($FREQUENCIES)

run_one() {  # blas, repeat
    local blas=$1 k=$2 prefix dir
    prefix=$([ "$blas" = mkl ] && echo "$MKL_PREFIX" || echo "$OPENBLAS_PREFIX")
    dir=$OUT/${blas}_$k
    local ranks=-np
    [[ "$MPIRUN" == srun* ]] && ranks=-n    # srun: -n
    # shellcheck disable=SC2206
    local cmd=($MPIRUN $ranks "$NP" python3 "$BENCH" --frequencies "${frequencies[@]}" --solves "$SOLVES"
               --out "$dir")
    if [ -n "$MATRIX" ]; then
        cmd+=(--matrix "$MATRIX")
    else
        cmd+=(--ni "$NI" --nj "$NJ" --nv "$NV" --reach "$REACH")
    fi
    if [ "$DRY_RUN" = 1 ]; then
        echo "+ [$blas] PYTHONPATH=$prefix/lib:… LD_LIBRARY_PATH=$prefix/lib:… ${cmd[*]}"
        return
    fi
    echo "==== $blas, run $k"
    (
        # this install's petsc4py/slepc4py and libraries first
        export PYTHONPATH=$prefix/lib${PYTHONPATH:+:$PYTHONPATH}
        export LD_LIBRARY_PATH=$prefix/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
        "${cmd[@]}" > "$dir.log" 2>&1
    ) || die "the $blas run $k failed: see $dir.log"
    tail -n +2 "$dir.log"
}

# alternately, so that a slower period of the node falls on both
for k in $(seq 1 "$REPEATS"); do
    run_one openblas "$k"
    run_one mkl "$k"
done
[ "$DRY_RUN" = 1 ] && exit 0

python3 - "$OUT" "$REPEATS" <<'EOF' | tee "$OUT/comparison.txt"
import json
import math
import sys
from pathlib import Path

out, repeats = Path(sys.argv[1]), int(sys.argv[2])
reports = {b: [json.loads((out / f"{b}_{k}" / "report.json").read_text()) for k in range(1, repeats + 1)]
           for b in ("openblas", "mkl")}


def best(blas: str, phase: str, key: str) -> float:
    """The best (smallest) of the repeats: the work's time without the node's noise."""
    values = []
    for r in reports[blas]:
        if phase == "total":
            values.append(r["total"][key])
        else:
            p = r["phases"][phase]
            values.append(p[key] if key == "wall" else p[key]["time"])
    return min(values)


first = reports["openblas"][0]
print(first["matrix"])
print(f"{first['rows']} rows, {first['nonzeros']} non-zeros, {first['ranks']} ranks, "
      f"{first['solves']} solves a factorization; best of {repeats} runs each [s]")
print(f"{'':30s} {'OpenBLAS':>10s} {'MKL':>10s} {'MKL/OpenBLAS':>13s}")
rows = [(f"{phase}: factorization", phase, "MatLUFactorNum") for phase in first["phases"]]
rows += [("all: analyses", "total", "MatLUFactorSym"), ("all: factorizations", "total", "MatLUFactorNum"),
         ("all: solves", "total", "MatSolve"), ("all: wall", "total", "wall")]
for label, phase, key in rows:
    o, m = best("openblas", phase, key), best("mkl", phase, key)
    print(f"{label:30s} {o:10.3f} {m:10.3f} {m / o if o > 0 else math.nan:13.2f}")

# the same results on both: the solutions' norms of every run, against the first
reference = first["checks"]
spread = max(abs(r["checks"][f]["solution_norms"] - reference[f]["solution_norms"]) / reference[f]["solution_norms"]
             for b in reports for r in reports[b] for f in reference)
residual = max(r["checks"][f]["residual"] for b in reports for r in reports[b] for f in reference)
print(f"solutions: largest relative difference over all runs {spread:.1e}; largest residual {residual:.1e}")

# which libraries each ran on
for b in reports:
    libs = reports[b][0]["libraries"]
    names = sorted({Path(lib).name for lib in libs
                    if any(k in lib.lower() for k in ("mkl", "openblas", "blas", "lapack", "scalapack"))})
    print(f"{b:9s} loaded: {', '.join(names) or '?'}")
    if not any(b in n.lower() for n in names):
        print(f"  WARNING: no {b} library in the {b} runs: check the install's links (ldd libpetsc.so)")
EOF
echo "written: $OUT/comparison.txt (the runs: $OUT/<blas>_<k>/report.json and .log)"
