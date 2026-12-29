// Sends the lines a student's program runs, and the items each line changes, on the calls pipe.
//
// bin/build-program.sh compiles this file on its own, then builds the program with
//   cobc -x -debug -ftraceall -fdump=WS,LS -A "-Dcob_trace_statement=worlds_trace_statement ..."
// -ftraceall puts a call to libcob's cob_trace_statement before every statement, and -fdump
// writes a block into each program that lists every data item with a pointer to its data.
// The -D renames point both at the functions here. They depend on internal names in
// GnuCOBOL 3.2, so an upgrade needs bin/run-program-tests.sh run again.
#define _GNU_SOURCE
#include <libcob.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// After this many lines, the tracer sends @lines_stopped and the program goes on untraced.
#define LINE_LIMIT 10000

static FILE *events;
static const char *student_file = "main.cob";

// Events wait in this file's buffer, and go down the pipe before every CALL, which is the
// only way a program reaches the world, and when the program ends. That keeps them in
// order with the world calls, which interop.c writes and flushes on its own.
static void flush_events(void)
{
   if (events)
      fflush(events);
}

static void open_events(void)
{
   if (events)
      return;
   const char *path = getenv("INTEROP_CALLS");
   events = path ? fopen(path, "w") : NULL;
   if (!events)
      events = fopen("/dev/null", "w");
   setvbuf(events, NULL, _IOFBF, 1 << 16);
   atexit(flush_events);
}

static void put_escaped(const char *s, size_t n)
{
   for (size_t i = 0; i < n; i++) {
      switch (s[i]) {
      case '\t': fputs("\\t", events); break;
      case '\n': fputs("\\n", events); break;
      case '\r': fputs("\\r", events); break;
      case '\\': fputs("\\\\", events); break;
      default: fputc(s[i], events);
      }
   }
}

static int in_student_file(cob_module *m)
{
   if (!m || !m->module_sources)
      return 0;
   const char *f = m->module_sources[COB_GET_FILE_NUM(m->module_stmt)];
   const char *slash = f ? strrchr(f, '/') : NULL;
   return f && strcmp(slash ? slash + 1 : f, student_file) == 0;
}

static int line_of(cob_module *m) { return (int)COB_GET_LINE_NUM(m->module_stmt); }

/* ---- Items: a copy of every elementary item, taken through the -fdump block ---- */

// One copy for each program in main.cob, so a CALL into a nested program and back
// compares each program with its own last copy.
struct snap {
   cob_module *module;
   int (*function)(int, void *);
   int count, cap, last_line;
   char **names;
   unsigned char **data;
   size_t *size;
};
static struct snap snaps[64];
static int nsnaps;
static struct snap *collecting;
static int collect_index;

static struct snap *snap_for(cob_module *m)
{
   for (int i = 0; i < nsnaps; i++)
      if (snaps[i].module == m)
         return &snaps[i];
   if (nsnaps == 64)
      return NULL;
   snaps[nsnaps].module = m;
   snaps[nsnaps].count = -1;
   return &snaps[nsnaps++];
}

static void report(int line, const char *name, cob_field *f)
{
   char value[4096];
   const char *s = cob_get_field_str(f, value, sizeof value);
   size_t n = strlen(s);
   // A PIC X item is padded with spaces to its size, and DISPLAY shows them too.
   while (n > 0 && s[n - 1] == ' ')
      n--;
   fprintf(events, "@variable_changed\t%d\t", line);
   put_escaped(name, strlen(name));
   fputc('\t', events);
   put_escaped(s, n);
   fputc('\n', events);
}

