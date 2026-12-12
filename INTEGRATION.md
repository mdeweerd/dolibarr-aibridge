# AI-Bridge — Integration guide for consumer modules

> You are a developer (human or AI agent) integrating a Dolibarr module with AI providers.
> This page is the complete contract. If your question is not answered here, read
> `class/AIBridge.class.php` docblocks (source of truth) or `docs/SPECIFICATION.md` (specification and design history).

## 1. What AI-Bridge gives you

One shared layer for AI connectivity in Dolibarr: providers/keys/models are configured ONCE by
the admin (per entity), and your module just asks for **tasks** ("chat", "embed", "image").
You never handle API keys, endpoints, protocols or model catalogs.

- Admin UI: *Home → Setup → Modules → AI-Bridge → Configure*
- Facade: `class/AIBridge.class.php` — the ONLY public API (**@stable**, semver)
- Everything else in the module is `@internal` and may change without notice

Requirements: Dolibarr 15–23, PHP 7.4+, module `aibridge` installed and enabled, at least one
provider connected by the admin. Works from `htdocs/module/` or `htdocs/custom/module/`.

## 2. The 3 integration styles (pick ONE)

| Style | Your module says | When to use |
|---|---|---|
| **Zero-config (recommended default)** | "Translate/summarize/generate with whatever the admin configured" | Most consumers. No settings UI, no provider knowledge in your module |
| Provider-agnostic picker | "Let the ADMIN choose provider+model for MY feature" | Features with per-feature model choice (chatbots, writers) |
| Explicit provider | "Call exactly this provider" | Rare: module logic tied to one vendor capability |

## 3. Zero-config usage (defaults)

The admin sets a default provider+model per AI task in AI-Bridge's **"Default models"** tab
(or leaves it automatic: first active provider with a usable model of that kind answers).
Your module passes `''` as provider and forgets about it:

```php
dol_include_once('/aibridge/class/AIBridge.class.php');

$result = AIBridge::chat('', array(
    array('role' => 'user', 'content' => 'Summarize: '.$someText),
), array('consumer' => 'mymodule'));

if ($result['ok']) {
    $summary = $result['text'];
} else {
    // graceful degradation: show/log $result['error'] and keep working without AI
}
```

To know in advance what would answer (or if AI is available at all):

```php
$def = AIBridge::defaultModel('chat');	// also 'image', 'embed'
// array('ok'=>true, 'provider'=>'openai', 'model'=>'gpt-4o-mini', 'source'=>'setting'|'auto')
if (!$def['ok']) {
    // no AI available: hide your AI features or ask the admin to connect AI-Bridge
}
```

## 4. Verbs

### 4.1 `AIBridge::chat($provider, $messages, $options)`

Text generation, translation, summarization, classification, RAG answering... any
conversation-shaped task.

- `$provider`: provider code (`'openai'`, `'deepseek'`, `'mistral'`, `'anthropic'`,
  `'perplexity'`, custom codes...) or `''` for the default (section 3)
- `$messages`: `array(array('role'=>'system'|'user'|'assistant', 'content'=>string|array of content parts))`

Multimodal (vision): `content` may be an array of parts. Text parts are
`array('type'=>'text', 'text'=>...)`. Image parts are accepted in any known shape
and translated to the provider dialect by the connector, so your module never
needs to know the protocol. Recommended normalized shape (works everywhere):

```php
array('role'=>'user', 'content'=>array(
    array('type'=>'image', 'source'=>array('type'=>'base64', 'media_type'=>'image/jpeg', 'data'=>$base64)),
    array('type'=>'text', 'text'=>'What is in this picture?'),
))
```

- `$options`: `model`, `system`, `max_tokens` (**soft**: approximate answer size — AI-Bridge converts
  it into a word-count instruction merged into `system` and NEVER sends it to the provider as a cap;
  a hard cap would truncate answers of reasoning models, which spend reasoning tokens from the same
  budget), `temperature`, `top_p`, `tools`, `tool_choice`,
  `consumer` (telemetry tag, USE YOUR MODULE NAME), `timeout` (seconds), `clean_html_tags`

Returns a normalized array (NEVER throws):

```php
array(
    'ok' => bool,            // false on any failure
    'error' => string,       // human-readable, set only when ok == false
    'text' => string,        // the answer
    'finish_reason' => string, // why the model stopped: 'stop' | 'length' | 'tool_calls'...
    'reasoning' => string,   // reasoning content, when the model provides it
    'citations' => array,    // urls/labels, when the model provides them
    'tool_calls' => array,   // tool requests (since 1.3.0), see below
    'usage' => array('in'=>int, 'out'=>int),
    'model' => string,       // what actually answered
    'provider' => string,
    'ms' => int,             // wall-clock duration
    'raw' => array,          // decoded provider response (debug; never show to users)
);
```

