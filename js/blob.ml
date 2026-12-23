(** Runs of bytes: a [Uint8Array]. *)

type t

external length : t -> int = "length" [@@mel.get]
external byte : t -> int -> int = "" [@@mel.get_index]
external subarray : t -> int -> int -> t = "subarray" [@@mel.send]

let sub blob start length = subarray blob start (start + length)

let join : t -> t -> t = [%mel.raw "(a, b) => Buffer.concat([a, b])"]

(** The bytes decoded as UTF-8, without a byte order mark. *)
let text : t -> string = [%mel.raw "bytes => new TextDecoder().decode(bytes)"]

let of_text : string -> t = [%mel.raw "text => new TextEncoder().encode(text)"]

(** Unpacks gzip data, all members of it; fails beyond [limit] bytes. *)
let gunzip : t -> limit:int -> t =
  [%mel.raw
    {|(packed, limit) => {
	try {
		return process.getBuiltinModule('node:zlib').gunzipSync(packed, { maxOutputLength: limit });
	} catch (error) {
		throw new Error(
			error.code === 'ERR_BUFFER_TOO_LARGE'
				? 'The archive is too large'
				: error.code === 'Z_BUF_ERROR'
					? 'The archive is incomplete'
					: 'The archive is damaged',
		);
	}
}|}]

(** The hash of the text's UTF-8 form, in hexadecimal digits. *)
let hash : string -> string =
  [%mel.raw "text => process.getBuiltinModule('node:crypto').createHash('sha256').update(text).digest('hex')"]

external of_bytes : int array -> t = "from" [@@mel.scope "Uint8Array"]
