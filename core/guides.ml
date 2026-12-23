(** Workflow guides: prose shown by [skill <name>] and exported as [skills]. *)

type t = { name : string; description : string; content : string }

let search_and_retrieve_spells =
  {
    name = "search-and-retrieve-spells";
    description = {js|Find relevant spells by query, then inspect candidates without scanning the entire grimoire.|js};
    content = {js|# Search and Retrieve Spells

Primary tools:
- `search_grimoire`
- `inspect_grimoire_item`
- `review_grimoire`

Goal:
- Locate the most relevant spell(s) for a given topic or keyword.
- Retrieve full details on the best candidates without enumerating every spell.

When to use:
- A user asks for a spell by topic, keyword, or partial name.
- You need to compare several spells before recommending one.
- You want to verify a spell's trustworthiness (tier, rank, validation).

When not to use:
- You already know the exact spell path — jump straight to `inspect_grimoire_item`.
- You need to create a new spell — see the inscribe-spells-correctly skill.
- You want a broad overview of all chapters — use `review_grimoire` with the "chapters" view directly.

Step-by-step sequence:
1. Call `search_grimoire` with a concise query describing the topic.
2. If results come back, pick the top 1–3 candidates by relevance.
3. Call `inspect_grimoire_item` on each candidate to retrieve tier, rank, resonance, and validation.
4. If the search returns zero results (look for the "empty_result" warning), fall back to `review_grimoire` with view "chapters" to browse available chapters and try a broader query.
5. Evaluate trustworthiness: prefer spells with higher tiers and ranks. An "Uncheckpointed" tier means the spell has never been sealed.
6. Present findings to the user with the spell path, description, and tier/rank summary.

Validation checks:
- After inspecting, confirm `validation.valid` is true. If false, suggest running `manage_spell` with action "repair".
- If resonance data is available, mention how frequently the spell has been accessed.
- If no git directory is configured, history and tier data may be degraded — note this to the user.

Pitfalls:
- Do not iterate over every spell in the grimoire; use `search_grimoire` to narrow down candidates.
- Avoid searching with very short or very generic queries (e.g., "spell") — be specific.
- Do not assume the first result is always the best; inspect at least the top 2–3 when results are close.

Tips and tricks:
- Use the `chapters` parameter on `search_grimoire` to narrow the search to a specific chapter.
- Chain multiple searches with different keywords if the first attempt returns too few results.
- Use `review_grimoire` with view "index" to get a formatted overview if you want to scan titles quickly.

Tool calls to prefer:
- `search_grimoire` for discovery.
- `inspect_grimoire_item` for deep-diving into a single spell.
- `review_grimoire` (view "chapters" or "index") as a fallback when search yields nothing.

Related skills:
- inscribe-spells-correctly — for creating new spells after confirming none exist.
- evolve-spell-through-tiers — for advancing a retrieved spell through tier gates.
|js};
  }

let inscribe_spells_correctly =
  {
    name = "inscribe-spells-correctly";
    description = {js|Create new spells with correct structure, always searching first to avoid duplicates.|js};
    content = {js|# Inscribe Spells Correctly

Primary tools:
- `search_grimoire`
- `inscribe_spell`
- `inspect_grimoire_item`
- `hone_spell`

Goal:
- Write a new spell into the grimoire with valid frontmatter and body structure.
- Prevent accidental duplication by searching before inscribing.
- Immediately checkpoint the new spell so it begins tier progression.

When to use:
- A user wants to record new knowledge, a procedure, or a technique as a spell.
- You have confirmed (via search) that no equivalent spell already exists.

When not to use:
- A similar spell already exists — update it with `hone_spell` instead.
- You need to reorganize or archive spells — use `manage_spell`.
- The content is temporary or unstructured — use `drop_note` instead.

Step-by-step sequence:
1. Call `search_grimoire` with keywords from the intended spell name and topic.
2. If the search returns matches, inspect the closest match with `inspect_grimoire_item` to decide whether to update the existing spell or create a new one.
3. If no duplicates exist, prepare the spell content with proper frontmatter:
   - The content must start with a YAML frontmatter block (delimited by `---`).
   - Required frontmatter fields: `name` (kebab-case) and `description` (one-line summary).
   - Follow frontmatter with a blank line, then a markdown heading and body.
4. Call `inscribe_spell` with the `name`, `content`, and optional `chapter`.
5. Check the response for "duplication_detected" warnings. If present, review the similar spell before proceeding.
6. Call `inspect_grimoire_item` on the newly created spell path to verify it was written correctly.
7. If a git context is available, call `hone_spell` to seal the new spell and begin its rank/tier progression.

Validation checks:
- Ensure the content includes valid YAML frontmatter with `name` and `description`.
- The spell body should have at least one markdown heading and meaningful content.
- After inscribing, verify via `inspect_grimoire_item` that `validation.valid` is true.

Pitfalls:
- Never skip the duplicate search — inscribing a near-duplicate creates confusion and triggers warnings.
- Do not omit the frontmatter block; spells without it will fail validation.
- Avoid overly generic chapter names; check existing chapters with `review_grimoire` (view "chapters") first.
- Do not forget to seal after inscribing if git is available — unsealed spells stay at rank 0.

Tips and tricks:
- Use kebab-case for the spell name (e.g., "deploy-to-staging") to keep paths clean.
- Place related spells in the same chapter for discoverability.
- If the user provides raw notes, use `drop_note` first, then distill into a spell later.
- Check `review_grimoire` with view "chapters" to pick an appropriate chapter before inscribing.

Tool calls to prefer:
- `search_grimoire` before every inscribe to check for duplicates.
- `inscribe_spell` to create the spell.
- `inspect_grimoire_item` to verify the new spell.
- `hone_spell` to seal and begin tier progression.

Related skills:
- search-and-retrieve-spells — for the search-before-inscribe step.
- evolve-spell-through-tiers — for advancing the newly created spell.
|js};
  }