**Tool calling (since 1.3.0)** — pass `tools` / `tool_choice` in `$options` (declarations in
YOUR module's preferred dialect; AI-Bridge forwards them untouched, like `temperature`) and
feed the loop back with NORMALIZED message shapes; each connector translates to its protocol:

```php
// 1) first call: declare the tools
$result = AIBridge::chat('', $messages, array('consumer'=>'mymodule', 'tools'=>array(
    array('type'=>'function', 'function'=>array(
        'name' => 'dolibarr_list',
        'description' => 'List business objects of this Dolibarr',
        'parameters' => array('type'=>'object', 'properties'=>array(
            'object' => array('type'=>'string', 'enum'=>array('invoice', 'propal', 'order')),
            'limit' => array('type'=>'integer', 'maximum'=>20),
        ), 'required'=>array('object')),
    )),
)));

// 2) when the model wants a tool, $result['tool_calls'] is a non-empty array of
//    array('id'=>string, 'name'=>string, 'args'=>array)   (always present, maybe empty)
if (!empty($result['tool_calls'])) {
    foreach ($result['tool_calls'] as $tc) {
        $tool_result = mymodule_execute_tool($tc['name'], $tc['args']); // YOUR logic
        // 3) append to the conversation history:
        $messages[] = array('role'=>'assistant', 'content'=>'', 'tool_calls'=>$result['tool_calls']);
        $messages[] = array('role'=>'tool', 'tool_call_id'=>$tc['id'], 'content'=>json_encode($tool_result));
    }
    // 4) call chat() again with the extended history: the model sees the results and answers
}
```

Rules:
- `tool_calls` in the RESPONSE is normalized (`id`, `name`, `args` as array — the OpenAI
  `arguments` JSON string is decoded for you; invalid JSON degrades to `array()`).
- Tool-result `content` is payload data: connectors pass it through untouched (no html
  cleaning). Everything else (user/assistant prose) keeps being cleaned as usual.
- When tools were requested, `finish_reason` is `'tool_calls'` (openai dialect) or
  `'tool_use'` (anthropic dialect); checking `!empty($result['tool_calls'])` is enough.
- Cap your loop (4-6 steps recommended) in YOUR module: the facade does not loop for you.

### 4.2 `AIBridge::embed($input, $options)`

Text embeddings (RAG/similarity). `$input`: string OR array of strings (batch).
`$options`: `provider` (omit for default), `model`, `consumer`, `timeout`.

```php
$result = AIBridge::embed(array($chunk1, $chunk2), array('consumer' => 'mymodule'));
if ($result['ok']) {
    $vectors = $result['vectors'];	// array of float arrays, same order as input
}
```

Rules of thumb:
- Chunking and storage remain YOUR module's concern (AI-Bridge is connectivity, not a vector
  database); for the math itself see the `emb_*` helpers below.
- Store the model id next to your vectors: vectors from different models are NOT comparable.
- Models whose type maps to a served verb (conversation, embeddings, image-gen) import
  usable and visible; verb-less families (other) stay hidden until the admin activates them
  on the provider card (per-type bulk activate/hide available).

### 4.3 `AIBridge::emb_similarity($v1, $v2, $metric)` / `AIBridge::emb_most_similar($vector, $candidates, $metric, $top)`

Pure vector math on top of `embed()` results — the primitives every RAG consumer needs, so each
module does not ship (and debug) its own copy. No network, no database.

```php
$r = AIBridge::emb_similarity($queryVector, $storedVector);	// 'cosine' is the default metric
if ($r['ok']) {
	$score = $r['sim'];		// float, range -1..1
}

$r = AIBridge::emb_most_similar($queryVector, $candidates, 'cosine', 5);
// $candidates: array of vectors (list or map). $top: keep only the first N (0 = all).
// $r['results'] = array of array('i'=> <original key of the candidate>, 'sim'=> float), best first.
// Grouping by article/document, minimum thresholds and semantic top-N stay in YOUR module:
// this is just the ranking.
```

Both return the normalized shape (`ok`, `error`) and never throw. They fail with `ok=false` on
unknown metric, non-array/empty vectors, dimension mismatch (vectors of different models!) or
zero magnitude — more diagnostic than a silent `null`.

### 4.4 `AIBridge::image($provider, $prompt, $options)`

