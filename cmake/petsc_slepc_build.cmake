# ------------------------------------------------------------------------------
# petsc_slepc_build(): configures, builds and installs PETSc then SLEPc from the submodules
# external/petsc and external/slepc, with ExternalProject (the targets petsc_slepc_petsc and
# petsc_slepc_slepc), into PETSC_SLEPC_PREFIX.
#
# Read: PETSC_SLEPC_PREFIX, PETSC_SLEPC_MAKE_NP, PETSC_SLEPC_DOWNLOADS, PETSC_SLEPC_PACKAGES_DIR,
#       PETSC_SLEPC_OPENMP, BLA_VENDOR (FindLAPACK), MPI_HOME, Python_EXECUTABLE.
# Set:  the imported targets PETSc::PETSc and SLEPc::SLEPc, PETSC_SLEPC_PYTHONPATH and
#       PETSC_SLEPC_STATUS (cache, internal).
#
# PETSc and SLEPc build in their source tree (PETSC_ARCH, configure.log, the downloaded packages):
# they are built from copies of the submodules in the build tree (the committed tree of their
# HEAD), so that external/ stays clean and each build tree has its own PETSc. The commit is on the
# copy command line: a submodule moved to another commit is copied again and rebuilt, and moving
# it reruns CMake (its HEAD is a configure dependency).
#
# A macro, not a function: enable_language() is refused inside a function.
# ------------------------------------------------------------------------------
set(_petsc_slepc_cmake_dir "${CMAKE_CURRENT_LIST_DIR}")

# The archives of PETSC_SLEPC_PACKAGES_DIR, for PETSc's --download-<package>=<file>, in <out_var>.
# The names are those of PETSc 3.25's downloads (config/BuildSystem/config/packages), or as
# bitbucket names a download by commit (petsc-pkg-metis-<commit>.tar.gz).
function(_petsc_slepc_local_packages dir out_var)
  if(NOT IS_DIRECTORY "${dir}")
    message(FATAL_ERROR "PETSC_SLEPC_PACKAGES_DIR=${dir}: no such directory")
  endif()
  set(_options "")
  foreach(spec IN ITEMS
      "metis|REQUIRED|v5.1.0-p12.tar.gz|petsc-pkg-metis-*.tar.gz|https://bitbucket.org/petsc/pkg-metis/get/v5.1.0-p12.tar.gz"
      "parmetis|REQUIRED|v4.0.3-p9.tar.gz|petsc-pkg-parmetis-*.tar.gz|https://bitbucket.org/petsc/pkg-parmetis/get/v4.0.3-p9.tar.gz"
      "ptscotch|OPTIONAL|scotch-v7.0.11.tar.gz|scotch-*.tar.gz|https://gitlab.inria.fr/scotch/scotch/-/archive/v7.0.11/scotch-v7.0.11.tar.gz")
    string(REPLACE "|" ";" spec "${spec}")
    list(GET spec 0 pkg)
    list(GET spec 1 need)
    list(GET spec 2 name)
    list(GET spec 3 pattern)
    list(GET spec 4 url)
    set(_file "")
    if(EXISTS "${dir}/${name}")
      set(_file "${dir}/${name}")
    else()
      file(GLOB _found "${dir}/${pattern}")
      if(_found)
        list(SORT _found)
        list(GET _found 0 _file)
      endif()
    endif()
    if(_file)
      list(APPEND _options "--download-${pkg}=${_file}")
    elseif(need STREQUAL "REQUIRED")
      message(FATAL_ERROR "PETSC_SLEPC_PACKAGES_DIR=${dir}: no ${name} (${pkg}), download it from ${url}")
    endif()
  endforeach()
  set(${out_var} "${_options}" PARENT_SCOPE)
endfunction()

