"""The checks of check_layouts.py on reports written by hand: no MPI, no PETSc.

python -m pytest tools/test
"""

import copy
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from check_layouts import (
    FAILED,
    OK,
    WARNING,
    Check,
    Layout,
    Placement,
    Report,
    Runs,
    best_of,
    default_layouts,
    diagnose,
)


def report(ranks: int, threads: int) -> Report:
    """A sound run: bound ranks, threads read, dense product perfectly faster, the rest at half of it."""
    times = {"dense": 1.0 / threads, "product": 1.0 / ranks, "solve": 1.0, "eigenvalue": 1.0,
             "factorization": 1.0 / (0.5 * (1 + ranks * threads))}  # fmt: skip
    if ranks > 1:
        times |= {"allreduce": 2e-6, "exchange": 1e-4}
    placement: list[Placement] = [
        {
            "rank": r,
            "host": "node",
            "cores": list(range(r * threads, (r + 1) * threads)),
            "openmp_threads": threads,
            "blas_threading": "OpenMP",
            "blas_threads": threads,
            "variables": {"OMP_NUM_THREADS": str(threads)},
            "math_libraries": ["/mkl/lib/libmkl_core.so.2", "/mkl/lib/libmkl_gnu_thread.so.2"],
            "mpi_libraries": ["/mpi/lib/libmpi.so.40", "/mpi/lib/libmpi_mpifh.so.40"],
            "openmp_libraries": ["/lib64/libgomp.so.1"],
        }
        for r in range(ranks)
    ]
    return {
        "ranks": ranks,
        "rows": 1000,
        "dense": 100,
        "petsc_openmp": True,
        "mpi": "Open MPI",
        "placement": placement,
        "timings": {k: {"time": t, "cores_busy": float(threads)} for k, t in times.items()},
        "residual": 1e-15,
        "solution_norm": 2.0,
        "eigenvalue": [90.0, 0.5],
        "eigenvalue_solves": 40,
        "worlds": 1,
    }


@pytest.fixture
def runs() -> Runs:
    return {Layout(r, t): report(r, t) for r, t in ((1, 1), (1, 4), (4, 1), (2, 2))}


def bad(runs: Runs) -> list[Check]:
    return [c for c in diagnose(runs) if c.status != OK]


def test_sound_runs_pass(runs: Runs) -> None:
    assert bad(runs) == []


def test_separate_mpi_worlds(runs: Runs) -> None:
    runs[Layout(4, 1)] = report(1, 1) | {"worlds": 4}  # pyright: ignore[reportArgumentType]  # a TypedDict still
    (check,) = bad(runs)
    assert check.status == FAILED and "4 separate MPI worlds" in check.text


def test_threads_on_too_few_cores(runs: Runs) -> None:
    slow = runs[Layout(1, 4)]
    slow["placement"][0]["cores"] = [0]
    slow["timings"]["dense"] = {"time": 1.0, "cores_busy": 1.0}
    checks = bad(runs)
    assert "rank 0 may use 1 core(s) for 4 threads" in checks[0].text
    assert checks[-1].status == FAILED and "see the settings" in checks[-1].text


def test_ranks_on_the_same_core(runs: Runs) -> None:
    for p in runs[Layout(4, 1)]["placement"]:
        p["cores"] = [0]
    (check,) = bad(runs)
    assert check.status == FAILED and "4 ranks x 1 threads on the 1 core(s)" in check.text


def test_same_cores_on_two_hosts_are_not_shared(runs: Runs) -> None:
    for p in runs[Layout(4, 1)]["placement"]:
        p["cores"], p["host"] = [0], f"node{p['rank']}"
    assert bad(runs) == []


def test_unbound_ranks(runs: Runs) -> None:
    for p in runs[Layout(4, 1)]["placement"]:
        p["cores"] = [0, 1, 2, 3]
    (check,) = bad(runs)
    assert check.status == WARNING and "--bind-to core" in check.text


@pytest.mark.parametrize("key", ["blas_threads", "openmp_threads"])
def test_thread_variable_not_read(runs: Runs, key: str) -> None:
    runs[Layout(1, 4)]["placement"][0][key] = 1
    (check,) = bad(runs)
    assert check.status == FAILED and "1 thread(s) per rank, not 4" in check.text


