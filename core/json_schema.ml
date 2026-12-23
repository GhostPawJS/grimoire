(** The JSON Schema subset spoken by every tool: construction, printing and validation. *)

type pattern = { source : string; accepts : string -> bool }

type t = {
  types : string list;
  pattern : pattern option;
  max_length : int option;
  properties : (string * t) list;
  required : string list;
  enum : Json.t list;
  items : t option;
  one_of : t list;
  json : Json.t;  (** the schema exactly as published *)
}

let any =
  {
    types = [];
    pattern = None;
    max_length = None;
    properties = [];
    required = [];
    enum = [];
    items = None;
    one_of = [];
    json = Json.record [];
  }

let described description = match description with Some text -> [ ("description", Json.text text) ] | None -> []

let scalar kind description =
  {
    any with
    types = [ kind ];
    json = Json.record (("type", Json.text kind) :: described (Some description));
  }

let string = scalar "string"
let integer = scalar "integer"
let boolean = scalar "boolean"

(** A chapter or the name of a spell. *)
let segment description =
  {
    (string description) with
    pattern = Some { source = Safe_path.segment_pattern; accepts = Safe_path.is_segment };
    max_length = Some 64;
    json =
      Json.record
        [
          ("type", Json.text "string");
          ("description", Json.text description);
          ("pattern", Json.text Safe_path.segment_pattern);
          ("maxLength", Json.int 64);
        ];
  }

let enum values description =
  let values = List.map Json.text values in
  {
    (string description) with
    enum = values;
    json =
      Json.record
        [
          ("description", Json.text description);
          ("enum", Json.list Fun.id values);
          ("type", Json.text "string");
        ];
  }

let array ?description items =
  {
    any with
    types = [ "array" ];
    items = Some items;
    json = Json.record ((("type", Json.text "array") :: described description) @ [ ("items", items.json) ]);
  }

let object_ ?description properties ~required =
  {
    any with
    types = [ "object" ];
    properties;
    required;
    json =
      Json.record
        ([
           ("type", Json.text "object");
           ("properties", Json.record (List.map (fun (name, schema) -> (name, schema.json)) properties));
           ("required", Json.list Json.text required);
           ("additionalProperties", Json.boolean false);
         ]
        @ described description);
  }

(** Reads a schema supplied by a caller of the generic MCP server. *)
let rec of_json ~matches json =
  let field name = Json.get json name in
  let list name = Json.items (field name) in
  let kind = field "type" in
  {
    types =
      (if Json.is_text kind then [ Json.to_text kind ] else List.map Json.to_text (Json.items kind));
    pattern =
      (match Json.to_text (field "pattern") with
      | source when Json.is_text (field "pattern") && source <> "" -> Some { source; accepts = matches source }
      | _ -> None);
    max_length = (if Json.is_number (field "maxLength") then Some (Json.to_int (field "maxLength")) else None);
    properties = List.map (fun (name, value) -> (name, of_json ~matches value)) (Json.fields (field "properties"));
    required = List.map Json.to_text (list "required");
    enum = list "enum";
    items = (if Json.is_object (field "items") then Some (of_json ~matches (field "items")) else None);
    one_of = List.map (of_json ~matches) (list "oneOf");
    json;
  }

let description schema = match Json.get schema.json "description" with
  | text when Json.is_text text -> Json.to_text text
  | _ -> ""

(** The same rules without the descriptions of values that explain themselves: choices, containers
    and the items of a list. *)
let rec compact ?(is_field = true) schema =
  let is_plain = schema.enum = [] && schema.types <> [ "object" ] && schema.types <> [ "array" ] in
  let properties = List.map (fun (name, property) -> (name, compact property)) schema.properties in
  let items = Option.map (compact ~is_field:false) schema.items in
  let shorten (name, value) =
    match name with
    | "description" -> None
    | "properties" -> Some (name, Json.record (List.map (fun (name, property) -> (name, property.json)) properties))
    | "items" -> Some (name, match items with Some items -> items.json | None -> value)
    | _ -> Some (name, value)
  in
  let about =
    match description schema with
    | text when is_field && is_plain && text <> "" -> [ ("description", Json.text text) ]
    | _ -> []
  in
  { schema with properties; items; json = Json.record (List.filter_map shorten (Json.fields schema.json) @ about) }

let kind_name schema = match schema.types with kind :: _ -> kind | [] -> ""

let matches input = function
  | "object" -> Json.is_object input
  | "array" -> Json.is_array input
  | "integer" -> Json.is_number input && Num.is_integer (Json.to_number input)
  | "number" -> Json.is_number input && Num.is_finite (Json.to_number input)
  | "null" -> Json.is_null input
  | "string" -> Json.is_text input
  | "boolean" -> Json.is_boolean input
  | _ -> false

(** Problems in document order; the empty list means valid. *)
let rec validate ?(path = "$") schema input =
  if not (List.is_empty schema.types) && not (List.exists (matches input) schema.types) then
    [ path ^ ": expected " ^ Text.concat "," schema.types ]
  else
    let text = Json.to_text input in
    let pattern =
      match schema.pattern with
      | Some { source; accepts } when Json.is_text input && not (accepts text) ->
          [ path ^ ": must match " ^ source ]
      | _ -> []
    in
    let length =
      match schema.max_length with
      | Some limit when Json.is_text input && Text.measure text > limit ->
          [ path ^ ": exceeds maximum length " ^ string_of_int limit ]
      | _ -> []
    in
    let enum =
      if List.is_empty schema.enum then []
      else
        let printed = Json.print input in
        if List.exists (fun value -> Json.print value = printed) schema.enum then []
        else [ path ^ ": expected one of " ^ Json.print (Json.list Fun.id schema.enum) ]
    in
    let branches =
      if not (List.is_empty schema.one_of) && not (List.exists (fun s -> List.is_empty (validate ~path s input)) schema.one_of)
      then [ path ^ ": must match at least one schema branch" ]
      else []
    in
    let nested =
      if Json.is_object input then
        List.filter_map
          (fun name ->
            if Json.has input name then None else Some (path ^ "." ^ name ^ ": required"))
          schema.required
        @ List.concat_map
            (fun (name, property) ->
              if Json.has input name then
                validate ~path:(path ^ "." ^ name) property (Json.get input name)
              else [])
            schema.properties
      else
        match schema.items with
        | Some items when Json.is_array input ->
            List.mapi
              (fun index value ->
                validate ~path:(path ^ "[" ^ string_of_int index ^ "]") items value)
              (Json.items input)
            |> List.concat_map Fun.id
        | _ -> []
    in
    pattern @ length @ enum @ branches @ nested
