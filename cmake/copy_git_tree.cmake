# Copies the committed tree of a git checkout (git archive of its HEAD) into a directory, emptied
# first: the sources of the PETSc and SLEPc builds (cmake/petsc_slepc_build.cmake), which build in
# their source tree.
#   cmake -DGIT=<git> -DSRC=<checkout> -DDST=<directory> -P copy_git_tree.cmake
foreach(var IN ITEMS GIT SRC DST)
  if(NOT ${var})
    message(FATAL_ERROR "copy_git_tree.cmake: -D${var}=... missing")
  endif()
endforeach()
file(REMOVE_RECURSE "${DST}")
file(MAKE_DIRECTORY "${DST}")
execute_process(COMMAND "${GIT}" -C "${SRC}" archive --format=tar HEAD
                COMMAND tar -x -C "${DST}"
                RESULTS_VARIABLE results)
foreach(res IN LISTS results)
  if(NOT res EQUAL 0)
    message(FATAL_ERROR "Copy of ${SRC} (git archive HEAD | tar -x) into ${DST} failed: ${results}")
  endif()
endforeach()
