Building an install
===================

PETSc's configure has dozens of options (scalars, precision, MPI, BLAS, the packages it
downloads). It takes half an hour with MUMPS and ScaLAPACK, and it needs the network for the
downloads. The projects that use PETSc therefore share a PETSc built once per toolchain, with
options set and checked once, into a shared directory. Every build, every CI pipeline and every
modulefile of these projects reuses that install, which has three benefits:

* the same PETSc runs everywhere, so a result does not depend on the pipeline that built it;
* the long build and its network access happen once, on a node where they work;
* the BLAS is chosen and measured once (:doc:`blas`), instead of being left to what CMake finds
  on each machine.

Build script
------------

``tools/build_petsc_slepc.sh`` builds and installs PETSc and SLEPc from ``external/petsc`` and
``external/slepc`` with this repository's CMake project (:doc:`cmake`), and builds nothing else.
It runs from any directory, in the environment that is loaded: the compilers, Open MPI, CMake,
Python and the BLAS. The modulefile of the variant to build gives that environment, and the
script's defaults (:ref:`modulefiles`):

.. code-block:: bash

   module purge
   module use modulefiles                            # in the checkout
   module load petsc-slepc/socle7-mkl-threads
   tools/build_petsc_slepc.sh --help
   tools/build_petsc_slepc.sh -n                     # dry run: the settings and commands
   tools/build_petsc_slepc.sh                        # asks for the directory (Enter: default)
   tools/build_petsc_slepc.sh -y                     # the default directory, no question

Without modules, set the environment by hand (``MKLROOT`` for MKL) and give the BLAS:
``tools/build_petsc_slepc.sh --blas mkl``.

It takes about 30 minutes: run it on a compute node. In order, it asks for the install
directory, checks that the tools and the BLAS are there, fetches the submodules (``git submodule
update --init --checkout --depth 1``), configures from scratch (``cmake --fresh``, because ``BLA_VENDOR`` and the BLAS
found are only read at a first configure), stops if CMake did not find the library that was
asked for, builds and installs PETSc then SLEPc, and prints the BLAS and ScaLAPACK that the
install links. It stops too if petsc4py or slepc4py is missing from ``<prefix>/lib``. Any
``PETSC_DIR``, ``PETSC_ARCH`` and ``SLEPC_DIR`` of the environment are unset first: CMake would
take that PETSc and build nothing. The script refuses to rebuild an install that is loaded
(on ``LD_LIBRARY_PATH`` or ``PYTHONPATH``): the build could take the older libraries.

Options
~~~~~~~