// The -fdump block calls this once for each item, and once for each entry of a table.
void worlds_dump_field_ext(const int level, const char *name, cob_field *f_addr,
                           const cob_uli_t offset, const cob_u32_t indexes, ...)
{
   struct snap *s = collecting;
   if (!s || !f_addr || !f_addr->data || COB_FIELD_TYPE(f_addr) == COB_TYPE_GROUP ||
       (level == 77 && strcmp(name, "RETURN-CODE") == 0))
      return;

   cob_field f = *f_addr;
   char full[256];
   size_t adjust = offset;
   int pos = snprintf(full, sizeof full, "%s", name);
   va_list ap;
   va_start(ap, indexes);
   for (cob_u32_t i = 0; i < indexes; i++) {
      cob_u32_t sub = va_arg(ap, cob_u32_t);
      cob_uli_t size = va_arg(ap, cob_uli_t);
      adjust += (size_t)size * sub;
      if (pos < (int)sizeof full)
         pos += snprintf(full + pos, sizeof full - pos, i ? ",%u" : "(%u", sub + 1);
   }
   va_end(ap);
   if (indexes && pos < (int)sizeof full)
      snprintf(full + pos, sizeof full - pos, ")");
   f.data += adjust;

   int i = collect_index++;
   if (i >= s->cap) {
      s->cap = s->cap ? s->cap * 2 : 64;
      s->names = realloc(s->names, s->cap * sizeof *s->names);
      s->data = realloc(s->data, s->cap * sizeof *s->data);
      s->size = realloc(s->size, s->cap * sizeof *s->size);
   }
   if (s->count < 0 || i >= s->count) {
      // The first copy keeps the starting values, and reports nothing.
      s->names[i] = strdup(full);
      s->data[i] = malloc(f.size);
      s->size[i] = f.size;
      memcpy(s->data[i], f.data, f.size);
      return;
   }
   if (s->size[i] == f.size && memcmp(s->data[i], f.data, f.size) != 0) {
      memcpy(s->data[i], f.data, f.size);
      report(s->last_line, full, &f);
   }
}

// The dump block also writes section headings, which the tracer doesn't need.
void worlds_dump_output(const char *heading) { (void)heading; }

// libcob keeps a pointer to each top-level program's function in module_cancel. A nested
// program has none there, so bin/build-program.sh adds a call to this to its set-up code.
void worlds_register_program(cob_module *m, void *function)
{
   struct snap *s = snap_for(m);
   if (s)
      s->function = (int (*)(int, void *))function;
}

// Sends what the program's last line changed, and remembers next_line as the line
// that the next changes belong to.
static void compare_items(cob_module *m, int next_line)
{
   struct snap *s = snap_for(m);
   if (!s)
      return;
   if (!s->function && m->module_cancel.funcvoid)
      s->function = (int (*)(int, void *))m->module_cancel.funcvoid;
   if (!s->function)
      return;
   collecting = s;
   collect_index = 0;
   // Entry -10 jumps to the program's dump block and returns, without running its code.
   // The block reads LINKAGE items from the addresses the program last received, so the
   // second argument is unused.
   s->function(-10, NULL);
   if (s->count < 0)
      s->count = collect_index;
   collecting = NULL;
   s->last_line = next_line;
}

/* ---- Run-time errors ---- */

// The name of the last exception, such as EC-BOUND-SUBSCRIPT, as FUNCTION EXCEPTION-STATUS gives it.
static void put_exception_name(void)
{
   cob_field *status = cob_intr_exception_status();
   size_t n = status && status->data ? status->size : 0;
   while (n && status->data[n - 1] == ' ')
      n--;
   if (n)
      put_escaped((const char *)status->data, n);
}