let evolve_spell_through_tiers =
  {
    name = "evolve-spell-through-tiers";
    description = {js|Guide a spell through tier progression by meeting structural requirements at each gate.|js};
    content = {js|# Evolve Spell Through Tiers

Primary tools:
- `inspect_grimoire_item`
- `hone_spell`
- `review_grimoire`
- `manage_spell`

Goal:
- Advance a spell from its current tier to the next by satisfying structural requirements.
- Understand the tier system and what each gate demands.
- Checkpoint changes via sealing to increment rank and trigger tier promotion.

When to use:
- A spell is stuck at a low tier and you want to promote it.
- You want to understand what a spell needs to reach the next tier.
- After editing spell content and you need to seal to advance rank.

When not to use:
- The spell does not exist yet — use inscribe-spells-correctly first.
- You only need to read a spell — use search-and-retrieve-spells instead.
- The spell has validation errors — fix them with `manage_spell` (action "repair") before attempting tier advancement.

Step-by-step sequence:
1. Call `inspect_grimoire_item` with the spell path to retrieve current tier, rank, and tier requirements.
2. Read the `tierInfo` from the response — it shows the current tier, rank, seals to the next tier, and any structural requirements.
3. Identify what is missing: the tier gate may require a minimum body length, specific sections, or other structural elements.
4. Edit the spell content to meet the requirements (add sections, expand the body, etc.).
5. Call `hone_spell` to seal the changes — this creates a git commit and increments the spell's rank.
6. Call `inspect_grimoire_item` again to verify the rank increased and check whether the tier was promoted.
7. If the tier did not advance, repeat steps 3–6 until the requirements are met.
8. Use `review_grimoire` with view "health" to see how the spell compares to the overall grimoire health.

Validation checks:
- Before sealing, confirm the spell passes validation (`validation.valid` should be true).
- After sealing, verify the rank in the response increased by at least 1.
- Check `tierInfo.sealsToNextTier` — when it reaches 0, the tier should advance on the next seal.
- If the spell has validation errors, use `manage_spell` with action "repair" before sealing.

Pitfalls:
- Sealing without actual content changes results in a no-op — `hone_spell` will report no pending changes.
- Do not try to skip tiers; each tier gate must be crossed sequentially.
- Forgetting to check tier requirements before editing wastes effort — always inspect first.
- If no git context is available, sealing is not possible and tier progression cannot occur.

Tips and tricks:
- The tier system typically progresses: Uncheckpointed → Sealed → higher tiers based on rank thresholds.
- Each seal increments rank by 1. Multiple seals over time naturally advance tiers.
- Use `review_grimoire` with view "health" to identify which spells across the grimoire are lagging behind.
- Use `manage_spell` with action "rollback" if a seal introduced problems — then re-seal after fixing.
- Bulk-seal multiple spells at once by omitting the `paths` parameter in `hone_spell`.

Tool calls to prefer:
- `inspect_grimoire_item` to check current tier state and requirements.
- `hone_spell` to seal changes and advance rank.
- `review_grimoire` (view "health") to monitor overall progression.
- `manage_spell` (action "repair") to fix validation issues before sealing.

Related skills:
- search-and-retrieve-spells — for finding the spell to evolve.
- inscribe-spells-correctly — for creating the spell before evolution begins.
|js};
  }

