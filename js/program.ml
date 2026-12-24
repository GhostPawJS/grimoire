(** Running other programs, never through a shell. *)

type outcome = { code : int; out : Blob.t; err : string }
type spawned

let spawn : string -> string array -> string array -> string array -> string -> float -> spawned =
  [%mel.raw
    {|(name, args, extra, without, input, timeout) => {
	const key = process.platform === 'win32' ? name => name.toUpperCase() : name => name;
	const kept = Object.entries(process.env).filter(([name]) => !without.includes(key(name)));
	const result = process.getBuiltinModule('node:child_process').spawnSync(name, args, {
		env: { ...Object.fromEntries(kept), ...Object.fromEntries(extra.map(pair => [pair.slice(0, pair.indexOf('=')), pair.slice(pair.indexOf('=') + 1)])) },
		input,
		timeout,
		maxBuffer: Infinity,
		shell: false,
	});
	if (result.error !== undefined) throw result.error;
	return result;
}|}]

external status : spawned -> int option = "status" [@@mel.get] [@@mel.return nullable]
external out : spawned -> Blob.t = "stdout" [@@mel.get]
external err : spawned -> Blob.t = "stderr" [@@mel.get]

(** Runs [name] with a time limit in milliseconds and gives it [input]; [environment] adds
    variables such as ["NAME=value"], and those named in [without] are not passed on.
    Raises only if it did not run to its end. *)
let start ?(environment = []) ?(without = []) ?(input = "") ~timeout name arguments =
  let spawned = spawn name (Array.of_list arguments) (Array.of_list environment) (Array.of_list without) input timeout in
  { code = Option.value (status spawned) ~default:128; out = out spawned; err = Blob.text (err spawned) }
