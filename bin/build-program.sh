#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.cob as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\n' > "${INTEROP_CALLS}"
fi

cd "$1" || exit 1

# The first file given to cobc holds the program that starts the run.
sources=(main.cob)
for file in *.cob *.c; do
    if [ -f "${file}" ] && [ "${file}" != "main.cob" ]; then
        sources+=("${file}")
    fi
done

# -debug adds the run-time checks, and makes a run-time error name the line it happened on.
# -ffold-call=upper lets a program write CALL "move" for a program named MOVE.
exec cobc -x -debug -ffold-call=upper -o program "${sources[@]}"
