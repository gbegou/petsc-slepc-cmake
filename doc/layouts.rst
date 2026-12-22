Checking ranks and threads
==========================

``tools/check_layouts.py`` times one install on several layouts of MPI ranks and threads
(:doc:`threads`), and says whether they go faster as they should. When they do not, it names
the cause that it found: ranks bound to the same cores, a thread variable that is not read, a
launcher that starts separate MPI worlds. Run it on a compute node with nothing else on it, with
one task per core so that Open MPI accepts one rank on each:

.. code-block:: bash

   salloc -N 1 -n 48 -t 01:00:00
   module load petsc-slepc/socle7/3.25-complex-mkl-threads
   tools/check_layouts.py                        # the default layouts, on every core
   tools/check_layouts.py --layouts 48x1 12x4    # ranks x threads: these, and 1x1
   tools/check_layouts.py -n                     # print the commands only

It needs the Python of the install, with petsc4py, slepc4py, mpi4py and numpy, and Open MPI's
``mpirun``. The exit code is 0 when no check failed (warnings allowed), 1 when one failed, 2 when
the layout 1x1 could not run.

Layouts and times
-----------------

A layout is written ranks x threads. The default ones are

* ``1x1``, the reference, run first and again last, the faster of the two being kept;
* ``1x2``, ``1x4``... up to ``--max-threads`` (8): the threads alone;
* ``2x1``, ``4x1``... up to one rank per core: the ranks alone;
* the layouts of several threads per rank that fill the cores, such as ``12x4`` on 48 cores.

Each starts ``tools/layout_bench.py`` with ``mpirun --map-by slot:PE=<threads> --bind-to core`` and
the three thread variables at the number of threads. That program times, as the best of several
repeats on the slowest rank:

.. list-table::
   :header-rows: 1

   * - Column
     - Work
     - Expected
   * - ``dense``
     - product of two dense complex matrices (``zgemm``), one product per rank at the same time
     - faster with threads; the same on any number of ranks
   * - ``product``
     - the sparse matrix of ``lu_bench.py`` (:doc:`benchmark`) times a vector, PETSc's own loops
     - faster with ranks only, until the memory of the node limits it
   * - ``factorization``, ``solve``
     - MUMPS's numerical factorization of that matrix, and a solve with it
     - faster with both, less than in proportion
   * - ``eigenvalue``
     - one eigenvalue by SLEPc's shift-invert: a factorization, then solves
     - as the two above
   * - ``sum``, ``GB/s``
     - one number summed over the ranks; 1 MiB passed from each rank to the next
     - microseconds within a node

``busy`` is the processor time of a rank over the elapsed time during its dense product: the
number of its threads at work. A thread that waits by spinning counts as working.

Checks
------

A check is ``ok``, a ``WARNING`` or ``FAILED``. The settings and the dense product fail, because
they depend on the installation and the launch only. The times of the sparse work and of the
messages also depend on the matrix and on the node, and only give warnings.

.. list-table::
   :header-rows: 1

   * - Check
     - Limit
     - Usual cause
   * - one MPI world of all the ranks
     - ``FAILED``
     - a launcher that is not the MPI library's own, such as ``srun`` (:doc:`threads`)
   * - a core for each thread, none for two ranks
     - ``FAILED``; ``WARNING`` when the ranks are only left unbound
     - missing ``--map-by slot:PE=T --bind-to core``, or too small an allocation
   * - threads that OpenMP and the BLAS say they will start
     - ``FAILED``
     - a variable not passed by ``mpirun -x``, or set again by a module or a script
   * - one BLAS, one MPI and one OpenMP runtime loaded
     - ``FAILED``
     - a module loaded after the build, mixed ``LD_LIBRARY_PATH`` (:doc:`blas`)
   * - PETSc, MUMPS and the BLAS all threaded, or all sequential
     - ``WARNING``
     - an install with only one of the two threaded (:doc:`build`)
   * - MUMPS's threads and those of the BLAS from one library, OpenMP
     - ``WARNING``
     - OpenBLAS's pthreads build under a threaded MUMPS (:doc:`threads`)
   * - same solution and eigenvalue as on ``1x1``
     - ``FAILED`` beyond :math:`10^{-8}`
     - an installation problem: the layout must not change the results
   * - two runs of ``1x1``
     - ``WARNING`` beyond 15 %, or when a thread goes 1.2 times faster than ``1x1``
     - a node in use, which makes every speedup wrong
   * - dense product's speed per thread, over ``1x1``'s
     - ``FAILED`` under 0.6 (``--dense-efficiency``)
     - the threads do not start, or share their cores: the line says which
   * - cores busy per thread in the dense product
     - ``WARNING`` under 0.75
     - other processes on the cores
   * - MUMPS's factorization, sparse product
     - ``WARNING`` under 1.1 times the speed of ``1x1``
     - a matrix too small for so many cores: raise ``--ni`` and ``--nj``
   * - sum over the ranks
     - ``WARNING`` beyond 500 µs
     - ranks that wait for a core, or a slow network

These limits are choices, checked on a virtual machine of 4 cores only. On a node of many cores
the clock drops when all of them work with vector instructions, and a sound layout may come
closer to 0.6.

A sequential install has no threads to time: the layouts with more than one are skipped.

Example
-------

A threaded MKL install on a virtual machine of 4 cores, with nothing else running (46,080 unknowns,
82 s for the seven runs; times in ms, the speed over ``1x1``'s in brackets, some columns left
out). Every check passed:

.. code-block:: text

   ranks x threads              dense            product      factorization   busy  sum [us]
               1x1     156.10 ( 1.00)      13.80 ( 1.00)    1702.89 ( 1.00)    1.0
               1x2      77.87 ( 2.00)      13.04 ( 1.06)    1171.47 ( 1.45)    2.0
               1x4      54.65 ( 2.86)      12.27 ( 1.13)     683.46 ( 2.49)    3.6
               2x1     156.47 ( 1.00)       6.57 ( 2.10)    1104.08 ( 1.54)    1.0       1.0
               4x1     164.62 ( 0.95)       3.93 ( 3.52)     677.08 ( 2.52)    1.0       2.3
               2x2      79.40 ( 1.97)       6.90 ( 2.00)     741.08 ( 2.30)    2.0       1.3

There, 4 threads and 4 ranks speed MUMPS up alike, and the sparse product gains from the ranks
only. Layouts made wrong on purpose on the same machine gave, for instance:

.. code-block:: text

   FAILED      4x1  4 ranks asked, 4 separate MPI worlds of 1 started, each doing the whole work: ...
   FAILED      1x4  rank 0 may use 1 core(s) for 4 threads (1 of 1 rank(s) so): bind each rank ...
   FAILED      1x4  BLAS: 1 thread(s) per rank, not 4. The ranks have OMP_NUM_THREADS=4 MKL_NUM_THREADS=1 ...

Options
-------

Layouts
   ``--cores N`` cores to fill (default: those that the process may use), ``--max-threads N``
   (8), ``--layouts RxT...`` in place of the default ones.
Work
   ``--ni N`` and ``--nj N`` cells of the sparse matrix (96 x 96, five unknowns each),
   ``--dense N`` size of the dense matrices (1200), ``--repeats N`` (3).
Launch
   ``--mpirun CMD`` (default ``mpirun``, other options allowed in it), ``--binding OPTIONS`` with
   ``{threads}`` for the number of threads, ``--timeout SECONDS`` of one layout (900). Give the
   binding options of a job script to check that script's layout.
Output
   ``--out DIR`` for the reports and logs of the runs (default ``layouts``), ``-n`` or
   ``--dry-run``.
