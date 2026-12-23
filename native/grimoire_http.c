/* One HTTP request at a time, through libcurl. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <curl/curl.h>

#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>

#include "grimoire_system.h"

/* Far more than any skill repository; it only guards the memory. */
enum { MOST = 1 << 30 };

typedef struct { char *data; size_t size, room; } buffer;

static size_t collect(char *part, size_t one, size_t length, void *state) {
  buffer *into = state;
  (void)one;
  if (into->size + length > MOST) return 0;
  if (into->size + length > into->room) {
    size_t room = 2 * (into->size + length);
    char *wider = realloc(into->data, room);
    if (wider == NULL) return 0;
    into->data = wider;
    into->room = room;
  }
  memcpy(into->data + into->size, part, length);
  into->size += length;
  return length;
}

/* Keeps the reason phrase of the last status line: "HTTP/1.1 404 Not Found". */
static size_t read_header(char *line, size_t one, size_t length, void *state) {
  char *reason = state;
  (void)one;
  if (length > 5 && memcmp(line, "HTTP/", 5) == 0) {
    const char *space = memchr(line, ' ', length), *end = line + length;
    size_t kept = 0;
    if (space != NULL) space = memchr(space + 1, ' ', (size_t)(end - space - 1));
    if (space != NULL) {
      kept = (size_t)(end - space - 1);
      while (kept > 0 && (space[kept] == '\r' || space[kept] == '\n')) kept--;
      if (kept > 255) kept = 255;
      memcpy(reason, space + 1, kept);
    }
    reason[kept] = 0;
  }
  return length;
}

/* Where Linux distributions keep the certificates that a static build cannot know about. */
static const char *certificates(void) {
  static const char *const places[] = {
      "/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt",
      "/etc/ssl/ca-bundle.pem", "/etc/ssl/cert.pem", NULL};
  const char *given = getenv("SSL_CERT_FILE");
  if (given != NULL && *given) return given;
#ifndef __APPLE__
  for (int i = 0; places[i] != NULL; i++) {
    FILE *file = fopen(places[i], "r");
    if (file != NULL) {
      fclose(file);
      return places[i];
    }
  }
#else
  (void)places;
#endif
  return NULL;
}

value grimoire_http(value url, value headers, value body) {
  CAMLparam3(url, headers, body);
  CAMLlocal1(result);
  static int ready = 0;
  struct curl_slist *list = NULL;
  buffer content = {NULL, 0, 0};
  char reason[256] = "";
  long status = 0;
  const char *authorities = certificates();
  if (!ready) {
    curl_global_init(CURL_GLOBAL_DEFAULT);
    ready = 1;
  }
  CURL *curl = curl_easy_init();
  if (curl == NULL) caml_raise_out_of_memory();
  for (mlsize_t i = 0; i < Wosize_val(headers); i++) list = curl_slist_append(list, String_val(Field(headers, i)));
  /* Strings are copied by libcurl. */
  curl_easy_setopt(curl, CURLOPT_URL, String_val(url));
  curl_easy_setopt(curl, CURLOPT_HTTPHEADER, list);
  curl_easy_setopt(curl, CURLOPT_USERAGENT, "ghostpaw-grimoire");
  if (Is_some(body)) {
    curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)caml_string_length(Some_val(body)));
    curl_easy_setopt(curl, CURLOPT_COPYPOSTFIELDS, String_val(Some_val(body)));
  }
  /* HTTP/2 has no reason phrases. */
  curl_easy_setopt(curl, CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_1_1);
  curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "http,https");
  curl_easy_setopt(curl, CURLOPT_REDIR_PROTOCOLS_STR, "http,https");
  curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
  curl_easy_setopt(curl, CURLOPT_MAXREDIRS, 20L);
  curl_easy_setopt(curl, CURLOPT_ACCEPT_ENCODING, "");
  curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 10L);
  /* Gives up when nothing arrives for five minutes, like fetch in Node.js. */
  curl_easy_setopt(curl, CURLOPT_LOW_SPEED_LIMIT, 1L);
  curl_easy_setopt(curl, CURLOPT_LOW_SPEED_TIME, 300L);
  curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
  if (authorities != NULL) curl_easy_setopt(curl, CURLOPT_CAINFO, authorities);
  curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, collect);
  curl_easy_setopt(curl, CURLOPT_WRITEDATA, &content);
  curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, read_header);
  curl_easy_setopt(curl, CURLOPT_HEADERDATA, reason);
  caml_enter_blocking_section();
  CURLcode outcome = curl_easy_perform(curl);
  curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status);
  curl_slist_free_all(list);
  curl_easy_cleanup(curl);
  caml_leave_blocking_section();
  if (outcome != CURLE_OK) {
    free(content.data);
    grimoire_raise("ECONNFAILED", "fetch failed");
  }
  result = caml_alloc_tuple(3);
  Store_field(result, 0, Val_long(status));
  Store_field(result, 1, caml_copy_string(reason));
  Store_field(result, 2, caml_alloc_initialized_string(content.size, content.size ? content.data : ""));
  free(content.data);
  CAMLreturn(result);
}
