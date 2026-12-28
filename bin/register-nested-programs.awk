# Reads the C that cobc writes for main.cob, and gives each nested program's set-up code a call
# that passes bin/worlds_trace.c the program's function, which holds its -fdump block.
# For DOUBLE-IT, cobc writes the set-up as DOUBLE__IT_0_module_init and the function as DOUBLE__IT_0_.

/^static void [A-Za-z0-9_]+module_init \(cob_module \*module\)/ {
    program = $3
    sub(/module_init$/, "", program)
}

program != "" && /module->module_cancel\.funcvoid = NULL;/ {
    print
    print "  { extern void worlds_register_program (cob_module *, void *); worlds_register_program (module, (void *)" program "); }"
    next
}

/^}/ { program = "" }

{ print }
