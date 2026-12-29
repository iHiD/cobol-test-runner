#!/usr/bin/env bash

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building the programs in
# program-tests/ and running them with a stand-in for the caller on the other
# end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a place the build can write to, and builds it.
# $1: program folder
build_program() {
    if [ -d "${work_dir}/program" ]; then rm -r "${work_dir}/program"; fi
    cp -r "$1" "${work_dir}/program"
    bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
    build_exit_code=$?
}

# Runs the built program, records each line it sends, and answers each one with the given reply.
# $1: reply to each call
run_program() {
    if [ -p "${work_dir}/calls" ]; then rm "${work_dir}/calls" "${work_dir}/replies"; fi
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2>&1 &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            echo "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                *) printf '%b\n' "$1" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    # The program sends its last events as it exits, so the caller gets a moment to read them.
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "${caller}" 2> /dev/null || break
        sleep 0.1
    done
    kill "${caller}" 2> /dev/null
    wait "${caller}" 2> /dev/null
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

echo "maze: one build, then three runs of it"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
# The runs below would fail if they built the program again.
rm "${work_dir}/program/main.cob"

echo "maze: comparing the calls to expected_calls.txt"
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/maze/expected_calls.txt || exit_code=1
check "maze: exit code" "${program_exit_code}" 0
# DISPLAY sends its text on the calls pipe in place of stdout.
check "maze: output" "$(cat "${work_dir}/output")" ""

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.executed_lines programs.structured_errors programs.stdout_per_line,program_started 0,@line_started 7,move 7,"
check "maze, failed call: exit code" "${program_exit_code}" 1

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.executed_lines programs.structured_errors programs.stdout_per_line,program_started 0,@line_started 7,move 7,"
check "maze, done: exit code" "${program_exit_code}" 0

echo "lines: paragraphs, a loop, a table, two statements on a line and a nested program"
build_program program-tests/lines
check "lines: build exit code" "${build_exit_code}" 0
run_program 'ok'
diff "${work_dir}/received" program-tests/lines/expected_calls.txt || exit_code=1
check "lines: exit code" "${program_exit_code}" 0

echo "lines: the tracer stops after 10,000 lines, and the program goes on"
mkdir -p "${work_dir}/long"
cp program-tests/lines/maze.cob program-tests/lines/interop.c "${work_dir}/long/"
cat > "${work_dir}/long/main.cob" <<'COBOL'
       IDENTIFICATION DIVISION.
       PROGRAM-ID. MAIN.
       DATA DIVISION.
       WORKING-STORAGE SECTION.
       01 WS-I PIC 9(6).
       PROCEDURE DIVISION.
           PERFORM VARYING WS-I FROM 1 BY 1 UNTIL WS-I > 20000
               CONTINUE
           END-PERFORM
           CALL "MOVE"
           STOP RUN.
COBOL
build_program "${work_dir}/long"
run_program 'ok'
check "lines, limit: lines" "$(grep -c '^@line_started' "${work_dir}/received")" 10000
check "lines, limit: end" "$(tail -n 2 "${work_dir}/received" | tr '\n\t' ', ')" "@lines_stopped 7,move 10,"

echo "runtime-error: the error comes with its line, type and frames"
build_program program-tests/runtime-error
run_program 'ok'
check "runtime-error: exit code" "${program_exit_code}" 1
check "runtime-error: events" "$(grep '^@error' "${work_dir}/received")" "$(printf '%s\n' \
    "@error_raised	runtime	20	EC-BOUND-SUBSCRIPT	subscript of 'WS-T' out of bounds: 5	raw	main.cob:20: subscript of 'WS-T' out of bounds: 5" \
    "@error_frame_added	20	main.cob	HELPER" \
    "@error_frame_added	9	main.cob	MAIN")"

echo "prints: each DISPLAY comes with its line, in the form DISPLAY writes"
build_program program-tests/prints
run_program 'ok'
diff "${work_dir}/received" program-tests/prints/expected_calls.txt || exit_code=1
check "prints: output" "$(cat "${work_dir}/output")" "to stderr"

echo "does-not-compile: the compiler's error and exit code come back from the build"
INTEROP_CALLS="${work_dir}/build-events" build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q "main.cob:4: error" "${work_dir}/build-output" || {
    echo "does-not-compile: the build's output has no compile error for line 4"
    cat "${work_dir}/build-output"
    exit_code=1
}
check "does-not-compile: events" "$(tail -n +2 "${work_dir}/build-events")" \
    "@error_raised	compile	4		'WS-MISSING' is not defined	raw	main.cob:4: error: 'WS-MISSING' is not defined"

echo "syntax-error: only the first syntax error is sent"
INTEROP_CALLS="${work_dir}/build-events" build_program program-tests/syntax-error
check "syntax-error: build exit code" "${build_exit_code}" 1
check "syntax-error: events" "$(tail -n +2 "${work_dir}/build-events")" \
    "@error_raised	syntax	4		syntax error, unexpected .	raw	main.cob:4: error: syntax error, unexpected ."

# The does-not-compile program is built last, so the run below finds no program.
build_program program-tests/does-not-compile

echo "does-not-compile: a program that wasn't built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1
grep -q "Run bin/build-program.sh first" "${work_dir}/output" || {
    echo "does-not-compile: the output doesn't say that the program wasn't built"
    exit_code=1
}

rm -r "${work_dir}"
exit ${exit_code}
