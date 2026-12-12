# AI-Bridge specification

Single source of truth for the aibridge module. The module is existing,
released code: this document specifies what it does today, so any change
lands here (same commit, FR number in the message) before or with the
code that implements it. The design decisions D1-D22 the module was
built on are translated in the last section.

## Purpose and context

AI-Bridge decouples Dolibarr modules from AI providers. Providers,
keys and models are configured ONCE by the admin (per entity) and
consumer modules ask for tasks ("chat", "embed", "image") through one
stable facade: they never handle API keys, endpoints, protocols or
model catalogs. Two protocol connectors only (openai_compatible,
anthropic_compatible) plus an isolated fal.ai image plugin; presets
(OpenAI, Anthropic, Perplexity, DeepSeek, Mistral, fal.ai) are data,
and a Custom entry (base URL + key + protocol) covers self-hosted
endpoints (Ollama, LM Studio, vLLM, OpenRouter).

Hard constraints:

- Dolibarr 15+ (need_dolibarr_version), PHP 7.4+ (phpmin), cURL; no
  core API newer than v15 in module code; no core file modification.
- Standard third-party module deployed in htdocs/custom/aibridge/;
  admin-only configuration pages; the module declares no permissions
  of its own.
- Public module: English code and comments, GPL-3, 7 locales.
- Existing consumers (Assistants, TicketPlus, AI Writer, third
  parties via INTEGRATION.md) must keep working: facade semver.

## Roles

- Administrator: connects providers (keys), marks models usable,
  chooses defaults per task, reads telemetry and the changelog.
  Only administrators reach the module pages.
- Consumer module developer: integrates against INTEGRATION.md and
  the facade only; picks zero-config (defaults), a picker or an
  explicit provider; tags every call with its consumer name.
- End user: uses the AI features of consumer modules; never touches
  AI-Bridge directly.

## Functional requirements

FR-1 Provider registry as data.
Providers live in llx_aibridge_providers (per entity, unique
entity+code), seeded from a preset catalog in code
(lib/aibridge_presets.lib.php): protocol, base_url, get-key URL,
default model, fallback models. A Custom provider (openai or
anthropic compatible) is added from the admin UI with base URL and
key. fal.ai ships as a special plugin entry, not a chat protocol.
Acceptance: connecting a preset or creating a Custom provider yields
an active row of its entity; presets already connected are hidden
from the preset table; rekeying a Custom provider never resets its
label, protocol or base URL.

FR-2 API keys: storage, validation, masking, importer.
Keys are stored as per-entity Dolibarr constants
AIBRIDGE_<CODE>_API_KEY (the _KEY suffix makes the core encrypt them
at rest). Saving a key validates it live (GET {base}/models) and
synchronizes the model list; when /models answers 401/403 there is NO
fallback to the catalog (the validation is the guarantee of the
save), fallback applies only to 404/5xx/network. Keys are never
logged and never printed (mask sk-...abcd). The key importer
("Import API keys from other modules", Providers tab) reads the
constants of other AI modules of the instance (Assistants, AI
Writer, legacy TicketPlus obfuscation, auto-inverse), offers a
one-click import (upsert + sync + activate) for presets not already
connected, and NEVER modifies the source constants.
Acceptance: a wrong key is refused at save time with the provider
error readable; the importer connects a detected key without
altering the source module rows.

FR-3 Model catalog and served types (D12, D22).
Each provider's live model list is stored per entity. Model types:
conversation, embeddings, image-gen are the SERVED types
(aibridge_served_types()): new models of a served type import
usable+visible (zero-config); types without a served verb (other,
unknown) import inert (usable=0/visible=0) until the admin activates
them on the provider card. The type of a model comes from preset,
then name heuristics (aibridge_caps_heuristic()), then manual
override (caps_source=manual). Synchronization preserves the manual
decisions of existing rows and removes models that disappeared (live
syncs only). The provider card offers per-type bulk activate/hide
and a "show hidden" toggle; a non-closable warning after connect or
rekey reports the imported/activated models with a direct link to the
model table.
Acceptance: connecting a key on a fresh provider leaves every served
model usable and visible and every unserved one inert; bulk-hide of
a type removes it from the pickers and the defaults.

