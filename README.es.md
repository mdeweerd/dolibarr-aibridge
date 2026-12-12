# AI-Bridge para Dolibarr

[![lint](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/lint.yml/badge.svg)](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/lint.yml)
[![analyse](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/analyse.yml/badge.svg)](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/analyse.yml)
[![test](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/test.yml/badge.svg)](https://github.com/mdeweerd/dolibarr-aibridge/actions/workflows/test.yml)

[Español](README.es.md) | English

**Capa de conectividad IA compartida para Dolibarr** (módulo gratuito, GPL-3).

AI-Bridge desacopla los módulos de Dolibarr de los proveedores de IA:

- **Los proveedores son datos, no código**: los presets de OpenAI, Anthropic, Perplexity, DeepSeek, Mistral y fal.ai vienen integrados, y una entrada **Custom** (URL base + clave + protocolo) cubre endpoints auto-hospedados como **Ollama, LM Studio, vLLM o OpenRouter**.
- **Solo dos conectores de protocolo**: `openai_compatible` (`POST {base}/chat/completions`, `GET {base}/models`) y `anthropic_compatible` (`POST {base}/v1/messages`). La multimedia (generación de imágenes de fal.ai) vive detrás de un plugin aislado.
- **Autodetección de modelos**: al guardar una clave de API, AI-Bridge llama a `GET /models` y almacena la lista de modelos en vivo. Los modelos de un tipo servido (chat, embeddings, generación de imágenes) se importan listos para usar; luego desactivas lo que no quieras, con acciones masivas por tipo en la ficha del proveedor.
- **Claves cifradas, por entidad**: las claves de API se guardan como constantes de Dolibarr terminadas en `_KEY` (cifradas automáticamente por el núcleo) y todo es consciente de multi-empresa.
- **Telemetría integrada**: latencia (ms), uso de tokens, motivo de fin y módulo consumidor de cada llamada, con control de retención.
- **Reglas de robustez incorporadas**: payload mínimo por defecto, un reintento degradado cuando un proveedor rechaza un parámetro opcional (`gpt-5/temperature`, `haiku/max_tokens`...), `max_tokens` blando que nunca trunca una respuesta, round-trip de tool-calling con tolerancia a fugas DSML.

## La fachada estable (para desarrolladores de módulos)

Los módulos consumidores (assistants, ticketplus, ai-writer, el tuyo) solo dependen de `AIBridge`:

```php
dol_include_once('/aibridge/class/AIBridge.class.php');

$result = AIBridge::chat('openai', array(
    array('role' => 'user', 'content' => 'Resume esto...'),
), array('consumer' => 'mimodulo', 'model' => 'gpt-4o-mini'));

if ($result['ok']) {
    echo $result['text'];                 // respuesta normalizada
    echo $result['usage']['in'].'/'. $result['usage']['out'];  // tokens
} else {
    echo $result['error'];
}
```

Respuesta de chat normalizada: `{ok, error, text, finish_reason, reasoning, citations[], tool_calls[], usage:{in,out}, model, provider, ms, raw}` - se acabó el parseo de `choices[0]` contra `content[0]` por proveedor.

También disponibles: `AIBridge::embed()` (por lotes), `AIBridge::emb_similarity()` y `AIBridge::emb_most_similar()` (matemática de vectores pura), `AIBridge::image()` (plugin fal.ai), `AIBridge::listModels()`, `AIBridge::models()` (selectores), `AIBridge::getProviders()`, `AIBridge::defaultModel()`.

El semver aplica solo a la fachada; todo lo demás es `@internal`. El contrato completo, con los tres estilos de integración (valores por defecto zero-config, selector, proveedor explícito), las reglas de dependencia y ejemplos de extremo a extremo: [INTEGRATION.md](INTEGRATION.md) (en inglés).

## Requisitos

- Dolibarr 15+ (el CI ejecuta la instancia de pruebas contra la
  release soportada 24.0.4 y contra la rama beta 25.0).
- PHP 7.4+ y cURL.

## Instalación

1. Copia el módulo en `htdocs/custom/aibridge/` (o instala el zip desde Dolistore).
2. Actívalo en *Inicio → Configuración → Módulos* (busca "AI-Bridge"). Sus páginas son solo para administradores.
3. Abre su página de configuración, pega una clave de API de un proveedor (o añade uno Custom) y marca los modelos que quieras. Las claves guardadas en otros módulos de IA de la instancia se importan con un clic.
4. Prueba la pestaña **Tester**: ejercita la fachada exactamente como un módulo consumidor.
5. La pestaña **Changelog** muestra las novedades de la última release publicada y señala tu versión instalada.

## Releases y ficheros de versión

Cada release publicada se refleja en `https://imasdeweb.com/UserFiles/dolibarr/aibridge/` con tres ficheros (una única subida FTP desde la raíz del módulo):

- `version.txt` - número de versión de la última release publicada (lo lee el aviso de actualización).
- `ChangeLog.md` - su changelog, renderizado por la pestaña **Changelog** del módulo (el `ChangeLog.md` local es el fallback cuando el remoto no responde).
- `providers.json` - snapshot público del catálogo de presets (regenerar con `php scripts/build_providers_json.php` tras cambiar `lib/aibridge_presets.lib.php`).

## Desarrollo

- `docs/SPECIFICATION.md` es la fuente única de verdad (FR/NFR numerados, decisiones de diseño D1-D22, en inglés).
- Convenciones de trabajo y reglas del módulo: `.agents/skill/aibridge/SKILL.md` (en inglés).
- Contrato de integración para módulos consumidores: [INTEGRATION.md](INTEGRATION.md).
- CI: `.github/workflows/` - lint (php -l, pre-commit), análisis (PHPStan y Phan desde baselines comprometidos contra Dolibarr 24.0), pruebas de instancia y smoke de páginas contra un Dolibarr real en la release soportada (24.0.4) y en la rama beta 25.0 (develop).
- Pruebas deterministas del módulo: `php tests/lang_keys_test.php` (consistencia i18n, sirve para cualquier módulo), `php tests/emb_math_test.php`, `php tests/tool_roundtrip_test.php` - PHP puro, sin framework, sin red, nunca dispara una llamada real a un proveedor.

## Licencia

GPL-3 o posterior. Copyright (c) 2026 Sergi Rodrigues / Imasdeweb - https://imasdeweb.com
