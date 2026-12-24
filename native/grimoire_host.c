/* Clock, time zone, streams, processes and other programs. */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <pwd.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>

#include "grimoire_system.h"

double grimoire_now(value unit) {
  struct timeval now;
  (void)unit;
  gettimeofday(&now, NULL);
  return (double)now.tv_sec * 1000 + now.tv_usec / 1000;
}

double grimoire_zone_offset(double seconds) {
  struct tm local;
  time_t at = (time_t)seconds;
  static int ready = 0;
  if (!ready) {
    tzset();
    ready = 1;
  }
  return localtime_r(&at, &local) != NULL ? (double)local.tm_gmtoff : 0;
}

value grimoire_isatty(value fd) { return Val_bool(isatty(Int_val(fd))); }

value grimoire_pause(value unit) {
  struct timespec millisecond = {0, 1000000};
  caml_enter_blocking_section_no_pending();
  nanosleep(&millisecond, NULL);
  caml_leave_blocking_section();
  return unit;
}

/* A stream that was closed at the start leads nowhere, as with Node.js. Else the next file to be
   opened would take its number and get the output. */
value grimoire_occupy_streams(value unit) {
  for (int fd = 0; fd < 3; fd++)
    if (fcntl(fd, F_GETFD) < 0) open("/dev/null", O_RDWR);
  return unit;
}

/* Streams. Whoever started this program may have made them non-blocking, so both sides wait. */

static int wait_for(int fd, short events) {
  struct pollfd ready = {fd, events, 0};
  if (errno == EINTR) return 1;
  if (errno != EAGAIN && errno != EWOULDBLOCK) return 0;
  poll(&ready, 1, -1);
  return 1;
}

value grimoire_write(value fd, value text) {
  CAMLparam1(text);
  char part[65536];
  mlsize_t size = caml_string_length(text), done = 0;
  while (done < size) {
    size_t length = size - done < sizeof part ? size - done : sizeof part;
    ssize_t written;
    memcpy(part, String_val(text) + done, length);
    caml_enter_blocking_section_no_pending();
    do written = write(Int_val(fd), part, length);
    while (written < 0 && wait_for(Int_val(fd), POLLOUT));
    caml_leave_blocking_section();
    if (written < 0) CAMLreturn(caml_copy_string(strerror(errno)));
    done += (mlsize_t)written;
  }
  CAMLreturn(caml_alloc_string(0));
}

value grimoire_read(value fd, value buffer) {
  CAMLparam1(buffer);
  char part[65536];
  size_t size = caml_string_length(buffer) < sizeof part ? caml_string_length(buffer) : sizeof part;
  ssize_t length;
  caml_enter_blocking_section_no_pending();
  do length = read(Int_val(fd), part, size);
  while (length < 0 && wait_for(Int_val(fd), POLLIN));
  caml_leave_blocking_section();
  /* A closed input is an empty one. */
  if (length < 0 && errno != EBADF) grimoire_fail("read", "stdin");
  if (length > 0) memcpy(Bytes_val(buffer), part, (size_t)length);
  CAMLreturn(Val_long(length > 0 ? length : 0));
}

value grimoire_user_home(value unit) {
  struct passwd *user = getpwuid(getuid());
  (void)unit;
  return caml_copy_string(user && user->pw_dir ? user->pw_dir : "/");
}

value grimoire_pid(value unit) {
  (void)unit;
  return Val_long(getpid());
}

/* A number of its own for every thread, and so for every domain. */
value grimoire_thread(value unit) {
  static atomic_long threads = 0;
  static _Thread_local long number = 0;
  (void)unit;
  if (number == 0) number = ++threads;
  return Val_long(number);
}

value grimoire_is_running(value pid) {
  return Val_bool(kill((pid_t)Long_val(pid), 0) == 0 || errno != ESRCH);
}

/* Other programs */

extern char **environ;

typedef struct { char *data; size_t size, room; } text;

static double milliseconds(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (double)now.tv_sec * 1000 + (double)now.tv_nsec / 1e6;
}

static void append(text *into, const char *part, size_t length) {
  if (into->size + length > into->room) {
    into->room = 2 * (into->size + length);
    into->data = caml_stat_resize_noexc(into->data, into->room);
    if (into->data == NULL) abort();
  }
  memcpy(into->data + into->size, part, length);
  into->size += length;
}

static char **copy_strings(value list, char **first, size_t count) {
  mlsize_t size = Wosize_val(list);
  char **copy = caml_stat_alloc((count + size + 1) * sizeof *copy);
  memcpy(copy, first, count * sizeof *copy);
  for (mlsize_t i = 0; i < size; i++) copy[count + i] = caml_stat_strdup(String_val(Field(list, i)));
  copy[count + size] = NULL;
  return copy;
}

