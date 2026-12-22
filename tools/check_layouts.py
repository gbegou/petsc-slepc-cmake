#!/usr/bin/env python3
"""Check that MPI ranks and threads speed PETSc and SLEPc up as they should, and say why when not.

Runs ``layout_bench.py`` on several layouts of ranks x threads, one after the other: one rank alone,
one rank with more threads, more ranks of one thread, ranks x threads that fill the cores, and one rank
alone again, since every speedup rests on its time. Then it prints the times, the speedups and a list of checks. Load the install's modulefile first (python3 needs
petsc4py, slepc4py, mpi4py and numpy), on a compute node with nothing else running, with Open MPI::

    tools/check_layouts.py                        # every core of the node
    tools/check_layouts.py --layouts 48x1 12x4    # these, and 1x1
    tools/check_layouts.py -n                     # print the commands only

Two kinds of checks. The settings (ranks in one MPI world, cores bound, threads read by the libraries,
one BLAS and one MPI loaded, same results on every layout) and the dense products, which depend on
nothing but the cores, are ``FAILED`` when wrong. The times of MUMPS, of the sparse product and of the
messages depend on the matrix and on the node: they only give a ``WARNING``. The exit code is 1 when a
check failed, 2 when the runs could not be made. See doc/threads.rst.
"""

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import time
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import NotRequired, TypedDict, cast, override

THREAD_VARIABLES = (
    "OMP_NUM_THREADS",
    "MKL_NUM_THREADS",
    "OPENBLAS_NUM_THREADS",
    # not set by this script, but they change the threads or their cores
    "OMP_THREAD_LIMIT",
    "OMP_DYNAMIC",
    "OMP_PROC_BIND",
    "OMP_PLACES",
    "OMP_WAIT_POLICY",
    "GOMP_CPU_AFFINITY",
    "MKL_DYNAMIC",
    "MKL_DOMAIN_NUM_THREADS",
    "GOTO_NUM_THREADS",
)
OK, WARNING, FAILED, SKIPPED = "ok", "WARNING", "FAILED", "skipped"

DENSE_EFFICIENCY = 0.6
"""Least share of the ideal speed of the dense products: speedup / threads, and the speed of a rank
among others / alone. Below 1 on a sound node: the clock drops when all the cores work."""
SPARSE_SPEEDUP = 1.1
"""Least speedup of MUMPS's factorization, and of the sparse product, worth more cores."""
ALLREDUCE_LIMIT = 5e-4
"""Longest sum of one number over the ranks [s]: microseconds in a node, tens between nodes, and
milliseconds when ranks wait for a core."""
REFERENCE_SPREAD = 0.15
"""Largest difference between the dense products of 1x1's two runs, the first and the last."""
IMPOSSIBLE_SPEEDUP = 1.2
"""Largest speedup / threads of the dense product: beyond, the reference was slowed down."""
SETTINGS = "see the settings of this layout above"
BUSY_CORES = 0.75
"""Least share of the threads at work during a dense product."""


class Placement(TypedDict):
    """Where a rank runs, and with what."""

    rank: int
    host: str
    cores: list[int]
    openmp_threads: int | None
    blas_threading: str | None
    """``sequential``, ``OpenMP``, ``pthreads``, ``TBB``, or None when unknown."""
    blas_threads: int | None
    variables: dict[str, str]
    math_libraries: list[str]
    mpi_libraries: list[str]
    openmp_libraries: list[str]


class Timing(TypedDict):
    """The slowest rank's time [s], and the least processor time over elapsed time of the ranks."""

    time: float
    cores_busy: float


class Report(TypedDict):
    """What ``layout_bench.py`` writes."""

    ranks: int
    rows: int
    dense: int
    petsc_openmp: bool
    mpi: str
    placement: list[Placement]
    timings: dict[str, Timing]
    residual: float
    solution_norm: float
    eigenvalue: list[float]
    eigenvalue_solves: int
    worlds: NotRequired[int]
    """The MPI worlds the launcher started (added by this script): 1, or the ranks did not meet."""
    spread: NotRequired[float]
    """1x1 only (added by this script): how much its two runs differ, dense product's slower / faster - 1."""


@dataclass(frozen=True, order=True)
class Layout:
    """MPI ranks x threads per rank."""

    ranks: int
    threads: int

    @override
    def __str__(self) -> str:
        return f"{self.ranks}x{self.threads}"