let hone_spell_from_evidence =
  {
    name = "hone-spell-from-evidence";
    description = {js|The complete evidence-backed refinement flow: check readiness, gather notes, edit, seal, and distill consumed notes.|js};
    content = {js|# Hone Spell From Evidence

Primary tools:
- `inspect_grimoire_item` — check spell resonance and current tier
- `review_grimoire` — list pending notes as evidence
- `hone_spell` — seal edits into a git commit
- `drop_note` — capture new observations during refinement
- `run_catalogue` — distill consumed notes and update health

Goal:
- Refine an existing spell using accumulated evidence (notes), seal the changes, and clean up consumed notes.

When to use:
- A spell has pending notes that contain evidence for improvement
- The spell's resonance color indicates it needs attention
- You want to advance a spell's rank through evidence-backed edits

When not to use:
- Creating a brand-new spell from scratch — use `inscribe_spell` instead
- No notes exist for the target spell — gather evidence first
- The spell is shelved or dormant — unshelve it via `manage_spell` before honing

Step-by-step sequence:
1. Use `inspect_grimoire_item` with the spell path to check resonance color, current tier, and rank.
2. Use `review_grimoire` with view "notes" to list pending notes and identify evidence relevant to the spell.
3. Decide which notes inform the edit. Synthesize their insights into concrete changes.
4. Edit the spell content to incorporate the evidence. Keep changes focused and traceable.
5. Use `hone_spell` to seal the updated content into a git commit, advancing the spell's rank. Pass absorbed note IDs with `note_ids` to mark them distilled.
6. Use `run_catalogue` to process the grimoire — this routes remaining notes and updates health scores.
7. Use `inspect_grimoire_item` again to verify the rank advanced and resonance reflects the update.

Validation checks:
- Before honing, confirm the spell path exists via `inspect_grimoire_item`.
- After sealing, verify the commit hash is returned and rank incremented.
- After catalogue, check that note counts decreased.

Pitfalls:
- Honing with no pending changes produces a no-op; supplied note IDs are still marked distilled.
- Omitting `note_ids` leaves absorbed notes pending.
- Editing too many spells at once makes it hard to attribute notes to specific changes.

Tips and tricks:
- Use `drop_note` during refinement to capture new observations that arise while reading evidence.
- Check the resonance view via `review_grimoire` first to prioritize spells with the most activity.
- Small, focused edits with clear commit messages produce better audit trails.

Tool calls to prefer:
- `inspect_grimoire_item` before and after honing to track tier progression
- `review_grimoire` with view "notes" to gather evidence
- `hone_spell` to seal changes
- `run_catalogue` to finalize the cycle

Related skills:
- `maintain-grimoire-health` — follow up honing with a health maintenance pass
- `distill-notes-into-spells` — when notes warrant a new spell rather than a refinement
|js};
  }

let maintain_grimoire_health =
  {
    name = "maintain-grimoire-health";
    description = {js|Run systematic health maintenance: catalogue, review, remediate stale/dormant/oversized spells.|js};
    content = {js|# Maintain Grimoire Health

Primary tools:
- `run_catalogue` — run the full maintenance pass to detect issues
- `review_grimoire` — review health dashboard and validation results
- `manage_spell` — shelve dormant spells, repair broken ones
- `inspect_grimoire_item` — drill into individual spells flagged by the catalogue

Goal:
- Systematically detect and resolve grimoire health issues: stale spells, dormant spells, oversized content, validation errors, and unbalanced chapters.

When to use:
- Periodically as routine maintenance
- After a batch of inscriptions or honing sessions
- When the grimoire feels disorganized or health scores are unknown
- Before presenting grimoire status to users

When not to use:
- When focused on a single spell — use `inspect_grimoire_item` and `hone_spell` directly
- When the grimoire is empty — there is nothing to maintain
- When only notes need processing — use `distill-notes-into-spells` instead

Step-by-step sequence:
1. Use `run_catalogue` to execute the full maintenance pass. This detects stale, dormant, and oversized spells, routes notes, clusters orphans, and computes health scores.
2. Use `review_grimoire` with view "health" to read the catalogue snapshot and identify problem areas.
3. For each dormant spell flagged, use `manage_spell` with action "shelve" to archive it.
4. For spells with validation errors, use `manage_spell` with action "repair" or "repair_all" to fix structural issues.
5. Use `inspect_grimoire_item` on any spell with low health scores to understand what needs attention.
6. Use `review_grimoire` with view "validation" to confirm repairs resolved all issues.
7. Optionally, use `review_grimoire` with view "chapters" to check chapter balance.

Validation checks:
- After catalogue, the snapshot should report zero or fewer issues than before.
- After repair_all, the validation view should show no invalid spells.
- Dormant spells should disappear from the active health snapshot after shelving.

Pitfalls:
- Running `run_catalogue` on a very large grimoire may take time — do not skip the health review afterward.
- Shelving a spell that still has pending notes will orphan those notes.
- repair_all fixes structural issues only — content quality must be assessed manually.

Tips and tricks:
- Run `run_catalogue` before and after remediation to measure improvement.
- Use the "health" view to prioritize: fix validation errors first, then address stale and dormant spells.
- Combine with `review_grimoire` view "resonance" to identify high-activity spells that deserve attention.

Tool calls to prefer:
- `run_catalogue` as the entry point for every maintenance session
- `review_grimoire` with view "health" and view "validation"
- `manage_spell` with action "repair_all" for bulk fixes

Related skills:
- `hone-spell-from-evidence` — refine spells identified as needing updates
- `distill-notes-into-spells` — process orphan note clusters into new spells
|js};
  }