// libcob calls this with the message of every run-time error, such as
// "main.cob:12: subscript of 'WS-T' out of bounds: 4", and then stops the program.
static int on_runtime_error(char *message)
{
   open_events();
   cob_module *innermost = NULL;
   for (cob_module *m = cob_get_global_ptr()->cob_current_module; m && !innermost; m = m->next)
      if (in_student_file(m))
         innermost = m;

   const char *text = message;
   size_t prefix = strlen(student_file);
   if (strncmp(text, student_file, prefix) == 0 && text[prefix] == ':') {
      const char *after = strstr(text, ": ");
      if (after)
         text = after + 2;
   }
   if (strncmp(text, "error: ", 7) == 0)
      text += 7;
   size_t n = strlen(text);
   while (n && (text[n - 1] == ' ' || text[n - 1] == '\n'))
      n--;

   fputs("@error_raised\truntime\t", events);
   if (innermost)
      fprintf(events, "%d", line_of(innermost));
   fputc('\t', events);
   put_exception_name();
   fputc('\t', events);
   put_escaped(text, n);
   fputs("\traw\t", events);
   put_escaped(message, strlen(message));
   fputc('\n', events);

   // Innermost first: the line that failed, then each CALL or PERFORM that led to it.
   // A paragraph's frame names the paragraph, and a program's own code names the program.
   for (cob_module *m = cob_get_global_ptr()->cob_current_module; m; m = m->next)
      if (in_student_file(m)) {
         const char *where = m->paragraph_name ? m->paragraph_name
                           : m->section_name   ? m->section_name
                                               : m->module_name;
         fprintf(events, "@error_frame_added\t%d\t%s\t", line_of(m), student_file);
         put_escaped(where, strlen(where));
         fputc('\n', events);
      }
   flush_events();
   // libcob goes on to print its own message to stderr and stop the program.
   return 1;
}

static void register_error_handler(void)
{
   static int registered;
   static int (*handler)(char *) = on_runtime_error;
   if (registered)
      return;
   registered = 1;
   cob_sys_error_proc("\0", &handler);
}

/* ---- Lines ---- */

static int lines_sent;
static int lines_stopped;
static int last_line = -1;

void worlds_trace_statement(const enum cob_statement stmt)
{
   cob_module *m = cob_get_global_ptr()->cob_current_module;
   if (lines_stopped || !in_student_file(m))
      return;
   open_events();
   register_error_handler();

   int line = line_of(m);
   compare_items(m, line);

   // Two statements on one line, and the steps of a PERFORM VARYING, would announce the
   // same line twice in a row. Changes made between them name the line, so they join the
   // line's step. After a CALL, the line is a new step.
   if (line != last_line) {
      if (++lines_sent > LINE_LIMIT) {
         fprintf(events, "@lines_stopped\t%d\n", line);
         lines_stopped = 1;
         flush_events();
         return;
      }
      fprintf(events, "@line_started\t%d\n", line);
   }
   last_line = line;

   if (stmt == STMT_CALL) {
      flush_events();
      // A statement on the same line after the CALL is a new step, after the world's reply.
      last_line = -1;
   }
}

/* ---- Prints ---- */

// DISPLAY calls this in place of libcob's cob_display. For stdout, which is device 0, it lets
// libcob write the text into memory, so the text is exactly what DISPLAY would print, and sends
// it with the line of the innermost program in main.cob. A DISPLAY in the world's library
// therefore names the student's CALL line. Other devices, such as SYSERR, keep libcob's handling.
void worlds_display(const int to_device, const int newline, const int varcnt, ...)
{
   cob_field *fields[256];
   int count = varcnt < 256 ? varcnt : 256;
   va_list ap;
   va_start(ap, varcnt);
   for (int i = 0; i < count; i++)
      fields[i] = va_arg(ap, cob_field *);
   va_end(ap);

   if (to_device != 0) {
      for (int i = 0; i < count; i++)
         cob_display(to_device, newline && i == count - 1, 1, fields[i]);
      if (count == 0)
         cob_display(to_device, newline, 0);
      return;
   }

   open_events();
   char *text = NULL;
   size_t size = 0;
   FILE *memory = open_memstream(&text, &size);
   FILE *real_stdout = stdout;
   fflush(real_stdout);
   // libcob writes DISPLAY's text to whatever stdout is when it is called.
   stdout = memory;
   for (int i = 0; i < count; i++)
      cob_display(0, newline && i == count - 1, 1, fields[i]);
   if (count == 0)
      cob_display(0, newline, 0);
   stdout = real_stdout;
   fclose(memory);

   cob_module *m = NULL;
   for (cob_module *c = cob_get_global_ptr()->cob_current_module; c && !m; c = c->next)
      if (in_student_file(c))
         m = c;
   fputs("@stdout_written\t", events);
   if (m)
      fprintf(events, "%d", line_of(m));
   fputc('\t', events);
   put_escaped(text, size);
   fputc('\n', events);
   free(text);
}
