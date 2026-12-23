(** The JSON Schema subset spoken by every tool: construction, printing and validation. *)

type pattern = { source : string; accepts : string -> bool }

type t = {
  types : string list option;  (** like {!enum} and {!one_of}, an empty list allows nothing *)
  pattern : pattern option;
  max_length : int option;
  properties : (string * t) list;
  required : string list;
  enum : Json.t list option;
  items : t option;
  one_of : t list option;
  json : Json.t;  (** the schema exactly as published *)
}

let any =
  {
    types = None;
    pattern = None;
    max_length = None;
    properties = [];
    required = [];
    enum = None;
    items = None;
    one_of = None;
    json = Json.record [];
  }

let described description = match description with Some text -> [ ("description", Json.text text) ] | None -> []

let scalar kind description =
  {
    any with
    types = Some [ kind ];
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
    enum = Some values;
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
    types = Some [ "array" ];
    items = Some items;
    json = Json.record ((("type", Json.text "array") :: described description) @ [ ("items", items.json) ]);
  }

let object_ ?description properties ~required =
  {
    any with
    types = Some [ "object" ];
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
  let given name = if Json.is_truthy (field name) then Some (list name) else None in
  let kind = field "type" in
  {
    types =
      (if Json.is_text kind && Json.to_text kind <> "" then Some [ Json.to_text kind ]
       else Option.map (List.map Json.to_text) (given "type"));
    pattern =
      (match Json.to_text (field "pattern") with
      | source when Json.is_text (field "pattern") && source <> "" -> Some { source; accepts = matches source }
      | _ -> None);
    max_length = (if Json.is_number (field "maxLength") then Some (Json.to_int (field "maxLength")) else None);
    properties = List.map (fun (name, value) -> (name, of_json ~matches value)) (Json.fields (field "properties"));
    required = List.map Json.to_text (list "required");
    enum = given "enum";
    items = (if Json.is_object (field "items") then Some (of_json ~matches (field "items")) else None);
    one_of = Option.map (List.map (of_json ~matches)) (given "oneOf");
    json;
  }

let kinds schema = Option.value schema.types ~default:[]
let choices schema = Option.value schema.enum ~default:[]
let kind_name schema = match kinds schema with kind :: _ -> kind | [] -> ""

let description schema = match Json.get schema.json "description" with
  | text when Json.is_text text -> Json.to_text text
  | _ -> ""

(** The same rules without the descriptions of values that explain themselves: choices, containers
    and the items of a list. *)
let rec compact ?(is_field = true) schema =
  let is_plain = schema.enum = None && schema.types <> Some [ "object" ] && schema.types <> Some [ "array" ] in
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
  let fails holds = function None -> false | Some choices -> not (List.exists holds choices) in
  if fails (matches input) schema.types then [ path ^ ": expected " ^ Text.concat "," (kinds schema) ]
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
      let printed = lazy (Json.print input) in
      if fails (fun value -> Json.print value = Lazy.force printed) schema.enum then
        [ path ^ ": expected one of " ^ Json.print (Json.list Fun.id (choices schema)) ]
      else []
    in
    let branches =
      if fails (fun branch -> List.is_empty (validate ~path branch input)) schema.one_of then
        [ path ^ ": must match at least one schema branch" ]
      else []
    in
    let nested =
      if Json.is_object input then
        List.filter_map
          (fun name ->
            if Json.has input name then None else Some (path ^ "." ^ name ^ ": required"))
          schema.required
        @ Slice.concat_map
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
            |> Slice.concat
        | _ -> []
    in
    pattern @ length @ enum @ branches @ nested