@dataclass(frozen=True)
class Check:
    """One line of the diagnosis."""

    status: str
    layout: str
    text: str


type Runs = dict[Layout, Report]
ONE = Layout(1, 1)


def physical_cores(cpus: set[int]) -> list[int]:
    """The physical cores of these logical CPUs, each named by its first hardware thread."""
    cores: set[int] = set()
    for cpu in cpus:
        siblings = Path(f"/sys/devices/system/cpu/cpu{cpu}/topology/thread_siblings_list")
        first = re.match(r"\d+", siblings.read_text()) if siblings.exists() else None
        cores.add(int(first.group()) if first else cpu)
    return sorted(cores)


def busy_cores(seconds: float) -> float:
    """The logical CPUs of this process that work now, whoever uses them: a mean over ``seconds``."""
    mine = os.sched_getaffinity(0)

    def used() -> float:
        ticks = 0
        for line in Path("/proc/stat").read_text().splitlines():
            match = re.match(r"cpu(\d+) (.*)", line)
            if match and int(match[1]) in mine:
                user, nice, system = map(int, match[2].split()[:3])
                ticks += user + nice + system
        return ticks / os.sysconf("SC_CLK_TCK")

    before, start = used(), time.perf_counter()
    time.sleep(seconds)
    return (used() - before) / (time.perf_counter() - start)


def powers_of_two(limit: int) -> list[int]:
    """2, 4, 8... up to ``limit``."""
    return [2**k for k in range(1, limit.bit_length()) if 2**k <= limit]


