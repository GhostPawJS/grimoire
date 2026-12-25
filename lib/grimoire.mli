(** Procedural knowledge that an agent keeps: skills as [SKILL.md] files in folders, their history in
    Git, and what happened to them in SQLite.

    {[
      Grimoire.with_open ~db:"grimoire.db" "spells" (fun grimoire ->
          let content =
            "---\nname: release-check\ndescription: Verify a release\n---\n# Release\n\nRun the tests."
          in
          let { Grimoire.spell; _ } = Grimoire.inscribe grimoire ~name:"release-check" content in
          ignore (Grimoire.drop_note grimoire ~source:"practice" "Check the changelog as well");
          List.iter
            (fun (hit : Grimoire.hit) -> print_endline hit.path)
            (Grimoire.search grimoire "verify");
          print_endline (Grimoire.tier_name spell.rank))
    ]}

    A skill in such a library is called a spell and lives at [<chapter>/<name>]. The same engine is
    behind the [ghostpaw-grimoire] command line and npm package, and all of them may use a library at
    the same time. The program [git] keeps the history; without it, everything else still works.
    Times are milliseconds since 1970; [now] defaults to the clock. Every function may raise the
    exceptions below. An exception of yours from a signal handler, such as a timeout, comes out as it is and
    leaves the library as usable as before; a change of files may not be sealed yet. Define one for
    that: the predefined ones, such as [Failure] and [Not_found], can be mistaken for errors of OCaml. *)

(** {1 Libraries} *)

(** An open library. It may move between domains and threads, but serves one of them at a time. Every
    domain or thread that works at the same time opens its own, also on the same folder. *)
type t

(** Opens the library in a folder, creating what is missing: the folder, its Git repository and the
    tables of the database [db], a file or [":memory:"] (the default). [git_dir] keeps the history
    elsewhere than in [<folder>/.grimoire-git]; so does the environment variable
    [GHOSTPAW_GRIMOIRE_GIT_DIR] if it is not given. An empty folder or [git_dir] is {!Refused}. *)
val open_ : ?db:string -> ?git_dir:string -> string -> t

(** A closed library may be closed again; any other use is {!Refused}. *)
val close : t -> unit

