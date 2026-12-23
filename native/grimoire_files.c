/* File system primitives. */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

#include "grimoire_system.h"

const char *grimoire_error_name(int code) {
  switch (code) {
  case ENOENT: return "ENOENT";
  case ENOTDIR: return "ENOTDIR";
  case ENOTEMPTY: return "ENOTEMPTY";
  case EEXIST: return "EEXIST";
  case EACCES: return "EACCES";
  case EPERM: return "EPERM";
  case EROFS: return "EROFS";
  case EISDIR: return "EISDIR";
  case ENOSPC: return "ENOSPC";
  case ENAMETOOLONG: return "ENAMETOOLONG";
  case ELOOP: return "ELOOP";
  case EMFILE: return "EMFILE";
  case EXDEV: return "EXDEV";
  case EINVAL: return "EINVAL";
  default: return "EIO";
  }
}

static const char *error_text(int code) {
  switch (code) {
  case ENOENT: return "no such file or directory";
  case ENOTDIR: return "not a directory";
  case ENOTEMPTY: return "directory not empty";
  case EEXIST: return "file already exists";
  case EACCES: return "permission denied";
  case EPERM: return "operation not permitted";
  case EROFS: return "read-only file system";
  case EISDIR: return "illegal operation on a directory";
  case ENOSPC: return "no space left on device";
  case ENAMETOOLONG: return "name too long";
  case ELOOP: return "too many symbolic links encountered";
  case EMFILE: return "too many open files";
  case EXDEV: return "cross-device link not permitted";
  case EINVAL: return "invalid argument";
  default: return "i/o error";
  }
}

void grimoire_raise(const char *code, const char *message) {
  CAMLparam0();
  CAMLlocalN(fault, 2);
  fault[0] = caml_copy_string(code);
  fault[1] = caml_copy_string(message);
  caml_raise_with_args(*caml_named_value("grimoire.system"), 2, fault);
  CAMLnoreturn;
}

void grimoire_fail(const char *call, const char *path) {
  char message[PATH_MAX + 128];
  int code = errno;
  snprintf(message, sizeof message, path ? "%s: %s, %s '%s'" : "%s: %s, %s", grimoire_error_name(code),
           error_text(code), call, path);
  grimoire_raise(grimoire_error_name(code), message);
}

const char *grimoire_path(value path) {
  if (!caml_string_is_c_safe(path))
    grimoire_raise("ERR_INVALID_ARG_VALUE", "The path must be a string without null bytes.");
  return String_val(path);
}

/* As in Files.kinds */
enum { MISSING, REGULAR, DIRECTORY, LINK, OTHER };

static int kind_of(mode_t mode) {
  return S_ISREG(mode) ? REGULAR : S_ISDIR(mode) ? DIRECTORY : S_ISLNK(mode) ? LINK : OTHER;
}

value grimoire_file_status(value path, value follow) {
  struct stat info;
  const char *at = grimoire_path(path);
  if ((Bool_val(follow) ? stat(at, &info) : lstat(at, &info)) == 0) return Val_int(kind_of(info.st_mode));
  if (errno == ENOENT || errno == ENOTDIR) return Val_int(MISSING);
  grimoire_fail(Bool_val(follow) ? "stat" : "lstat", at);
}

static struct stat info_of(value path) {
  struct stat info;
  if (stat(grimoire_path(path), &info) != 0) grimoire_fail("stat", String_val(path));
  return info;
}

value grimoire_file_mode(value path) { return Val_int(info_of(path).st_mode & 07777); }

value grimoire_file_size(value path) { return Val_long(info_of(path).st_size); }

value grimoire_modified(value path) {
  struct stat info = info_of(path);
#ifdef __APPLE__
  struct timespec at = info.st_mtimespec;
#else
  struct timespec at = info.st_mtim;
#endif
  return caml_copy_double((double)at.tv_sec * 1000 + (double)at.tv_nsec / 1e6);
}

value grimoire_realpath(value path) {
  char resolved[PATH_MAX];
  if (realpath(grimoire_path(path), resolved) == NULL) grimoire_fail("realpath", String_val(path));
  return caml_copy_string(resolved);
}