let distill_notes_into_spells =
  {
    name = "distill-notes-into-spells";
    description = {js|Process accumulated notes into new spells via the draft pipeline.|js};
    content = {js|# Distill Notes Into Spells

Primary tools:
- `review_grimoire` — review pending notes and drafts
- `run_catalogue` — cluster orphan notes and identify potential spell topics
- `manage_draft` — submit, approve, or dismiss spell drafts
- `inscribe_spell` — create the final spell from an approved draft
- `drop_note` — capture additional observations during distillation

Goal:
- Transform accumulated notes into well-structured spells through the draft review pipeline.

When to use:
- Many pending notes have accumulated without corresponding spells
- The catalogue reveals orphan note clusters with suggested terms
- You want to formalize scattered observations into reusable knowledge

When not to use:
- Notes clearly belong to existing spells — use `hone-spell-from-evidence` to refine instead
- Only one or two notes exist — wait for more evidence before distilling
- The grimoire needs health maintenance first — run `maintain-grimoire-health`

Step-by-step sequence:
1. Use `review_grimoire` with view "notes" to see all pending notes and their domains.
2. Use `run_catalogue` to cluster orphan notes and identify suggested spell topics.
3. For each promising cluster, use `manage_draft` with action "submit" to propose a new spell draft, linking the relevant note IDs.
4. Use `review_grimoire` with view "drafts" to review all pending drafts.
5. For drafts that look ready, use `manage_draft` with action "approve" to greenlight them.
6. Use `inscribe_spell` to create the actual spell from the approved draft content.
7. Use `run_catalogue` again to update health scores and process the newly routed notes.
8. Use `drop_note` to capture any new observations that emerged during the distillation process.

Validation checks:
- After submitting a draft, the drafts view should list it as pending.
- After approving, the draft status should change and the notes should be linked.
- After inscribing, the spell should appear in `review_grimoire` view "chapters".

Pitfalls:
- Submitting a draft without linking note IDs loses the evidence trail.
- Approving a draft does not auto-inscribe — you must still call `inscribe_spell`.
- Dismissing a draft does not delete the underlying notes; they remain pending.

Tips and tricks:
- Let the catalogue's orphan clusters guide which drafts to create via `run_catalogue`.
- Group related notes by domain when submitting drafts for clearer rationale.
- After inscribing, immediately use `hone_spell` on the new spell to seal it and start building rank.

Tool calls to prefer:
- `review_grimoire` with view "notes" as the starting point
- `run_catalogue` to surface orphan clusters
- `manage_draft` for the submit/approve/dismiss pipeline
- `inscribe_spell` to materialize approved drafts

Related skills:
- `hone-spell-from-evidence` — when notes should refine existing spells rather than create new ones
- `maintain-grimoire-health` — run after distillation to verify overall health
|js};
  }

let scout_and_adopt_skills =
  {
    name = "scout-and-adopt-skills";
    description = {js|Discover external skills from the ecosystem, evaluate candidates, adopt them into the grimoire with provenance.|js};
    content = {js|# Scout and Adopt Skills

Primary tools:
- `scout_skills`
- `inspect_grimoire_item`
- `review_grimoire`

Goal:
- Find useful skills from external sources (AgentSkillHub, GitHub repos, URLs).
- Evaluate candidates against what already exists in the grimoire.
- Adopt selected skills with full provenance tracking.
- Verify adopted spells integrate cleanly.

When to use:
- The grimoire needs new capabilities that others have already built.
- A user asks to import or discover community skills.
- You want to bootstrap a grimoire with curated external content.

When not to use:
- Writing original spells from scratch — use `inscribe_spell` instead.
- Updating an already-adopted spell — see the reconcile-upstream-updates skill.
- Reorganizing existing local spells — see the reorganize-spell-chapters skill.

Step-by-step sequence:
1. Call `scout_skills` with `action: "search"` and a descriptive query to find candidate skills.
2. Review the search results. For each promising candidate, note its source URL and name.
3. Before adopting, call `search_grimoire` to check whether a similar spell already exists locally.
4. If no local duplicate exists, call `scout_skills` with `action: "adopt"` and the candidate's `source` URL. Optionally specify a `chapter` to place it in.
5. After adoption, call `inspect_grimoire_item` on each adopted spell path to verify frontmatter, validation status, and provenance metadata.
6. Call `review_grimoire` with `view: "provenance"` to confirm provenance records were written.
7. If issues appear during inspection, use `manage_spell` to repair or reorganize.

Validation checks:
- Confirm adopted spells have valid frontmatter (`validation.valid` should be true).
- Verify provenance records exist linking each spell to its external source.
- Check for duplication warnings in the adoption response.

Pitfalls:
- Never adopt without searching locally first — duplicates cause confusion.
- Adoption requires a database; if the context has no db, the tool returns an error.
- Bulk-adopting many spells at once can clutter a single chapter — spread across chapters.
- External sources may be unavailable; handle network errors gracefully.

Tips and tricks:
- Use broad search queries first, then narrow with specific terms.
- Adopt into a dedicated chapter like "imported" or "community" for easy review.
- After adopting a batch, run `review_grimoire` with `view: "chapters"` to verify balance.
- Combine with `drop_note` to capture evaluation notes on candidates you chose not to adopt.

Tool calls to prefer:
- `scout_skills` with `action: "search"` for discovery.
- `scout_skills` with `action: "adopt"` for importing.
- `inspect_grimoire_item` to verify each adopted spell.
- `review_grimoire` with `view: "provenance"` for audit.

Related skills:
- reconcile-upstream-updates — for keeping adopted spells in sync.
- inscribe-spells-correctly — when writing original content instead.
- search-and-retrieve-spells — for the local duplicate check step.
|js};
  }

