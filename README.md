# AI-Bridge for Dolibarr

[![lint](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/lint.yml/badge.svg)](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/lint.yml)
[![analyse](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/analyse.yml/badge.svg)](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/analyse.yml)
[![test](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/test.yml/badge.svg)](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/test.yml)

English | [Español](README.es.md)

**Shared AI connectivity layer for Dolibarr** (free module, GPL-3).

AI-Bridge decouples Dolibarr modules from AI providers:

- **Providers are data, not code**: OpenAI, Anthropic, Perplexity, DeepSeek, Mistral and fal.ai presets ship built-in, and a **Custom** entry (base URL + key + protocol) covers self-hosted endpoints like **Ollama, LM Studio, vLLM or OpenRouter**.
- **Two protocol connectors only**: `openai_compatible` (`POST {base}/chat/completions`, `GET {base}/models`) and `anthropic_compatible` (`POST {base}/v1/messages`). Multimedia (fal.ai image generation) lives behind an isolated plugin.
- **Model autodetection**: when you save an API key, AI-Bridge calls `GET /models` and stores the live model list. Models of a served type (chat, embeddings, image generation) import ready to use; you then deactivate what you do not want, with per-type bulk actions on the provider card.
- **Encrypted keys, per entity**: API keys are stored as Dolibarr constants ending in `_KEY` (auto-encrypted by core) and everything is multi-company aware.
- **Telemetry built in**: latency (ms), token usage, finish reason and consumer module of every call, with retention control.
- **Robustness rules baked in**: minimal payload by default, one degraded retry when a provider rejects an optional parameter (`gpt-5/temperature`, `haiku/max_tokens`...), soft `max_tokens` that never truncates an answer, tool-calling round trip with DSML leak tolerance.

## The stable facade (for module developers)

Consumer modules (assistants, ticketplus, ai-writer, yours) only rely on `AIBridge`:

```php
dol_include_once('/aibridge/class/AIBridge.class.php');

$result = AIBridge::chat('openai', array(
    array('role' => 'user', 'content' => 'Summarize this...'),
), array('consumer' => 'mymodule', 'model' => 'gpt-4o-mini'));

if ($result['ok']) {
    echo $result['text'];                 // normalized answer
    echo $result['usage']['in'].'/'. $result['usage']['out'];  // tokens
} else {
    echo $result['error'];
}
```

Normalized chat response: `{ok, error, text, finish_reason, reasoning, citations[], tool_calls[], usage:{in,out}, model, provider, ms, raw}` - no more parsing `choices[0]` vs `content[0]` per provider.

Also available: `AIBridge::embed()` (batch), `AIBridge::emb_similarity()` and `AIBridge::emb_most_similar()` (pure vector math), `AIBridge::image()` (fal.ai plugin), `AIBridge::listModels()`, `AIBridge::models()` (pickers), `AIBridge::getProviders()`, `AIBridge::defaultModel()`.

Semver applies to the facade only; everything else is `@internal`. The complete contract, with the three integration styles (zero-config defaults, picker, explicit provider), the dependency rules and end-to-end examples: [INTEGRATION.md](INTEGRATION.md).

## Requirements

- Dolibarr 15+ (the CI runs the test instance against the supported
  release 24.0.4 and against the 25.0 beta branch).
- PHP 7.4+ and cURL.

## Install

1. Copy the module into `htdocs/custom/aibridge/` (or install the zip from Dolistore).
2. Enable it in *Home → Setup → Modules* (search "AI-Bridge"). Its pages are admin-only.
3. Open its configuration page, paste an API key for a provider (or add a Custom one), and mark the models you want. Existing keys saved in other AI modules of the instance can be imported in one click.
4. Check the **Tester** tab: it exercises the facade exactly like a consumer module.
5. The **Changelog** tab shows what's new in the latest published release and points out your installed version.

## Releases and version files

Each published release is mirrored at `https://imasdeweb.com/UserFiles/dolibarr/aibridge/` with three files (a single FTP upload from the module root):

- `version.txt` - version number of the last published release (used by the update check).
- `ChangeLog.md` - its changelog, rendered by the module **Changelog** tab (local `ChangeLog.md` is the fallback when the remote is unreachable).
- `providers.json` - public snapshot of the preset catalog (regenerate with `php scripts/build_providers_json.php` after changing `lib/aibridge_presets.lib.php`).

## Development

- `docs/SPECIFICATION.md` is the single source of truth (numbered FR/NFR, design decisions D1-D22).
- Working conventions and module rules: `.agents/skill/aibridge/SKILL.md`.
- Integration contract for consumer modules: [INTEGRATION.md](INTEGRATION.md).
- CI: `.github/workflows/` - lint (php -l, pre-commit), analysis (PHPStan and Phan from committed baselines against Dolibarr 24.0), instance tests and page smoke against a real Dolibarr on the supported release (24.0.4) and on the 25.0 beta branch (develop).
- Deterministic module tests: `php tests/lang_keys_test.php` (i18n consistency, works on any module), `php tests/emb_math_test.php`, `php tests/tool_roundtrip_test.php` - plain PHP, no framework, no network, never fire a real provider call.

## License

GPL-3 or later. Copyright (c) 2026 Sergi Rodrigues / Imasdeweb - https://imasdeweb.com
