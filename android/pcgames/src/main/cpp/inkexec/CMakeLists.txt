cmake_minimum_required(VERSION 3.22.1)

# Loaded into glibc programs, so it must not pull in any of Android's own libraries.
set(CMAKE_C_STANDARD_LIBRARIES "")
add_library(inkexec SHARED inkexec.c)
target_compile_options(inkexec PRIVATE -O2 -std=c11 -ffreestanding -fno-builtin -fno-stack-protector -fvisibility=hidden -Wall -Wno-incompatible-library-redeclaration -Wno-tautological-pointer-compare)
target_link_options(inkexec PRIVATE -nostdlib -Wl,--hash-style=both -Wl,-z,max-page-size=16384)
