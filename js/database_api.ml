(** Preparing a caller's database and working with it. *)

let initGrimoireTables db = Schema.ensure db
let withTransaction db body = Db.transaction db body
let resolveNow now = Option.value (Given.time now) ~default:(Clock.now ())
