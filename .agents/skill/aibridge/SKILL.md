# Working conventions - aibridge

Load and follow this file before touching anything in this repository.
The module-specific rules (what the module is, its hard rules, its file
map, its verification and release workflow) live in
references/module-rules.md: load that file too before changing module
code.

## Locations

- Specification (single source of truth): docs/SPECIFICATION.md, in
  the repository. Never build a feature that is not in it; when the
  scope changes, update it in the same commit as the code, with the FR
  number in the commit message. Its "Design decisions" section carries
  the numbered decisions D1-D22 the module was built on.
- Public contract for consumer modules: INTEGRATION.md, in the
  repository. A facade or connector behavior change updates it in the
  same commit.
- Branch-local task files, never under git control:
  docs/TODO.<branch>.user.md (steps in progress only, purged once
  done) and docs/PLAN.<branch>.user.md (phasing, with a short "Done"
  paragraph appended under each item as it is delivered). The .gitignore
  patterns docs/TODO*.md, docs/PLAN*.md and docs/archive/ keep them
  out. When a version of one of these files updates, the previous
  version moves to docs/archive/ first. The task files of a branch may
  refer to the TODO/PLAN files of the branch it forked from (write
  the reference at the top of the file).
- CI: .github/workflows/ (lint.yml, analyse.yml, test.yml), scripts and analyser stubs in .ci/, analysers
  configured by phpstan.neon.dist and .phan/config.php.
- The module lives at the ROOT of this repository; in CI it is deployed
  as a real copy into htdocs/custom/aibridge/ (test.yml).
- Deterministic module tests (plain PHP, no framework, no database,
  no network): tests/. One process per file; run the whole directory
  before any commit that touches module code or lang files.

## Pinned references

- Analysis: Dolibarr 24.0 (DOLIBARR_REF, analyse.yml), the core
  directories the module calls are scanned for symbols.
- Instance tests (test.yml, matrix with fail-fast disabled):
  - supported leg: Dolibarr 24.0.4 (exact release tag);
  - beta-25.0 leg: Dolibarr develop branch (25.0.0-beta at the time
    of the setup), which carries the migration scripts from the demo
    dump (24.0.0) that setup-test-instance.sh applies before the
    install/step5.php retag.
- Demo dump of both legs: mysqldump_dolibarr_24.0.0.sql
  (DOLIBARR_DEMO_DUMP_VERSION).
- PHP 8.3 for every CI job; the module's own floor is PHP 7.4 and
  Dolibarr 15 (descriptor phpmin and need_dolibarr_version): no core
  API newer than v15 in module code.

## Commit discipline

Work done outside a developer clone is recorded through the repository
hosting API (push_files and friends) with factual commit messages, and
the pushed content is verified byte for byte after every push: the blob
SHA the host reports must equal the locally computed git blob hash of
the file. Never leave completed work uncommitted "because it is only
documentation": the specification, the task files of the branch and
code all land in commits (the branch-local TODO/PLAN files excepted:
they are ignored on purpose). Patch, never retype: fetch the remote
file, apply targeted replacements, push.

## Issues

Any problem or task not tracked in the branch TODO file or PLAN file
becomes an issue with a short factual title and labels (bug, feature,
spec, infra, security, question). When picked up, mirror it in the
branch TODO file and reference the issue number in the commits. A
security finding is an issue with the security label, never a code
comment that silently documents a weakness.

## Action log

One entry per session (date, goal, actions, files and objects touched,
decisions, next step) on the maintainer's log page outside this
repository (the private wiki page "Dolibarr github CI bootstrap" holds
the journal of these bootstrap sessions). Append only: never rewrite
or delete a past entry.

## Sub-agents

Bounded written objectives (files, sections, checks), and the action
log states which sub-agent produced what.

## Development constraints (quick reference)

- The facade class/AIBridge.class.php is @stable with semver: only ADD
  methods and response keys; never break a signature or a normalized
  response shape. Everything else is @internal.
- No Dolibarr core file modification; hooks and the module's own admin
  pages only. No core API newer than Dolibarr v15
  ($conf->aibridge->enabled, not isModEnabled(); dol_include_once(),
  dol_buildpath(), dol_escape_htmltag(); never hardcode custom/).
- Entity awareness everywhere: every query on llx_aibridge_* filters
  by $conf->entity; provider keys live in per-entity consts
  AIBRIDGE_<CODE>_API_KEY (the _KEY suffix makes the core encrypt
  them at rest).
- Keys are never logged and never printed (mask like sk-...abcd when a
  preview is unavoidable).
- No streaming: facade calls are synchronous (decision D12).
- The descriptor core/modules/modAibridge.class.php IS the module
  (consts, update badge): any descriptor edit requires a disable then
  re-enable cycle by the user. Prefer non-descriptor solutions.
- Failure model: no exceptions. Every facade entry point returns
  array('ok' => false, 'error' => ...).
- Code, comments and lang files in English; GPL-3 header on every PHP
  file; 7 locales under langs/ kept key-identical by
  tests/lang_keys_test.php.
- Every new "unknown constant/function" of an analyser adds its symbol
  to .ci/dolibarr-runtime.php with the signature copied from the core;
  never silence the analyser rule instead.
- Activation statements are idempotent (CREATE TABLE IF NOT EXISTS,
  guarded inserts): the activation machinery replays at every
  activation, and the off/on cycle is part of a descriptor change.
- Tests never fire real provider calls: they cost money. The
  deterministic tests of tests/ run offline; a real provider call is a
  manual check, documented in the action log.
- Page smoke: 200 AND no PHP error in body and server log AND the
  expected marker of the feature (.ci/scripts/smoke-pages.sh); the
  provider card is smoked against the CI fixture provider
  (code 'cismoke', no key connected).

## Definition of done

The specification exists and is committed; the pipeline is green end to
end (lint, pre-commit, analysis from the baselines, instance tests on
both matrix legs, page smoke) on every run; the pushed content was
verified byte for byte; and the action log entry of the session
records the pinned versions and job names. The security audit of the
delivered surface ran with the task: what it exposes, who may reach it,
who must not (verified as a failing forbidden case), inputs validated,
outputs escaped, data isolated, keys never leaked. Its findings are a
fix or a tracked issue; "it works" is not "it is safe".
