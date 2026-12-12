<?php
/* Copyright (C) 2026 MDW <mdeweerd@users.noreply.github.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */
/**
 * \file    .ci/scripts/smoke-precheck.php
 * \brief   Prints the module state the page smoke is about to read, and
 *          seeds the CI fixture provider the provider page is smoked
 *          against. A fresh CLI process loads the instance the way the
 *          served pages do, so a smoke failure next to a "module on"
 *          precheck points at the page path, not at the activation.
 *          Reads DOLIBARR_HTDOCS and MODULE from the environment (see
 *          .github/workflows/test.yml).
 * \remarks The CI fixture provider (code 'cismoke') is a custom
 *          openai_compatible provider with NO key connected and a
 *          base_url that points nowhere: the smoke only renders its
 *          provider card, no call is ever fired (the module never
 *          calls a provider without a key).
 */

if (PHP_SAPI !== 'cli') {
	echo "Error: this script must be run from the command line.\n";
	exit(1);
}

global $conf, $db, $langs, $user, $mysoc;

$htdocs = getenv('DOLIBARR_HTDOCS');
$module = getenv('MODULE');
if (!$htdocs || !file_exists($htdocs . '/master.inc.php') || !$module) {
	fwrite(STDERR, "DOLIBARR_HTDOCS and MODULE must point at the instance and its module (see .github/workflows/test.yml).\n");
	exit(2);
}

require_once $htdocs . '/master.inc.php';

// The module's own enabled check is $conf-><module>->enabled (Dolibarr 15
// compatibility discipline); isModEnabled() is printed for information,
// and only where Dolibarr defines it (Dolibarr 15 does not).
$constname = 'MAIN_MODULE_' . strtoupper($module);
$value = getDolGlobalString($constname);
$enabled = isset($conf->{$module}) && !empty($conf->{$module}->enabled);
echo 'Precheck: const ' . $constname . ' = ' . ($value !== '' ? $value : '(not set)')
	. ', $conf->' . $module . '->enabled = ' . ($enabled ? 'yes' : 'no')
	. ', isModEnabled(' . $module . ') = ' . (function_exists('isModEnabled') ? (isModEnabled($module) ? 'yes' : 'no') : 'n/a')
	. ', entity = ' . (int) $conf->entity . "\n";

// The const rows themselves, whatever their entity or spelling: this
// is what a page rendered under another entity, or a const written
// under another name, would show.
$resql = $db->query(
	"SELECT name, value, entity FROM " . MAIN_DB_PREFIX . "const"
	. " WHERE name LIKE 'MAIN_MODULE_%' AND LOWER(name) LIKE '%" . $db->escape(strtolower($module)) . "%'"
);
if ($resql) {
	while ($obj = $db->fetch_object($resql)) {
		echo 'Precheck: const row ' . $obj->name . ' = ' . $obj->value . ' (entity ' . (int) $obj->entity . ")\n";
	}
	$db->free($resql);
} else {
	fwrite(STDERR, "Precheck: cannot read the const rows: " . $db->lasterror . "\n");
}

// Seed the CI fixture provider (idempotent on the unique key
// entity+code) and print its rowid: the smoke opens
// admin/provider.php?id=<rowid>.
$entity = (int) $conf->entity;
$sql = "INSERT INTO " . MAIN_DB_PREFIX . "aibridge_providers"
	. " (entity, code, label, protocol, base_url, url_get_key, is_preset, active, def_model)"
	. " VALUES (" . $entity . ", 'cismoke', 'CI Smoke', 'openai_compatible', 'http://127.0.0.1:9999/', '', 0, 1, '')";
if (!$db->query($sql)) {
	// Already there (unique key entity+code): keep it active and labelled.
	$db->query(
		"UPDATE " . MAIN_DB_PREFIX . "aibridge_providers"
		. " SET label = 'CI Smoke', active = 1"
		. " WHERE entity = " . $entity . " AND code = 'cismoke'"
	);
}
$resql = $db->query(
	"SELECT rowid FROM " . MAIN_DB_PREFIX . "aibridge_providers"
	. " WHERE entity = " . $entity . " AND code = 'cismoke'"
);
if (!$resql || !($obj = $db->fetch_object($resql))) {
	fwrite(STDERR, "Precheck: cannot seed/read the CI fixture provider: " . $db->lasterror . "\n");
	exit(1);
}
echo 'Precheck: CI provider rowid=' . (int) $obj->rowid . "\n";
$db->free($resql);
