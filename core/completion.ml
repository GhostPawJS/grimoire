(** Completion scripts for shells. *)

let globals = "--help --json -q --quiet --root --db --git-dir"
let names = [ Surface.bin; "grimoire" ]

let unique words =
  List.rev (List.fold_left (fun seen word -> if List.mem word seen then seen else word :: seen) [] words)

(* What can follow each command: its flags, also after each choice for its first positional. *)
let continuations =
  Slice.concat_map
    (fun (command : Surface.command) ->
      let flags =
        Text.concat " " (List.map (fun (flag : Args.argument) -> "--" ^ flag.name) (Surface.spec command).flags)
      in
      (command.path, flags)
      :: List.map (fun choice -> (command.path @ [ choice ], flags)) (Surface.choices command))

let script shell =
  let commands = continuations Surface.commands in
  let nouns = unique (List.map (fun (path, _) -> List.hd path) commands) in
  let all_nouns = Text.concat " " nouns in
  let case variable words name = "    '" ^ name ^ "') " ^ variable ^ "='" ^ words ^ " " ^ globals ^ "' ;;" in
  let after_noun variable noun =
    let verb = function first :: second :: _, _ when first = noun -> Some second | _ -> None in
    let words =
      match List.filter_map verb commands with
      | [] -> Option.value (List.assoc_opt [ noun ] commands) ~default:""
      | verbs -> Text.concat " " verbs
    in
    case variable words noun
  in
  let nouns_in variable = Text.concat "\n" (List.map (after_noun variable) nouns) in
  let flags_in variable =
    Text.concat "\n" (List.map (fun (path, flags) -> case variable flags (Text.concat " " path)) commands)
  in
  let aliases = Text.concat " " names in
  match shell with
  | "bash" ->
      "_grimoire_complete() {\n  local cur=\"${COMP_WORDS[COMP_CWORD]}\" words='" ^ all_nouns
      ^ " completion completions " ^ globals
      ^ "'\n  if (( COMP_CWORD == 2 )); then\n    case \"${COMP_WORDS[1]}\" in\n" ^ nouns_in "words"
      ^ "\n    esac\n\
        \  elif (( COMP_CWORD > 2 )); then\n\
        \    case \"${COMP_WORDS[1]} ${COMP_WORDS[2]}\" in\n" ^ flags_in "words"
      ^ "\n    esac\n  fi\n  COMPREPLY=( $(compgen -W \"$words\" -- \"$cur\") )\n}\ncomplete -F _grimoire_complete "
      ^ aliases ^ "\n"
  | "zsh" ->
      "#compdef " ^ aliases ^ "\n_grimoire_complete() {\n  local words_list='" ^ all_nouns
      ^ " completion completions " ^ globals
      ^ "'\n  case \"$CURRENT\" in\n    3) case \"$words[2]\" in\n" ^ nouns_in "words_list"
      ^ "\n    esac ;;\n    *) case \"$words[2] $words[3]\" in\n" ^ flags_in "words_list"
      ^ "\n    esac ;;\n  esac\n  compadd -- ${=words_list}\n}\ncompdef _grimoire_complete " ^ aliases ^ "\n"
  | _ ->
      Text.concat "\n" (List.map (fun name -> "complete -c " ^ name ^ " -f -a '" ^ all_nouns ^ "'") names) ^ "\n"