/* Whether the list sets the variable: of two with one name, programs see the first. */
static int is_replaced(const char *variable, value list) {
  const char *end = strchr(variable, '=');
  size_t length = end == NULL ? strlen(variable) : (size_t)(end - variable) + 1;
  for (mlsize_t i = 0; i < Wosize_val(list); i++)
    if (strncmp(String_val(Field(list, i)), variable, length) == 0) return 1;
  return 0;
}

/* Whether the list of names has the one of the variable. */
static int is_named(const char *variable, value names) {
  const char *end = strchr(variable, '=');
  size_t length = end == NULL ? strlen(variable) : (size_t)(end - variable);
  for (mlsize_t i = 0; i < Wosize_val(names); i++) {
    const char *name = String_val(Field(names, i));
    if (strlen(name) == length && memcmp(name, variable, length) == 0) return 1;
  }
  return 0;
}

static void free_strings(char **strings, size_t kept) {
  for (size_t i = kept; strings[i] != NULL; i++) caml_stat_free(strings[i]);
  caml_stat_free(strings);
}

static void close_all(int *ends, int count) {
  for (int i = 0; i < count; i++)
    if (ends[i] >= 0) close(ends[i]);
}

/* Programs start one after another, or one that another thread starts meanwhile inherits an end of a
   pipe and keeps it open. */
static pthread_mutex_t starting = PTHREAD_MUTEX_INITIALIZER;

/* While SIGCHLD is ignored, the system forgets how a program ended, and a failed one would count as
   done. So it is not ignored as long as one runs here. Both functions need the mutex. */
static int running = 0;
static struct sigaction ignored;

static void watch_children(void) {
  struct sigaction usual;
  if (running++ > 0) return;
  if (sigaction(SIGCHLD, NULL, &ignored) != 0) memset(&ignored, 0, sizeof ignored);
  if (ignored.sa_handler != SIG_IGN && !(ignored.sa_flags & SA_NOCLDWAIT)) return;
  memset(&usual, 0, sizeof usual);
  sigemptyset(&usual.sa_mask);
  usual.sa_handler = SIG_DFL;
  sigaction(SIGCHLD, &usual, NULL);
}

static void leave_children(void) {
  struct sigaction now;
  if (--running > 0) return;
  if (ignored.sa_handler != SIG_IGN && !(ignored.sa_flags & SA_NOCLDWAIT)) return;
  /* Unless the program has decided otherwise since. */
  if (sigaction(SIGCHLD, NULL, &now) == 0 && now.sa_handler == SIG_DFL) sigaction(SIGCHLD, &ignored, NULL);
}

/* Starts a program with pipes for its standard streams; answers an error number. */
static int start(char **arguments, char **environment, pid_t *child, int parent[3]) {
  int ends[6] = {-1, -1, -1, -1, -1, -1}, failure = 0;
  posix_spawn_file_actions_t actions;
  posix_spawnattr_t attributes;
  sigset_t signals;
  for (int i = 0; i < 3; i++) {
    if (pipe(ends + 2 * i) != 0) {
      failure = errno;
      close_all(ends, 6);
      return failure;
    }
    fcntl(ends[2 * i], F_SETFD, FD_CLOEXEC);
    fcntl(ends[2 * i + 1], F_SETFD, FD_CLOEXEC);
  }
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_adddup2(&actions, ends[0], 0);
  posix_spawn_file_actions_adddup2(&actions, ends[3], 1);
  posix_spawn_file_actions_adddup2(&actions, ends[5], 2);
  /* What this program ignores is not for others to ignore. */
  posix_spawnattr_init(&attributes);
  sigemptyset(&signals);
  sigaddset(&signals, SIGPIPE);
  sigaddset(&signals, SIGXFSZ);
  sigaddset(&signals, SIGCHLD);
  posix_spawnattr_setsigdefault(&attributes, &signals);
  posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGDEF);
  failure = posix_spawnp(child, arguments[0], &actions, &attributes, arguments, environment);
  posix_spawn_file_actions_destroy(&actions);
  posix_spawnattr_destroy(&attributes);
  close(ends[0]);
  close(ends[3]);
  close(ends[5]);
  parent[0] = ends[1];
  parent[1] = ends[2];
  parent[2] = ends[4];
  if (failure) close_all(parent, 3);
  return failure;
}

/* Writes to a program that may have ended, which must not end this one: SIGPIPE stays blocked for the
   moment and is taken back. */
