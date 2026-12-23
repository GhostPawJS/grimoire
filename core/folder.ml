(** Copying and moving whole directories. *)

(* A relative link that leads out of the folder has to lead to the same place from the copy. *)
let copy_link ~top from into =
  let target = Files.read_link from in
  let place = Paths.resolve (Paths.dirname from) target in
  let is_within = match Safe_path.way_down top place with Some (_ :: _) -> true | Some [] | None -> false in
  Files.make_link (if is_within then target else place) into

let rec copy_into ?(keep = fun _ _ -> true) ~top source target =
  Files.make_directories target;
  List.iter
    (fun (name, kind) ->
      if keep name kind then
        let from = Paths.child source name and into = Paths.child target name in
        match kind with
        | Files.Directory -> copy_into ~keep ~top from into
        | File -> Files.copy_file from into
        | Link -> copy_link ~top from into
        | Other | Missing -> Fault.other ("Cannot copy a special file: " ^ from))
    (Files.entries source);
  Files.set_mode target (Files.mode source)

(** Copies files with their permissions and links as links. [keep] decides by name and kind. *)
let copy ?keep source target =
  let from = Paths.absolute source and into = Paths.absolute target in
  if Safe_path.way_down from into <> None then
    Fault.other ("Cannot copy " ^ source ^ "/ to a subdirectory of self " ^ target);
  copy_into ?keep ~top:from source target

(** Moves a directory to a place that is free or, as releases before did, into one that exists. *)
let move source target =
  Files.make_directories (Paths.dirname target);
  match if Files.exists target then false else (Files.rename source target; true) with
  | true -> ()
  | false ->
      copy source target;
      Files.remove source
  | exception error ->
      if Fault.system error <> "EXDEV" then Fault.rethrow error;
      copy source target;
      Files.remove source
