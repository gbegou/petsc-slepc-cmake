# ------------------------------------------------------------------------------
# FindSLEPc
# ------------------------------------------------------------------------------
# Locate an installed SLEPc through its pkg-config file (requires PETSc first).
#
# Hints: SLEPC_DIR (CMake or environment), PETSC_ARCH, SLEPc_ROOT.
#
# Result variables: SLEPc_FOUND, SLEPc_VERSION, SLEPc_PREFIX, SLEPc_PYTHONPATH
# Imported target:  SLEPc::SLEPc
# ------------------------------------------------------------------------------
find_package(PkgConfig QUIET)

set(_slepc_dir "${SLEPC_DIR}")
if(NOT _slepc_dir AND DEFINED ENV{SLEPC_DIR})
  set(_slepc_dir "$ENV{SLEPC_DIR}")
endif()
set(_petsc_arch "${PETSC_ARCH}")
if(NOT _petsc_arch AND DEFINED ENV{PETSC_ARCH})
  set(_petsc_arch "$ENV{PETSC_ARCH}")
endif()

set(_slepc_pc_dirs "")
foreach(root IN ITEMS "${SLEPc_ROOT}" "${_slepc_dir}/${_petsc_arch}" "${_slepc_dir}")
  if(root AND EXISTS "${root}/lib/pkgconfig")
    list(APPEND _slepc_pc_dirs "${root}/lib/pkgconfig")
  endif()
endforeach()

if(PKG_CONFIG_FOUND)
  set(_saved_pc_path "$ENV{PKG_CONFIG_PATH}")
  string(JOIN ":" _pc_path ${_slepc_pc_dirs} "$ENV{PKG_CONFIG_PATH}")
  set(ENV{PKG_CONFIG_PATH} "${_pc_path}")
  pkg_check_modules(PC_SLEPC QUIET IMPORTED_TARGET GLOBAL SLEPc)
  if(NOT PC_SLEPC_FOUND)
    pkg_check_modules(PC_SLEPC QUIET IMPORTED_TARGET GLOBAL slepc)
  endif()
  set(ENV{PKG_CONFIG_PATH} "${_saved_pc_path}")
endif()

if(PC_SLEPC_FOUND)
  set(SLEPc_VERSION "${PC_SLEPC_VERSION}")
  set(SLEPc_PREFIX "${PC_SLEPC_PREFIX}")
  set(SLEPc_PYTHONPATH "")
  foreach(cand IN ITEMS "${SLEPc_PREFIX}/lib" "${SLEPc_PREFIX}/lib/python${Python_VERSION_MAJOR}.${Python_VERSION_MINOR}/site-packages")
    if(EXISTS "${cand}/slepc4py/__init__.py")
      set(SLEPc_PYTHONPATH "${cand}")
    endif()
  endforeach()
  if(NOT TARGET SLEPc::SLEPc)
    add_library(SLEPc::SLEPc ALIAS PkgConfig::PC_SLEPC)
  endif()
endif()

include(FindPackageHandleStandardArgs)
find_package_handle_standard_args(SLEPc
  REQUIRED_VARS PC_SLEPC_FOUND SLEPc_PREFIX
  VERSION_VAR SLEPc_VERSION)