let reconcile_upstream_updates =
  {
    name = "reconcile-upstream-updates";
    description = {js|Check for upstream changes on adopted spells and decide whether to auto-apply, manually reconcile, or keep local evolution.|js};
    content = {js|# Reconcile Upstream Updates

Primary tools:
- `scout_skills`
- `inspect_grimoire_item`
- `hone_spell`
- `review_grimoire`

Goal:
- Detect when adopted spells have upstream changes available.
- Decide per-spell whether to auto-apply the update, manually reconcile, or skip.
- Seal reconciled changes to advance ranks and preserve history.

When to use:
- Periodically checking if community spells have been improved upstream.
- After being notified that a source repository has new releases.
- During maintenance sweeps of adopted content.

When not to use:
- The spell was written locally with no provenance — there is no upstream to check.
- You want to adopt a new spell — use the scout-and-adopt-skills skill instead.
- You need to reorganize chapters — use the reorganize-spell-chapters skill.

Step-by-step sequence:
1. Call `scout_skills` with `action: "check_updates"` to get a list of spells with available upstream changes.
2. For each spell with an update, call `inspect_grimoire_item` to review the current local state, tier, and provenance.
3. Decide the reconciliation strategy:
   a. **Auto-apply**: If the local spell has no manual edits since adoption, call `scout_skills` with `action: "apply_update"` and the spell `path`.
   b. **Manual reconcile**: If local edits exist, review both versions and use `hone_spell` to seal a merged version.
   c. **Skip**: If the local evolution is preferable, leave it unchanged and document the decision with `drop_note`.
4. After applying or reconciling, call `inspect_grimoire_item` again to verify the spell is valid.
5. If changes were applied, call `hone_spell` to seal and advance the rank.
6. Call `review_grimoire` with `view: "provenance"` to verify provenance was updated.

Validation checks:
- After auto-apply, confirm `validation.valid` is true via `inspect_grimoire_item`.
- Verify the provenance record reflects the new upstream version.
- Check that the spell rank advanced after sealing.

Pitfalls:
- Auto-applying over local edits destroys manual improvements — always check history first.
- The check_updates and apply_update actions require a database; handle the no-db error.
- Network failures during update checks are transient — retry before giving up.
- Skipping updates without documentation makes future audits harder.

Tips and tricks:
- Run `review_grimoire` with `view: "provenance"` first to see which spells are adopted.
- Use `inspect_grimoire_item` to compare the current rank/tier before and after updates.
- For contested reconciliations, use `drop_note` to record the rationale for the chosen version.
- Schedule periodic update checks rather than checking on every session.

Tool calls to prefer:
- `scout_skills` with `action: "check_updates"` for detection.
- `scout_skills` with `action: "apply_update"` for auto-apply.
- `inspect_grimoire_item` for before/after comparison.
- `hone_spell` to seal reconciled changes.
- `review_grimoire` with `view: "provenance"` for audit.

Related skills:
- scout-and-adopt-skills — for the initial adoption workflow.
- evolve-spell-through-tiers — for understanding rank progression after updates.
|js};
  }

