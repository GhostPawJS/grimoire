(** The [catalogue] namespace of the npm package. *)

let catalogue root db options =
  let now = Given.now_or_clock options and number = Given.number options in
  let warnings, id, snapshot =
    Catalogue.run (Given.at_or_default root options) db
      {
        now;
        stale_days = number "staleDays" Defaults.stale_days;
        dormant_days = number "dormantDays" Defaults.dormant_days;
        oversize_lines = number "oversizeLines" (float_of_int Defaults.oversize_lines);
        half_life = number "resonanceHalfLife" Defaults.resonance_half_life;
        routing_threshold = number "routingThreshold" Defaults.routing_threshold;
        clustering_threshold = number "clusteringThreshold" Defaults.clustering_threshold;
      }
  in
  Codec.snapshot ~warnings:(List.map (fun warning -> Tool.warning_json (Tools.catalogue_warning warning)) warnings) (id, snapshot)

let threshold default value = if Json.is_nullish value then default else Json.to_number value

let clusterOrphans db given =
  Json.list Catalogue.cluster_to_json (Clusters.find db ~threshold:(threshold Defaults.clustering_threshold given))

(* A JavaScript [Map] is what [Tbl] is made of. *)
let routeNotes db descriptions given =
  let pairs = Tbl.bindings descriptions in
  Catalogue.route db pairs ~threshold:(threshold Defaults.routing_threshold given)

let computeChapterBalance spells notes =
  Json.list
    (fun (b : Catalogue.balance) ->
      Json.record
        [
          ("chapter", Json.text b.chapter);
          ("spellCount", Json.int b.spells);
          ("pendingNotes", Json.int b.notes);
          ("noteLoadRatio", Json.number b.load);
        ])
    (Catalogue.balance spells notes)

let computeSealVelocity times now = Catalogue.seal_velocity (List.map Json.to_number (Given.items "times" times)) now
let computeSpellHealth staleness oversize weight = Catalogue.health ~staleness ~oversize ~weight

let computeStaleness last_seal last_read now stale_days dormant_days =
  let last_read =
    if Json.is_null last_read then None
    else Some (if Json.is_undefined last_read then Num.nan else Json.to_number last_read)
  in
  let found = Catalogue.staleness ~last_seal ~last_read ~now ~stale_days ~dormant_days in
  Json.record
    [
      ("isStale", Json.boolean found.is_stale);
      ("isDormant", Json.boolean found.is_dormant);
      ("staleness", Json.number found.staleness);
    ]