def default_layouts(cores: int, max_threads: int) -> list[Layout]:
    """One rank alone, then with threads; ranks of one thread; ranks x threads on all the cores."""
    threads = [t for t in powers_of_two(min(cores, max_threads))]
    layouts = [ONE] + [Layout(1, t) for t in threads]
    layouts += [Layout(r, 1) for r in [*powers_of_two(cores), cores]]
    layouts += [Layout(cores // t, t) for t in threads if cores % t == 0]
    return list(dict.fromkeys(layouts))


def names(paths: list[str]) -> str:
    return ", ".join(sorted({Path(p).name for p in paths}))


def blas_libraries(rank: Placement) -> dict[str, set[str]]:
    """The implementations of the BLAS in a rank, and the files of each."""
    kinds: dict[str, set[str]] = {}
    for path in rank["math_libraries"]:
        name = Path(path).name
        for kind, pattern in (("MKL", r"mkl_(core|rt)"), ("OpenBLAS", "openblas"), ("BLIS", "blis")):
            if re.search(pattern, name):
                kinds.setdefault(kind, set()).add(str(Path(path).parent))
    return kinds


# ---- settings ---------------------------------------------------------------------------


def check_world(layout: Layout, report: Report) -> list[Check]:
    if report["ranks"] == layout.ranks and report.get("worlds", 1) == 1:
        return []
    return [Check(FAILED, str(layout),
                  f"{layout.ranks} ranks asked, {report.get('worlds', 1)} separate MPI worlds of {report['ranks']} "
                  + "started, each doing the whole work: the launcher is not that of the MPI library of mpi4py "
                  + f"and PETSc ({report['mpi']}). Start with that library's own mpirun")]  # fmt: skip


def check_cores(layout: Layout, report: Report) -> list[Check]:
    """Enough cores for the threads of each rank, and no core for two ranks."""
    checks: list[Check] = []
    short = [p for p in report["placement"] if len(p["cores"]) < layout.threads]
    if short:
        checks.append(Check(FAILED, str(layout),
                            f"rank {short[0]['rank']} may use {len(short[0]['cores'])} core(s) for {layout.threads} "
                            + f"threads ({len(short)} of {layout.ranks} rank(s) so): bind each rank to its threads' cores, "
                            + f"mpirun --map-by slot:PE={layout.threads} --bind-to core"))  # fmt: skip
    for host in sorted({p["host"] for p in report["placement"]}):
        ranks = [p for p in report["placement"] if p["host"] == host]
        used = Counter(core for p in ranks for core in p["cores"])
        needed = len(ranks) * layout.threads
        if len(used) < needed and not short:
            checks.append(Check(FAILED, str(layout),
                                f"{len(ranks)} ranks x {layout.threads} threads on the {len(used)} core(s) that they "
                                + f"may use of {host}: ask for more cores, or fewer ranks or threads"))  # fmt: skip
        elif max(used.values()) > 1 and not short:
            shared = sorted(core for core, count in used.items() if count > 1)
            checks.append(Check(WARNING, str(layout),
                                f"ranks not bound to cores of their own ({len(shared)} core(s) of {host} open to "
                                + "several ranks): the system may move them, add --bind-to core"))  # fmt: skip
    return checks


def check_threads(layout: Layout, report: Report) -> list[Check]:
    """The number of threads that the libraries will start, as they say themselves."""
    checks: list[Check] = []
    rank = report["placement"][0]
    counts = (("OpenMP (MUMPS, PETSc)", [p["openmp_threads"] for p in report["placement"]], report["petsc_openmp"]),
              ("BLAS", [p["blas_threads"] for p in report["placement"]], rank["blas_threading"] != "sequential"))  # fmt: skip
    for library, threads, threaded in counts:
        found = {n for n in threads if n is not None}
        if threaded and found - {layout.threads}:
            variables = " ".join(f"{k}={v}" for k, v in rank["variables"].items())
            checks.append(Check(FAILED, str(layout),
                                f"{library}: {'/'.join(map(str, sorted(found)))} thread(s) per rank, "
                                + f"not {layout.threads}. The ranks have {variables or 'no thread variable'}: "
                                + "one is not passed (mpirun -x), or something overrides it"))  # fmt: skip
    return checks


def blas_competes(report: Report) -> bool:
    """Whether MUMPS's threads and those of the BLAS come from two libraries."""
    return report["petsc_openmp"] and report["placement"][0]["blas_threading"] in ("pthreads", "TBB")


def check_libraries(report: Report) -> list[Check]:
    """What the install can do, and one library of each kind."""
    rank = report["placement"][0]
    checks: list[Check] = []
    blas = blas_libraries(rank)
    copies = sum(len(d) for d in blas.values())
    if copies > 1:
        checks.append(Check(FAILED, "all", "several BLAS in one process: "
                            + "; ".join(f"{k} in {', '.join(sorted(d))}" for k, d in blas.items())))  # fmt: skip
    elif not blas:
        checks.append(Check(WARNING, "all", "no optimized BLAS recognized (MKL, OpenBLAS, BLIS): "
                            + f"loaded {names(rank['math_libraries'])} (doc/blas.rst)"))  # fmt: skip
    else:
        checks.append(Check(OK, "all", f"one BLAS: {next(iter(blas))}"))
    for kind, paths in (("MPI", [p for p in rank["mpi_libraries"] if re.match(r"lib(mpi|mpich)\.", Path(p).name)]),
                        ("OpenMP runtime", rank["openmp_libraries"])):  # fmt: skip
        if len(paths) > 1:
            checks.append(Check(FAILED, "all", f"several copies of the {kind} in one process: {', '.join(paths)}"))
    threading = rank["blas_threading"]
    threaded = threading != "sequential"
    if blas_competes(report):
        checks.append(Check(WARNING, "all", f"MUMPS has OpenMP's threads and the BLAS its own ({threading}): with several "
                            + "threads per rank the two sets compete, and MUMPS can be slower than on one. Take a BLAS "
                            + "threaded by OpenMP (OpenBLAS's OpenMP build, MKL's gnu_thread)"))  # fmt: skip
    elif threading == "OpenMP" and report["petsc_openmp"]:
        checks.append(Check(OK, "all", "threaded install: PETSc and MUMPS with OpenMP, threaded BLAS"))
    elif threading is None:
        checks.append(Check(WARNING, "all", "cannot tell whether the BLAS is threaded: "
                            + f"loaded {names(rank['math_libraries'])}"))  # fmt: skip
    elif threaded != report["petsc_openmp"]:
        which = ("the BLAS is threaded, but PETSc and MUMPS were built without OpenMP" if threaded else
                 "PETSc and MUMPS were built with OpenMP, but the BLAS is sequential")  # fmt: skip
        checks.append(Check(WARNING, "all", f"half-threaded install: {which} (doc/build.rst, --threads)"))
    else:
        checks.append(Check(OK, "all", "sequential install: one thread per rank whatever the variables say"))
    return checks


def check_results(runs: Runs) -> list[Check]:
    """The same solution and eigenvalue on every layout."""
    reference = runs[ONE]
    checks: list[Check] = []
    worst = 0.0
    for layout, report in runs.items():
        solution = abs(report["solution_norm"] / reference["solution_norm"] - 1.0)
        value, expected = complex(*report["eigenvalue"]), complex(*reference["eigenvalue"])
        difference = max(solution, abs(value / expected - 1.0), report["residual"])
        worst = max(worst, difference)
        if not difference < 1e-8:  # NaN fails too
            checks.append(Check(FAILED, str(layout),
                                f"other results than 1x1: residual {report['residual']:.1e}, solution's norm off by "
                                + f"{solution:.1e}, eigenvalue {value:.8g} for {expected:.8g}"))  # fmt: skip
    return checks or [Check(OK, "all", f"same solution and eigenvalue on every layout (to {worst:.0e})")]


# ---- times ------------------------------------------------------------------------------


def speedup(runs: Runs, layout: Layout, what: str) -> float:
    return runs[ONE]["timings"][what]["time"] / runs[layout]["timings"][what]["time"]


def settings_wrong(layout: Layout, report: Report) -> bool:
    """Whether a check of the settings failed, which explains the times."""
    return any(c.status == FAILED for c in check_cores(layout, report) + check_threads(layout, report))


def short_of_cores(layout: Layout, report: Report) -> bool:
    """Whether the dense products, which wait for nothing, kept fewer cores busy than they have threads."""
    return report["timings"]["dense"]["cores_busy"] < BUSY_CORES * layout.threads


def explain_dense(layout: Layout, report: Report, gain: float) -> str:
    """Why the dense products of a layout are slow, from the cores that were busy."""
    busy = report["timings"]["dense"]["cores_busy"]
    if settings_wrong(layout, report):
        return SETTINGS
    if layout.threads > 1 and max(busy, gain) < 1.2:
        return f"{busy:.1f} core busy per rank: the BLAS did not start its threads, or something else uses the cores"
    if short_of_cores(layout, report):
        return (f"{busy:.1f} core(s) busy per rank for {layout.threads} thread(s): "
                + "something else runs on these cores, or a limit (cgroup, container) holds the processes back")  # fmt: skip
    return (f"{busy:.1f} core(s) busy per rank, so the threads run but slowly: hardware threads counted as cores, "
            + "a clock that drops, or products too small for so many threads (--dense)")  # fmt: skip


def check_reference(runs: Runs) -> list[Check]:
    """The time of 1x1, which all the speedups rest on: too long, it hides a layout that is slow."""
    spread = runs[ONE].get("spread", 0.0)
    best = max(speedup(runs, layout, "dense") / layout.threads for layout in runs)
    if spread > REFERENCE_SPREAD:
        return [Check(WARNING, str(ONE), f"the first and the last runs of 1x1 differ by {100 * spread:.0f} % (dense "
                      + "product; the faster one is kept): something else runs on the node, or its clock varies. "
                      + "The speedups are no better known than that")]  # fmt: skip
    if short_of_cores(ONE, runs[ONE]):
        return [Check(WARNING, str(ONE), f"only {runs[ONE]['timings']['dense']['cores_busy']:.1f} core busy: something "
                      + "else runs on its core, 1x1 was slowed down, and the speedups are too high")]  # fmt: skip
    if best > IMPOSSIBLE_SPEEDUP:
        return [Check(WARNING, str(ONE), f"a dense product runs {best:.2f} x faster per thread than 1x1's, which cannot "
                      + "be: 1x1 was slowed down, and the speedups are too high. Run again on an idle node")]  # fmt: skip
    return [Check(OK, str(ONE), "the times of reference are steady")]


def check_dense(runs: Runs, limit: float) -> list[Check]:
    """The BLAS: faster with threads, and as fast on every rank as on one alone."""
    checks: list[Check] = []
    for layout in runs:
        if layout == ONE:
            continue
        gain = speedup(runs, layout, "dense")
        share = gain / layout.threads
        if layout.threads == 1:
            text = f"dense product: each of the {layout.ranks} ranks at {gain:.2f} x the speed of one alone"
        else:
            text = f"dense product: {gain:.2f} x the speed of one thread" + (
                ", on every rank at the same time" if layout.ranks > 1 else ""
            )
        if share >= limit and short_of_cores(layout, runs[layout]) and not settings_wrong(layout, runs[layout]):
            checks.append(Check(WARNING, str(layout), f"{text}, but {explain_dense(layout, runs[layout], gain)}"))
        elif share >= limit:
            checks.append(Check(OK, str(layout), text))
        else:
            checks.append(Check(FAILED, str(layout), f"{text}, under {limit:g} x {layout.threads}: "
                                + explain_dense(layout, runs[layout], gain)))  # fmt: skip
    return checks


def check_mumps(runs: Runs) -> list[Check]:
    """MUMPS: faster with threads, with ranks, and with both."""
    checks: list[Check] = []
    for layout in runs:
        if layout == ONE:
            continue
        gain = speedup(runs, layout, "factorization")
        text = f"MUMPS's factorization: {gain:.2f} x the speed of 1x1"
        if gain >= SPARSE_SPEEDUP:
            checks.append(Check(OK, str(layout), text))
        else:
            if settings_wrong(layout, runs[layout]):
                reason = SETTINGS
            elif short_of_cores(layout, runs[layout]):
                reason = "its threads wait for cores that something else uses"
            elif layout.threads > 1 and blas_competes(runs[layout]):
                reason = "its threads compete with those of the BLAS, see above"
            elif layout.threads > 1:
                reason = "if its dense product is fast, this matrix is too small for the threads (--ni, --nj)"
            else:
                reason = "this matrix is too small for these ranks (--ni, --nj)"
            checks.append(Check(WARNING, str(layout), f"{text}: {reason}"))
    return checks


def check_product(runs: Runs) -> list[Check]:
    """PETSc's own loops: faster with ranks (they have one thread)."""
    checks: list[Check] = []
    for layout in runs:
        if layout.ranks == 1 or layout.threads > 1:
            continue
        gain = speedup(runs, layout, "product")
        text = f"sparse product: {gain:.2f} x the speed of 1x1"
        if gain >= SPARSE_SPEEDUP:
            checks.append(Check(OK, str(layout), text))
        else:
            reason = "limited by the memory or by the messages, or a matrix too small for these ranks (--ni, --nj)"
            if settings_wrong(layout, runs[layout]):
                reason = SETTINGS
            checks.append(Check(WARNING, str(layout), f"{text}: {reason}"))
    return checks


def check_messages(runs: Runs) -> list[Check]:
    checks: list[Check] = []
    for layout, report in runs.items():
        if "allreduce" not in report["timings"]:
            continue
        latency = report["timings"]["allreduce"]["time"]
        text = f"sum over the ranks: {latency * 1e6:.1f} us"
        if latency <= ALLREDUCE_LIMIT:
            checks.append(Check(OK, str(layout), text))
        else:
            checks.append(Check(WARNING, str(layout), f"{text}: ranks waiting for a core, or a slow network "
                                + "(TCP in place of the cluster's)"))  # fmt: skip
    return checks


def diagnose(runs: Runs, dense_efficiency: float = DENSE_EFFICIENCY) -> list[Check]:
    """All the checks of these runs, 1x1 among them. A layout whose ranks did not meet in one MPI world
    is only checked for that: its times are those of other work."""
    checks = check_libraries(runs[ONE])
    split: list[Check] = []
    sound: Runs = {}
    for layout, report in runs.items():
        wrong = check_world(layout, report)
        split += wrong
        if not wrong:
            sound[layout] = report
    checks += split
    settings = [c for layout, report in sound.items()
                for c in (*check_cores(layout, report), *check_threads(layout, report))]  # fmt: skip
    if not split and not settings:
        settings = [Check(OK, "all", "ranks, cores and threads are those asked for")]
    checks += settings
    if ONE not in sound:
        return checks
    checks += check_results(sound)
    checks += check_reference(sound)
    checks += check_dense(sound, dense_efficiency)
    checks += check_mumps(sound) + check_product(sound) + check_messages(sound)
    return checks


# ---- runs -------------------------------------------------------------------------------


class Arguments(argparse.Namespace):
    """The command line (typed)."""

    cores: int | None = None
    max_threads: int = 8
    layouts: list[str] | None = None
    ni: int = 96
    nj: int = 96
    dense: int = 1200
    repeats: int = 3
    dense_efficiency: float = DENSE_EFFICIENCY
    mpirun: str = "mpirun"
    binding: str = "--map-by slot:PE={threads} --bind-to core"
    timeout: float = 900.0
    out: Path = Path("layouts")
    dry_run: bool = False


def parse_layout(text: str) -> Layout:
    match = re.fullmatch(r"([1-9]\d*)x([1-9]\d*)", text)
    if match is None:
        print(f"check_layouts.py: a layout is RANKSxTHREADS, such as 12x4, not '{text}'", file=sys.stderr)
        raise SystemExit(2)
    return Layout(int(match[1]), int(match[2]))


def command(layout: Layout, args: Arguments, out: Path) -> tuple[list[str], dict[str, str]]:
    """The command of a layout and its thread variables."""
    variables = {name: str(layout.threads) for name in THREAD_VARIABLES[:3]}
    words = [*shlex.split(args.mpirun), "-np", str(layout.ranks)]
    words += shlex.split(args.binding.replace("{threads}", str(layout.threads)))
    for name in variables:
        words += ["-x", name]
    bench = Path(__file__).resolve().with_name("layout_bench.py")
    words += [sys.executable, str(bench), "--ni", str(args.ni), "--nj", str(args.nj), "--dense", str(args.dense)]
    words += ["--repeats", str(args.repeats), "--out", str(out)]
    return words, variables


def run(layout: Layout, args: Arguments) -> Report | str:
    """The report of a layout, or why there is none."""
    out = args.out.resolve() / str(layout)
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("report-*.json"):
        old.unlink()
    words, variables = command(layout, args, out)
    log = out / "run.log"
    with log.open("w") as stream:
        try:
            done = subprocess.run(words, check=False, env=os.environ | variables, stdout=stream,
                                  stderr=subprocess.STDOUT, timeout=args.timeout)  # fmt: skip
        except subprocess.TimeoutExpired:
            return f"stopped after {args.timeout:g} s (--timeout): see {log}"
        except OSError as error:
            return f"cannot start {words[0]}: {error.strerror}"
    reports = sorted(out.glob("report-*.json"))
    if done.returncode != 0 or not reports:
        lines = [line for line in log.read_text(errors="replace").splitlines() if line.strip(" -")]
        return f"the run failed (exit code {done.returncode}), see {log}\n    " + "\n    ".join(lines[-6:])
    report = cast(Report, json.loads(reports[0].read_text()))
    report["worlds"] = len(reports)
    return report


def best_of(first: Report, last: Report) -> Report:
    """The two runs of 1x1 in one: the best time of each kind."""
    dense = sorted(r["timings"]["dense"]["time"] for r in (first, last))
    timings = {k: min(t, last["timings"][k], key=lambda x: x["time"]) for k, t in first["timings"].items()}
    return {**first, "timings": timings, "spread": dense[1] / dense[0] - 1.0}


def print_table(runs: Runs) -> None:
    """The times of each layout, and the speedups over 1x1."""
    columns = ("dense", "product", "factorization", "solve", "eigenvalue")
    print("\nTimes [ms], in brackets the speed over 1x1's. Dense: one product per rank; the others: one")
    print("matrix shared out among the ranks. Busy: cores at work per rank in the dense product.\n")
    print(f"{'ranks x threads':>15s}" + "".join(f"{c:>19s}" for c in columns)
          + f"{'busy':>7s}{'sum [us]':>10s}{'GB/s':>7s}")  # fmt: skip
    for layout, report in runs.items():
        times = report["timings"]
        row = f"{layout!s:>15s}"
        for column in columns:
            row += f"{times[column]['time'] * 1e3:11.2f} ({speedup(runs, layout, column):5.2f})"
        row += f"{times['dense']['cores_busy']:7.1f}"
        if "allreduce" in times:
            row += f"{times['allreduce']['time'] * 1e6:10.1f}{2**20 / times['exchange']['time'] / 1e9:7.1f}"
        print(row)


def main() -> int:
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("::")[0],
                                     formatter_class=argparse.RawDescriptionHelpFormatter)  # fmt: skip
    _ = parser.add_argument("--cores", type=int, help="cores to fill (default: those this process may use)")
    _ = parser.add_argument("--max-threads", type=int, help="most threads per rank in the default layouts (8)")
    _ = parser.add_argument("--layouts", nargs="+", metavar="RxT", help="ranks x threads, in place of the default ones")
    _ = parser.add_argument("--ni", type=int, help="cells of the synthetic grid along i (96; 5 unknowns each)")
    _ = parser.add_argument("--nj", type=int, help="... along j (96)")
    _ = parser.add_argument("--dense", type=int, help="size of the dense matrices (1200)")
    _ = parser.add_argument("--repeats", type=int, help="runs of each timing, the best kept (3)")
    _ = parser.add_argument("--dense-efficiency", type=float,
                            help=f"least speedup / threads of the dense product ({DENSE_EFFICIENCY})")  # fmt: skip
    _ = parser.add_argument("--mpirun", help="Open MPI's launcher, with other options if any (mpirun)")
    _ = parser.add_argument("--binding", help="the binding options, {threads} replaced (%(default)s)",
                            default=Arguments.binding)  # fmt: skip
    _ = parser.add_argument("--timeout", type=float, help="longest time of one layout [s] (900)")
    _ = parser.add_argument("--out", type=Path, help="directory of the reports and logs (layouts)")
    _ = parser.add_argument("-n", "--dry-run", action="store_true", help="print the commands, run nothing")
    args = parser.parse_args(namespace=Arguments())

    here = len(physical_cores(os.sched_getaffinity(0)))
    cores = args.cores or here
    for name in ("cores", "max_threads", "ni", "nj", "dense", "repeats"):
        value = cast("int | None", getattr(args, name))
        if value is not None and value < 1:
            parser.error(f"--{name.replace('_', '-')} must be a positive number, not {value}")
    if args.layouts:
        layouts = list(dict.fromkeys([ONE, *map(parse_layout, args.layouts)]))
    else:
        layouts = default_layouts(cores, min(args.max_threads, here))

    print(f"cores: {cores}; layouts (ranks x threads): {' '.join(map(str, layouts))}")
    if args.dry_run:
        for layout in layouts:
            words, variables = command(layout, args, args.out.resolve() / str(layout))
            print("+", *(f"{k}={v}" for k, v in variables.items()), shlex.join(words))
        return 0

    checks: list[Check] = []
    busy = busy_cores(1.0)
    if busy > 0.1 * here:
        checks.append(Check(WARNING, "all", f"other processes kept {busy:.1f} of the {here} cores busy just before the "
                            + "first run: the times depend on them"))  # fmt: skip
    runs: Runs = {}
    for layout in layouts:
        if layout.threads > 1 and ONE in runs:
            first = runs[ONE]
            if first["placement"][0]["blas_threading"] == "sequential" and not first["petsc_openmp"]:
                checks.append(Check(SKIPPED, str(layout), "a sequential install has no threads to time"))
                continue
        print(f"running {layout} ...", flush=True)
        result = run(layout, args)
        if isinstance(result, str):
            print(f"  {result}", file=sys.stderr)
            checks.append(Check(FAILED, str(layout), result.splitlines()[0]))
            if layout == ONE:
                return 2
        else:
            runs[layout] = result

    if len(runs) > 1:
        print(f"running {ONE} again ...", flush=True)
        last = run(ONE, args)
        if isinstance(last, str):
            checks.append(Check(FAILED, str(ONE), f"second run: {last.splitlines()[0]}"))
        else:
            runs[ONE] = best_of(runs[ONE], last)

    print(f"\n{runs[ONE]['rows']} unknowns, dense products of size {runs[ONE]['dense']}; {runs[ONE]['mpi']}")
    print_table({k: v for k, v in runs.items() if not check_world(k, v)})
    checks = diagnose(runs, args.dense_efficiency) + checks
    print()
    for check in checks:
        print(f"{check.status:8s} {check.layout:>6s}  {check.text}")
    count = Counter(c.status for c in checks)
    print(f"\n{count[OK]} ok, {count[WARNING]} warning(s), {count[FAILED]} failed, {count[SKIPPED]} skipped"
          + f"; reports in {args.out.resolve()}")  # fmt: skip
    return 1 if count[FAILED] else 0


if __name__ == "__main__":
    sys.exit(main())
