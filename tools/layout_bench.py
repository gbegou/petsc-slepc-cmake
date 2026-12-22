"""One layout of MPI ranks and threads, timed and described: the run that ``check_layouts.py`` starts
once per layout, with petsc4py, slepc4py, mpi4py and numpy.

It records where the ranks are (host, cores they may use), how many threads the OpenMP runtime and
the BLAS say they will start, the libraries loaded, and the times of:

- ``dense``: a product of dense complex matrices by PETSc (the BLAS's ``zgemm``), every rank doing its
  own at the same time;
- ``product``: the sparse matrix of ``lu_bench.py`` times a vector (PETSc's own loops);
- ``factorization`` and ``solve``: MUMPS's LU of that matrix, and solves with it;
- ``eigenvalue``: SLEPc's shift-invert, for one eigenvalue of that matrix with one entry changed;
- ``allreduce`` and ``exchange``: a sum of one number over the ranks, and 1 MiB passed around the ranks.

Each is the best of the repeats, the slowest rank's time. ``cores_busy`` is the processor time of a rank
over the elapsed time, the lowest of the ranks: about the number of its threads at work (a thread
that waits by spinning counts too)::

    export OMP_NUM_THREADS=2 MKL_NUM_THREADS=2 OPENBLAS_NUM_THREADS=2
    mpirun -np 4 --map-by slot:PE=2 --bind-to core python3 layout_bench.py --out run_4x2
"""

import argparse
import ctypes
import json
import os
import re
import socket
import time
from collections.abc import Callable
from pathlib import Path
from typing import cast

import numpy as np
from check_layouts import THREAD_VARIABLES, Placement, Report, Timing, physical_cores
from lu_bench import events, loaded_math_libraries, lu, norm, synthetic
from mpi4py import MPI
from petsc4py import PETSc
from slepc4py import SLEPc

EXCHANGE_BYTES = 2**20
EIGENVALUE_OPTIONS = {
    "eps_non_hermitian": "",
    "eps_type": "krylovschur",
    "eps_nev": "1",
    "eps_ncv": "30",
    "eps_tol": "1e-10",
    "eps_target": "121",
    "eps_target_magnitude": "",
    "st_type": "sinvert",
    "st_ksp_type": "preonly",
    "st_pc_type": "lu",
    "st_pc_factor_mat_solver_type": "mumps",
    "st_mat_mumps_icntl_14": "20",
}
OPENMP = r"^lib(gomp|iomp5|omp)\b"
"""The file names of the OpenMP runtimes."""


class Arguments(argparse.Namespace):
    """The command line (typed)."""

    ni: int = 96
    nj: int = 96
    dense: int = 1200
    repeats: int = 3
    out: Path = Path("layout_bench_run")


def loaded_libraries(pattern: str) -> list[str]:
    """The shared libraries of this process whose file name matches ``pattern``."""
    with open("/proc/self/maps") as maps:
        names = {line.split()[-1] for line in maps if ".so" in line}
    return sorted(n for n in names if re.search(pattern, Path(n).name))


def ask_library(paths: list[str], function: str) -> int | None:
    """The integer that ``function()`` returns, from the first of the loaded libraries that has it."""
    for path in paths:
        found = getattr(ctypes.CDLL(path), function, None)
        if found is not None:
            return int(cast(int, found()))
    return None


def blas_threads(libraries: list[str]) -> tuple[str | None, int | None]:
    """What threads the BLAS of PETSc (``Placement.blas_threading``), and the threads it would start."""
    names = " ".join(Path(n).name for n in libraries)
    if "mkl" in names:
        mkl = [n for n in libraries if "mkl" in Path(n).name]
        if "mkl_sequential" in names:
            return "sequential", 1
        return "TBB" if "mkl_tbb" in names else "OpenMP", ask_library(mkl, "MKL_Get_Max_Threads")
    # a distribution's libblas.so.3 may be OpenBLAS under another name: ask each for its functions
    blas = [n for n in libraries if "blas" in Path(n).name]
    parallel = ask_library(blas, "openblas_get_parallel")  # 0 sequential, 1 pthreads, 2 OpenMP
    if parallel is None:
        return None, None
    if parallel == 2:  # follows OpenMP's count at each call, whatever openblas_get_num_threads says before it
        return "OpenMP", ask_library(loaded_libraries(OPENMP), "omp_get_max_threads")
    if parallel == 1:
        return "pthreads", ask_library(blas, "openblas_get_num_threads")
    return "sequential", 1