@pytest.mark.parametrize(
    ("busy", "seconds", "cause"),
    [
        (1.0, 1.0, "did not start its threads"),
        (1.0, 0.5, "something else runs"),
        (2.5, 0.9, "something else runs"),
        (4.0, 0.9, "the threads run"),
    ],
)
def test_dense_product_too_slow(runs: Runs, busy: float, seconds: float, cause: str) -> None:
    runs[Layout(1, 4)]["timings"]["dense"] = {"time": seconds, "cores_busy": busy}
    (check,) = bad(runs)
    assert check.status == FAILED and cause in check.text


def test_cores_taken_by_something_else(runs: Runs) -> None:
    runs[Layout(2, 2)]["timings"]["dense"] = {"time": 0.8, "cores_busy": 1.3}
    runs[Layout(2, 2)]["timings"]["factorization"]["time"] = 5.0
    dense, mumps = bad(runs)
    assert dense.status == WARNING and "something else runs on these cores" in dense.text
    assert mumps.status == WARNING and "something else uses" in mumps.text


def test_mumps_no_faster_is_a_warning(runs: Runs) -> None:
    runs[Layout(1, 4)]["timings"]["factorization"]["time"] = 1.0
    (check,) = bad(runs)
    assert check.status == WARNING and "too small" in check.text


@pytest.mark.parametrize("value", [2.1, float("nan")])
def test_other_solution(runs: Runs, value: float) -> None:
    runs[Layout(2, 2)]["solution_norm"] = value
    (check,) = bad(runs)
    assert check.status == FAILED and "other results than 1x1" in check.text


def test_slow_messages(runs: Runs) -> None:
    runs[Layout(4, 1)]["timings"]["allreduce"]["time"] = 4e-3
    (check,) = bad(runs)
    assert check.status == WARNING and "4000.0 us" in check.text


def test_reference_runs_differ(runs: Runs) -> None:
    slow = report(1, 1)
    slow["timings"]["dense"]["time"] = 1.5
    runs[Layout(1, 1)] = best_of(slow, runs[Layout(1, 1)])
    assert runs[Layout(1, 1)]["timings"]["dense"]["time"] == 1.0
    (check,) = bad(runs)
    assert check.status == WARNING and "differ by 50 %" in check.text


def test_reference_short_of_its_core(runs: Runs) -> None:
    runs[Layout(1, 1)]["timings"]["dense"]["cores_busy"] = 0.5
    (check,) = bad(runs)
    assert check.status == WARNING and "only 0.5 core busy" in check.text


def test_impossible_speedup(runs: Runs) -> None:
    runs[Layout(1, 1)]["timings"]["dense"]["time"] = 1.5
    (check,) = bad(runs)
    assert check.status == WARNING and "1x1 was slowed down" in check.text


def test_two_copies_of_the_blas(runs: Runs) -> None:
    runs[Layout(1, 1)]["placement"][0]["math_libraries"].append("/lib64/libopenblas.so.0")
    assert [c.status for c in bad(runs)] == [FAILED]


def test_blas_with_threads_of_its_own(runs: Runs) -> None:
    for r in runs.values():
        for p in r["placement"]:
            p["blas_threading"] = "pthreads"
    runs[Layout(1, 4)]["timings"]["factorization"]["time"] = 3.0
    install, mumps = bad(runs)
    assert install.status == WARNING and "(pthreads)" in install.text
    assert mumps.status == WARNING and "compete" in mumps.text


def test_half_threaded_install(runs: Runs) -> None:
    before = copy.deepcopy(runs)
    for r in runs.values():
        r["petsc_openmp"] = False
    (check,) = bad(runs)
    assert check.status == WARNING and "without OpenMP" in check.text
    assert bad(before) == []


def test_default_layouts() -> None:
    assert [str(x) for x in default_layouts(1, 8)] == ["1x1"]
    assert [str(x) for x in default_layouts(6, 8)] == ["1x1", "1x2", "1x4", "2x1", "4x1", "6x1", "3x2"]
    assert "6x8" in [str(x) for x in default_layouts(48, 8)]