value grimoire_cwd(value unit) {
  char path[PATH_MAX];
  (void)unit;
  if (getcwd(path, sizeof path) == NULL) grimoire_fail("uv_cwd", NULL);
  return caml_copy_string(path);
}

value grimoire_scan(value path) {
  CAMLparam1(path);
  CAMLlocal3(found, wider, entry);
  mlsize_t count = 0, room = 16;
  DIR *directory = opendir(grimoire_path(path));
  if (directory == NULL) grimoire_fail("scandir", String_val(path));
  found = caml_alloc(room, 0);
  for (;;) {
    struct dirent *next;
    int kind;
    errno = 0;
    next = readdir(directory);
    if (next == NULL) break;
    if (strcmp(next->d_name, ".") == 0 || strcmp(next->d_name, "..") == 0) continue;
    switch (next->d_type) {
    case DT_REG: kind = REGULAR; break;
    case DT_DIR: kind = DIRECTORY; break;
    case DT_LNK: kind = LINK; break;
    case DT_UNKNOWN: {
      /* Not every file system tells. */
      struct stat info;
      kind = fstatat(dirfd(directory), next->d_name, &info, AT_SYMLINK_NOFOLLOW) == 0 ? kind_of(info.st_mode) : OTHER;
      break;
    }
    default: kind = OTHER;
    }
    if (count == room) {
      wider = caml_alloc(2 * room, 0);
      for (mlsize_t i = 0; i < room; i++) Store_field(wider, i, Field(found, i));
      found = wider;
      room *= 2;
    }
    entry = caml_alloc_tuple(2);
    Store_field(entry, 0, caml_copy_string(next->d_name));
    Store_field(entry, 1, Val_int(kind));
    Store_field(found, count++, entry);
  }
  if (errno != 0) {
    int code = errno;
    closedir(directory);
    errno = code;
    grimoire_fail("scandir", String_val(path));
  }
  closedir(directory);
  if (count == 0) CAMLreturn(Atom(0));
  wider = caml_alloc(count, 0);
  for (mlsize_t i = 0; i < count; i++) Store_field(wider, i, Field(found, i));
  CAMLreturn(wider);
}

/* Closes the file and raises for what went wrong before. */
CAMLnoret static void fail_open(int fd, const char *call, const char *path) {
  int code = errno;
  close(fd);
  errno = code;
  grimoire_fail(call, path);
}

value grimoire_read_file(value path) {
  CAMLparam1(path);
  CAMLlocal2(content, wider);
  struct stat info;
  size_t done = 0, room;
  int fd = open(grimoire_path(path), O_RDONLY | O_CLOEXEC);
  if (fd < 0) grimoire_fail("open", String_val(path));
  if (fstat(fd, &info) != 0) fail_open(fd, "fstat", String_val(path));
  if (S_ISDIR(info.st_mode)) {
    errno = EISDIR;
    fail_open(fd, "read", NULL);
  }
  /* The size is only a guess: the file may be growing, or not be a regular one. */
  room = S_ISREG(info.st_mode) && info.st_size > 0 ? (size_t)info.st_size : 4096;
  content = caml_alloc_string(room);
  for (;;) {
    char probe;
    ssize_t length = done < room ? read(fd, Bytes_val(content) + done, room - done) : read(fd, &probe, 1);
    if (length < 0 && errno == EINTR) continue;
    if (length < 0) fail_open(fd, "read", NULL);
    if (length == 0) break;
    if (done == room) {
      wider = caml_alloc_string(2 * room);
      memcpy(Bytes_val(wider), String_val(content), done);
      Bytes_val(wider)[done] = (unsigned char)probe;
      content = wider;
      room *= 2;
    }
    done += (size_t)length;
  }
  close(fd);
  if (done < room) content = caml_alloc_initialized_string(done, String_val(content));
  CAMLreturn(content);
}

