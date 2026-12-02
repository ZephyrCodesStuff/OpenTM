#!/bin/bash

cmake -B build -DCMAKE_PREFIX_PATH="$(brew --prefix qt)" -DOPENTM_BUILD_TESTS=OFF
cmake --build build --target opentm_server
