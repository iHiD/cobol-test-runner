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
    exec 9> "${INTEROP_CALLS}"
else
    exec 9> /dev/null
fi
printf '@launched\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n' >&9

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

mkdir -p .worlds-build
log=.worlds-build/cobc-output

# Runs cobc, prints what it printed, and sends each error it reported as an event.
cobc_or_report() {
    cobc "$@" 2> "${log}"
    local status=$?
    cat "${log}" >&2
    if [ "${status}" -ne 0 ]; then
        awk -f "${bin_dir}/send-compile-errors.awk" "${log}" >&9
        exit "${status}"
    fi
}

# main.cob is compiled to C first, so that each nested program can pass the tracer its function.
cobc_or_report -C "${cobol_flags[@]}" -o .worlds-build/main.c main.cob
awk -f "${bin_dir}/register-nested-programs.awk" .worlds-build/main.c > .worlds-build/traced.c || exit 1
mv .worlds-build/traced.c .worlds-build/main.c

# The tracer is compiled on its own, so the renames don't apply to it.
cobc_or_report -c -o .worlds-build/worlds_trace.o "${bin_dir}/worlds_trace.c"

cobc_or_report "${cobol_flags[@]}" -A "${renames}" -o program \
    .worlds-build/main.c "${others[@]}" .worlds-build/worlds_trace.o
