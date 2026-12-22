MPI ranks and threads
=====================

A run has two levels of parallelism. The MPI ranks share out the work: each rank is a process
with its parts of the mesh and its rows of the matrices, and every step of a run is split among
them. Inside a rank, a project's own code (kernels, iterations, PETSc's vectors and matrix
products) runs on one thread. Only the libraries may start more: MUMPS, when built with OpenMP,
and the BLAS under it, during the factorizations and the solves.

.. figure:: _static/diagrams/threads_levels.svg
   :alt: Two layouts of a 48-core node: 48 ranks of one core each, or 12 ranks bound to 4
         cores each. Inside a rank, a project's code runs on one thread, MUMPS and the BLAS on
         T threads in a factorization or a solve.
   :width: 100%

   Two layouts of a 48-core node.

The build script makes a threaded install by default (MKL's threaded layer, PETSc and MUMPS
with OpenMP, :doc:`build`). The thread variables say how many threads. A sequential install
(``--no-threads``) ignores them: one thread per rank, whatever they say.

Thread variables
----------------

Each library reads its own variable:

.. figure:: _static/diagrams/threads_variables.svg
   :alt: OMP_NUM_THREADS is read by MUMPS and PETSc; MKL's threaded layer reads
         MKL_NUM_THREADS, else OMP_NUM_THREADS; OpenBLAS built with pthreads reads
         OPENBLAS_NUM_THREADS, else OMP_NUM_THREADS; built with OpenMP, OMP_NUM_THREADS only; a sequential BLAS reads none.
   :width: 100%

   Thread variables and their readers.

.. list-table::
   :header-rows: 1

   * - Library
     - Reads first
     - Reads when the first is unset
   * - MUMPS and PETSc (OpenMP)
     - ``OMP_NUM_THREADS``
     -
   * - MKL, threaded layer (``mkl_gnu_thread``)
     - ``MKL_NUM_THREADS``
     - ``OMP_NUM_THREADS``
   * - OpenBLAS, pthreads build
     - ``OPENBLAS_NUM_THREADS``
     - ``OMP_NUM_THREADS``
   * - OpenBLAS, OpenMP build (measured on 0.3.26)
     - ``OMP_NUM_THREADS``
     -
   * - a sequential BLAS (``mkl_sequential``, the reference BLAS)
     - none
     -

With several threads per rank, take the OpenMP build of OpenBLAS. MUMPS calls the BLAS from OpenMP
threads, and a pthreads build adds threads of its own that compete with them: with the same
threaded PETSc and OpenBLAS 0.3.26, on 20,480 unknowns and a virtual machine of 4 cores, 4
threads made MUMPS's factorization 2.8 times faster than one with the OpenMP build, and 2.9 times
slower with the pthreads build. A distribution may switch from one to the other when a package is
installed (seen on Ubuntu, with its alternatives for ``libopenblas.so.0``).

Hence the three variables, set to the same number. ``OMP_NUM_THREADS`` alone would leave MKL at
the value of ``MKL_NUM_THREADS`` when an environment sets it, and ``MKL_NUM_THREADS`` alone
would leave the OpenMP loops of MUMPS (and OpenBLAS) unset. When no variable is set, a threaded
BLAS starts one thread per core that the rank may use, and the threads of the ranks then compete
for the cores (48 ranks of 48 threads on a 48-core node). The BLAS can then run slower than the
reference BLAS. One thread per rank, with the three variables at 1, is the safe default:

.. code-block:: bash

   export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1

Set them after any module or script that sets them for you.

Job script
----------

The Slurm allocation says the layout, ``--ntasks`` ranks of ``--cpus-per-task`` cores each. The
job script hands Slurm's numbers to Open MPI's ``mpirun`` and to the thread variables:

.. code-block:: bash

   #!/bin/bash
   #SBATCH --nodes=2
   #SBATCH --ntasks=24              # MPI ranks
   #SBATCH --cpus-per-task=4        # cores per rank, and its threads (1: one rank per core)

   export PETSC_DIR=<prefix> PETSC_ARCH= SLEPC_DIR=<prefix> PYTHONPATH=<prefix>/lib:$PYTHONPATH
   T=$SLURM_CPUS_PER_TASK
   export OMP_NUM_THREADS=$T MKL_NUM_THREADS=$T OPENBLAS_NUM_THREADS=$T
   mpirun -np $SLURM_NTASKS --map-by slot:PE=$T --bind-to core \
          -x OMP_NUM_THREADS -x MKL_NUM_THREADS -x OPENBLAS_NUM_THREADS python run.py

.. figure:: _static/diagrams/threads_slurm.svg
   :alt: The job script asks for 2 nodes, 24 tasks and 4 CPUs per task; Slurm sets
         SLURM_NTASKS=24 and SLURM_CPUS_PER_TASK=4; mpirun starts 24 ranks of 4 cores each,
         12 on each 48-core node.
   :width: 100%

   From the allocation to the ranks and their cores.

``--map-by slot:PE=$T`` gives each rank ``T`` cores of the allocation, ``--bind-to core`` binds
it to them, and ``-x`` passes the variables to every rank, the remote nodes' included. Only the
``#SBATCH`` lines change from one layout to another: ``--ntasks=96 --cpus-per-task=1`` runs one
rank per core, one thread each, on the same two 48-core nodes. ``--report-bindings`` prints the
cores that each rank got.

Layout
------

With the layout above, the libraries thread everything they do, the factorizations and the
solves, and a project's own code keeps one thread, the other cores of the rank waiting
meanwhile. On a structured-mesh CFD Jacobian (``lu_bench.py``'s, 163,840 unknowns,
one rank, MKL's ``gnu_thread`` layer), 4 threads took the numerical factorization from 7.0 s to
4.4 s (5.4 s on 2 threads) and a solve with its transposed system from 415 ms to 260 ms. Which
layout is best for a run depends on the matrix, the memory of a node and the share of the run
that is not linear algebra: measure it with ``tools/lu_bench.py`` (:doc:`benchmark`) and
with the run itself. MUMPS's own options (:doc:`mumps`: its memory relaxation ``ICNTL(14)``,
low-rank compression, out-of-core factors) are the other levers.

Launching with mpirun
---------------------

Launch with Open MPI's ``mpirun``, not Slurm's ``srun``. ``srun`` starts the processes itself
and lets them learn their ranks through Slurm's PMI or PMIx plugin. When that plugin and an
Open MPI 5 (PMIx only) do not match (``srun``'s default plugin, or an Open MPI built without
PMIx or Slurm support), each process initializes MPI on its own: N copies of a one-rank run,
each computing the whole case and writing the same files. ``mpirun`` places and starts the
ranks itself, inside a Slurm allocation too. The commands ``srun --mpi=list`` and
``ompi_info | grep -i pmix`` say whether ``srun --mpi=pmix`` would work.

Wrong layouts do not fail, they run slowly: threads beyond the cores of a node, a rank bound to
fewer cores than its threads, several ranks bound to the same cores, thread variables above 1
with a sequential BLAS. ``tools/check_layouts.py`` finds them (:doc:`layouts`), and
``--report-bindings`` and PETSc's ``-log_view`` show them.
