(** The process environment of the command line and the MCP server. *)

type build = { variant : string; target : string }

external isatty : int -> bool = "grimoire_isatty" [@@noalloc]
external user_home : unit -> string = "grimoire_user_home"

external process_id : unit -> int = "grimoire_pid" [@@noalloc]

(** Tells the threads and domains of this process apart. *)
external thread : unit -> int = "grimoire_thread" [@@noalloc]

(** Whether a process with this number runs, as far as this user may know. *)
external is_running : int -> bool = "grimoire_is_running" [@@noalloc]

(** Writes everything, waiting for a slow reader; answers the system's complaint or "". *)
external write : int -> string -> string = "grimoire_write"

(** Waits for input and fills the start of the buffer; 0 at the end. *)
external read : int -> bytes -> int = "grimoire_read"

(* The stubs raise errors that this module registers. *)
let _ : exn -> string = Fault.message

let build () = { variant = "binary"; target = Target.name }
let env name = Option.map Unicode.of_bytes (Sys.getenv_opt name)
let argv () = List.map Unicode.of_bytes (List.tl (Array.to_list Sys.argv))

(* {1 Streams} *)

(** For the start of a program. *)
external occupy_streams : unit -> unit = "grimoire_occupy_streams"

let pending = Buffer.create 4096
let complaint = ref ""

(** Sends what was printed. Failures are kept for {!finish}: there is nobody to tell before. *)
let flush () =
  let text = Buffer.contents pending in
  Buffer.clear pending;
  if text <> "" && !complaint = "" then complaint := write 1 text

let out text = Buffer.add_string pending (Unicode.well_formed text)

let err text =
  flush ();
  ignore (write 2 (Unicode.well_formed text))

(** Whether output can no longer be written. *)
let is_mute () = !complaint <> ""

(** The exit code: that of the command, unless its output got lost. *)
let finish code =
  flush ();
  if not (is_mute ()) then code
  else (
    (* A reader such as [head] leaves when it has enough. *)
    if !complaint <> "Broken pipe" then err ("Cannot write output: " ^ !complaint ^ "\n");
    if code = 0 then 1 else code)

let stdin_is_tty () = isatty 0
let stdout_is_tty () = isatty 1

let chunk = Bytes.create 65536
let start = ref 0
let stop = ref 0

(** Appends input to [into] up to a line break, or all of it; [false] at the end of input. *)
let rec collect into ~line =
  if !start = !stop then (
    start := 0;
    stop := read 0 chunk);
  if !stop = 0 then false
  else
    match if line then Bytes.index_from_opt chunk !start '\n' else None with
    | Some at when at < !stop ->
        Buffer.add_subbytes into chunk !start (at - !start);
        start := at + 1;
        true
    | _ ->
        Buffer.add_subbytes into chunk !start (!stop - !start);
        start := !stop;
        collect into ~line

let read_stdin () =
  let text = Buffer.create 4096 in
  ignore (collect text ~line:false);
  Unicode.of_bytes (Buffer.contents text)

(** The next line of standard input without its line break. *)
let read_line () =
  let line = Buffer.create 256 in
  if collect line ~line:true || Buffer.length line > 0 then
    Some (Unicode.of_bytes (Buffer.contents line))
  else None

let read_file path =
  match Files.read_text path with text -> Some text | exception error when Fault.is_own error -> None

let home () = match env "HOME" with Some home -> home | None -> user_home ()
