/* System errors, told like Node.js tells them. */
#include <caml/mlvalues.h>
#include <caml/misc.h>

const char *grimoire_error_name(int code);

/* Raises [Fault.System] for the current [errno]. */
CAMLnoret void grimoire_fail(const char *call, const char *path);

/* Raises [Fault.System] with a code and a message. */
CAMLnoret void grimoire_raise(const char *code, const char *message);

/* The path as C sees it; raises if it holds a NUL, behind which C would not see anything. */
const char *grimoire_path(value path);
