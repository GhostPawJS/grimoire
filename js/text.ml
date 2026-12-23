(** String operations used by the core. *)

type pattern

external length : string -> int = "length" [@@mel.get]
external code : string -> int -> int = "charCodeAt" [@@mel.send]
external slice : string -> int -> int -> string = "slice" [@@mel.send]
external trim : string -> string = "trim" [@@mel.send]
external trim_end : string -> string = "trimEnd" [@@mel.send]
external trim_start : string -> string = "trimStart" [@@mel.send]
external lowercase : string -> string = "toLowerCase" [@@mel.send]
external uppercase : string -> string = "toUpperCase" [@@mel.send]
external starts_with : string -> string -> bool = "startsWith" [@@mel.send]
external ends_with : string -> string -> bool = "endsWith" [@@mel.send]
external contains : string -> string -> bool = "includes" [@@mel.send]
external index_of : string -> string -> int = "indexOf" [@@mel.send]
external pad_end : string -> int -> string = "padEnd" [@@mel.send]
external replace_literal : string -> string -> (unit -> string) -> string = "replaceAll" [@@mel.send]
external replace : string -> pattern -> string -> string = "replace" [@@mel.send]
external split_by : string -> pattern -> string array = "split" [@@mel.send]
external split_text : string -> string -> string array = "split" [@@mel.send]
external matches : pattern -> string -> bool = "test" [@@mel.send]

(** What names are sorted by, in the order of the process locale. *)
type sort_key

external sort_key : string -> sort_key = "%identity"
external compare_keys : sort_key -> sort_key -> int = "localeCompare" [@@mel.send]
external well_formed : string -> string = "toWellFormed" [@@mel.send]

let concat separator list =
  match list with
  | [] -> ""
  | first :: rest -> List.fold_left (fun text part -> text ^ separator ^ part) first rest

let sub text start length = slice text start (start + length)
let first count text = slice text 0 count
let capitalize text = uppercase (first 1 text) ^ slice text 1 (length text)
let replace_all text pattern replacement =
  if index_of text pattern = -1 then text else replace_literal text pattern (fun () -> replacement)
let is_blank text = trim text = ""
external find_from : string -> string -> int -> int = "indexOf" [@@mel.send]

(** Where the pattern begins at or after an index. *)
let index_from text from pattern = match find_from text pattern from with -1 -> None | at -> Some at

let index text pattern = match index_of text pattern with -1 -> None | at -> Some at
let digits : pattern = [%mel.raw "/^\\d+$/"]
let is_digits text = matches digits text
let pad_number number = if number < 10 then "0" ^ string_of_int number else string_of_int number
let spaces : pattern = [%mel.raw "/\\s+/g"]

let foreign : pattern = [%mel.raw "/[^a-z0-9]+/"]

(** Runs of ASCII letters and digits in the lowercase form of the text. *)
let tokens text = List.filter (( <> ) "") (Array.to_list (split_by (lowercase text) foreign))

let words text = match trim text with "" -> [] | inner -> Array.to_list (split_by inner spaces)
let replace_spaces text = replace text spaces " "
let collapse_spaces text = trim (replace_spaces text)

external from : string -> int -> string = "slice" [@@mel.send]
external last_index_of : string -> string -> int = "lastIndexOf" [@@mel.send]

let split text separator = Array.to_list (split_text text separator)
let last_index text pattern = match last_index_of text pattern with -1 -> None | at -> Some at

(** How many white space characters the text starts with. *)
let indentation text = length text - length (trim_start text)

(** The text without its first [count] characters, all of them white space. *)
let outdent = from

(** Whether no half of a surrogate pair stands alone. *)
external is_well_formed : string -> bool = "isWellFormed" [@@mel.send]

(** Length in UTF-16 code units. *)
let measure = length

(** UTF-16 code units. *)
let units text = Array.init (length text) (code text)

(** The two characters besides carriage return and newline that end a line for JavaScript. *)
let unicode_breaks = [ [%mel.raw {|"\u2028"|}]; [%mel.raw {|"\u2029"|}] ]