def petsc_has_openmp() -> bool:
    """Whether PETSc, hence the MUMPS it built, was configured with OpenMP."""
    import petsc4py

    config = petsc4py.get_config()
    header = Path(config["PETSC_DIR"], config["PETSC_ARCH"], "include", "petscconf.h")
    return re.search(r"^#define PETSC_HAVE_OPENMP\s", header.read_text(), re.MULTILINE) is not None


def placement(comm: MPI.Comm) -> Placement:
    """This rank's host, cores and thread counts."""
    libraries = loaded_math_libraries()
    threading, threads = blas_threads(libraries)
    return {
        "rank": comm.rank,
        "host": socket.gethostname(),
        "cores": physical_cores(os.sched_getaffinity(0)),
        "openmp_threads": ask_library(loaded_libraries(OPENMP), "omp_get_max_threads"),
        "blas_threading": threading,
        "blas_threads": threads,
        "variables": {name: os.environ[name] for name in THREAD_VARIABLES if name in os.environ},
        "math_libraries": libraries,
        "mpi_libraries": loaded_libraries(r"^lib(mpi|mpich|mpi_.*)\.so"),
        "openmp_libraries": loaded_libraries(OPENMP),
    }


def timed(work: Callable[[], object], comm: MPI.Comm, repeats: int, count: int = 1) -> Timing:
    """The best of ``repeats`` runs of ``work``, started together on all ranks and made of ``count``
    operations: the slowest rank's time of one operation."""
    best: Timing | None = None
    for _ in range(repeats):
        comm.Barrier()
        wall, cpu = time.perf_counter(), time.process_time()
        _ = work()
        cpu, wall = time.process_time() - cpu, time.perf_counter() - wall
        slowest = float(cast(float, comm.allreduce(wall, op=MPI.MAX))) / count
        busy = float(cast(float, comm.allreduce(cpu / wall, op=MPI.MIN)))
        if best is None or slowest < best["time"]:
            best = {"time": slowest, "cores_busy": busy}
    assert best is not None
    return best


def time_dense(n: int, comm: MPI.Comm, repeats: int) -> Timing:
    """The product of two dense ``n`` x ``n`` matrices, one product per rank."""
    rng = np.random.default_rng(comm.rank)

    def matrix() -> PETSc.Mat:
        values = np.asfortranarray(rng.uniform(-1.0, 1.0, (n, n)).astype(PETSc.ScalarType))
        mat = PETSc.Mat().createDense((n, n), array=values, comm=PETSc.COMM_SELF)  # pyright: ignore[reportArgumentType]  # petsc4py takes arrays
        mat.assemble()
        return mat

    a, b = matrix(), matrix()
    c = a.matMult(b)  # the first product, not timed: it starts the threads and touches the memory
    return timed(lambda: a.matMult(b, c), comm, repeats)


def time_lu(mat: PETSc.Mat, rhs: PETSc.Vec, x: PETSc.Vec, comm: MPI.Comm, repeats: int) -> tuple[Timing, Timing, float]:
    """MUMPS's numerical factorization and one solve, and the relative residual."""
    factorization: Timing | None = None
    solve: Timing | None = None
    for _ in range(repeats):
        ksp = lu(mat, 20)
        before = events()["MatLUFactorNum"]["time"]
        # cores_busy covers the analysis as well, which PETSc runs in the same call
        busy = timed(ksp.setUp, comm, 1)["cores_busy"]
        elapsed = events()["MatLUFactorNum"]["time"] - before
        slowest = float(cast(float, comm.allreduce(elapsed, op=MPI.MAX)))
        if factorization is None or slowest < factorization["time"]:
            factorization = {"time": slowest, "cores_busy": busy}
        one: Timing = timed(lambda ksp=ksp: [ksp.solve(rhs, x) for _ in range(5)], comm, 1, 5)
        if solve is None or one["time"] < solve["time"]:
            solve = one
        if not ksp.is_converged:
            raise RuntimeError("MUMPS's LU failed: see doc/mumps.rst, MUMPS failures")
        _ = ksp.destroy()
    assert factorization is not None and solve is not None
    residual = rhs.duplicate()
    mat.mult(x, residual)
    _ = residual.axpy(-1.0, rhs)
    return factorization, solve, norm(residual) / norm(rhs)


