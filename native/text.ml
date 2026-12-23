(** String operations used by the core. Lengths and offsets are only ever applied to ASCII. *)

let length = String.length
let code text index = Char.code (String.unsafe_get text index)
let concat = String.concat
let sub = String.sub
let trim_end = Unicode.trim_end
let trim = Unicode.trim
let trim_start = Unicode.trim_start
let lowercase = Unicode.lowercase
let capitalize = String.capitalize_ascii

type sort_key = Unicode.sort_key

let sort_key = Unicode.sort_key
let compare_keys = Unicode.compare_keys
let is_blank text = Unicode.space_end text 0 = String.length text
let starts_with text prefix = String.starts_with ~prefix text
let ends_with text suffix = String.ends_with ~suffix text
let pad_end text width = text ^ String.make (max 0 (width - String.length text)) ' '
let pad_number number = if number < 10 then "0" ^ string_of_int number else string_of_int number
let is_digits text = text <> "" && String.for_all (fun c -> c >= '0' && c <= '9') text

(** Byte offset of [pattern] at or after [from]. *)
let find_from text from pattern =
  let size = String.length pattern in
  let last = String.length text - size in
  let rec matches at k = k = size || (String.unsafe_get text (at + k) = String.unsafe_get pattern k && matches at (k + 1)) in
  let rec search at =
    if at > last then -1 else if matches at 0 then at else search (at + 1)
  in
  search from

let index text pattern = match find_from text 0 pattern with -1 -> None | at -> Some at
let contains text pattern = find_from text 0 pattern >= 0

let replace_all text pattern replacement =
  match find_from text 0 pattern with
  | -1 -> text
  | first ->
      let buffer = Buffer.create (String.length text + 16) in
      let rec go from at =
        Buffer.add_substring buffer text from (at - from);
        Buffer.add_string buffer replacement;
        let next = at + String.length pattern in
        match find_from text next pattern with
        | -1 -> Buffer.add_substring buffer text next (String.length text - next)
        | found -> go next found
      in
      go 0 first;
      Buffer.contents buffer

(** Runs of ASCII letters and digits in the lowercase form of the text. *)
let tokens text =
  let size = String.length text in
  (* Two capitals outside ASCII have lowercase forms inside: dotted I and the Kelvin sign. *)
  let special at =
    let is code index = at + index < size && String.unsafe_get text (at + index) = code in
    if is '\xc4' 0 && is '\xb0' 1 then 2 else if is '\xe2' 0 && is '\x84' 1 && is '\xaa' 2 then 3 else 0
  in
  let word = Buffer.create 32 in
  let flush found =
    if Buffer.length word = 0 then found
    else
      let token = Buffer.contents word in
      Buffer.clear word;
      token :: found
  in
  let rec go found at =
    if at >= size then List.rev (flush found)
    else
      match String.unsafe_get text at with
      | ('a' .. 'z' | '0' .. '9') as c ->
          Buffer.add_char word c;
          go found (at + 1)
      | 'A' .. 'Z' as c ->
          Buffer.add_char word (Char.unsafe_chr (Char.code c + 32));
          go found (at + 1)
      | '\xc4' | '\xe2' -> (
          match special at with
          | 0 -> go (flush found) (at + 1)
          | 2 ->
              (* Its dot is a character of its own. *)
              Buffer.add_char word 'i';
              go (flush found) (at + 2)
          | width ->
              Buffer.add_char word 'k';
              go found (at + width))
      | _ -> go (flush found) (at + 1)
  in
  go [] 0

(** Calls [visit] with every maximal run outside white space. *)
let words text =
  let size = String.length text in
  let rec word start at =
    if at >= size then [ String.sub text start (at - start) ]
    else
      let code, width = Unicode.decode text at in
      if Unicode.is_space code then String.sub text start (at - start) :: next at
      else word start (at + width)
  and next at =
    let start = Unicode.space_end text at in
    if start >= size then [] else word start start
  in
  next 0

(** Every run of white space becomes a single space. *)
let replace_spaces text =
  let inner = String.concat " " (words text) in
  if text = "" then ""
  else if inner = "" then " "
  else
    let last = String.length (Unicode.trim_end text) < String.length text in
    (if Unicode.space_end text 0 > 0 then " " else "") ^ inner ^ if last then " " else ""

let collapse_spaces text = String.concat " " (words text)

(** The rest of the text from [start] on. *)
let from text start = String.sub text start (String.length text - start)

let split text separator =
  let size = String.length separator in
  let[@tail_mod_cons] rec parts start =
    match find_from text start separator with
    | -1 -> [ from text start ]
    | at -> String.sub text start (at - start) :: parts (at + size)
  in
  parts 0

let last_index text pattern =
  let rec search found at =
    match find_from text at pattern with -1 -> found | at -> search (Some at) (at + 1)
  in
  search None 0

(** How many white space characters the text starts with. *)
let indentation text =
  let stop = Unicode.space_end text 0 in
  let rec count found at = if at >= stop then found else count (found + 1) (at + snd (Unicode.decode text at)) in
  count 0 0

(** The text without its first [count] characters, all of them white space. *)
let outdent text count =
  let rec skip count at = if count = 0 then from text at else skip (count - 1) (at + snd (Unicode.decode text at)) in
  skip count 0

(** Whether no half of a surrogate pair stands alone. *)
let is_well_formed text = Unicode.well_formed text = text

(** Length in UTF-16 code units. *)
let measure text = Unicode.fold (fun size code -> if code < 0x10000 then size + 1 else size + 2) 0 text

(** UTF-16 code units. *)
let units text =
  let split units code =
    if code < 0x10000 then code :: units
    else
      let rest = code - 0x10000 in
      (0xdc00 lor (rest land 0x3ff)) :: (0xd800 lor (rest lsr 10)) :: units
  in
  Array.of_list (List.rev (Unicode.fold split [] text))

(** The first [count] UTF-16 code units. *)
let first count text =
  if String.length text <= count then text
  else
    let buffer = Buffer.create (4 * count) in
    let rec go at used =
      if at < String.length text && used < count then
        let code, width = Unicode.decode text at in
        if code < 0x10000 then (
          Unicode.add buffer code;
          go (at + width) (used + 1))
        else if used + 2 <= count then (
          Unicode.add buffer code;
          go (at + width) (used + 2))
        else Unicode.add buffer (0xd800 lor ((code - 0x10000) lsr 10))
    in
    go 0 0;
    Buffer.contents buffer

(** The two characters besides carriage return and newline that end a line for JavaScript. *)
let unicode_breaks = [ "\u{2028}"; "\u{2029}" ]
