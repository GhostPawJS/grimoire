(** Writes tar and gzip files, honest and otherwise. *)

type body = File of string | Program of string | Folder | Soft_link of string | Hard_link of string | Special of char
type item = { name : string; body : body }

(** How a name longer than 100 bytes is written. *)
type style = Ustar | Pax | Gnu

let block = 512

(* {1 Tar} *)

let put header at text = Bytes.blit_string text 0 header at (String.length text)

(** Computes the sum of a header anew. *)
let seal header =
  put header 148 "        ";
  let sum = ref 0 in
  Bytes.iter (fun byte -> sum := !sum + Char.code byte) header;
  put header 148 (Printf.sprintf "%06o\000 " !sum)

let cut size text = String.sub text 0 (min size (String.length text))

let header ?(prefix = "") ~kind ~mode ~name ~target size =
  let header = Bytes.make block '\000' in
  put header 0 (cut 100 name);
  put header 100 (Printf.sprintf "%07o" mode);
  put header 108 "0000000";
  put header 116 "0000000";
  put header 124 (Printf.sprintf "%011o" size);
  put header 136 "00000000000";
  Bytes.set header 156 kind;
  put header 157 (cut 100 target);
  put header 257 "ustar\00000";
  put header 345 (cut 155 prefix);
  seal header;
  Bytes.to_string header

let padded text = text ^ String.make ((block - (String.length text mod block)) mod block) '\000'

(* "<length> <key>=<value>\n", where the length counts its own digits. *)
let pax_record key value =
  let rest = Printf.sprintf " %s=%s\n" key value in
  let rec fit length =
    let whole = String.length (string_of_int length) + String.length rest in
    if whole = length then length else fit whole
  in
  string_of_int (fit (String.length rest)) ^ rest

let extension kind text = header ~kind ~mode:0o644 ~name:"././@LongLink" ~target:"" (String.length text) ^ padded text

let item style { name; body } =
  let kind, mode, target, content =
    match body with
    | File content -> ('0', 0o644, "", content)
    | Program content -> ('0', 0o755, "", content)
    | Folder -> ('5', 0o755, "", "")
    | Soft_link target -> ('2', 0o777, target, "")
    | Hard_link target -> ('1', 0o644, target, "")
    | Special kind -> (kind, 0o644, "", "")
  in
  let is_long text = String.length text > 100 in
  let before =
    match style with
    | Pax when is_long name || is_long target ->
        extension 'x'
          ((if is_long name then pax_record "path" name else "")
          ^ if is_long target then pax_record "linkpath" target else "")
    | (Gnu | Ustar) when is_long name || is_long target ->
        (if is_long target then extension 'K' (target ^ "\000") else "")
        ^ if is_long name then extension 'L' (name ^ "\000") else ""
    | _ -> ""
  in
  let short =
    match (style, String.index_opt name '/') with
    | Ustar, Some at when not (is_long name) -> Some (String.sub name 0 at, String.sub name (at + 1) (String.length name - at - 1))
    | _ -> None
  in
  let head =
    match short with
    | Some (prefix, name) when prefix <> "" && name <> "" -> header ~prefix ~kind ~mode ~name ~target (String.length content)
    | _ -> header ~kind ~mode ~name ~target (String.length content)
  in
  before ^ head ^ padded content

let tar ?(style = Pax) items = String.concat "" (List.map (item style) items) ^ String.make (2 * block) '\000'

(* {1 Gzip, without compressing anything} *)

let table =
  Array.init 256 (fun index ->
      let value = ref index in
      for _ = 1 to 8 do
        value := if !value land 1 = 1 then 0xedb88320 lxor (!value lsr 1) else !value lsr 1
      done;
      !value)

let crc text =
  String.fold_left (fun crc byte -> table.((crc lxor Char.code byte) land 255) lxor (crc lsr 8)) 0xffffffff text
  lxor 0xffffffff

let little size value = String.init size (fun at -> Char.chr ((value lsr (8 * at)) land 255))

let gzip text =
  let rec blocks at =
    let size = min 65535 (String.length text - at) in
    let is_last = at + size = String.length text in
    (if is_last then "\001" else "\000")
    ^ little 2 size
    ^ little 2 (size lxor 0xffff)
    ^ String.sub text at size
    ^ if is_last then "" else blocks (at + size)
  in
  "\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03" ^ blocks 0 ^ little 4 (crc text) ^ little 4 (String.length text)
