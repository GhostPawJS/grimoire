(** Hash table that remembers insertion order: a JavaScript [Map]. *)

type ('k, 'v) t

external create : unit -> ('k, 'v) t = "Map" [@@mel.new]
external find : ('k, 'v) t -> 'k -> 'v option = "get" [@@mel.send] [@@mel.return undefined_to_opt]
external mem : ('k, 'v) t -> 'k -> bool = "has" [@@mel.send]
external set : ('k, 'v) t -> 'k -> 'v -> unit = "set" [@@mel.send]
external delete : ('k, 'v) t -> 'k -> bool = "delete" [@@mel.send]
external size : ('k, 'v) t -> int = "size" [@@mel.get]
external iter : ('k, 'v) t -> (('v -> 'k -> unit)[@mel.uncurry]) -> unit = "forEach" [@@mel.send]
external push : 'a array -> 'a -> unit = "push" [@@mel.send]

(* For the few entries that most tables have, this is much faster than [Array.from]. *)
let collect table make =
  let found = [||] in
  iter table (fun value key -> push found (make key value));
  Array.to_list found

let keys table = collect table (fun key _ -> key)
let bindings table = collect table (fun key value -> (key, value))

(** Forgets a key. *)
let remove table key = ignore (delete table key)