macro(petsc_slepc_build)
  include(ExternalProject)
  enable_language(C)
  enable_language(Fortran) # MUMPS is Fortran; FindMPI and FindLAPACK need it too

  find_package(Git REQUIRED)
  foreach(sub IN ITEMS petsc slepc)
    set(_src "${PROJECT_SOURCE_DIR}/external/${sub}")
    if(NOT EXISTS "${_src}/configure")
      message(FATAL_ERROR "external/${sub} is empty: git submodule update --init --checkout --depth 1 external/${sub}")
    endif()
    execute_process(COMMAND "${GIT_EXECUTABLE}" -C "${_src}" rev-parse HEAD
                    OUTPUT_VARIABLE _${sub}_commit OUTPUT_STRIP_TRAILING_WHITESPACE
                    RESULT_VARIABLE _res)
    execute_process(COMMAND "${GIT_EXECUTABLE}" -C "${_src}" rev-parse --path-format=absolute --git-path HEAD
                    OUTPUT_VARIABLE _${sub}_head OUTPUT_STRIP_TRAILING_WHITESPACE)
    if(_res OR NOT EXISTS "${_${sub}_head}")
      message(FATAL_ERROR "external/${sub} is not a git checkout (needed for the copy of its sources)")
    endif()
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_${sub}_head}")
    set(_${sub}_copy ${CMAKE_COMMAND} -DGIT=${GIT_EXECUTABLE} -DSRC=${_src}
                     -DDST=<SOURCE_DIR> -DCOMMIT=${_${sub}_commit}
                     -P ${_petsc_slepc_cmake_dir}/copy_git_tree.cmake)
  endforeach()

  # petsc4py and slepc4py are built by PETSc's and SLEPc's configure with this interpreter
  foreach(mod IN ITEMS setuptools Cython numpy)
    execute_process(COMMAND "${Python_EXECUTABLE}" -c "import ${mod}" RESULT_VARIABLE _res OUTPUT_QUIET ERROR_QUIET)
    if(_res)
      message(FATAL_ERROR "The PETSc build needs the Python module '${mod}' for petsc4py: "
                          "${Python_EXECUTABLE} -m pip install ${mod}")
    endif()
  endforeach()

  # MPI: the one of the mpicc on the PATH (the loaded MPI module). FindMPI looks for mpiexec in
  # MPI_HOME, $MPI_HOME and $I_MPI_ROOT before the PATH, then takes the wrappers next to it: with
  # an Intel MPI module also loaded, it picks Intel MPI even when another MPI comes first on the
  # PATH (juno). MPI_HOME pinned to the prefix of that mpicc keeps the wrappers, the libraries and
  # mpiexec from one MPI; a given MPI_HOME, MPI_<lang>_COMPILER or MPIEXEC_EXECUTABLE wins.
  if(NOT MPI_HOME AND NOT MPI_C_COMPILER AND NOT MPI_Fortran_COMPILER AND NOT MPIEXEC_EXECUTABLE)
    find_program(_petsc_slepc_mpicc NAMES mpicc NO_CACHE
                 NO_PACKAGE_ROOT_PATH NO_CMAKE_PATH NO_CMAKE_ENVIRONMENT_PATH NO_CMAKE_SYSTEM_PATH)
    if(_petsc_slepc_mpicc)
      get_filename_component(MPI_HOME "${_petsc_slepc_mpicc}" DIRECTORY)
      get_filename_component(MPI_HOME "${MPI_HOME}" DIRECTORY)
      message(STATUS "MPI for PETSc: ${_petsc_slepc_mpicc} (MPI_HOME=${MPI_HOME})")
    endif()
  endif()
  find_package(MPI REQUIRED COMPONENTS C Fortran)
  # PETSc is given the wrappers (--with-mpi-dir): an MPI found without them (headers in the
  # compiler's default paths) is not enough
  if(NOT MPI_C_COMPILER OR NOT MPI_Fortran_COMPILER)
    message(FATAL_ERROR "The PETSc build needs the MPI compiler wrappers (mpicc, mpif90), not found: "
                        "load an MPI module, or give -DMPI_HOME=<MPI prefix>")
  endif()
  get_filename_component(_mpi_bin "${MPI_C_COMPILER}" DIRECTORY)

  # BLAS/LAPACK: the one CMake finds (BLA_VENDOR chooses it), else PETSc downloads a reference one
  find_package(LAPACK)
  if(LAPACK_FOUND)
    # as -L<dir> -l<name>: PETSc hands the link line to ScaLAPACK's CMake as one string
    # (-DLAPACK_LIBRARIES="..."), which CMake takes for a file name when it starts with a path
    set(_lapack "")
    foreach(_lib IN LISTS LAPACK_LIBRARIES)
      if(_lib MATCHES "^/.*/lib([^/]+)\\.(so|a|dylib)([.0-9]*)$")
        get_filename_component(_dir "${_lib}" DIRECTORY)
        list(APPEND _lapack "-L${_dir}" "-l${CMAKE_MATCH_1}")
      else()
        list(APPEND _lapack "${_lib}")
      endif()
    endforeach()
    list(REMOVE_DUPLICATES _lapack)
    string(JOIN "," _lapack ${_lapack})
    set(_blaslapack "--with-blaslapack-lib=[${_lapack}]")
  else()
    set(_blaslapack "--download-f2cblaslapack")
  endif()
  message(STATUS "BLAS/LAPACK for PETSc: ${_blaslapack}")

  # Downloads: METIS, ParMETIS and PT-Scotch from PETSC_SLEPC_PACKAGES_DIR replace their downloads
  set(_downloads "${PETSC_SLEPC_DOWNLOADS}")
  if(PETSC_SLEPC_PACKAGES_DIR)
    _petsc_slepc_local_packages("${PETSC_SLEPC_PACKAGES_DIR}" _local)
    list(FILTER _downloads EXCLUDE REGEX "^--download-(metis|parmetis|ptscotch)(=.*)?$")
    list(APPEND _downloads ${_local})
  endif()
  if(PETSC_SLEPC_OPENMP)
    list(APPEND _downloads "--with-openmp") # PETSc's OpenMP flags, MUMPS built with them
  endif()
  message(STATUS "PETSc's downloads and options: ${_downloads}")

  # Install prefix. A PETSc installation records its prefix (petscvariables, pkg-config files,
  # petsc4py's petsc.cfg, the libraries' RPATHs) and cannot be moved afterwards.
  if(PETSC_SLEPC_PREFIX)
    set(_prefix "${PETSC_SLEPC_PREFIX}")
  elseif(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
    set(_prefix "${CMAKE_BINARY_DIR}/petsc-install") # not /usr/local, which a build does not write
  else()
    set(_prefix "${CMAKE_INSTALL_PREFIX}")
  endif()
  set(_arch "arch-complex")

  # Clean environment of the PETSc/SLEPc steps: run from a parallel make, they would inherit
  # its jobserver (MAKEFLAGS=--jobserver-auth=...), whose file descriptors do not exist in the
  # builds of the packages PETSc downloads (METIS, ParMETIS, ScaLAPACK, MUMPS); CC/CXX/FC
  # are ignored by PETSc's configure anyway (MPI compilers from --with-mpi-dir). No GPU: PETSc
  # looks for nvcc on the PATH unless --with-cudac=0, even with --with-cuda=0
  set(_clean_env ${CMAKE_COMMAND} -E env --unset=MAKEFLAGS --unset=MFLAGS --unset=MAKELEVEL
                 --unset=CC --unset=CXX --unset=FC --unset=PETSC_DIR --unset=PETSC_ARCH --unset=SLEPC_DIR)
  ExternalProject_Add(petsc_slepc_petsc
    SOURCE_DIR "${CMAKE_CURRENT_BINARY_DIR}/petsc-src"
    DOWNLOAD_COMMAND ${_petsc_copy}
    BUILD_IN_SOURCE TRUE
    CONFIGURE_COMMAND ${_clean_env} "${Python_EXECUTABLE}" ./configure
      PETSC_ARCH=${_arch} --prefix=${_prefix}
      --with-scalar-type=complex --with-precision=double --with-debugging=0
      --with-cuda=0 --with-cudac=0 --with-hip=0 --with-make-np=${PETSC_SLEPC_MAKE_NP}
      --with-mpi-dir=${_mpi_bin}/.. --with-shared-libraries=1
      --with-petsc4py=1 --with-python-exec=${Python_EXECUTABLE}
      ${_blaslapack} ${_downloads}
    BUILD_COMMAND ${_clean_env} make PETSC_DIR=<SOURCE_DIR> PETSC_ARCH=${_arch} all
    INSTALL_COMMAND ${_clean_env} make PETSC_DIR=<SOURCE_DIR> PETSC_ARCH=${_arch} install
    USES_TERMINAL_CONFIGURE TRUE USES_TERMINAL_BUILD TRUE)
  # --have-petsc4py=1: petsc4py is built above; skips the configure check `from petsc4py
  # import PETSc`, which calls MPI_Init (fails outside mpirun on some clusters, e.g. juno).
  # PYTHONPATH: SLEPc's configure takes the one of the environment when it is set (PETSc's lib/
  # otherwise) and builds slepc4py with it, which imports petsc4py for its headers: petsc4py
  # (in ${_prefix}/lib) goes first. --force: SLEPc's configure skips itself when its options
  # did not change, which would keep the rules of a previous environment (a few seconds)
  set(_slepc_pythonpath "${_prefix}/lib")
  if(NOT "$ENV{PYTHONPATH}" STREQUAL "")
    string(APPEND _slepc_pythonpath ":$ENV{PYTHONPATH}")
  endif()
  set(_slepc_env ${_clean_env} PETSC_DIR=${_prefix} PETSC_ARCH= PYTHONPATH=${_slepc_pythonpath})
  ExternalProject_Add(petsc_slepc_slepc
    DEPENDS petsc_slepc_petsc
    SOURCE_DIR "${CMAKE_CURRENT_BINARY_DIR}/slepc-src"
    DOWNLOAD_COMMAND ${_slepc_copy}
    BUILD_IN_SOURCE TRUE
    CONFIGURE_COMMAND ${_slepc_env}
      "${Python_EXECUTABLE}" ./configure --prefix=${_prefix} --with-slepc4py
      --have-petsc4py=1 --force
    BUILD_COMMAND ${_slepc_env} SLEPC_DIR=<SOURCE_DIR> make
    INSTALL_COMMAND ${_slepc_env} SLEPC_DIR=<SOURCE_DIR> make install
    USES_TERMINAL_CONFIGURE TRUE USES_TERMINAL_BUILD TRUE)

  file(MAKE_DIRECTORY "${_prefix}/include")
  add_library(PETSc::PETSc SHARED IMPORTED GLOBAL)
  set_target_properties(PETSc::PETSc PROPERTIES
    IMPORTED_LOCATION "${_prefix}/lib/${CMAKE_SHARED_LIBRARY_PREFIX}petsc${CMAKE_SHARED_LIBRARY_SUFFIX}"
    INTERFACE_INCLUDE_DIRECTORIES "${_prefix}/include")
  add_dependencies(PETSc::PETSc petsc_slepc_petsc)
  add_library(SLEPc::SLEPc SHARED IMPORTED GLOBAL)
  set_target_properties(SLEPc::SLEPc PROPERTIES
    IMPORTED_LOCATION "${_prefix}/lib/${CMAKE_SHARED_LIBRARY_PREFIX}slepc${CMAKE_SHARED_LIBRARY_SUFFIX}"
    INTERFACE_INCLUDE_DIRECTORIES "${_prefix}/include"
    INTERFACE_LINK_LIBRARIES PETSc::PETSc)
  add_dependencies(SLEPc::SLEPc petsc_slepc_slepc)
  set(PETSC_SLEPC_PYTHONPATH "${_prefix}/lib" CACHE INTERNAL "Directory of petsc4py and slepc4py")
  set(PETSC_SLEPC_STATUS "built from external/petsc and external/slepc (${_petsc_commit} / ${_slepc_commit}) into ${_prefix}"
      CACHE INTERNAL "How PETSc and SLEPc were found or built")
endmacro()