def time_eigenvalue(mat: PETSc.Mat, start: PETSc.Vec, comm: MPI.Comm) -> tuple[Timing, complex, int]:
    """The eigenvalue nearest a target by SLEPc's shift-invert: its time (one factorization and the
    Krylov iterations), the eigenvalue, and the solves. The spectrum of ``mat`` is a crowded disc around
    its mean diagonal, 80: a larger first entry takes one eigenvalue out of it, found in few solves."""
    mat = mat.copy()
    if mat.getOwnershipRange()[0] == 0:
        mat.setValue(0, 0, 40.0, addv=True)
    mat.assemble()
    options = PETSc.Options()
    for name, value in EIGENVALUE_OPTIONS.items():
        options.setValue("layout_" + name, value)
    eps = SLEPc.EPS().create(comm=mat.getComm())  # pyright: ignore[reportUnknownMemberType]  # slepc4py's stubs
    eps.setOptionsPrefix("layout_")
    eps.setOperators(mat)  # pyright: ignore[reportUnknownMemberType]
    eps.setFromOptions()
    eps.setInitialSpace(start)  # pyright: ignore[reportUnknownMemberType]  # SLEPc's own is random, and depends on the ranks
    before = events()["MatSolve"]["count"]
    timing = timed(eps.solve, comm, 1)
    solves = int(events()["MatSolve"]["count"] - before)
    if eps.getConverged() < 1:
        raise RuntimeError(f"SLEPc found no eigenvalue in {eps.getIterationNumber()} iterations")
    value = complex(eps.getEigenvalue(0))
    _ = eps.destroy()
    _ = mat.destroy()
    return timing, value, solves


def time_exchange(comm: MPI.Comm, repeats: int) -> Timing:
    """``EXCHANGE_BYTES`` sent to the next rank and received from the previous one."""
    out, into = np.zeros(EXCHANGE_BYTES, dtype=np.uint8), np.zeros(EXCHANGE_BYTES, dtype=np.uint8)
    after, before = (comm.rank + 1) % comm.size, (comm.rank - 1) % comm.size

    def around() -> None:
        for _ in range(50):
            comm.Sendrecv(out, after, 0, into, before, 0)

    return timed(around, comm, repeats, 50)


def main() -> None:
    parser = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
    _ = parser.add_argument("--ni", type=int, help="cells of lu_bench.py's synthetic grid along i")
    _ = parser.add_argument("--nj", type=int, help="... along j")
    _ = parser.add_argument("--dense", type=int, help="size of the dense matrices")
    _ = parser.add_argument("--repeats", type=int, help="runs of each timing, the best kept (dense: 3 x more)")
    _ = parser.add_argument("--out", type=Path, help="the report's directory")
    args = parser.parse_args(namespace=Arguments())

    comm = MPI.COMM_WORLD
    PETSc.Log.begin()
    timings: dict[str, Timing] = {"dense": time_dense(args.dense, comm, 3 * args.repeats)}

    mat = synthetic(args.ni, args.nj, 5, 2)
    x, rhs = mat.createVecRight(), mat.createVecLeft()
    first, last = rhs.getOwnershipRange()
    rhs.setArray(np.cos(np.arange(first, last) * 0.37).astype(PETSc.ScalarType))  # pyright: ignore[reportArgumentType]  # petsc4py takes arrays
    timings["product"] = timed(lambda: [mat.mult(rhs, x) for _ in range(50)], comm, args.repeats, 50)
    timings["factorization"], timings["solve"], residual = time_lu(mat, rhs, x, comm, args.repeats)
    solution = norm(x)
    timings["eigenvalue"], eigenvalue, solves = time_eigenvalue(mat, rhs, comm)
    if comm.size > 1:
        one, total = np.ones(1), np.zeros(1)
        timings["allreduce"] = timed(
            lambda: [comm.Allreduce(one, total) for _ in range(1000)], comm, args.repeats, 1000
        )
        timings["exchange"] = time_exchange(comm, args.repeats)

    ranks = cast("list[Placement]", comm.allgather(placement(comm)))
    if comm.rank == 0:
        report: Report = {
            "ranks": comm.size,
            "rows": mat.getSize()[0],
            "dense": args.dense,
            "petsc_openmp": petsc_has_openmp(),
            "mpi": MPI.Get_library_version().splitlines()[0].strip("\0 "),
            "placement": ranks,
            "timings": timings,
            "residual": residual,
            "solution_norm": solution,
            "eigenvalue": [eigenvalue.real, eigenvalue.imag],
            "eigenvalue_solves": solves,
        }
        args.out.mkdir(parents=True, exist_ok=True)
        # one file per MPI world: N worlds of one rank (doc/threads.rst, srun) leave N files
        name = f"report-{socket.gethostname()}-{os.getpid()}.json"
        _ = (args.out / name).write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
