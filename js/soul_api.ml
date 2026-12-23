(** The [soul] namespace of the npm package. *)

let trait (trait : Soul.trait) =
  Json.record
    [ ("principle", Json.text trait.principle); ("provenance", Json.text trait.provenance) ]

let grimoireSoulEssence = Soul.essence
let grimoireSoulTraits = Json.list trait Soul.traits

let grimoireSoul =
  Json.record
    [
      ("slug", Json.text Soul.librarian.slug);
      ("name", Json.text Soul.librarian.name);
      ("description", Json.text Soul.librarian.description);
      ("essence", Json.text grimoireSoulEssence);
      ("traits", grimoireSoulTraits);
    ]

let renderGrimoireSoulPromptFoundation soul =
  let soul = Given.default grimoireSoul soul in
  let text name = Json.display (Json.get soul name) in
  Soul.render
    {
      slug = text "slug";
      name = text "name";
      description = text "description";
      essence = text "essence";
      traits =
        List.map
          (fun trait ->
            {
              Soul.principle = Json.display (Json.get trait "principle");
              provenance = Json.display (Json.get trait "provenance");
            })
          (Json.items (Json.get soul "traits"));
    }