(** Closes the library whatever happens. *)
val with_open : ?db:string -> ?git_dir:string -> string -> (t -> 'a) -> 'a

(** {1 Errors} *)

type error = Grimoire_engine.Fault.code = Conflict | Invariant | Not_found | State | Validation

exception Error of error * string

(** SQLite failed: its extended result code and message. *)
exception Storage of int * string

(** The file system or the network failed: the name of the error, such as ["EACCES"], and a message. *)
exception System of string * string

(** Anything else that cannot be done, such as using a closed library. *)
exception Refused of string

(** {1 JSON} *)

(** A field that is absent reads as [Undefined]. *)
type json = Grimoire_engine.Json.t =
  | Undefined
  | Null
  | Boolean of bool
  | Number of float
  | Text of string
  | List of json list
  | Record of (string * json) list

val json_of_string : string -> json
val json_to_string : ?pretty:bool -> json -> string

(** {1 Spells} *)

type frontmatter = Grimoire_engine.Skill_md.frontmatter = {
  name : string;
  description : string;
  license : string option;
  compatibility : string option;
  allowed_tools : string option;
  disable_model_invocation : bool option;
  metadata : (string * json) list option;
}

type place = Grimoire_engine.Spell.place = { chapter : string; name : string; path : string }

(** Absolute paths of the files that come with a spell. *)
type files = Grimoire_engine.Spell.files = {
  scripts : string list;
  references : string list;
  assets : string list;
}

type spell = Grimoire_engine.Spell.t = {
  place : place;
  folder : string;
  body : string;
  body_lines : int;
  rank : int;  (** how many times it was sealed; shelving and unshelving count as well, moves and rollbacks do not *)
  files : files;
  frontmatter : frontmatter;
}

(** ["Uncheckpointed"], ["Apprentice"], ["Journeyman"], ["Expert"] or ["Master"], by rank. *)
val tier_name : int -> string

(** {2 Reading} *)

(** One spell; raises {!Error} [Not_found] if there is none. *)
val get : t -> string -> spell

(** All spells, or those of some chapters, by path. *)
val list : ?chapters:string list -> t -> spell list

val chapters : t -> string list

(** The text of a [SKILL.md]. *)
val content : t -> string -> string

type hit = { path : string; description : string; rank : int; score : float }

(** Spells by names, descriptions and bodies, the best first. *)
val search : t -> ?chapters:string list -> string -> hit list

(** {2 Writing} *)

type duplicate = Grimoire_engine.Keeper.duplicate = { existing : string; similarity : float }

type inscribed = Grimoire_engine.Keeper.inscription = {
  spell : spell;
  warnings : duplicate list;  (** other spells with a similar description *)
  no_op : bool;  (** exactly this was there already *)
}

(** Creates a spell from the text of its [SKILL.md] and seals it. [force] replaces one that exists.
    The chapter defaults to ["general"]. *)
val inscribe : t -> ?now:float -> ?strict:bool -> ?force:bool -> ?chapter:string -> name:string -> string -> inscribed

(** Replaces the text of a spell without sealing it. *)
val update : t -> ?strict:bool -> string -> string -> unit

(** Gives a spell another path; its rank and history go with it. *)
val move : t -> ?force:bool -> string -> string -> unit

(** Puts a spell aside, out of every list and search. *)
val shelve : t -> string -> unit

val unshelve : t -> ?force:bool -> string -> unit
val delete : t -> string -> unit

(** {2 History} *)

type sealed = Grimoire_engine.Seal.t = {
  commit : string;
  paths : string list;  (** the spells that had changes *)
  ranks : (string * int) list;
}

(** Commits the changes of some spells, or of all of them. *)
val seal : t -> ?message:string -> string list -> sealed

(** The spells with changes that are not sealed. *)
val pending : t -> string list

(** What changed in a spell since its last seal, as Git shows it. *)
val diff : t -> string -> string

type commit = Grimoire_engine.History.entry = {
  hash : string;
  subject : string;
  date : string;
  files : string list;
}

(** The commits, or those that wrote to the folder of one spell under any of its names or moved it;
    newest first. One that shelves the spell is only among them if Git sees
    more in it than renamed files. *)
val history : ?path:string -> t -> commit list

(** Restores a spell from a commit, as a new one; [false] if it was not there, or if its files could not
    be replaced. *)
val rollback : t -> string -> string -> bool

(** {2 Checking} *)

type issue = {
  is_error : bool;  (** otherwise a warning *)
  code : string;
  message : string;
}

val validate : t -> ?strict:bool -> string -> issue list

(** The issues of every spell that has some. *)
val validate_all : t -> ?strict:bool -> unit -> (string * issue list) list

type fix = Grimoire_engine.Repair.fix = { code : string; description : string }

(** Mends what is broken in a spell's folder, and answers what that was. *)
val repair : t -> string -> fix list

(** {1 Evidence} *)

type note = Grimoire_engine.Notes.t = {
  id : int;
  source : string;
  source_id : string option;
  content : string;
  domain : string option;  (** usually a chapter *)
  status : string;  (** ["pending"], ["distilled"] or ["expired"] *)
  distilled_by : string option;  (** the spell that took it in *)
  created : float;
}

(** Records an observation that may improve a spell some day; answers its number. *)
val drop_note : t -> ?now:float -> ?source_id:string -> ?domain:string -> source:string -> string -> int

(** Notes that wait, the one recorded last first, whatever its [now]. *)
val pending_notes : ?domain:string -> t -> note list

(** Marks a note as taken in by a spell. *)
val distill : t -> int -> string -> unit

type resonance = Grimoire_engine.Events.resonance = {
  weight : float;  (** reads since the last seal, older ones weighing less *)
  reads : int;
  last_seal : float option;
}

(** How much attention every spell gets. *)
val resonance : ?now:float -> t -> (string * resonance) list

(** {1 Tools}

    The eleven tools that the command line and the MCP server offer, for everything else: drafts,
    the catalogue of the library's health, provenance, and scouting for skills on the network. *)

(** Names and descriptions. *)
val tools : (string * string) list

(** The JSON schema of a tool's input. *)
val tool_schema : string -> json

(** Calls a tool and answers its result, with ["ok"] and ["summary"]. Mistakes in the input are such
    results as well. [scout_skills] may ask the network and waits for it. *)
val call : t -> string -> json -> json
