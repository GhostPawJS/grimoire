(** The modules of Node.js, looked up when needed: a browser can load the library without them. *)

type fs
type path

let fs : unit -> fs = [%mel.raw "() => process.getBuiltinModule('node:fs')"]
let path : unit -> path = [%mel.raw "() => process.getBuiltinModule('node:path')"]
