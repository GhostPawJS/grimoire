(** Hash table that remembers insertion order. *)

type ('k, 'v) t = { table : ('k, 'v) Hashtbl.t; mutable order : 'k list }

let create () = { table = Hashtbl.create 16; order = [] }
let find t key = Hashtbl.find_opt t.table key
let mem t key = Hashtbl.mem t.table key

let set t key value =
  if not (Hashtbl.mem t.table key) then t.order <- key :: t.order;
  Hashtbl.replace t.table key value

let size t = Hashtbl.length t.table
let keys t = List.rev t.order
let bindings t = List.rev_map (fun key -> (key, Hashtbl.find t.table key)) t.order

(** Forgets a key, in time proportional to the size. *)
let remove t key =
  Hashtbl.remove t.table key;
  t.order <- List.filter (( <> ) key) t.order