let reorganize_spell_chapters =
  {
    name = "reorganize-spell-chapters";
    description = {js|Restructure chapter layout by moving, shelving, and unshelving spells to achieve balanced organization.|js};
    content = {js|# Reorganize Spell Chapters

Primary tools:
- `review_grimoire`
- `manage_spell`
- `inspect_grimoire_item`

Goal:
- Audit the current chapter structure and spell distribution.
- Move spells between chapters to improve thematic grouping.
- Shelve inactive or deprecated spells to reduce clutter.
- Unshelve previously archived spells when they become relevant again.

When to use:
- Chapters have grown unbalanced (some huge, others nearly empty).
- New thematic groupings have emerged that better reflect the grimoire's content.
- A maintenance sweep is needed to archive stale spells.
- Previously shelved spells need to be restored after a change in priorities.

When not to use:
- Creating new spells — use `inscribe_spell`.
- Editing spell content — use `hone_spell` to seal changes.
- Adopting external spells — use the scout-and-adopt-skills skill.

Step-by-step sequence:
1. Call `review_grimoire` with `view: "chapters"` to get the current chapter layout and spell counts.
2. Identify imbalances: chapters with too many spells, orphaned chapters, or thematic mismatches.
3. For spells that belong in a different chapter, call `manage_spell` with `action: "move"`, providing the current `path` and the `target` path in the new chapter.
4. For stale or deprecated spells, call `manage_spell` with `action: "shelve"` to archive them.
5. For previously shelved spells that are relevant again, call `manage_spell` with `action: "unshelve"` using the shelved path.
6. After all moves, call `review_grimoire` with `view: "chapters"` again to verify the new layout is balanced.
7. Optionally call `inspect_grimoire_item` on moved spells to confirm they are still valid.

Validation checks:
- After moves, verify spell paths resolve correctly with `inspect_grimoire_item`.
- Confirm the chapter distribution is more balanced via `review_grimoire`.
- Check that shelved spells no longer appear in the active chapter listing.
- Verify unshelved spells appear in their target chapter.

Pitfalls:
- Moving a spell changes its path — any external references to the old path will break.
- Shelving is reversible but unshelving requires knowing the original shelved path (prefixed with `.shelved/`).
- Moving into a non-existent chapter creates it implicitly; be intentional about naming.
- Do not move and shelve the same spell in one sequence — move first, then shelve if needed.

Tips and tricks:
- Start with `review_grimoire` view "chapters" to get a bird's-eye view before making changes.
- Use `search_grimoire` to find spells by topic when deciding which chapter they belong in.
- Move related spells together to maintain thematic cohesion.
- After a large reorganization, run `review_grimoire` with `view: "validation"` to catch any breakage.
- Use `drop_note` to document the rationale behind a major reorganization.

Tool calls to prefer:
- `review_grimoire` with `view: "chapters"` for auditing layout.
- `manage_spell` with `action: "move"` for relocating spells.
- `manage_spell` with `action: "shelve"` for archiving.
- `manage_spell` with `action: "unshelve"` for restoring.
- `inspect_grimoire_item` for verifying moved spells.

Related skills:
- inscribe-spells-correctly — for creating new spells in the right chapter.
- search-and-retrieve-spells — for finding spells to move.
- evolve-spell-through-tiers — moving does not reset rank/tier progression.
|js};
  }

let resolve_validation_failures =
  {
    name = "resolve-validation-failures";
    description = {js|Systematically diagnose and fix structural validation failures across the grimoire.|js};
    content = {js|# Resolve Validation Failures

Primary tools:
- `review_grimoire`
- `inspect_grimoire_item`
- `manage_spell`

Goal:
- Bring every spell in the grimoire to a passing validation state by diagnosing root causes and applying targeted repairs.

When to use:
- After bulk imports or migrations that may have introduced malformed frontmatter.
- When `review_grimoire` with view "validation" reports one or more failures.
- As a periodic maintenance sweep to keep the grimoire structurally sound.

When not to use:
- When the problem is content quality rather than structural validity — that is a curation task.
- When a single spell needs inspection — just call `inspect_grimoire_item` directly.

Step-by-step sequence:
1. Call `review_grimoire` with view "validation" to get a full list of failing spells and their error details.
2. Group the failures by error pattern (e.g. missing frontmatter, bad name, empty body) to understand scope.
3. Call `manage_spell` with action "repair_all" to auto-fix every structurally repairable issue in one pass.
4. Call `review_grimoire` with view "validation" again to see which failures remain after the bulk repair.
5. For each remaining failure, call `inspect_grimoire_item` with the spell path to read the full content and understand the specific issue.
6. Apply targeted fixes: use `manage_spell` with action "repair" for individual spells, or escalate unfixable spells to the user.
7. Call `review_grimoire` with view "validation" one final time to confirm zero failures.

Validation checks:
- The final validation view must show zero invalid spells.
- Every repaired spell should still appear in `review_grimoire` with view "chapters".
- No spell should be silently deleted — repairs must preserve content.

Pitfalls:
- Do not skip the initial diagnostic step; running "repair_all" without understanding the failures first may mask deeper issues.
- "repair_all" only fixes auto-repairable problems — manual intervention is still needed for some failures.
- Avoid repeatedly running "repair_all" in a loop; if failures persist after one pass, switch to individual inspection.

Tips and tricks:
- Use the `next` hints returned by the validation view — they often point directly to the first spell needing repair.
- After repair_all, compare the before/after invalid counts to confirm progress.
- If a spell is beyond repair, consider shelving it via `manage_spell` with action "shelve" rather than deleting.

Tool calls to prefer:
- `review_grimoire` with view "validation" for diagnosis.
- `manage_spell` with action "repair_all" for bulk fixes.
- `inspect_grimoire_item` for deep-diving into stubborn failures.

Related skills:
- `archive-and-prune-spells` — for retiring spells that cannot be repaired.
- `handle-edge-cases-gracefully` — for dealing with unexpected error states during repair.
|js};
  }

