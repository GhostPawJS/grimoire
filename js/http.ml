(** HTTP through [fetch], whichever the program has installed by the time of the request. *)

let request : string -> (string * string) array -> string option -> Task.response Js.Promise.t =
  [%mel.raw
    {|async (url, headers, body) => {
	const options = body === undefined ? { headers: Object.fromEntries(headers) } : { method: 'POST', headers: Object.fromEntries(headers), body };
	const response = await fetch(url, options);
	const content = typeof response.arrayBuffer === 'function' ? new Uint8Array(await response.arrayBuffer()) : new TextEncoder().encode(JSON.stringify(await response.json()));
	return { status: response.status, reason: response.statusText, body: content };
}|}]

(* The compiler makes a caught JavaScript value an exception only where it catches it itself. *)
let caught error = match Fault.throw error with _ -> Not_found | exception error -> error

let rec run = function
  | Task.Done value -> Js.Promise.resolve value
  | Fetch ({ url; headers; body }, rest) ->
      request url (Array.of_list headers) body
      |> Js.Promise.then_ (fun response -> Js.Promise.resolve (Ok response))
      |> Js.Promise.catch (fun error -> Js.Promise.resolve (Error (caught error)))
      |> Js.Promise.then_ (fun outcome -> run (rest outcome))
