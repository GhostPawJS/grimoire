(* Requests to a server on this machine that behaves as badly as one can. *)

open Grimoire_engine
module Stub = Hunt.Stub

let get ?headers ?body stub path = Http.fetch { url = Stub.url stub ^ path; headers = Option.value headers ~default:[]; body }

let told = function Ok (response : Task.response) -> Printf.sprintf "%d %s" response.status (Blob.text response.body) | Error error -> Fault.message error

let bytes = function Ok (response : Task.response) -> (response.body :> string) | Error error -> raise error

let%test_unit "answers arrive as they were sent [budget 5s: a server]" =
  let every_byte = String.init 256 Char.chr in
  let stub = Stub.http () ~handler:(fun request -> if request.path = "/missing" then Stub.reply ~status:404 "no" else Stub.reply (every_byte ^ request.body)) in
  Hunt.Unit.check_eq "bytes" ~show:String.escaped ~expected:every_byte ~got:(bytes (get stub "/"));
  Hunt.Unit.check_eq "an error is an answer" ~show:Fun.id ~expected:"404 no" ~got:(told (get stub "/missing"));
  Hunt.Unit.check_eq "a body" ~show:String.escaped ~expected:(every_byte ^ "q\"é") ~got:(bytes (get ~headers:[ ("X-Own", "a b") ] ~body:"q\"é" stub "/"));
  match Stub.received stub with
  | [ _; _; posted ] ->
      Hunt.Unit.check "method" (posted.meth = "POST");
      Hunt.Unit.check "header" (List.exists (fun (name, value) -> String.lowercase_ascii name = "x-own" && value = "a b") posted.headers)
  | _ -> Hunt.Unit.fail "three requests"

let%test_unit "redirects are followed, but not for ever and only on the web [budget 5s: a server]" =
  let handler (request : Stub.request) =
    match request.path with
    | "/end" -> Stub.reply "here"
    | "/once" -> Stub.reply ~status:302 ~headers:[ ("Location", "/end") ] ""
    | "/file" -> Stub.reply ~status:302 ~headers:[ ("Location", "file:///etc/hosts") ] ""
    | _ -> Stub.reply ~status:302 ~headers:[ ("Location", "/loop") ] ""
  in
  let server = Stub.http ~handler () in
  Hunt.Unit.check "once" (told (get server "/once") = "200 here");
  Hunt.Unit.check "loop" (told (get server "/loop") = "fetch failed");
  Hunt.Unit.check "file" (told (get server "/file") = "fetch failed");
  Hunt.Unit.check "file at once" (told (Http.fetch { url = "file:///etc/hosts"; headers = []; body = None }) = "fetch failed")

let%test_unit "a token stays with the server it is for [budget 5s: two servers]" =
  let other = Stub.http () ~handler:(fun _ -> Stub.reply "other") in
  let first = Stub.http () ~handler:(fun _ -> Stub.reply ~status:302 ~headers:[ ("Location", Stub.url other ^ "/x") ] "") in
  Hunt.Unit.check "arrived" (told (get ~headers:[ ("Authorization", "Bearer secret") ] first "/") = "200 other");
  let has_token (request : Stub.request) = List.exists (fun (_, value) -> Text.contains value "secret") request.headers in
  Hunt.Unit.check "sent" (List.for_all has_token (Stub.received first));
  Hunt.Unit.check "not passed on" (not (List.exists has_token (Stub.received other)))

(** The answer to a request to a server that says these bytes and closes. *)
let from_raw bytes =
  let server = Unix.socket ~cloexec:true PF_INET SOCK_STREAM 0 in
  Unix.bind server (ADDR_INET (Unix.inet_addr_loopback, 0));
  Unix.listen server 1;
  let port = match Unix.getsockname server with ADDR_INET (_, port) -> port | ADDR_UNIX _ -> assert false in
  let serve () =
    let client, _ = Unix.accept ~cloexec:true server in
    ignore (Unix.read client (Bytes.create 4096) 0 4096);
    ignore (Unix.write_substring client bytes 0 (String.length bytes));
    Unix.close client
  in
  let domain = Domain.spawn serve in
  let answer = Http.fetch { url = Printf.sprintf "http://127.0.0.1:%d/" port; headers = []; body = None } in
  Domain.join domain;
  Unix.close server;
  answer

