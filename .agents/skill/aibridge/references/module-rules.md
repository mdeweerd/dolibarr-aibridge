# Module rules of AI-Bridge (aibridge)

The durable rules of the module itself, ported from the AGENTS.md the
repository carried at its import (2026-12-12) and from the design
history of its original author. The working conventions that govern
contributions live in the SKILL.md one level up; this file is the
module reference an agent loads before changing module code.

## What this is

Free Dolibarr third-party module (id 570019, directory
htdocs/custom/aibridge/, this repository) implementing the shared AI
connectivity layer of the ecosystem it comes from: providers/keys/
models in database (per entity), connectors per protocol, telemetry,
and a stable facade consumed by other modules (Assistants, TicketPlus,
AI Writer, third parties via INTEGRATION.md).

Provenance: the module was authored by Sergi Rodrigues / Imasdeweb
(https://imasdeweb.com), developed on a private Gitea (Dolibarr/AIBridge)
and anchored on a Dolibarr 24 QA instance; it debuted on Dolistore as
24.0.0. The single-living-version policy of the author applies: one
living version of the module, always on the newest major. The GitHub
repository keeps the git history from import day; the design decisions
D1-D22 of the author are summarized in docs/SPECIFICATION.md, and the
release workflow below still mirrors to the author's server.

## Hard rules

1. Facade is sacred: class/AIBridge.class.php is @stable with semver.
   Only ADD methods/signals; never break signatures or normalized
   response shapes.
2. Compat floor Dolibarr 15, PHP 7.4+: NO core APIs newer than v15.
   Use $conf->aibridge->enabled (never isModEnabled()),
   dol_include_once(), dol_buildpath(), dol_escape_htmltag(). Never
   hardcode custom/ in paths.
3. Code, comments and lang files structure: English (public Dolistore
   module). GPL-3 header on every PHP file.
4. Entity awareness everywhere: every query on llx_aibridge_* filters
   by $conf->entity; provider keys live in per-entity consts
   AIBRIDGE_<CODE>_API_KEY (suffix _KEY = auto-encrypted by the core
   at rest).
5. Keys are never logged, never printed (masking like sk-...abcd when
   a preview is needed).
6. No streaming/websockets: facade calls are synchronous (decision
   D12; realtime would be a different connector family).
7. Descriptor discipline (core/modules/modAibridge.class.php): it IS
   the module (consts, update badge). Any descriptor edit requires a
   disable then re-enable cycle by the user in Home - Setup - Modules.
   Prefer non-descriptor solutions when possible.
8. Failure model: no exceptions. Facade returns
   array('ok' => false, 'error' => ...).

## File map (short version)

| Path | Role |
|---|---|
| class/AIBridge.class.php | @stable facade: chat/embed/image/models/listModels/defaultModel/emb_similarity/emb_most_similar/softMaxTokens |
| class/AIBridgeConnector.class.php | abstract base: http() single curl, cleanText, looksLikeParamError, stripOptionalParams, extractApiError |
| class/AIBridgeConnectorOpenAI.class.php | POST {base}/chat/completions, GET {base}/models, POST {base}/embeddings; DSML leak tolerance |
| class/AIBridgeConnectorAnthropic.class.php | POST {base}/v1/messages, GET {base}/v1/models; prompt caching breakpoints, tool translation |
| class/AIBridgePluginFalAI.class.php | image plugin (fal.ai) |
| lib/aibridge.lib.php | entity-aware DAO: providers/models/sync/heuristics/telemetry/defaults/key importer |
| lib/aibridge_presets.lib.php | preset catalog (DATA: protocol, base_url, def_model...) |
| lib/aibridge_admin.lib.php | admin tabs + update check (TTL 1h) |
| admin/{config,defaults,provider,tester,calls,changelog}.php | admin pages (admin-only) |
| tests/ | deterministic dev tests (no deps): lang_keys_test.php = i18n key/placeholder consistency, works on any module |
| docs/SPECIFICATION.md | specification and design decisions (single source of truth) |
| INTEGRATION.md | public contract for consumer modules (AI-friendly) |

## Conventions that repeat

- Admin pages: standard section header
  load_fiche_titre($langs->trans('AIBridgeSetup'), $linkback,
  'title_setup') + dol_get_fiche_head(aibridge_admin_prepare_head(),
  '<tab>'); admin-only access check
  (empty($user->id) || empty($user->admin) -> accessforbidden()).
- Multi-row forms with one action per row use array buttons
  (connect[CODE], import[module:code]): only the clicked button is
  submitted.
- Per-verb defaults live in consts AIBRIDGE_DEF_MODEL_{CHAT,IMAGE,EMBED}
  = 'provider|model' (per entity, NOT in the descriptor). Validation
  happens on read (aibridge_get_default): stale settings degrade to
  auto, never to errors.
- Model types: conversation, embeddings, image-gen (served verbs,
  import usable+visible, decision D22), other (inert). Heuristics in
  aibridge_caps_heuristic(); manual override on the provider card
  (caps_source=manual).
- Normalized chat response: {ok, error, text, finish_reason,
  reasoning, citations, tool_calls, usage:{in,out}, model, provider,
  ms, raw}. Minimal payload by default + one degraded retry
  (bare payload) when a provider rejects an optional parameter.
- Never fall back to the catalog models when GET /models answers
  401/403 (the key validation is the guarantee of the save);
  fallback only for 404/5xx/network.

## Verification

- php -l <file> on everything you touch (primary check).
- php tests/lang_keys_test.php after touching any langs/ file (i18n
  consistency; also runnable against other modules by passing their
  path). Run the whole tests/ directory before commit: one process per
  file (each *_test.php exits 0/1).
- A CLI bootstrap against a local instance works for server-side smoke
  of lib logic (require htdocs/master.inc.php), but NEVER fire real
  provider API calls from tests: they cost money. Resolution and
  validation helpers are testable without network.
- CI (.github/workflows/test.yml) runs the instance tests on the
  supported release leg and on the 25.0 beta leg, then the page smoke
  (.ci/scripts/smoke-pages.sh) with the CI fixture provider 'cismoke'
  (no key connected, base_url pointing nowhere: pages render, no
  provider call is fired).

## Consumers (context, do not break)

Assistants (chat + image), TicketPlus (chat + batch embeddings RAG),
AI Writer (chat), plus future third parties via INTEGRATION.md.
Zero-config consumers call with '' provider and depend on the defaults
tab; pickers use AIBridge::models(). The key importer
(aibridge_import_*) migrates installs that saved keys in legacy
modules: it NEVER writes to the source module's constants. Consumers
on Dolistore can mix versions: optional primitives are consumed
through method_exists() guards.

## Release workflow

Each published release is mirrored at
https://imasdeweb.com/UserFiles/dolibarr/aibridge/ with three files
(a single FTP upload from the module root):

- version.txt: version of the last published release (read by the
  update check through the descriptor's url_last_version);
- ChangeLog.md: changelog of that release, rendered by the module
  Changelog tab (remote first, local fallback; header "MODULE
  CHANGELOG" as the fallback sanity check);
- providers.json: public snapshot of the preset catalog, regenerated
  with php scripts/build_providers_json.php after changing
  lib/aibridge_presets.lib.php.

Steps to publish a new version: bump version.txt (it is the source of
$this->version in the descriptor), add the release entry to
ChangeLog.md, regenerate providers.json when presets changed, upload
the three files to the mirror, publish on Dolistore when due. The
update alert machinery: the Changelog tab always asks the remote
(aibridge_check_update(true)), the providers page caches 1 h, and the
descriptor constructor feeds the module-list update badge (session
cache TTL 1 h; remove() cleans the keys).

## Origin note

This file was ported from the AGENTS.md of the repository (removed
2026-12-12; its durable content lives here and in
docs/SPECIFICATION.md) and from the Spanish anchor document
docs/doc.md the original author maintained (removed the same day; its
decisions D1-D22 are translated in docs/SPECIFICATION.md and its
session log stays in the git history of the import commit).
