#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.cob as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# The program sends each line it runs, and the items each line changes, on the calls pipe.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.executed_lines\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

bin_dir=$(cd "$(dirname "$0")" && pwd)
cd "$1" || exit 1

# The first file given to cobc holds the program that starts the run.
others=()
for file in *.cob *.c; do
    if [ -f "${file}" ] && [ "${file}" != "main.cob" ]; then
        others+=("${file}")
    fi
done

# -debug adds the run-time checks, and makes a run-time error name the line it happened on.
# -ffold-call=upper lets a program write CALL "move" for a program named MOVE.
# -ftraceall and -fdump add the calls that bin/worlds_trace.c takes over through the renames,
# and DISPLAY's cob_display goes to the tracer too.
cobol_flags=(-x -debug -ftraceall -fdump=WS,LS -ffold-call=upper)
renames="-Dcob_trace_statement=worlds_trace_statement"
renames+=" -Dcob_dump_field_ext=worlds_dump_field_ext -Dcob_dump_output=worlds_dump_output"
renames+=" -Dcob_display=worlds_display"

# main.cob is compiled to C first, so that each nested program can pass the tracer its function.
mkdir -p .worlds-build
cobc -C "${cobol_flags[@]}" -o .worlds-build/main.c main.cob || exit 1
awk -f "${bin_dir}/register-nested-programs.awk" .worlds-build/main.c > .worlds-build/traced.c || exit 1
mv .worlds-build/traced.c .worlds-build/main.c

# The tracer is compiled on its own, so the renames don't apply to it.
cobc -c -o .worlds-build/worlds_trace.o "${bin_dir}/worlds_trace.c" || exit 1

exec cobc "${cobol_flags[@]}" -A "${renames}" -o program \
    .worlds-build/main.c "${others[@]}" .worlds-build/worlds_trace.o
