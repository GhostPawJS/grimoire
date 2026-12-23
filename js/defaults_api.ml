(** The thresholds that apply unless a caller names others. *)

let _DEFAULTS =
  Json.record
    [
      ("defaultChapter", Json.text Defaults.chapter);
      ("noteCap", Json.int Defaults.note_cap);
      ("noteExpiryDays", Json.number Defaults.note_expiry_days);
      ("staleDays", Json.number Defaults.stale_days);
      ("dormantDays", Json.number Defaults.dormant_days);
      ("oversizeLines", Json.int Defaults.oversize_lines);
      ("resonanceHalfLife", Json.number Defaults.resonance_half_life);
      ("routingThreshold", Json.number Defaults.routing_threshold);
      ("clusteringThreshold", Json.number Defaults.clustering_threshold);
    ]
