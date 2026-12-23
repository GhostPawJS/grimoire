(** Runs of bytes. *)

type t = string

let length = String.length
let byte text index = Char.code (String.get text index)
let sub = String.sub
let join = ( ^ )

(** The bytes decoded as UTF-8, without a byte order mark. *)
let text bytes =
  let text = Unicode.of_bytes bytes in
  if String.starts_with ~prefix:"\xef\xbb\xbf" text then String.sub text 3 (String.length text - 3)
  else text

let of_text = Unicode.well_formed

(** Unpacks gzip data, all members of it; fails beyond [limit] bytes. *)
external gunzip : t -> limit:int -> t = "grimoire_gunzip"

external sha256 : string -> string = "grimoire_sha256"

(** The hash of the text's UTF-8 form, in hexadecimal digits. *)
let hash text = sha256 (Unicode.well_formed text)

let of_bytes bytes = String.init (Array.length bytes) (fun index -> Char.chr (bytes.(index) land 255))