let archive_and_prune_spells =
  {
    name = "archive-and-prune-spells";
    description = {js|Identify dead weight and retire it using the correct archival action.|js};
    content = {js|# Archive and Prune Spells

Primary tools:
- `review_grimoire`
- `manage_spell`
- `run_catalogue`
- `inspect_grimoire_item`

Goal:
- Identify dormant, stale, or unused spells and retire them through shelving (reversible archive) or deletion (permanent removal), keeping the grimoire lean and relevant.

When to use:
- When the catalogue reports dormant or stale spells that are no longer useful.
- During periodic housekeeping to reduce clutter and improve search relevance.
- When a chapter has grown too large and needs pruning.

When not to use:
- When the spell is still actively referenced — check resonance first.
- When you want to split a spell into parts rather than remove it — use the decompose skill instead.
- When the spell just needs structural repair — use the resolve-validation-failures skill.

Step-by-step sequence:
1. Call `run_catalogue` to compute a fresh health snapshot — this identifies dormant, stale, and oversized spells.
2. Call `review_grimoire` with view "health" to read the catalogue results and list candidates for archival.
3. For each candidate, call `inspect_grimoire_item` with the spell path to verify it is truly unused and understand its content.
4. Decide per spell: use `manage_spell` with action "shelve" to archive reversibly (preserves history, can unshelve later), or action "delete" to permanently remove (irreversible).
5. After processing all candidates, call `run_catalogue` again to refresh the health snapshot.
6. Call `review_grimoire` with view "health" to verify the dormant list is now empty or reduced.

Validation checks:
- Shelved spells must no longer appear in the main chapter listing from `review_grimoire` with view "chapters".
- Deleted spells must be completely absent from all views.
- The catalogue health snapshot should show fewer dormant spells after pruning.

Pitfalls:
- Never delete a spell without inspecting it first — it may contain valuable knowledge worth shelving instead.
- Shelving is reversible; deletion is not. Default to shelving when uncertain.
- Do not prune spells that have high resonance scores — they may appear dormant by catalogue heuristics but are still being read.

Tips and tricks:
- The `next` hints from `run_catalogue` often suggest shelving specific dormant spells — follow them.
- Check resonance data via `review_grimoire` with view "resonance" before deleting, to avoid removing spells that are still accessed.
- Process spells in batches by chapter for a more organized workflow.

Tool calls to prefer:
- `run_catalogue` to identify candidates.
- `inspect_grimoire_item` to verify before acting.
- `manage_spell` with action "shelve" as the safe default.

Related skills:
- `resolve-validation-failures` — repair before pruning; don't prune fixable spells.
- `decompose-oversized-spells` — split rather than archive if the content is still useful.
|js};
  }

let decompose_oversized_spells =
  {
    name = "decompose-oversized-spells";
    description = {js|Find better abstractions before splitting oversized spells.|js};
    content = {js|# Decompose Oversized Spells

Primary tools:
- `inspect_grimoire_item`
- `inscribe_spell`
- `manage_spell`
- `hone_spell`
- `review_grimoire`

Goal:
- Compress oversized spells; split only as a last resort.

When to use:
- When the catalogue flags a spell as oversized.
- When a spell covers multiple distinct topics that would be better served as separate spells.
- When a spell's body has grown beyond the point where it is easy to navigate or maintain.

When not to use:
- When the spell is large but cohesive — size alone is not a reason to split.
- When the spell is dormant — consider archiving it instead of decomposing.
- When the content is duplicated elsewhere — deduplicate rather than split.

Step-by-step sequence:
1. Ask whether a better abstraction makes the spell smaller. Inspect with `inspect_grimoire_item`; replace specific steps with a general rule, merge duplicated cases, and keep one teaching example. Move rare detail to a reference spell only if needed. Edit with `update_spell`, then re-measure with `review_grimoire` before splitting.
2. Only as a last resort, split using the following sequence.
3. Call `inspect_grimoire_item` with the oversized spell path to read its full content, frontmatter, validation state, and tier.
4. Identify distinct sections or topics within the body that can stand alone as independent spells.
5. For each identified section, call `inscribe_spell` with a focused name, the extracted content, and the appropriate chapter.
6. Call `review_grimoire` with view "validation" to verify all newly inscribed spells pass structural validation.
7. If git is available, call `hone_spell` to seal the new spells, checkpointing the decomposition.
8. Call `manage_spell` with action "shelve" on the original oversized spell to archive it — preserving its history while removing it from the active grimoire.
9. Call `review_grimoire` with view "chapters" to confirm the new spells are present and the original is gone.

Validation checks:
- Each new spell must pass validation (check via `review_grimoire` with view "validation").
- The original spell must be shelved, not deleted — its history may be valuable.
- The total content across new spells should cover all sections from the original.
- No orphaned references should remain pointing to the old spell path.

Pitfalls:
- Do not create too many tiny spells — each should have enough substance to be useful on its own.
- Do not delete the original before verifying the new spells pass validation.
- Frontmatter (name, description) must be unique per new spell — do not copy the original's name.

Tips and tricks:
- Name new spells by their specific focus area, using the original's name as a prefix for discoverability.
- Place all parts in the same chapter as the original unless a different chapter is a better fit.
- Use `search_grimoire` after decomposition to verify the new spells are findable by the same queries the original would have matched.

Tool calls to prefer:
- `inspect_grimoire_item` to understand the original before splitting.
- `inscribe_spell` to create each focused part.
- `manage_spell` with action "shelve" to retire the original.

Related skills:
- `archive-and-prune-spells` — when the spell should be retired outright rather than decomposed.
- `resolve-validation-failures` — to fix any validation issues in the new spells.
|js};
  }

