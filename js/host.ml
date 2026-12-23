(** The process environment, on Node.js. A browser has none: nothing here may ask for [process] while
    loading, nor [env] at all. *)

type build = { variant : string; target : string }

let build () : build =
  let binary : bool =
    [%mel.raw
      {|(() => { try { return process.getBuiltinModule('node:sea').isSea(); } catch { return false; } })()|}]
  in
  let platform : string =
    [%mel.raw {|`${process.platform === 'win32' ? 'windows' : process.platform}-${process.arch}`|}]
  in
  { variant = (if binary then "binary" else "npm"); target = platform }

let env : string -> string option = [%mel.raw "name => globalThis.process?.env[name]"]
let arguments : unit -> string array = [%mel.raw "() => process.argv.slice(2)"]
let argv () = Array.to_list (arguments ())

(* {1 Streams} *)

let out : string -> unit = [%mel.raw "text => { process.stdout.write(text); }"]
let err : string -> unit = [%mel.raw "text => { process.stderr.write(text); }"]
let stdin_is_tty : unit -> bool = [%mel.raw "() => process.stdin.isTTY === true"]
let stdout_is_tty : unit -> bool = [%mel.raw "() => process.stdout.isTTY === true"]

let read_stdin : unit -> string =
  [%mel.raw
    {|() => {
	const { readSync } = process.getBuiltinModule('node:fs');
	const chunks = [];
	const chunk = Buffer.allocUnsafe(65536);
	for (;;) {
		let size;
		try {
			size = readSync(0, chunk);
		} catch (error) {
			if (error.code === 'EOF') break;
			if (error.code !== 'EAGAIN') throw error;
			Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 5);
			continue;
		}
		if (size === 0) break;
		chunks.push(Buffer.from(chunk.subarray(0, size)));
	}
	return Buffer.concat(chunks).toString('utf8');
}|}]

(* {1 Files} *)

let read_file : string -> string option =
  [%mel.raw
    {|path => {
	try {
		return process.getBuiltinModule('node:fs').readFileSync(path, 'utf8');
	} catch {
		return undefined;
	}
}|}]

let process_id : unit -> int = [%mel.raw "() => process.pid"]

(** Tells the worker threads of this process apart. *)
let thread : unit -> int = [%mel.raw "() => process.getBuiltinModule('node:worker_threads').threadId"]

(** Whether a process with this number runs, as far as this user may know. *)
let is_running : int -> bool =
  [%mel.raw
    {|id => {
	try {
		process.kill(id, 0);
		return true;
	} catch (error) {
		return error.code !== 'ESRCH';
	}
}|}]

let home : unit -> string = [%mel.raw "() => process.getBuiltinModule('node:os').homedir()"]
