# Reads what cobc and the linker printed for a failed build, and writes an @error_raised event
# for each error in main.cob, in the order of their lines.
# If any is a syntax error, it writes only the first syntax error, because the errors after it
# often follow from it.
# If no error names a line of main.cob, as with the linker's errors, it writes one error with no line.

function escape(s) {
    gsub(/\\/, "\\\\", s)
    gsub(/\t/, "\\t", s)
    gsub(/\r/, "\\r", s)
    return s
}

function event(kind, line, message, raw) {
    return "@error_raised\t" kind "\t" line "\t\t" escape(message) "\traw\t" escape(raw)
}

# cobc writes a diagnostic as "main.cob:4: error: 'WS-MISSING' is not defined".
match($0, /^main\.cob:[0-9]+: error: /) {
    split($0, parts, ":")
    line = parts[2] + 0
    message = substr($0, RLENGTH + 1)
    syntax = message ~ /^(syntax error|invalid literal|invalid symbol|continuation character expected)/
    if (syntax && (first_syntax == "" || line < first_syntax_line)) {
        first_syntax = event("syntax", line, message, $0)
        first_syntax_line = line
    }
    count++
    lines[count] = line
    events[count] = event("compile", line, message, $0)
    next
}

# The linker's own line, such as "multiple definition of `MOVE'", says more than collect2's.
linker == "" && match($0, /(multiple definition of|undefined reference to) [^;]*/) {
    linker = event("compile", "", substr($0, RSTART, RLENGTH), $0)
}

other == "" && /error/ { other = event("compile", "", $0, $0) }

END {
    if (first_syntax != "") {
        print first_syntax
    } else if (count > 0) {
        # A sort by line that keeps the order of errors on the same line.
        for (i = 2; i <= count; i++)
            for (j = i; j > 1 && lines[j - 1] > lines[j]; j--) {
                t = lines[j]; lines[j] = lines[j - 1]; lines[j - 1] = t
                t = events[j]; events[j] = events[j - 1]; events[j - 1] = t
            }
        for (i = 1; i <= count; i++)
            print events[i]
    } else if (linker != "") {
        print linker
    } else if (other != "") {
        print other
    }
}
