#!/bin/bash

# Setup CMake build location
rm -rf build
mkdir build
cd build

# MPI variants
if [[ ${mpi} == "nompi" ]]; then
   export ENABLE_MPI="OFF"
else
   export ENABLE_MPI="ON"
fi

# let openmpi's (build platform) compiler wrappers use the host libraries
if [[ "${CONDA_BUILD_CROSS_COMPILATION:-}" == "1" && "${mpi}" == "openmpi" ]]; then
    export OPAL_PREFIX="${PREFIX}"
fi


# cross-python's numpy (host headers) is in BUILD_PREFIX, outside of
# CMAKE_FIND_ROOT_PATH, so FindPython3 does not find it on its own
# (conda-forge docs: "Finding NumPy in cross-compiled Python packages using CMake")
NUMPY_INCLUDE_DIR="$(${PYTHON} -c 'import numpy; print(numpy.get_include())')"

# configure with cmake
#   CMAKE_BUILD_TYPE: keep the build type of the existing packages (none, so
#   conda's -O2 flags) instead of Release (-O3) from CMAKE_ARGS, which fails
#   the Fortran test t_f_conduit_node_int (external data without TARGET)
cmake ${CMAKE_ARGS} \
      -DCMAKE_BUILD_TYPE= \
      -DCMAKE_INSTALL_PREFIX=${PREFIX} \
      -DENABLE_PYTHON=ON \
      -DPYTHON_EXECUTABLE:FILEPATH=$(which ${PYTHON}) \
      -DPython3_NumPy_INCLUDE_DIR:PATH=${NUMPY_INCLUDE_DIR} \
      -DENABLE_FORTRAN=ON \
      -DENABLE_MPI=$ENABLE_MPI \
      -DPYTHON_MODULE_INSTALL_PREFIX=${SP_DIR} \
      -DHDF5_DIR=${PREFIX} \
      ../src

# build, test, and install
make

###############################################
# Run tests during build when on linux w/o mpi
###############################################
# skip running tests during build if mpi is on
# 
# rsh/ssh don't exist in build containers
# so mpiexec fails to launch our tests
###############################################
# skip tests by default
export RUN_TESTS="OFF"

# run tests when mpi is on
if [[ ${ENABLE_MPI} == "OFF" ]]; then
    export RUN_TESTS="ON"
fi

# skip tests on macos
if [[ "$OSTYPE" == "darwin"* ]]; then
    export RUN_TESTS="OFF"
fi

# skip tests when cross-compiling: the target binaries (and the python
# module) cannot run on the build platform
if [[ "${CONDA_BUILD_CROSS_COMPILATION:-}" == "1" ]]; then
    export RUN_TESTS="OFF"
fi

if [[ ${RUN_TESTS} == "ON" ]]; then
     env CTEST_OUTPUT_ON_FAILURE=1 make test
fi

make install

# the installed CMake export must not link libraries from the build
# environment or the macOS SDK, which do not exist where the package is
# installed (LLNL/conduit#1733)
for build_path in "${BUILD_PREFIX}" "${CONDA_BUILD_SYSROOT:-}"; do
    if [[ -n "${build_path}" ]] && grep -nF "${build_path}" "${PREFIX}/lib/cmake/conduit/conduit.cmake"; then
        echo "conduit.cmake references ${build_path}"
        exit 1
    fi
done
