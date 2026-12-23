#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
mkdir -p out/parity
"$HOME/.blood/bin/blood" build parity --emit cdylib -o out/parity/libparity.dylib
xcrun clang compare/native/ownership.c out/parity/libparity.dylib -Wl,-rpath,@executable_path -o out/parity/ownership
NSZombieEnabled=YES out/parity/ownership
leaks --atExit -- out/parity/ownership