static ssize_t feed(int fd, const char *input, size_t size) {
#ifdef F_SETNOSIGPIPE
  fcntl(fd, F_SETNOSIGPIPE, 1);
  return write(fd, input, size);
#else
  static const struct timespec now = {0, 0};
  sigset_t pipe, before, pending;
  sigemptyset(&pipe);
  sigaddset(&pipe, SIGPIPE);
  sigpending(&pending);
  pthread_sigmask(SIG_BLOCK, &pipe, &before);
  ssize_t length = write(fd, input, size);
  int error = errno;
  if (length < 0 && error == EPIPE && !sigismember(&pending, SIGPIPE)) sigtimedwait(&pipe, NULL, &now);
  pthread_sigmask(SIG_SETMASK, &before, NULL);
  errno = error;
  return length;
#endif
}

/* Feeds the program and collects what it prints; whether it had to be stopped. */
static int converse(pid_t child, int ends[3], const char *input, size_t size, double timeout, text out[2]) {
  double deadline = milliseconds() + timeout;
  int stopped = 0;
  for (int i = 0; i < 3; i++) fcntl(ends[i], F_SETFL, fcntl(ends[i], F_GETFL) | O_NONBLOCK);
  if (size == 0) {
    close(ends[0]);
    ends[0] = -1;
  }
  while (ends[1] >= 0 || ends[2] >= 0) {
    struct pollfd ready[3] = {{ends[0], POLLOUT, 0}, {ends[1], POLLIN, 0}, {ends[2], POLLIN, 0}};
    double left = deadline - milliseconds();
    if (left <= 0 && !stopped) {
      kill(child, SIGTERM);
      stopped = 1;
      /* What it started itself may keep the pipes open for as long as it likes. */
      break;
    }
    if (poll(ready, 3, (int)left + 1) < 0) continue;
    if (ready[0].revents) {
      ssize_t length = feed(ends[0], input, size);
      if (length > 0) {
        input += length;
        size -= (size_t)length;
      }
      if (size == 0 || (length < 0 && errno != EAGAIN && errno != EINTR)) {
        close(ends[0]);
        ends[0] = -1;
      }
    }
    for (int i = 1; i < 3; i++)
      if (ready[i].revents) {
        char part[65536];
        ssize_t length = read(ends[i], part, sizeof part);
        if (length > 0)
          append(&out[i - 1], part, (size_t)length);
        else if (length == 0 || (errno != EAGAIN && errno != EINTR)) {
          close(ends[i]);
          ends[i] = -1;
        }
      }
  }
  close_all(ends, 3);
  return stopped;
}

/* Runs a program to its end: exit code (128 and more for a signal, -1 out of time, -2 not started),
   standard output and standard error. */
value grimoire_run(value arguments, value extra, value without, value input, value timeout) {
  CAMLparam5(arguments, extra, without, input, timeout);
  CAMLlocal1(result);
  size_t variables = 0, size = caml_string_length(input);
  text out[2] = {{NULL, 0, 0}, {NULL, 0, 0}};
  int ends[3], status = 0, stopped = 0, failure;
  pid_t child;
  while (environ[variables] != NULL) variables++;
  char **inherited = caml_stat_alloc((variables + 1) * sizeof *inherited);
  size_t kept = 0;
  for (size_t i = 0; i < variables; i++)
    if (!is_replaced(environ[i], extra) && !is_named(environ[i], without)) inherited[kept++] = environ[i];
  char **program = copy_strings(arguments, NULL, 0);
  char **environment = copy_strings(extra, inherited, kept);
  caml_stat_free(inherited);
  char *given = caml_stat_alloc(size + 1);
  memcpy(given, String_val(input), size);
  caml_enter_blocking_section_no_pending();
  pthread_mutex_lock(&starting);
  watch_children();
  failure = start(program, environment, &child, ends);
  pthread_mutex_unlock(&starting);
  if (!failure) {
    stopped = converse(child, ends, given, size, Double_val(timeout), out);
    /* Somebody else may have waited for it already: nobody knows then how it ended. */
    while (waitpid(child, &status, 0) < 0)
      if (errno != EINTR) {
        failure = errno;
        out[1].size = 0;
        break;
      }
  }
  pthread_mutex_lock(&starting);
  leave_children();
  pthread_mutex_unlock(&starting);
  caml_leave_blocking_section();
  free_strings(program, 0);
  free_strings(environment, kept);
  caml_stat_free(given);
  result = caml_alloc_tuple(3);
  Store_field(result, 0,
              Val_int(failure ? -2 : stopped ? -1 : WIFSIGNALED(status) ? 128 + WTERMSIG(status) : WEXITSTATUS(status)));
  if (failure) append(&out[1], grimoire_error_name(failure), strlen(grimoire_error_name(failure)));
  for (int i = 0; i < 2; i++) {
    Store_field(result, i + 1, caml_alloc_initialized_string(out[i].size, out[i].size ? out[i].data : ""));
    caml_stat_free(out[i].data);
  }
  CAMLreturn(result);
}
