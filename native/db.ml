(** SQLite access over the vendored engine. Statements are prepared once per connection. *)

type handle [@@immediate]
type statement [@@immediate]
type row = statement
type col = int
type param = Null | Integer of int | Real of float | Text of string

external sqlite_open : string -> int -> handle = "grimoire_db_open"
external sqlite_close : handle -> unit = "grimoire_db_close"
external sqlite_exec : handle -> string -> unit = "grimoire_db_exec"
external number : int -> statement = "%identity"
external sqlite_prepare : handle -> string -> statement = "grimoire_db_prepare"
external finalize : statement -> unit = "grimoire_db_finalize" [@@noalloc]
external bind : statement -> param list -> unit = "grimoire_db_bind"
external step : statement -> bool = "grimoire_db_step"
external reset : statement -> unit = "grimoire_db_reset" [@@noalloc]
external last_rowid : handle -> int = "grimoire_db_rowid" [@@noalloc]
external changes : handle -> int = "grimoire_db_changes" [@@noalloc]
external sqlite_idle : handle -> bool = "grimoire_db_idle" [@@noalloc]
external int : row -> col -> int = "grimoire_col_int" [@@noalloc]
external real : row -> (col[@untagged]) -> (float[@unboxed]) = "grimoire_no_bytecode" "grimoire_col_real" [@@noalloc]
external text : row -> col -> string = "grimoire_col_text"
external is_null : row -> col -> bool = "grimoire_col_null" [@@noalloc]
external column_type : row -> col -> int = "grimoire_col_type" [@@noalloc]

type cached = { mutable statement : statement; mutable busy : bool }

type t = {
  handle : handle;
  statements : (string, cached) Hashtbl.t;
  mutable depth : int;
  mutable patient : bool;
  mutable is_open : bool;
}

(* {1 Connections} *)

type mode = Write | Read

let connect path mode =
  let handle = sqlite_open path (match mode with Write -> 0 | Read -> 1) in
  { handle; statements = Hashtbl.create 32; depth = 0; patient = false; is_open = true }

let open_write path = connect path Write
let open_read path = connect path Read

let demand_open db = if not db.is_open then Fault.other "database is not open"

let close db =
  demand_open db;
  if Hashtbl.fold (fun _ cached busy -> busy || cached.busy) db.statements false then
    Fault.other "database is in use";
  db.is_open <- false;
  Hashtbl.iter (fun _ cached -> finalize cached.statement) db.statements;
  Hashtbl.reset db.statements;
  sqlite_close db.handle

let exec db sql =
  demand_open db;
  sqlite_exec db.handle sql

(** Whether no transaction is open, not even one that a caller began with {!exec}. *)
let is_idle db =
  demand_open db;
  sqlite_idle db.handle

let prepare db sql =
  demand_open db;
  sqlite_prepare db.handle sql

let check db sql = finalize (prepare db sql)

(* {1 Parameters and columns} *)

let of_int value = Integer value
let of_real value = Real value
let of_text value = Text value
let of_text_opt = function Some value -> Text value | None -> Null
let of_real_opt = function Some value -> Real value | None -> Null
let col index _name : col = index

(** As in Node.js, an integer that a float does not hold exactly is an error: the npm package could
    not read it either. *)
let real row col =
  let number = real row col in
  if Float.abs number > 9007199254740991. && column_type row col = 1 then
    Fault.other ("Value is too large to be represented as a JavaScript number: " ^ text row col);
  number

let real_opt row col = if is_null row col then None else Some (real row col)
let text_opt row col = if is_null row col then None else Some (text row col)

(* {1 Statements} *)

let not_yet = number 0

(** Runs [use] on the cached statement; a nested use of the same SQL gets its own.

    A signal handler may raise an exception wherever memory is allocated. Hence what must not be
    forgotten, a new statement or that one is in use, is noted without allocating in between. *)
let with_statement db sql params use =
  demand_open db;
  let cached =
    match Hashtbl.find_opt db.statements sql with
    | Some cached -> cached
    | None ->
        let cached = { statement = not_yet; busy = false } in
        Hashtbl.add db.statements sql cached;
        cached
  in
  if cached.busy then (
    let statement = prepare db sql in
    match
      bind statement params;
      use statement
    with
    | result ->
        finalize statement;
        result
    | exception error ->
        finalize statement;
        raise error)
  else (
    if cached.statement = not_yet then cached.statement <- prepare db sql;
    match
      cached.busy <- true;
      bind cached.statement params;
      use cached.statement
    with
    | result ->
        reset cached.statement;
        cached.busy <- false;
        result
    | exception error ->
        reset cached.statement;
        cached.busy <- false;
        raise error)

let one db sql params read =
  with_statement db sql params (fun row -> if step row then Some (read row) else None)

let all db sql params read =
  with_statement db sql params (fun row ->
      let[@tail_mod_cons] rec rows () =
        if step row then
          let value = read row in
          value :: rows ()
        else []
      in
      rows ())

let iter db sql params visit =
  with_statement db sql params (fun row ->
      while step row do
        visit row
      done)

(** Has writes wait for other processes; for connections that grimoire opened itself. *)
let be_patient db = db.patient <- true

let run db sql params =
  if db.depth > 0 && sqlite_idle db.handle then Nesting.refuse_rest ();
  let work () = with_statement db sql params (fun row -> ignore (step row)) in
  if db.patient && db.depth = 0 then Patience.run (exec db) work else work ()

let insert db sql params =
  run db sql params;
  last_rowid db.handle

let change db sql params =
  run db sql params;
  changes db.handle

(* {1 Transactions} *)

let attempt db body =
  Nesting.attempt ~exec:(exec db) ~is_idle:(fun () -> is_idle db) ~is_patient:db.patient ~depth:db.depth
    ~set_depth:(fun depth -> db.depth <- depth)
    body

let transaction db body = Nesting.transaction (attempt db) body
