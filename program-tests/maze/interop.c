#define _POSIX_C_SOURCE 200809L

#include <libcob.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static FILE *calls;
static FILE *replies;
static char *reply;
static size_t reply_size;

static const char *send_call(const char *name, int line, const char *arguments)
{
   fprintf(calls, "%s\t%d%s\n", name, line, arguments);
   fflush(calls);

   if (getline(&reply, &reply_size, replies) < 0)
      return NULL;
   reply[strcspn(reply, "\n")] = '\0';

   char *value = strchr(reply, '\t');
   if (value)
      *value++ = '\0';
   return value ? value : "";
}

// COBOL calls this as "EXEC-INTEROP", because cobc writes a hyphen in a program's name as two underscores.
// It sends one call and copies the reply's value into value, which is value_size
// bytes long and ends with spaces, as a COBOL item does. name and arguments
// end with a zero byte, and each argument has a tab in front of it.
// It stops the program if the caller replies with an error, or says the scenario is complete.
// It returns 0, which the calling program keeps as its RETURN-CODE.
int EXEC__INTEROP(const char *name, const char *arguments, char *value, int value_size)
{
   // C adds nothing to COBOL's chain of running programs, so the current one is
   // the library's program, and the one before it made the call.
   // It holds the line of its last statement when it was compiled with -debug.
   cob_module *library = cob_get_global_ptr()->cob_current_module;
   cob_module *caller = library ? library->next : NULL;
   int line = caller ? (int)COB_GET_LINE_NUM(caller->module_stmt) : 0;

   const char *replied = send_call(name, line, arguments);

   // cob_stop_run closes the program's files and writes out what it displayed.
   if (replied && strcmp(reply, "done") == 0)
      cob_stop_run(0);
   if (!replied || strcmp(reply, "ok") != 0)
      cob_stop_run(1);

   size_t length = strlen(replied);
   if (length > (size_t)value_size)
      length = (size_t)value_size;
   memset(value, ' ', (size_t)value_size);
   memcpy(value, replied, length);
   return 0;
}

__attribute__((constructor)) static void start_interop(void)
{
   const char *calls_path = getenv("INTEROP_CALLS");
   const char *replies_path = getenv("INTEROP_REPLIES");

   if (!calls_path || !replies_path || !(calls = fopen(calls_path, "w")) ||
       !(replies = fopen(replies_path, "r"))) {
      fputs("INTEROP_CALLS and INTEROP_REPLIES must name the two pipes.\n", stderr);
      _exit(1);
   }
   send_call("program_started", 0, "");
}
