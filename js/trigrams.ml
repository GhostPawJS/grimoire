(** The set of three-character pieces of a text, and how much two of them have in common. *)

type t

let of_text : string -> t =
  [%mel.raw
    {|text => {
	const normal = text.toLowerCase().trim();
	if (normal.length < 3) return new Set(normal ? [normal] : []);
	const pieces = new Set();
	for (let i = 3; i <= normal.length; i++) pieces.add(normal.slice(i - 3, i));
	return pieces;
}|}]

(** Shared pieces in relation to all; 1 for two empty texts. *)
let similarity : t -> t -> float =
  [%mel.raw
    {|(a, b) => {
	if (a.size === 0 || b.size === 0) return a.size === b.size ? 1 : 0;
	const [small, large] = a.size < b.size ? [a, b] : [b, a];
	let shared = 0;
	for (const piece of small) if (large.has(piece)) shared++;
	return shared / (a.size + b.size - shared);
}|}]
