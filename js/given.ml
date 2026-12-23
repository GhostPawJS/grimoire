(** Optional arguments as JavaScript callers pass them: absent, [undefined] or [null]. *)

(** [value ?? fallback] for a default parameter, which only [undefined] triggers. *)
let default fallback value = if Json.is_undefined value then fallback else value

let missing encode = function Some value -> encode value | None -> Json.undefined
let nullable = Codec.nullable
let db : Json.t -> Db.t option = [%mel.raw "db => db || undefined"]

(** A path or a file; anything but text counts as empty, which is refused as neither. *)
let text value : string = if Json.is_text value then Json.to_text value else ""

let path value = if Json.is_undefined value then None else Some (text value)

(** An empty name counts as none, except where a caller passes it on its own. *)
let git_dir options = match Codec.text_field options "gitDir" with Some "" -> None | found -> found

let context json : Git.context = { root = Json.to_text (Json.get json "root"); git_dir = git_dir json }
let at root options : Git.context = { root; git_dir = git_dir options }
let strict options = Codec.flag_field options "strict"
let force options = Codec.flag_field options "force"

(** A moment that has to be valid if it is given at all. *)
let time value =
  if Json.is_undefined value then None
  else
    let time = if Json.is_number value then Json.to_number value else Num.nan in
    Calendar.check time;
    Some time

let now options = time (Json.get options "now")
let now_or_clock options = match now options with Some time -> time | None -> Clock.now ()

let number options name default = Option.value (Codec.number_field options name) ~default

let schema json =
  let matches : string -> string -> bool = [%mel.raw "(pattern, text) => new RegExp(pattern).test(text)"] in
  Json_schema.of_json ~matches json