FR-4 Facade chat (the core verb).
AIBridge::chat($provider, $messages, $options): $provider is a
provider code or '' for the default (FR-12); $messages are role/content
turns, content being a string or an array of parts (multimodal: text
parts and image parts accepted in any known shape, translated to the
provider dialect by the connector - the normalized base64/source
shape works everywhere); $options: model, system, max_tokens (soft,
FR-6), temperature, top_p, tools, tool_choice, consumer (telemetry
tag), timeout, clean_html_tags. Returns the normalized response
{ok, error, text, finish_reason, reasoning, citations, tool_calls,
usage:{in,out}, model, provider, ms, raw}; never throws (ok=false,
error readable, HTML-safe and JSON-readable, ENT_NOQUOTES).
Acceptance: the same call works against an OpenAI-compatible and an
Anthropic-compatible provider with no consumer change; a provider
failure returns ok=false with the provider's error message readable.

FR-5 Tool calling round trip (since 1.3.0).
Consumers declare tools once in the OpenAI shape
({type:'function', function:{name, description, parameters}}); the
Anthropic connector translates declarations to {name, description,
input_schema} (Anthropic-shaped declarations pass through). The
response carries a normalized tool_calls array ({id, name, args} as
array; the OpenAI arguments JSON string is decoded, invalid JSON
degrades to an empty array); finish_reason is 'tool_calls'/'tool_use'
when tools were requested. The conversation history accepts the
normalized loop shapes: assistant turns with tool_calls (serialized
to each dialect) and role='tool' turns with tool_call_id (a user
turn with a tool_result block on the Anthropic protocol). Tool-result
content is payload and is never HTML-cleaned. A history system role
APPENDS to the system parameter instead of replacing it. DSML leak
tolerance on the OpenAI connector: when the structured tool_calls
field is absent and the text holds a complete leaked DSML block
(fullwidth markers, observed on experimental builds), the block is
parsed to the normalized shape (string="true|false" cast, self-closing
invokes), removed from the text and returned for execution; incomplete
blocks are left untouched; the structured field always wins.
Acceptance: tests/tool_roundtrip_test.php (offline, fixtures from real
production leaks) passes: both dialects, loop shapes, declaration
translation, normalize-dialect-normalize symmetry.

FR-6 Soft max_tokens (D21).
max_tokens is guidance, never a provider-side cap: reasoning models
spend their hidden reasoning tokens inside the same budget, so a hard
cap truncates the visible answer mid-string. chat() converts the
requested value into a deterministic word-count instruction merged
into system (AIBridge::softMaxTokens(), offline-testable) and unsets
the parameter; the Anthropic connector keeps its protocol-required
default. finish_reason is documented so consumers can detect cuts.
Acceptance: a request with max_tokens set leaves the provider with no
output cap; the merged instruction is identical for the same value.

FR-7 Degraded retries.
Minimal payload by default. One degraded retry (bare payload) when a
provider rejects an optional parameter (gpt-5/temperature,
haiku/max_tokens class of errors). One retry without the system
message when a model returns finish=stop with an empty final content
and everything in reasoning content (verified flake of experimental
reasoning models); the retry is adopted when it produces text.
Acceptance: a parameter-error answer is retried bare instead of
failing; the empty-answer retry produces a usable text.

FR-8 Anthropic prompt caching.
The Anthropic connector marks the stable prefix (tools + system)
with cache_control: ephemeral breakpoints; without explicit marks
Anthropic serves 100% of those tokens at full input price.
Acceptance: a tools+system conversation against Anthropic carries
the cache_control marks; consumers get it with no facade change.
scripts/cache_probe.php: manual CLI probe (fires 2 real calls) that
verifies per provider+model whether prefix caching is served,
reading the cache fields of each dialect.