/* Whether everything was written. */
static int write_whole(int fd, const char *content, size_t size) {
  while (size > 0) {
    ssize_t length = write(fd, content, size);
    if (length < 0 && errno == EINTR) continue;
    if (length < 0) return 0;
    content += length;
    size -= (size_t)length;
  }
  return 1;
}

static value write_file(value path, value content, int flags, int mode) {
  int fd = open(grimoire_path(path), O_WRONLY | O_CLOEXEC | flags, mode);
  if (fd < 0) grimoire_fail("open", String_val(path));
  if (!write_whole(fd, String_val(content), caml_string_length(content))) fail_open(fd, "write", NULL);
  close(fd);
  return Val_unit;
}

value grimoire_write_file(value path, value content, value mode) {
  return write_file(path, content, O_CREAT | O_TRUNC, Int_val(mode));
}

value grimoire_append(value path, value content) { return write_file(path, content, O_APPEND, 0); }

value grimoire_create_new(value path, value content) {
  int fd = open(grimoire_path(path), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
  if (fd < 0 && errno == EEXIST) return Val_false;
  if (fd < 0) grimoire_fail("open", String_val(path));
  if (!write_whole(fd, String_val(content), caml_string_length(content))) fail_open(fd, "write", NULL);
  close(fd);
  return Val_true;
}

/* Like fs.copyFile: contents and permissions. */
value grimoire_copy_file(value from, value to) {
  const char *source = grimoire_path(from), *target = grimoire_path(to);
  struct stat info;
  char part[65536];
  ssize_t length;
  int in = open(source, O_RDONLY | O_CLOEXEC), out;
  if (in < 0) grimoire_fail("copyfile", source);
  if (fstat(in, &info) != 0) fail_open(in, "copyfile", source);
  out = open(target, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, info.st_mode & 0777);
  if (out < 0) fail_open(in, "copyfile", target);
  while ((length = read(in, part, sizeof part)) != 0) {
    if (length < 0 && errno == EINTR) continue;
    if (length < 0 || !write_whole(out, part, (size_t)length)) {
      int code = errno;
      close(out);
      errno = code;
      fail_open(in, "copyfile", source);
    }
  }
  fchmod(out, info.st_mode & 0777);
  close(out);
  close(in);
  return Val_unit;
}

value grimoire_mkdir(value path, value mode) {
  return caml_copy_string(mkdir(grimoire_path(path), Int_val(mode)) == 0 ? "" : grimoire_error_name(errno));
}

value grimoire_chmod(value path, value mode) {
  if (chmod(grimoire_path(path), Int_val(mode)) != 0) grimoire_fail("chmod", String_val(path));
  return Val_unit;
}

value grimoire_unlink(value path) {
  if (unlink(grimoire_path(path)) != 0) grimoire_fail("unlink", String_val(path));
  return Val_unit;
}

value grimoire_rmdir(value path) {
  if (rmdir(grimoire_path(path)) != 0) grimoire_fail("rmdir", String_val(path));
  return Val_unit;
}

value grimoire_rename(value from, value to) {
  if (rename(grimoire_path(from), grimoire_path(to)) != 0) grimoire_fail("rename", String_val(from));
  return Val_unit;
}

value grimoire_mkdtemp(value pattern) {
  char path[PATH_MAX];
  snprintf(path, sizeof path, "%s", grimoire_path(pattern));
  if (mkdtemp(path) == NULL) grimoire_fail("mkdtemp", String_val(pattern));
  return caml_copy_string(path);
}

value grimoire_readlink(value path) {
  char target[PATH_MAX];
  ssize_t length = readlink(grimoire_path(path), target, sizeof target);
  if (length < 0) grimoire_fail("readlink", String_val(path));
  return caml_alloc_initialized_string((mlsize_t)length, target);
}

value grimoire_symlink(value target, value path) {
  if (symlink(grimoire_path(target), grimoire_path(path)) != 0) grimoire_fail("symlink", String_val(path));
  return Val_unit;
}

value grimoire_link(value path, value other) {
  if (link(grimoire_path(path), grimoire_path(other)) != 0) grimoire_fail("link", String_val(other));
  return Val_unit;
}