let%test_unit "what breaks off is an error [budget 5s: servers]" =
  let hangs = Stub.http () ~handler:(fun _ -> Stub.hang_up) in
  Hunt.Unit.check "no answer" (told (get hangs "/") = "fetch failed");
  Hunt.Unit.check "half an answer" (told (from_raw "HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\nshort") = "fetch failed");
  Hunt.Unit.check "half a header" (told (from_raw "HTTP/1.1 200 OK\r\nContent-Le") = "fetch failed");
  let chunked = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nwhole\r\n0\r\n" in
  Hunt.Unit.check "trailers" (told (from_raw (chunked ^ "X-Sum: 1\r\n\r\n")) = "200 whole");
  Hunt.Unit.check "no HTTP" (told (from_raw "SSH-2.0-OpenSSH\r\n") = "fetch failed");
  let garbled = Stub.http () ~handler:(fun _ -> Stub.reply ~headers:[ ("Content-Encoding", "gzip") ] "no gzip") in
  Hunt.Unit.check "not what it says" (told (get garbled "/") = "fetch failed");
  let port = Stub.port hangs in
  Stub.close hangs;
  Hunt.Unit.check "nobody there" (told (Http.fetch { url = Printf.sprintf "http://127.0.0.1:%d/" port; headers = []; body = None }) = "fetch failed")

(* {1 Whole tasks} *)

let%test_unit "a download becomes files, and a page that is no archive an error [budget 5s: a server]" =
  let archive = Archives.(gzip (tar [ { name = "repo-main/SKILL.md"; body = File (Sample.skill "tools") }; { name = "repo-main/scripts/run.sh"; body = Program "echo" } ])) in
  let stub = Stub.http () ~handler:(fun request -> match request.path with "/good" -> Stub.reply archive | "/page" -> Stub.reply "<html>" | _ -> Stub.reply ~status:404 "") in
  Sample.with_folder (fun folder ->
      let download path into =
        Files.make_directories (folder ^ "/" ^ into);
        Http.run (Scouting.download (Stub.url stub ^ path) (folder ^ "/" ^ into))
      in
      download "/good" "a";
      Hunt.Unit.check "files" (Sample.tree (folder ^ "/a") = [ ("SKILL.md", "- " ^ Sample.skill "tools"); ("scripts/", ""); ("scripts/run.sh", "x echo") ]);
      Hunt.Unit.check "page" (Sample.refused (fun () -> download "/page" "b") <> "");
      Hunt.Unit.check "missing" (Sample.refused (fun () -> download "/missing" "c") <> "");
      Hunt.Unit.check "nothing" (Sample.tree (folder ^ "/b") = [] && Sample.tree (folder ^ "/c") = []))

(* What [new URL(url).href] says in Node.js 24, without the fragment. *)
let%test_unit "a URL is sent as fetch sends it" =
  List.iter
    (fun (given, expected) -> Hunt.Unit.check_eq given ~show:String.escaped ~expected ~got:(Http.normalize given))
    [
      ("https://a.b/r/ok%00b", "https://a.b/r/ok%00b");
      ("https://a.b/ok\000b/c", "https://a.b/ok%00b/c");
      ("https://a.b/some name", "https://a.b/some%20name");
      ("  https://a.b/x\010", "https://a.b/x");
      ("https://a.b/x\013\010y\009z", "https://a.b/xyz");
      ("https://a.b/\034<>`{}^|[]'\092d", "https://a.b/%22%3C%3E%60%7B%7D%5E|[]'/d");
      ("https://a.b/x?q=\034<>`{}^|'\092 e", "https://a.b/x?q=%22%3C%3E`{}^|%27\092%20e");
      ("https://a.b/\195\169?q=\195\169", "https://a.b/%C3%A9?q=%C3%A9");
      ("https://a.b/x#y z", "https://a.b/x");
      ("https://a.b/%c3%a9/%zz", "https://a.b/%c3%a9/%zz");
      ("https://a.b?x=/y\092z", "https://a.b?x=/y\092z");
      ("https://a.b/x?y?z#", "https://a.b/x?y?z");
      ("https://a.b/\127\031~!$&()*+,;=:@", "https://a.b/%7F%1F~!$&()*+,;=:@");
      ("http://127.0.0.1:80/a:b", "http://127.0.0.1:80/a:b");
    ]
