(lang dune 3.20)
(using melange 1.0)
(name ghostpaw-grimoire)
(license MIT)
(generate_opam_files true)
(authors "Anonyfox <max@anonyfox.com>")
(maintainers "Anonyfox <max@anonyfox.com>")
(source (github GhostPawJS/grimoire))
(package
 (name ghostpaw-grimoire)
 (synopsis "Procedural knowledge for agents")
 (description "Skills as SKILL.md files with Git history, evidence and health in SQLite, as a library, a CLI and an MCP server.")
 (depends
  (ocaml (>= 5.4))
  conf-libcurl
  conf-zlib
  (melange :with-dev-setup)
  (hunt :with-test)))
