"""MUMPS's LU through PETSc, timed: the BLAS/LAPACK of a PETSc install at work, with
petsc4py and mpi4py only.

The matrix is either a PETSc binary file (``--matrix``: a Jacobian saved by a solver) or, by
default, a synthetic one shaped like a structured-mesh CFD Jacobian: ``nv`` x ``nv`` dense blocks
(5: the conservative variables) on an ``ni`` x ``nj`` grid, each cell coupled to the cells within
``reach`` along each direction and to its four diagonal neighbours, non-symmetric and diagonally dominant, its
values a function of the global indices only (the same matrix on any number of ranks). As
a resolvent analysis does, each frequency ``f`` factorizes ``A - i 2 pi f I`` once (complex
scalars; a real PETSc factorizes ``A`` alone) and solves ``--solves`` right-hand sides with it.

PETSc's log gives MUMPS's work: ``MatLUFactorSym`` (the analysis), ``MatLUFactorNum`` (the
factorization: BLAS 3 for most of it) and ``MatSolve``, the slowest rank's times. The report
(``report.json``) has them, the wall time, the relative residual of the solves and a
checksum of the solutions (the same on any BLAS, to round-off), and the BLAS/LAPACK libraries
the process loaded::

    export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
    mpirun -np 4 python lu_bench.py --ni 400 --nj 200 --out run_mkl

tools/compare_blas.sh runs it with two installs and compares them.
"""

import argparse
import json
import math
import re
import time
from pathlib import Path
from typing import cast

import numpy as np
from mpi4py import MPI
from numpy.typing import NDArray
from petsc4py import PETSc

EVENTS = ("MatLUFactorSym", "MatLUFactorNum", "MatSolve")
type Events = dict[str, dict[str, float]]
"""PETSc's log events: their count and the slowest rank's time [s]."""


class Arguments(argparse.Namespace):
    """The command line (typed)."""

    matrix: Path | None = None
    ni: int = 256
    nj: int = 128
    nv: int = 5
    reach: int = 2
    frequencies: list[float] = [0.0, 0.1, 1.0]  # noqa: RUF012 (argparse's default, not mutated)
    solves: int = 20
    icntl14: int = 20
    out: Path = Path("lu_bench_run")


def loaded_math_libraries() -> list[str]:
    """The BLAS/LAPACK/ScaLAPACK/MUMPS libraries mapped into this process, without those of the wheels
    (numpy's own OpenBLAS, in ``site-packages``, or Debian's ``dist-packages``)."""
    pattern = re.compile(r"blas|lapack|mkl|openblas|blis|flame|mumps|scalapack|iomp|gomp")
    with open("/proc/self/maps") as maps:
        names = {line.split()[-1] for line in maps if line.rstrip().endswith((".so", *"0123456789"))}
    return sorted(n for n in names if pattern.search(Path(n).name) and not re.search("(site|dist)-packages", n))


def neighbours(reach: int) -> list[tuple[int, int]]:
    """The cells a cell is coupled to (itself first): along each direction to ``reach``, and
    the four diagonal ones."""
    offsets = [(0, 0)]
    for d in range(1, reach + 1):
        offsets += [(d, 0), (-d, 0), (0, d), (0, -d)]
    return offsets + [(1, 1), (1, -1), (-1, 1), (-1, -1)]


def block(row: int, col: int, nv: int, diagonal: bool) -> NDArray[np.float64]:
    """The ``nv`` x ``nv`` block (row cell, column cell): pseudo-random from the two indices
    (the same on any rank), the diagonal blocks dominant."""
    values = np.random.default_rng([row, col]).uniform(-1.0, 1.0, (nv, nv))
    if diagonal:
        values += np.eye(nv) * (nv * 16.0)  # more than a row's sum over its 13 blocks
    return values