``--blas mkl|openblas`` (default: the loaded modulefile's; required without one)
   The BLAS and LAPACK, and the ScaLAPACK. With ``mkl``: MKL's gfortran layer
   (``mkl_gf_lp64``) with MKL's ScaLAPACK and BLACS for Open MPI. With ``openblas``: the
   OpenBLAS that CMake finds, with a ScaLAPACK downloaded. :doc:`blas` explains the choice.
``--threads``, ``--no-threads`` (default: the loaded modulefile's, else ``--threads``)
   Threaded: PETSc and MUMPS with OpenMP (``--with-openmp``), on MKL's threaded layer
   (``mkl_gnu_thread``, with ``--blas mkl``) or on a threaded OpenBLAS (with ``--blas
   openblas``, the OpenBLAS that CMake finds must be its OpenMP or pthreads build). The default
   prefix and build directory get ``-threads``. Sequential: ``mkl_sequential`` (or the OpenBLAS
   found), no OpenMP. A threaded install runs one thread per rank as well as a sequential one
   when the thread variables are 1 (:doc:`threads`).
``--prefix DIR``
   The install directory. Without it, the script asks (Enter takes the default
   ``INSTALL_ROOT/SOCLE_NAME-<variant>``, with ``<variant>`` the BLAS, followed by ``-threads``
   when threaded). A relative directory is taken from where the script was started. An
   existing PETSc there is overwritten, and the script says so.
``--install-root DIR``
   The parent of the default prefix. Default:
   ``$PETSC_SLEPC_INSTALL_ROOT`` when that variable is set (a scratch or shared filesystem
   where the home directory is small), else ``$HOME/Public/INSTALL/petsc-3.25-complex``.
   When the default comes from ``PETSC_SLEPC_INSTALL_ROOT``, the script says so, so that a
   variable set in a profile is not forgotten.
``--socle-name NAME``
   The name of the toolchain in the default prefix (default: the loaded modulefile's, else
   ``socle7``).
``--build-dir DIR``
   The CMake build directory (default ``build-petsc-<variant>`` in the checkout).
``--packages-dir DIR``
   METIS and ParMETIS from archives downloaded by hand (next section).
``-j N``, ``--jobs N``
   Parallel jobs of PETSc's and SLEPc's builds (default 16).
``-y``, ``--yes``
   Asks nothing: the default install directory without ``--prefix``. An input that is not a
   terminal (a batch job, CI) does the same.
``-n``, ``--dry-run``
   Prints the settings and the commands, runs nothing.

The logs are ``configure-<variant>.log`` and ``build-<variant>.log``, in the directory where the
script was started. PETSc's own configure log is ``<build-dir>/petsc-src/configure.log``.

METIS, ParMETIS and a proxy
~~~~~~~~~~~~~~~~~~~~~~~~~~~

METIS and ParMETIS are always built: they give MUMPS a nested-dissection ordering, which keeps
the factors of large meshes smaller than MUMPS's own orderings do (:doc:`mumps`). PETSc's
configure downloads them from bitbucket.org. Where a proxy blocks bitbucket.org, download the
archives elsewhere and give their directory:

.. code-block:: bash

   wget https://bitbucket.org/petsc/pkg-metis/get/v5.1.0-p12.tar.gz
   wget https://bitbucket.org/petsc/pkg-parmetis/get/v4.0.3-p9.tar.gz
   # optional, PT-Scotch:
   wget https://gitlab.inria.fr/scotch/scotch/-/archive/v7.0.11/scotch-v7.0.11.tar.gz

   tools/build_petsc_slepc.sh --packages-dir <dir>

These are the versions that PETSc 3.25 asks for: METIS v5.1.0-p12, ParMETIS v4.0.3-p9 and
PT-Scotch v7.0.11. The script also takes the names that bitbucket gives a download by commit
(``petsc-pkg-metis-<commit>.tar.gz``, ``petsc-pkg-parmetis-<commit>.tar.gz``) and any
``scotch-*.tar.gz``. The configuration stops with the missing name and its URL when METIS or
ParMETIS is not in the directory; PT-Scotch is optional, and built only when its archive is
there. MUMPS (mumps-solver.org or web.cels.anl.gov) and ScaLAPACK (github.com) are still
downloaded. Without network access on the build node, PETSc takes any downloaded archive the
same way: :ref:`cmake-downloads` lists the CMake side.

.. _modulefiles:

Modulefiles
-----------

``modulefiles/petsc-slepc`` holds one modulefile per variant, ``<toolchain>-<blas>[-threads]``:
``socle7-mkl-threads``, ``socle7-mkl``, ``socle7-openblas-threads`` and ``socle7-openblas``. The
same modulefile serves twice:

* from the checkout, it loads the environment that builds the variant: the toolchain, CMake and
  MKL's modules, and the script's defaults (``PETSC_SLEPC_TOOLCHAIN``, ``PETSC_SLEPC_BLAS``,
  ``PETSC_SLEPC_THREADS``);
* next to the installs, it loads the toolchain and MKL's modules, not CMake, and sets the
  environment of the install (next section), with one thread per MPI rank (:doc:`threads`).

``modulefiles/deploy.sh`` copies them next to the installs, for the variants that are installed.
Run it after each new install; it also removes the modulefile of an install that was deleted.

.. code-block:: bash

   modulefiles/deploy.sh <install root>      # without an argument, asks (Enter: default)
   module use <install root>/modulefiles
   module load petsc-slepc/socle7-mkl-threads

A modulefile finds its install from its own place: ``<install root>/modulefiles/petsc-slepc/<variant>``
is the modulefile of ``<install root>/<variant>``. An install given another name or place with
``--prefix`` has no modulefile. Each install root has its own modulefiles, so that a new PETSc in
a new root leaves the former one as it was.

Another toolchain needs its own file: copy ``.socle7``, which lists the modules, and the
``socle7-*`` modulefiles, which source it, under the toolchain's name.

A project's own modulefile can load this one, in place of its own lists of MKL modules and PETSc
variables. The compiler of the project, when it is not the toolchain's, is loaded after it.

Checking an install
-------------------

The install holds the libraries, the headers and, in ``<prefix>/lib``, petsc4py and slepc4py.

.. code-block:: bash

   P=<prefix>
   grep -E "^(BLASLAPACK_LIB|SCALAPACK_LIB) " $P/lib/petsc/conf/petscvariables
   ldd $P/lib/libpetsc.so | grep -iE "mkl|openblas|scalapack"
   PYTHONPATH=$P/lib python3 -c "from petsc4py import PETSc; from slepc4py import SLEPc; print(PETSc.Sys.getVersion(), PETSc.ScalarType)"
   # (3, 25, ...) <class 'numpy.complex128'>

Using an install
----------------

The install's modulefile (:ref:`modulefiles`) sets all that a project needs. By hand, a project
finds an install through four variables:

.. code-block:: bash

   export PETSC_DIR=$P PETSC_ARCH= SLEPC_DIR=$P PYTHONPATH=$P/lib:$PYTHONPATH

* ``PETSC_DIR`` and ``SLEPC_DIR`` are the install prefix, which a project's CMake reads
  (:doc:`cmake` describes ``cmake/FindPETSc.cmake`` and ``cmake/FindSLEPc.cmake``);
* ``PETSC_ARCH`` is empty: an install made with ``--prefix`` has no architecture directory, and
  a value left from another PETSc would send CMake elsewhere;
* ``PYTHONPATH`` holds ``<prefix>/lib``, where petsc4py and slepc4py are. At run time the
  libraries must also be on ``LD_LIBRARY_PATH``, unless the project's own install records them,
  and ``PKG_CONFIG_PATH`` can hold ``<prefix>/lib/pkgconfig``.

With an MKL install, the MKL modules (or ``MKLROOT``) must be loaded at run time too: MUMPS
needs MKL's libraries.

New install
-----------

A PETSc install records its prefix and cannot be moved. A new PETSc (a moved submodule),
another toolchain or another BLAS needs a new install: build it in a new directory with the
script, deploy its modulefile, check it, then point the projects at it. The former install stays usable until then.