FR-9 Embeddings and vector math.
AIBridge::embed($input, $options): string or batch of strings;
options provider (default applies), model, consumer, timeout; returns
vectors in input order. AIBridge::emb_similarity($v1, $v2, $metric=
'cosine') and AIBridge::emb_most_similar($vector, $candidates,
$metric, $top=0): pure local math (no network, no database), the two
primitives of any RAG consumer; normalized {ok,...} failures on
unknown metric, non-array/empty vectors, dimension mismatch, zero
magnitude; candidate keys preserved in the ranking (i key, best
first, top-N). Chunking, storage and thresholds stay consumer-side
(AI-Bridge is connectivity, not a vector database); consumers must
store the model id with their vectors (vectors of different models
are not comparable).
Acceptance: tests/emb_math_test.php passes (known geometries,
ranking, error paths); a dimension mismatch returns a descriptive
error, never a null.

FR-10 Image generation.
AIBridge::image($provider, $prompt, $options) through the isolated
fal.ai plugin (options: model, aspect, consumer, timeout); returns
{ok, url, width, height, seed, ms, raw}; the URL is at the provider
side (downloading is the consumer's concern). fal.ai billing locks
(402/403 "User is locked. Reason: TOP_UP") surface an actionable
message pointing to the fal.ai billing dashboard.
Acceptance: an image request on a locked fal account returns ok=false
with the billing hint instead of a cryptic code.

FR-11 Model listing and pickers.
AIBridge::listModels($provider): raw list (live or db).
AIBridge::models($type, $provider=''): cross-provider list of usable
models of active providers (provider, provider_label, model, def,
type, capability flags, price_in/price_out best-effort) to feed
model pickers; '' returns all. AIBridge::getProviders(),
AIBridge::getDefaultModel($provider) complete the set. Capability
flags (vision, reasoning, web_search) are best-effort (heuristics +
manual override), the provider is authoritative; vision comes as
'1' (accepts common image formats) or an explicit extension list -
consumers resolve '1' into their accepted-extensions list. The
bridge does NOT police attachments: an image part sent to a model
that rejects it returns the provider's 4xx, normalized.
Acceptance: a picker built from models() shows every usable model of
the served types and none of the inert ones.

FR-12 Defaults per task (D16).
Admin tab "Default models": default provider+model for chat, image
and embeddings, stored in per-entity consts
AIBRIDGE_DEF_MODEL_{CHAT,IMAGE,EMBED} = 'provider|model' (OUTSIDE the
descriptor: no disable/re-enable cycle to change them). chat(''),
image('') and embed() without an explicit provider resolve the
configured default, then auto (first active provider with a usable
model of that kind; image never resolves to a chat provider). Stale
settings degrade to auto, never to errors. AIBridge::defaultModel(
$verb) tells consumers what would answer:
{ok, provider, model, source: setting|auto}. The defaults tab shows
what is in use now, and its empty state links to the provider cards
of active providers.
Acceptance: with no default set, chat('') answers through the first
active provider with a usable conversation model; a default whose
provider was removed falls back to auto without an error.

FR-13 Telemetry.
Every facade call is logged in llx_aibridge_calls (per entity) with
the consumer tag, provider/model, latency (ms), token usage in/out,
finish_reason (new column, sortable in the admin list, cut answers
'length'/'max_tokens' highlighted) and the outcome; the insert
happens before the call, the update at the end. Retention: a 5%
lottery per completed call purges records older than the configured
retention (amortized, no cron), and the manual "purge older records"
action on the calls page also sets the automatic retention
(7/30/90/180/365 days).
Acceptance: every facade call of a tagged consumer appears in the
calls list of its entity and in no other entity; the retention
lottery and the manual purge leave the table within its retention.

FR-14 Admin area.
Six admin pages (admin-only, standard section header + tab head
from aibridge_admin_prepare_head()): config.php (connected
providers, presets in one table with one connect button per row,
ON/OFF toggle in the Activated column, Custom provider entry, key
importer, update alert), provider.php (card: usable/visible toggles
with master checkbox, per-type bulk activate/hide, def_model,
resync, manual caps, logo upload/clear, delete with confirmation),
defaults.php (FR-12), tester.php (provider-model dependent selects
without page reload; prefills the default chat model on first load,
guarded to usable models), calls.php (sortable, entity-scoped
telemetry with retention actions), changelog.php (always asks the
remote, local fallback, installed version in red).
Acceptance: the page smoke (.ci/scripts/smoke-pages.sh) opens every
page with 200, no PHP error and its feature marker, on both CI legs.

FR-15 Update check and changelog machinery.
The module checks its published version on the author's mirror
(version.txt through the descriptor's url_last_version), on three
surfaces: the Changelog tab (always fresh), the providers page
(cache TTL 1 h) and the module-list update badge (fed by the
descriptor constructor, session cache TTL 1 h, remove() cleans the
keys). The Changelog tab renders ChangeLog.md of the published
release (remote first, local fallback; the "MODULE CHANGELOG" header
is the fallback sanity check) with the installed version in red in
the matching release heading.
Acceptance: a newer remote version.txt produces the alert on the
three surfaces; no surface caches forever.

FR-16 Provider logos in DB (D11).
Logos are stored in the providers table (logo_format + base64 logo,
no file paths, no raw BLOB files): direct transport for a future
remote preset updater, rendered through <img src="data:..."> (an SVG
does not execute scripts in img context). Seeded from the bundled
img/providers/ icons at activation (the DB is the source of truth);
upload/replace/remove on the provider card (PNG or script-free SVG,
max 100 KB, sniffing rejects <script, javascript:, <?php).
Acceptance: an uploaded SVG containing a script tag is rejected; a
provider renders its logo from the DB on every admin page.

## Data model

Three tables (sql/, entity column on all three, created by the
descriptor's idempotent activation statements):

- llx_aibridge_providers: one row per connected provider per entity
  (unique entity+code): code, label, protocol (openai_compatible,
  anthropic_compatible, plugin entries), base_url, url_get_key,
  is_preset, active, def_model, logo_format, logo.
- llx_aibridge_models: one row per model per provider per entity
  (unique entity+fk_provider+model): type (served or other), usable,
  visible, capability flags and caps_source (heuristic|manual),
  best-effort prices, endpoint (fal.ai plugin), date fields.
- llx_aibridge_calls: telemetry (FR-13): consumer, provider, model,
  tokens in/out, ms, finish_reason, ok/error, payload excerpt,
  dates. Migrations are idempotent and replay at every activation
  (probe/ALTER pattern); a best-effort backfill runs for new columns.

## Non-functional requirements

NFR-1 Compatibility: Dolibarr 15+, PHP 7.4+, cURL; no core API
newer than v15; works from htdocs/module/ and htdocs/custom/module/.
Acceptance: CI instance tests run on the supported release (24.0.4)
and on the 25.0 beta branch (develop).
NFR-2 Entity isolation: every llx_aibridge_* query filters by
$conf->entity; keys and defaults are per entity. Acceptance: no
cross-entity read in any query (phan SqlInjectionPlugin + review);
a second entity sees no provider of the first.
NFR-3 Secrets: keys only in _KEY constants (core encryption at
rest), never logged, never printed, masked in UI previews; error
bodies escaped ENT_NOQUOTES (readable JSON, HTML-safe).
NFR-4 Failure model: no exceptions anywhere in the facade; every
entry point returns {ok: false, error} with a readable error
(extractApiError covers FastAPI detail arrays, flat detail strings,
OpenAI/Anthropic error.message, raw-body fallback).
NFR-5 i18n: 7 locales (en_US reference, es_ES, ca_ES, de_DE, fr_FR,
it_IT, pt_PT), key sets and placeholders identical per key.
Acceptance: tests/lang_keys_test.php passes.
NFR-6 Stability: semver applies ONLY to the public static methods
of AIBridge (breaking change = major bump); everything else is
@internal. Consumers on mixed Dolistore versions guard optional
primitives with method_exists().
NFR-7 Synchronous: no streaming, no websockets (D12).
NFR-8 Admin-only surface: every module page gates on $user->admin;
the module declares no permissions. Acceptance: the CI smoke reads
the pages as the promoted admin user; a non-admin never reaches
them (Dolibarr accessforbidden).
NFR-9 CI (this repository): lint (php -l, pre-commit), analysis
(PHPStan + Phan from committed baselines against Dolibarr 24.0),
instance tests on the matrix legs (24.0.4 tag; develop = 25.0.0-beta
with the 24.0.0 demo dump + migration scripts + step5 retag),
deterministic module tests and the page smoke. Tests never fire real
provider calls.
NFR-10 License and language: GPL-3 or later, English code, comments
and lang structure; the facade docblocks are the close-in
documentation of the contract, INTEGRATION.md the full one.

## Acceptance criteria summary

- The full CI pipeline is green on both instance legs: lint,
  pre-commit, phpstan/phan from baselines, tests/ one process per
  file, page smoke with markers.
- A consumer module following INTEGRATION.md zero-config style
  summarizes, embeds and generates an image with '' provider and no
  provider knowledge, and degrades cleanly when no provider is
  connected.
- A wrong key never reaches the catalog fallback; a key never leaks
  into a log, a page or an error message.
- Entities never see each other's providers, keys, defaults or calls.
- The facade never throws and never breaks a documented response
  shape (semver; tests hold the round trips).

## Out of scope

- Streaming (chatStream, D13): deferred, nobody consumes it today;
  adding it later is a minor bump.
- Transcription (transcribe/whisper, D14): deferred; the verb
  architecture (D12) leaves the door open.
- Vector store features: chunking, storage, SQL scanning and
  persistence of vectors stay consumer-side; AI-Bridge is
  connectivity (D15/D20 boundary).
- Remote consumption of providers.json: the file is a published
  artifact today; opt-in remote preset updates are a later feature.
- Realtime/websocket connector family (D12).
- Alignment with Dolibarr's native AI of cores v24-25: deliberately
  deferred (~1 year at D-time); the positioning is "the core follows
  us", commoditizing the complement.

## Design decisions (D1-D22, translated from the author's log)

| D | Decision |
|---|---|
| D1 | Module id 570019. Ecosystem rule: hard depends on modAibridge only when AI is essential for EVERY feature of the consumer; otherwise runtime soft check with non-AI features alive. |
| D2 | Directory aibridge, facade class AIBridge. |
| D3 | 3 normalized tables: llx_aibridge_providers + llx_aibridge_models + llx_aibridge_calls (own telemetry, entity-aware from day 1). |
| D4 | Telemetry absorbs the role of the previous per-module api_calls log. |
| D5 | Seed: 5 text presets (openai, anthropic, perplexity, deepseek, mistral) + fal.ai special plugin. |
| D6 | Validate the key when saving (GET /models) + best-effort hidden prices. |
| D7 | Code and comments in English (public Dolistore module). |
| D8 | The multi-entity fix of the parent module was done in its own repo (same session, separate commit). |
| D9 | The anchor document was forked: this module's doc, not the parent module's history. |
| D10 | Minimal capability heuristics by name + manual override in admin. |
| D11 | Provider logos in DB (logo_format + base64, no paths, no raw BLOB files): direct transport for a future remote preset updater; img data: rendering (SVG executes no script in img context); seeded from bundled icons at activation (DB is the source of truth); manual upload/clear; max 100 KB with sniffing (rejects script/javascript:/<?php in SVG). |
| D12 | Facade of VERBS (tasks), not models: consumers ask chat()/embed()/image() and the bridge routes through the model type + connector protocol. Type comes from preset > name heuristic > manual override (/models exposes no capability metadata). Tasks with the same I/O shape as chat (OCR, classification, extraction) ARE chat, not new verbs. A new verb = 1 facade method + 1 per connector + 1 type + heuristic; verb-less models stay inert (other, usable=0/visible=0) until one exists. Realtime/websocket = a different connector family, out for now. |
| D13 | (Deferred) streaming chatStream(): nobody consumes it today; adding it later is a minor bump. |
| D14 | (Deferred) transcribe()/whisper: paused in the parent module; D12 leaves the door open. |
| D15 | (Rejected at the time) cosine() helper in the facade: local math of each RAG, the facade is connectivity. (Revised by D20.) |
| D16 | Default models per task: admin tab where the admin sets the default provider+model for text, images and embeddings (per-entity consts AIBRIDGE_DEF_MODEL_{CHAT,IMAGE,EMBED} = 'provider|model', OUTSIDE the descriptor, no disable/re-enable cycle). The facade accepts ''/null provider: resolution setting > auto (first active provider with a usable model of the type; image: plugins only, chat: never plugins). New public AIBridge::defaultModel($verb) -> {ok, provider, model, source: setting|auto}. Rationale: "don't want to worry" consumers, like the DB layer is engine-agnostic. |
| D17 | Key importer from the other AI modules of the instance (smooth transition): detects ASSISTANTS_/AIWRITER_{CODE}_API_KEY constants (auto-decrypted by the _KEY suffix) and the legacy obfuscated TICKETPLUS const (auto-inverse), for presets not already connected; one-click import (upsert + sync + activate), NEVER modifies the source constants; masked key in the UI, one button per row in config.php. Finding: AI Writer reads ASSISTANTS_OPENAI_API_KEY at its line 71 (its bug, a copy-paste). |
| D18 | 100% AI-friendly docs: INTEGRATION.md at the root = public contract for consumers (3 integration styles, verbs, depends, importer, semver) written for AI agents and humans; and the AGENTS.md pattern in every module of the ecosystem from now on (hard rules, map, verification, git). |
| D19 | A tests/ directory per module with deterministic tests WITHOUT dependencies (no PHPUnit/DB/bootstrap, plain php): first lang_keys_test.php - i18n consistency: same key set as en_US in every locale, no dead/renamed keys, no duplicates, identical placeholders (%s/%d/%1$s/{n}) per key. The script is GENERIC (php tests/lang_keys_test.php [other-module], auto-discovered *.lang groups): copy the dir to other modules unedited. |
| D20 | Vector similarity primitives in the facade (revision of D15): emb_similarity() and emb_most_similar() (pure math, no network/DB, normalized failures, candidate keys preserved in i). The canonical pair of every embeddings consumer, so each module does not ship and debug its own cosine. Boundary INTACT: chunking, hashes, paginated SQL scan and vector persistence stay consumer-side. First consumer: ticketplus, with method_exists guard + local fallback while Dolistore versions mix. |
| D21 | max_tokens = soft guidance, NEVER a provider cap: reasoning models spend their reasoning INSIDE the max_tokens budget, so the hard cap cuts the visible answer (real case: ticket intention summary truncated at exactly 300 output tokens, finish_reason=length). chat() converts the requested value into a word-count instruction (~1.5 tokens/word, floor 20) merged into system (deterministic per value, so prompt caches keep hitting) and unsets the parameter; Anthropic keeps its mandatory 4096. Pure helper softMaxTokens(), offline-testable. finish_reason documented in the facade header and INTEGRATION.md. |
| D22 | Import usable by served type + provider onboarding: the previous import rule grouped by "non-conversation" instead of "no verb" (D12) and hid embeddings, which DO have a verb. Now: (1) aibridge_served_types() = {conversation, embeddings, image-gen} - new models of these types import usable+visible (real zero-config); other/unknown stays inert (D12 intact); the sync preserves manual row decisions as always. (2) Non-closable system warning after connect/rekey (warnings stay on screen) with the imported/activated count + direct link to the model table asking to deactivate what will not be used. (3) Per-type bulk activate/hide on the provider card (fixes pre-D22 installs; never silently retro-activates on upgrades - the admin decides). (4) defaults.php empty state links to the cards of active providers. visible stays display-only on the card (no picker reads it). |

Golden rule added in implementation: when /models answers 401/403
there is NO fallback to the catalog (the key validation is the
guarantee of the save); fallback only for 404/5xx/network failures.