let handle_edge_cases_gracefully =
  {
    name = "handle-edge-cases-gracefully";
    description = {js|Diagnose unexpected states by reading before mutating, following tool error recovery hints, and refusing to guess.|js};
    content = {js|# Handle Edge Cases Gracefully

Primary tools:
- `inspect_grimoire_item`
- `search_grimoire`
- `review_grimoire`

Goal:
- When encountering unexpected tool results — errors, empty results, or ambiguous states — follow a disciplined diagnostic process rather than guessing or retrying blindly.

When to use:
- When a tool call returns an error with a recovery hint.
- When a search returns zero results and you expected matches.
- When an action fails due to an invalid state (e.g. spell not found, validation failure).
- When you are unsure whether a spell exists or what state it is in.

When not to use:
- When everything is working normally — this skill is for exception handling, not routine operations.
- When the error is clearly a user typo — just ask for clarification directly.

Step-by-step sequence:
1. Always start with a read-only diagnostic: call `inspect_grimoire_item` or `search_grimoire` or `review_grimoire` to understand current state before attempting any mutation.
2. If a tool returns an error, read the `error.recovery` field — it contains a specific hint for how to proceed.
3. If a tool returns `needs_clarification`, read the `clarification.question` and `clarification.missing` fields to understand what information is needed, then ask the user.
4. If a search returns empty results (look for the `empty_result` warning), try broadening the query or checking `review_grimoire` with view "chapters" to verify spells exist at all.
5. Only attempt a mutation (inscribe, manage, hone) after the diagnostic step confirms the target exists and is in the expected state.
6. After any corrective mutation, verify the fix by repeating the original read-only check.

Validation checks:
- Never mutate without a preceding diagnostic read.
- Every error recovery path must end with a verification step.
- If the recovery hint suggests a specific tool, use that tool rather than improvising.

Pitfalls:
- Do not retry a failed operation with the same inputs — if it failed once, it will fail again without a state change.
- Do not guess at spell paths — use `search_grimoire` to find the correct path.
- Do not ignore warnings on successful results — they may indicate degraded operation (e.g. no database, no git).
- Do not assume an empty search means the grimoire is broken — the query may simply not match.

Tips and tricks:
- The `next` field on tool results often contains the exact follow-up action to take — prefer it over ad-hoc decisions.
- Use `review_grimoire` with view "chapters" as a baseline sanity check when things seem off.
- Error codes like `not_found`, `invalid_input`, and `invalid_state` each suggest different recovery strategies — read the code to decide.
- When in doubt, gather more information rather than acting. A read is always safe; a write may not be.

Tool calls to prefer:
- `inspect_grimoire_item` for understanding a specific spell's state.
- `search_grimoire` for finding spells when the path is uncertain.
- `review_grimoire` for broad situational awareness.

Related skills:
- `resolve-validation-failures` — for systematically fixing validation errors found during diagnosis.
- `archive-and-prune-spells` — for handling spells in unexpected states that cannot be repaired.
|js};
  }

let all =
  [
    search_and_retrieve_spells;
    inscribe_spells_correctly;
    evolve_spell_through_tiers;
    hone_spell_from_evidence;
    maintain_grimoire_health;
    distill_notes_into_spells;
    scout_and_adopt_skills;
    reconcile_upstream_updates;
    reorganize_spell_chapters;
    resolve_validation_failures;
    archive_and_prune_spells;
    decompose_oversized_spells;
    handle_edge_cases_gracefully;
  ]

let find name = List.find_opt (fun guide -> guide.name = name) all
