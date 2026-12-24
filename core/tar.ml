(** Unpacking downloaded archives. They come from strangers: nothing in one may lead outside the
    directory it is unpacked into. *)

let refuse message = Fault.other ("Refusing archive: " ^ message)
let damaged () = Fault.other "The archive is damaged"

(* Far more than any collection of skills. *)
let limit = 512 * 1024 * 1024

type kind = Plain | Folder | Soft_link | Hard_link

type entry = { name : string; target : string; kind : kind; is_program : bool; start : int; size : int }

(* {1 Headers} *)

let block = 512

let field blob at size =
  let rec stop index = if index < size && Blob.byte blob (at + index) <> 0 then stop (index + 1) else index in
  Blob.text (Blob.sub blob at (stop 0))

(* Octal digits, or a binary number if the first bit is set. *)
let number blob at size =
  let rec binary value index =
    if index = size then value
    else if value > limit / 256 then damaged ()
    else binary ((value * 256) + Blob.byte blob (at + index)) (index + 1)
  in
  let rec octal value = function
    | "" -> value
    | digits -> (
        match Text.code digits 0 - 48 with
        | digit when digit >= 0 && digit < 8 && value <= limit / 8 -> octal ((value * 8) + digit) (Text.from digits 1)
        | _ -> damaged ())
  in
  if Blob.byte blob at = 128 then binary 0 1 else octal 0 (Text.trim (field blob at size))

(* The sum of all bytes of the header, in which the sum itself counts as spaces. *)
let has_valid_sum blob at =
  let sum = ref 0 in
  for index = 0 to block - 1 do
    sum := !sum + if index >= 148 && index < 156 then 32 else Blob.byte blob (at + index)
  done;
  !sum = number blob (at + 148) 8

let is_end blob at =
  let rec empty index = index = block || (Blob.byte blob (at + index) = 0 && empty (index + 1)) in
  let left = Blob.length blob - at in
  if left <> 0 && left < block then Fault.other "The archive is incomplete";
  left = 0 || empty 0

(* Records of "<length> <key>=<value>\n", the length being that of the whole record in bytes. *)
let rec extended blob found at stop =
  if at >= stop then found
  else
    let rec space index =
      if index >= stop then damaged () else if Blob.byte blob index = 32 then index else space (index + 1)
    in
    let gap = space at in
    let length = Blob.text (Blob.sub blob at (gap - at)) in
    if (not (Text.is_digits length)) || Text.length length > 9 then damaged ();
    let next = at + int_of_string length in
    if next <= gap + 1 || next > stop then damaged ();
    let record = Blob.text (Blob.sub blob (gap + 1) (next - gap - 2)) in
    match Text.index record "=" with
    | None -> damaged ()
    | Some sign ->
        extended blob ((Text.sub record 0 sign, Text.from record (sign + 1)) :: found) next stop

(* [known]: what records before the entry say about it. *)
let read_entry blob at known =
  let given key fallback = Option.value (List.assoc_opt key known) ~default:fallback in
  let prefix = if field blob (at + 257) 5 = "ustar" && Blob.byte blob (at + 262) = 0 then field blob (at + 345) 155 else "" in
  let name = field blob at 100 in
  let name = given "path" (if prefix = "" then name else prefix ^ "/" ^ name) in
  let kind =
    match Blob.byte blob (at + 156) with
    | 0 | 48 | 55 -> if Text.ends_with name "/" then Folder else Plain
    | 53 -> Folder
    | 50 -> Soft_link
    | 49 -> Hard_link
    | _ -> refuse ("it contains the special file " ^ name)
  in
  {
    name;
    target = given "linkpath" (field blob (at + 157) 100);
    kind;
    is_program = number blob (at + 100) 8 land 0o100 <> 0;
    start = at + block;
    size = 0;
  }

(** The entries of an archive, in its order. *)
let entries blob =
  let rec go found known at =
    if is_end blob at then List.rev found
    else (
      if not (has_valid_sum blob at) then damaged ();
      let size =
        match List.assoc_opt "size" known with
        | Some digits when Text.is_digits digits && Text.length digits < 10 -> int_of_string digits
        | Some _ -> damaged ()
        | None -> number blob (at + 124) 12
      in
      let start = at + block in
      let next = start + ((size + block - 1) / block * block) in
      if start + size > Blob.length blob then Fault.other "The archive is incomplete";
      let text () = field blob start size in
      match Blob.byte blob (at + 156) with
      | 120 -> go found (extended blob known start (start + size)) next
      | 103 -> go found known next
      | 76 -> go found (("path", text ()) :: known) next
      | 75 -> go found (("linkpath", text ()) :: known) next
      | _ -> go ({ (read_entry blob at known) with size } :: found) [] next)
  in
  go [] [] 0

(* {1 Unpacking} *)

(* The path of an entry without the folder that everything in such an archive is in. *)
let inner_path name =
  match List.filter (( <> ) "") (Text.split name "/") with
  | [] | [ _ ] -> None
  | _ :: parts ->
      if List.mem ".." parts || Text.contains name "\000" || not (List.for_all Paths.is_one_name parts) then
        refuse ("its entry " ^ name ^ " leads outside");
      ( match List.filter (( <> ) ".") parts with [] -> None | parts -> Some (Text.concat "/" parts))

let make_folder folder path = Files.make_directories (Safe_path.inside folder path)

(* A place for a file; an earlier entry of the same name gives way. *)
let make_room folder path =
  let parent = Paths.dirname path in
  if parent <> "." then make_folder folder parent;
  let place = (if parent = "." then Safe_path.real_root folder else Safe_path.inside folder parent) ^ "/" ^ Paths.basename path in
  (match Files.kind place with
  | Missing -> ()
  | Directory -> refuse ("its entry " ^ path ^ " is a folder and a file")
  | File | Link | Other -> Files.remove place);
  place

let unpack_entry blob folder entry path =
  match entry.kind with
  | Folder -> make_folder folder path
  | Plain ->
      Files.write_blob
        ~mode:(if entry.is_program then 0o755 else 0o644)
        (make_room folder path)
        (Blob.sub blob entry.start entry.size)
  (* Nothing is ever written or read through a link, wherever it leads. *)
  | Soft_link ->
      if Paths.is_windows () && (Paths.is_absolute entry.target || not (List.for_all Paths.is_one_name (Text.split entry.target "/")))
      then refuse ("its entry " ^ entry.name ^ " leads outside");
      Files.make_link entry.target (make_room folder path)
  | Hard_link -> (
      match inner_path entry.target with
      | None -> refuse ("its entry " ^ entry.name ^ " leads outside")
      | Some target ->
          let source = Safe_path.inside folder target in
          if Files.kind source <> File then refuse ("its entry " ^ entry.name ^ " links to no file");
          if target <> path then Files.copy_file source (make_room folder path))

(** Unpacks a gzipped archive into a folder, leaving out the outermost folder of every path. *)
let unpack packed folder =
  let blob = Blob.gunzip packed ~limit in
  List.iter
    (fun entry -> Option.iter (unpack_entry blob folder entry) (inner_path entry.name))
    (entries blob)
