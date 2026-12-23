(** The parts of URLs that sources and registries need. *)

let malformed () = Fault.other "URI malformed"

let is_plain byte =
  (byte >= 48 && byte <= 57)
  || (byte >= 65 && byte <= 90)
  || (byte >= 97 && byte <= 122)
  || List.mem byte [ 33; 39; 40; 41; 42; 45; 46; 95; 126 ]

let digits = "0123456789ABCDEF"

(** Like [encodeURIComponent]. *)
let encode text =
  if not (Text.is_well_formed text) then malformed ();
  let bytes = Blob.of_text text in
  let show index =
    let byte = Blob.byte bytes index in
    if is_plain byte then Blob.text (Blob.sub bytes index 1)
    else "%" ^ Text.sub digits (byte lsr 4) 1 ^ Text.sub digits (byte land 15) 1
  in
  Text.concat "" (List.init (Blob.length bytes) show)

let hex_value code =
  if code >= 48 && code <= 57 then code - 48
  else if code >= 65 && code <= 70 then code - 55
  else if code >= 97 && code <= 102 then code - 87
  else malformed ()

(** Like [decodeURIComponent]. *)
let decode text =
  match Text.split text "%" with
  | [ _ ] -> text
  | parts ->
      let bytes =
        List.mapi
          (fun index part ->
            if index = 0 then Blob.of_text part
            else if Text.length part < 2 then malformed ()
            else
              let byte = (16 * hex_value (Text.code part 0)) + hex_value (Text.code part 1) in
              Blob.join (Blob.of_bytes [| byte |]) (Blob.of_text (Text.from part 2)))
          parts
        |> List.fold_left Blob.join (Blob.of_text "")
      in
      let decoded = Blob.text bytes in
      (* What is no UTF-8 does not survive the way back. *)
      if Blob.length (Blob.of_text decoded) <> Blob.length bytes || Text.contains decoded "\u{FFFD}" then malformed ();
      decoded

(** The decoded parts of the path of a URL that starts with [origin]. *)
let path_parts url ~origin =
  let until mark text = List.hd (Text.split text mark) in
  let drop text mark = Text.replace_all text mark "" in
  let clean = List.fold_left drop (Text.trim url) [ "\t"; "\n"; "\r" ] in
  let path = until "?" (until "#" (Text.from clean (Text.length origin))) in
  let step parts part =
    match Text.replace_all (Text.lowercase part) "%2e" "." with
    | "." | "" -> parts
    | ".." -> ( match parts with _ :: rest -> rest | [] -> [])
    | _ -> part :: parts
  in
  List.rev_map decode (List.fold_left step [] (Text.split (Text.replace_all path "\\" "/") "/"))
