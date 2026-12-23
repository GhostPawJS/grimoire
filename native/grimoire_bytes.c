/* Unpacking gzip data, SHA-256 (FIPS 180-4) and finding a text in another. */
#define _GNU_SOURCE
#include <stdint.h>
#include <string.h>

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <zlib.h>

value grimoire_gunzip(value packed, value limit) {
  CAMLparam2(packed, limit);
  CAMLlocal1(content);
  z_stream stream;
  size_t most = (size_t)Long_val(limit), size = caml_string_length(packed), room = 65536, done = 0;
  /* The collector may move the packed bytes, but nothing is allocated from it before the end. */
  unsigned char *data = caml_stat_alloc(room);
  int state = Z_OK;
  memset(&stream, 0, sizeof stream);
  /* 16 asks for gzip, and nothing else. */
  if (inflateInit2(&stream, 16 + MAX_WBITS) != Z_OK) caml_raise_out_of_memory();
  stream.next_in = (unsigned char *)String_val(packed);
  size_t left = size;
  while (state != Z_STREAM_END && done <= most) {
    if (done == room) data = caml_stat_resize(data, room *= 2);
    uInt input = left > 1u << 30 ? 1u << 30 : (uInt)left, space = room - done > 1u << 30 ? 1u << 30 : (uInt)(room - done);
    stream.avail_in = input;
    stream.next_out = data + done;
    stream.avail_out = space;
    state = inflate(&stream, Z_NO_FLUSH);
    left -= input - stream.avail_in;
    done += space - stream.avail_out;
    if (state == Z_STREAM_END) {
      /* Another member may follow; what else follows is padding. */
      if (left >= 2 && stream.next_in[0] == 0x1f && stream.next_in[1] == 0x8b) state = inflateReset(&stream);
    } else if (state != Z_OK)
      break;
  }
  inflateEnd(&stream);
  if (state != Z_STREAM_END || done > most) {
    caml_stat_free(data);
    caml_failwith(done > most ? "The archive is too large" : left == 0 ? "The archive is incomplete" : "The archive is damaged");
  }
  content = caml_alloc_initialized_string(done, (char *)data);
  caml_stat_free(data);
  CAMLreturn(content);
}

static const uint32_t rounds[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};

#define ROTATE(x, n) ((x) >> (n) | (x) << (32 - (n)))

static void digest_block(uint32_t state[8], const unsigned char *block) {
  uint32_t w[64], s[8];
  for (int i = 0; i < 16; i++)
    w[i] = (uint32_t)block[4 * i] << 24 | block[4 * i + 1] << 16 | block[4 * i + 2] << 8 | block[4 * i + 3];
  for (int i = 16; i < 64; i++)
    w[i] = w[i - 16] + w[i - 7] + (ROTATE(w[i - 15], 7) ^ ROTATE(w[i - 15], 18) ^ w[i - 15] >> 3) +
           (ROTATE(w[i - 2], 17) ^ ROTATE(w[i - 2], 19) ^ w[i - 2] >> 10);
  memcpy(s, state, sizeof s);
  for (int i = 0; i < 64; i++) {
    uint32_t a = s[7] + (ROTATE(s[4], 6) ^ ROTATE(s[4], 11) ^ ROTATE(s[4], 25)) +
                 ((s[4] & s[5]) ^ (~s[4] & s[6])) + rounds[i] + w[i];
    uint32_t b = (ROTATE(s[0], 2) ^ ROTATE(s[0], 13) ^ ROTATE(s[0], 22)) +
                 ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]));
    memmove(s + 1, s, 7 * sizeof *s);
    s[4] += a;
    s[0] = a + b;
  }
  for (int i = 0; i < 8; i++) state[i] += s[i];
}

value grimoire_sha256(value text) {
  static const char digits[] = "0123456789abcdef";
  uint32_t state[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
  const unsigned char *data = (const unsigned char *)String_val(text);
  size_t size = caml_string_length(text), whole = size / 64 * 64, rest = size - whole;
  unsigned char last[128] = {0};
  char hex[65] = {0};
  for (size_t at = 0; at < whole; at += 64) digest_block(state, data + at);
  memcpy(last, data + whole, rest);
  last[rest] = 0x80;
  size_t end = rest < 56 ? 64 : 128;
  for (int i = 0; i < 8; i++) last[end - 1 - i] = (unsigned char)((uint64_t)size * 8 >> 8 * i);
  for (size_t at = 0; at < end; at += 64) digest_block(state, last + at);
  for (int i = 0; i < 64; i++) hex[i] = digits[state[i / 8] >> (28 - 4 * (i % 8)) & 15];
  return caml_copy_string(hex);
}

/* Where [pattern] begins in [text] at or after [from], else -1. */
intnat grimoire_find(value text, intnat from, value pattern) {
  size_t size = caml_string_length(text);
  if ((size_t)from > size) return -1;
  const char *start = String_val(text) + from;
  const char *found = memmem(start, size - from, String_val(pattern), caml_string_length(pattern));
  return found == NULL ? -1 : found - String_val(text);
}