def synthetic(ni: int, nj: int, nv: int, reach: int) -> PETSc.Mat:
    """The block-structured matrix of the module's docstring, distributed by PETSc's rows."""
    cells = ni * nj
    offsets = neighbours(reach)
    mat = PETSc.Mat().createAIJ(((PETSc.DECIDE, cells * nv), (PETSc.DECIDE, cells * nv)), bsize=nv,
                                nnz=(len(offsets) * nv, len(offsets) * nv), comm=PETSc.COMM_WORLD)  # fmt: skip
    first, last = mat.getOwnershipRange()
    for cell in range(first // nv, last // nv):
        i, j = cell % ni, cell // ni
        for di, dj in offsets:
            ii, jj = i + di, j + dj
            if 0 <= ii < ni and 0 <= jj < nj:
                other = ii + jj * ni
                mat.setValuesBlocked([cell], [other], block(cell, other, nv, other == cell).ravel())  # pyright: ignore[reportArgumentType]  # petsc4py takes arrays
    mat.assemble()
    return mat


def events() -> Events:
    out: Events = {}
    for name in EVENTS:
        event = PETSc.Log.Event(name)
        info = cast("dict[str, float]", event.getPerfInfo())  # pyright: ignore[reportUnknownMemberType]  # an untyped dict
        out[name] = {"count": float(info["count"]), "time": float(info["time"])}
    return out


def since(before: Events, comm: MPI.Comm) -> Events:
    """The events' work since ``before``: their count and the slowest rank's time."""
    now = events()
    out: Events = {}
    for name in EVENTS:
        elapsed = now[name]["time"] - before[name]["time"]
        out[name] = {"count": now[name]["count"] - before[name]["count"],
                     "time": float(cast(float, comm.allreduce(elapsed, op=MPI.MAX)))}  # fmt: skip
    return out


def norm(vec: PETSc.Vec) -> float:
    """The 2-norm of ``vec`` (collective)."""
    return float(cast(float, vec.norm()))


def lu(mat: PETSc.Mat, icntl14: int) -> PETSc.KSP:
    """A KSP of one LU by MUMPS (``mat_mumps_icntl_14``: its workspace margin)."""
    ksp = PETSc.KSP().create(comm=mat.getComm())
    ksp.setType(PETSc.KSP.Type.PREONLY)
    pc = ksp.getPC()
    pc.setType(PETSc.PC.Type.LU)
    pc.setFactorSolverType("mumps")
    PETSc.Options().setValue("mat_mumps_icntl_14", icntl14)
    ksp.setOperators(mat)
    ksp.setFromOptions()
    return ksp


def main() -> None:
    parser = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
    _ = parser.add_argument("--matrix", type=Path, help="a PETSc binary matrix (default: the synthetic one)")
    _ = parser.add_argument("--ni", type=int, help="the synthetic grid's cells along i")
    _ = parser.add_argument("--nj", type=int, help="... along j")
    _ = parser.add_argument("--nv", type=int, help="variables a cell (the blocks' size)")
    _ = parser.add_argument("--reach", type=int, help="the stencil's reach along each direction")
    _ = parser.add_argument("--frequencies", type=float, nargs="+",
                            help="the shifts i 2 pi f of A, a factorization each")  # fmt: skip
    _ = parser.add_argument("--solves", type=int, help="right-hand sides solved with each factorization")
    _ = parser.add_argument("--icntl14", type=int, help="MUMPS's workspace margin [%%]")
    _ = parser.add_argument("--out", type=Path, help="the report's directory")
    args = parser.parse_args(namespace=Arguments())

    comm = MPI.COMM_WORLD
    PETSc.Log.begin()
    start = time.perf_counter()
    if args.matrix is not None:
        viewer = PETSc.Viewer().createBinary(str(args.matrix), "r", comm=PETSc.COMM_WORLD)
        base = PETSc.Mat().load(viewer)
        source = str(args.matrix.resolve())
    else:
        base = synthetic(args.ni, args.nj, args.nv, args.reach)
        source = f"synthetic {args.ni} x {args.nj} cells, {args.nv} variables, reach {args.reach}"
    rows = base.getSize()[0]
    setup = time.perf_counter() - start

    complex_scalars = bool(np.iscomplexobj(np.zeros(1, dtype=PETSc.ScalarType)))
    frequencies = args.frequencies if complex_scalars else [0.0]
    rhs = base.createVecLeft()
    first, last = rhs.getOwnershipRange()
    x, residual = base.createVecRight(), base.createVecLeft()
    phases: dict[str, tuple[float, Events]] = {}
    checks: dict[str, dict[str, float]] = {}
    for f in frequencies:
        shifted = base.copy()
        if f != 0.0:
            _ = shifted.shift(complex(0.0, -2.0 * math.pi * f))
        comm.Barrier()
        before, t0 = events(), time.perf_counter()
        ksp = lu(shifted, args.icntl14)
        worst, total = 0.0, 0.0
        for k in range(args.solves):
            # right-hand sides of the global indices (the same on any rank)
            index = np.arange(first, last, dtype=np.float64)
            values = np.cos(index * (k + 1) * 0.37) + (1j * np.sin(index * 0.11) if complex_scalars else 0.0)
            rhs.setArray(values.astype(PETSc.ScalarType))  # pyright: ignore[reportArgumentType]  # petsc4py takes arrays
            ksp.solve(rhs, x)
            shifted.mult(x, residual)
            _ = residual.axpy(-1.0, rhs)
            worst = max(worst, norm(residual) / norm(rhs))
            total += norm(x)
        comm.Barrier()
        phases[f"f={f:g}"] = (time.perf_counter() - t0, since(before, comm))
        checks[f"f={f:g}"] = {"residual": worst, "solution_norms": total}
        _ = ksp.destroy()
        _ = shifted.destroy()

    report: dict[str, object] = {
        "matrix": source,
        "rows": rows,
        "nonzeros": int(
            base.getInfo(cast("PETSc.Mat.InfoType", cast(object, PETSc.Mat.InfoType.GLOBAL_SUM)))["nz_used"]
        ),
        "ranks": comm.size,
        "complex": complex_scalars,
        "solves": args.solves,
        "setup_wall": setup,
        "phases": {name: {"wall": wall, **work} for name, (wall, work) in phases.items()},
        "checks": checks,
        "total": {key: sum(work[key]["time"] for _, work in phases.values()) for key in EVENTS}
        | {"wall": sum(wall for wall, _ in phases.values())},
    }
    libraries = cast("list[list[str]]", comm.allgather(loaded_math_libraries()))
    if comm.rank == 0:
        report["libraries"] = sorted({name for rank in libraries for name in rank})
        args.out.mkdir(parents=True, exist_ok=True)
        text = json.dumps(report, indent=2)
        _ = (args.out / "report.json").write_text(text)
        print(f"{source}: {rows} rows, {report['nonzeros']} non-zeros, {comm.size} ranks")
        for name, (wall, work) in phases.items():
            print(
                f"{name:8s}: wall {wall:8.2f} s | analysis {work['MatLUFactorSym']['time']:7.2f} s"
                + f" | factorization {work['MatLUFactorNum']['time']:8.2f} s"
                + f" | {work['MatSolve']['count']:3.0f} solves {work['MatSolve']['time']:7.2f} s"
                + f" | residual {checks[name]['residual']:.1e}"
            )


if __name__ == "__main__":
    main()