Image generation (fal.ai plugin). `$provider`: `'falai'` or `''` for default.
`$options`: `model`, `aspect`, `consumer`, `timeout`.
Returns `array('ok','url','width','height','seed','ms','raw')` — the URL is at the provider
side; download it yourself if you need to keep the file.

## 5. Pickers (per-feature model choice)

```php
$list = AIBridge::models('conversation');	// also 'image-gen', 'embeddings', '' = all
foreach ($list['models'] as $m) {
    // $m['provider'], $m['provider_label'], $m['model'], $m['def'],
    // $m['type'], $m['vision'], $m['reasoning'], $m['web_search'], ...
    // suggested value to persist in YOUR config: $m['provider'].'|'.$m['model']
}
```

Capability flags are best-effort (heuristics + manual admin override), the provider is
authoritative. `vision` comes either as `'1'` (boolean: accepts the common image formats)
or as an explicit extension list like `'.jpg,.jpeg,.png,.gif,.webp'` — resolve `'1'`
into your own accepted-extensions list before using it in file validations or `accept`
attributes. The bridge does NOT police attachments: if you send an image part to a model
that rejects it, the provider answers 4xx and the facade returns it normalized
(`ok=false, error='API error 4xx: ...'`).

Then call explicitly: `AIBridge::chat($m['provider'], $messages, array('model' => $m['model'], 'consumer' => 'mymodule'));`

Related: `AIBridge::listModels($provider)` (raw list, live or db), `AIBridge::getProviders()`,
`AIBridge::getDefaultModel($provider)`.

## 6. Declaring the dependency

**Choose the style that matches your module** (decision D1 of the ecosystem):

- **Hard dependency** (`depends`) only when AI is ESSENTIAL for EVERY activity of your module
  (all its features break without AI). Activation of your module is then blocked until
  AI-Bridge is on. This is what the AI-centric modules do (Assistants, AI Writer):

```php
$this->depends = array('modAibridge');	// in your modYourModule constructor
```

- **Soft check** when your module keeps non-AI features working without AI-Bridge (the
  recommended default). No `depends`; gate your AI features at runtime and degrade with a
  clear admin message; AI-less features stay fully functional (this is what TicketPlus does —
  its public HelpDesk works with AI-Bridge off):

```php
$ai_available = false;
if (!empty($conf->aibridge->enabled)) {
	dol_include_once('/aibridge/class/AIBridge.class.php');
	if (class_exists('AIBridge')) $ai_available = AIBridge::defaultModel('chat')['ok'];
}
if (!$ai_available) {
	// hide/disable your AI features with a message: "requires AI-Bridge with a connected provider"
}
```

Consumers of optional AI primitives should also guard with `method_exists('AIBridge', 'emb_similarity')`
style checks when they ship before the AI-Bridge release that introduced them (Dolistore
installs can mix versions).

## 7. Migration of existing installs (key importer)

If your users already saved API keys in OTHER AI modules (Assistants, TicketPlus, AI Writer),
AI-Bridge offers the admin a one-click **"Import API keys from other modules"** section
(Providers tab). It reads those constants, connects the providers here and NEVER modifies the
source constants. Point your users there; do not re-implement key capture in your module.

## 8. Stability & compatibility contract

- Semver applies ONLY to `AIBridge` public static methods. Breaking changes = major bump.
- No exceptions: every failure is `array('ok' => false, 'error' => ...)`.
- Every call is logged (telemetry) with your `consumer` tag; the admin sees cost/latency per
  module in AI-Bridge → Calls. ALWAYS send the consumer tag.
- All config is per Dolibarr entity; in multi-entity installs each entity connects its own keys.
- No streaming (yet): calls are synchronous and return when complete.

## 9. End-to-end example

```php
<?php
// lib/mymodule_ai.lib.php — thin wrapper so your module never touches AIBridge internals
dol_include_once('/aibridge/class/AIBridge.class.php');

/**
 * Summarize a text using the admin default model.
 * @return	string			Summary, or '' when AI is not available
 */
function mymodule_summarize($text, $maxchars = 500)
{
    $res = AIBridge::chat('', array(
        array('role' => 'user', 'content' => 'Summarize in one paragraph, same language as the input: '.$text),
    ), array(
        'consumer' => 'mymodule',
        'max_tokens' => 300,
    ));
    if (empty($res['ok'])) {
        dol_syslog('mymodule: AI summary failed: '.$res['error'], LOG_WARNING);
        return '';
    }
    return dol_trunc($res['text'], $maxchars);
}
```
