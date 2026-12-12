# Copyright (C) 2026 MDW <mdeweerd@users.noreply.github.com>
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program. If not, see <https://www.gnu.org/licenses/>.
# Loads the demo database into the MariaDB service and writes conf.php,
# so the test workflow can run the module against a real Dolibarr.
# Provenance: mdeweerd/dolibarr-extraitcompte
# .ci/scripts/setup-test-instance.sh, adapted for the legs of
# .github/workflows/test.yml:
# - release-tag legs (min 15.0.x, supported 24.0.x): DOLIBARR_TEST_REF is
#   a release tag. The demo dump of the series is retagged to the tag
#   with install/step5.php, the whole upgrade (the workflow guard proved
#   the series carries no x.y.z migration scripts).
# - beta: DOLIBARR_TEST_REF is the develop branch (DOL_VERSION 25.0.0-beta,
#   still shipping the 24.0.0 demo dump). The migration scripts of the
#   checkout are applied first (24.0.0-25.0.0.sql), then the retag.
# The target version is always derived from the checkout itself, never
# hardcoded: Dolibarr from ~18 on defines DOL_VERSION in
# htdocs/version.inc.php, older series (15.0) inside
# htdocs/filefunc.inc.php; both layouts are read.
set -euo pipefail

: "${DB_HOST:=127.0.0.1}" ; : "${DB_PORT:=3306}" ; : "${DB_NAME:=dolibarr}"
: "${DB_USER:=root}" ; : "${DB_PASSWORD:=dolibarr}"
: "${DOLIBARR_TEST_REF:?must be set (see the workflow env)}"
: "${DOLIBARR_DEMO_DUMP_VERSION:?must be set (see the workflow env)}"
: "${DOLIBARR_ROOT:=/home/runner/dolibarr}"
export DOLIBARR_HTDOCS="${DOLIBARR_ROOT}/htdocs"
export DOLIBARR_DOCUMENTS_ROOT="${DOLIBARR_ROOT}/documents"
root="${DOLIBARR_ROOT}"
dumpversion="${DOLIBARR_DEMO_DUMP_VERSION}"

mysql=(mysql --host "${DB_HOST}" --port "${DB_PORT}" -u"${DB_USER}" -p"${DB_PASSWORD}")

# Give the MariaDB service time to accept connections.
for _ in $(seq 1 60); do
	if "${mysql[@]}" -e 'SELECT 1' >/dev/null 2>&1; then
		break
	fi
	echo "Waiting for the database at ${DB_HOST}..."
	sleep 2
done
"${mysql[@]}" -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8 COLLATE utf8_unicode_ci;"

# The workflow downloads the demo dump into dev/initdemo (the release
# tarball export-ignores dev/); each leg loads the dump of the Dolibarr
# series it tests, named by DOLIBARR_DEMO_DUMP_VERSION.
dump="${root}/dev/initdemo/mysqldump_dolibarr_${dumpversion}.sql"
if [ ! -f "${dump}" ]; then
	echo "ERROR: no demo dump ${dump}" >&2
	ls "${root}/dev/initdemo/" >&2 || true
	exit 1
fi
echo "Loading ${dump} into ${DB_NAME}"
# Dumps taken with a MySQL client open in sandbox mode carry a directive
# the MariaDB client refuses at line 1; it is dropped when present.
# sqlfluff "--noqa:" pragmas (no space after --) get the space MariaDB
# needs to see a comment, here as in the migrations below.
sed -e '1{/enable the sandbox mode/d;}' -e 's/--noqa:/-- noqa:/g' "${dump}" | "${mysql[@]}" "${DB_NAME}"

# The tests write documents: the demo umask is the one of the machine it
# was dumped on, and a stricter one makes the generation fail on a file
# it cannot read back.
"${mysql[@]}" "${DB_NAME}" -e "UPDATE llx_const SET value = '0666' WHERE name = 'MAIN_UMASK';"
# Some demo databases declare extrafields mandatory in NOT NULL columns:
# every update of an object is then refused for a field unrelated to the
# module. A plain instance has none, so they stop being mandatory here.
"${mysql[@]}" "${DB_NAME}" -e "UPDATE llx_extrafields SET fieldrequired = 0 WHERE fieldrequired <> 0;"
"${mysql[@]}" "${DB_NAME}" -N -B \
	-e "SELECT CONCAT('ALTER TABLE ', table_name, ' MODIFY ', column_name, ' ', column_type, ' NULL;')
	      FROM information_schema.columns
	     WHERE table_schema = DATABASE() AND table_name LIKE 'llx_%_extrafields'
	       AND is_nullable = 'NO' AND column_name NOT IN ('rowid', 'fk_object');" \
| "${mysql[@]}" "${DB_NAME}"

# Configure the instance. No web server has run the installer here, and
# the core refuses to work while it believes it is mid-installation.
documents="${DOLIBARR_DOCUMENTS_ROOT}"
mkdir -p "${documents}/admin/temp" "${DOLIBARR_HTDOCS}/custom"
chmod -R a+rwX "${documents}"

# The first user of the demo dump (rowid 1) is a plain account - the
# administrators of the dump sit on later rows - while every admin page
# of the module gates on $user->admin. The CI user is promoted the way
# a real instance promotes its administrator.
"${mysql[@]}" "${DB_NAME}" -e "UPDATE llx_user SET admin = 1 WHERE rowid = 1;"

# No password is typed in a CI: the pages are read as the first user of
# the instance (authentication=forceuser), whom the module activation
# and the CI fixture provider prepare the pages for.
autouser=$("${mysql[@]}" "${DB_NAME}" -N -B -e "SELECT login FROM llx_user WHERE rowid = 1;")
echo "Pages will be read as: ${autouser}"

cat > "${DOLIBARR_HTDOCS}/conf/conf.php" <<PHPCONF
<?php
\$dolibarr_main_url_root='http://127.0.0.1:8080';
\$dolibarr_main_document_root='${DOLIBARR_HTDOCS}';
\$dolibarr_main_url_root_alt='/custom';
\$dolibarr_main_document_root_alt='${DOLIBARR_HTDOCS}/custom';
\$dolibarr_main_data_root='${documents}';
\$dolibarr_main_db_host='${DB_HOST}';
\$dolibarr_main_db_port='${DB_PORT}';
\$dolibarr_main_db_name='${DB_NAME}';
\$dolibarr_main_db_prefix='llx_';
\$dolibarr_main_db_user='${DB_USER}';
\$dolibarr_main_db_pass='${DB_PASSWORD}';
\$dolibarr_main_db_type='mysqli';
\$dolibarr_main_db_character_set='utf8';
\$dolibarr_main_db_collation='utf8_unicode_ci';
\$dolibarr_main_authentication='forceuser';
\$dolibarr_auto_user='${autouser}';
\$dolibarr_main_prod='0';
\$dolibarr_main_instance_unique_id='ciaibridge';
PHPCONF

# The target version is what this checkout carries (a tag leg retags to
# the tag, a branch leg to the DOL_VERSION of the branch, e.g.
# 25.0.0-beta): main.inc.php redirects every page to the install screen
# while MAIN_VERSION_LAST_UPGRADE differs from DOL_VERSION. Dolibarr
# from ~18 on carries DOL_VERSION in htdocs/version.inc.php; older
# series (15.0) define it inside htdocs/filefunc.inc.php. Both layouts
# are read, the value is never hardcoded.
if [ -f "${DOLIBARR_HTDOCS}/version.inc.php" ]; then
	target=$(php -r 'require "'"${DOLIBARR_HTDOCS}"'/version.inc.php"; echo DOL_VERSION;')
else
	target=$(sed -n "s/.*define('DOL_VERSION', '\([^']*\)').*/\1/p" "${DOLIBARR_HTDOCS}/filefunc.inc.php" | head -n 1)
fi
if [ -z "${target}" ]; then
	echo "ERROR: no DOL_VERSION found in this checkout (version.inc.php, filefunc.inc.php)." >&2
	exit 1
fi
echo "Target Dolibarr version of this checkout: ${target} (ref ${DOLIBARR_TEST_REF})"

# A restored sources cache also restores documents/install.lock from the
# previous run; step5 refuses to retag while it exists. It is re-created
# below once the retag has landed.
rm -f "${documents}/install.lock"

# Migrations between the dump and the target (the beta leg loads the
# 24.0.0 dump into the 25.0.0-beta core): every migration script of the
# checkout whose name starts with the dump version, in order. A
# patch-level target (24.0.0 -> 24.0.4) carries none: the workflow
# guard proved it, and the retag below is the whole upgrade.
if [ "${dumpversion}" != "${target}" ]; then
	for mig in "${DOLIBARR_HTDOCS}/install/mysql/migration/${dumpversion}-"*.sql; do
		if [ -e "${mig}" ]; then
			echo "Applying migration $(basename "${mig}")"
			# The demo dump can drift ahead of parts of the migration
			# scripts (the 24.0.0 dump of the beta leg already carries,
			# e.g., the entity column of llx_product_lot that
			# 24.0.0-25.0.0.sql adds): statements already applied fail
			# with the classic idempotency errors (1050 table exists,
			# 1060 duplicate column, 1061 duplicate index, 1062
			# duplicate entry, 1091 index to drop missing), and the
			# scripts also clean up tables of the version being
			# installed (a DROP INDEX on llx_projet_task_dependency)
			# that the demo dump of the previous series does not
			# carry: nothing to clean, the 1146 is tolerated too. The
			# import continues past them (--force) and counts them;
			# every other error fails the setup below.
			# The scripts also carry the install-time placeholders of
			# Dolibarr's migration engine: __ENTITY__ (the entity of the
			# instance, 1 here), __DECRYPT('<field>')__ (the const column
			# itself on this unencrypted instance) and __ENCRYPT('<value>')__
			# (the quoted value). The raw mysql client cannot run them;
			# they are substituted here the way the engine does on a
			# plain single-entity instance.
			errlog=$(mktemp)
			sed -e 's/--noqa:/-- noqa:/g' \
				-e 's/__ENTITY__/1/g' \
				-e "s/__DECRYPT('\\([a-zA-Z_]*\\)')__/\\1/g" \
				-e "s/__ENCRYPT('\\([a-zA-Z_]*\\)')__/'\\1'/g" \
				"${mig}" | "${mysql[@]}" --force "${DB_NAME}" 2>"${errlog}" || true
			unexpected=$(grep -avE '^(mysql: \[Warning\]|ERROR (10(50|60|61|62|91)|1146) \()' "${errlog}" || true)
			tolerated=$(grep -acE '^ERROR ' "${errlog}" || true)
			rm -f "${errlog}"
			if [ -n "${unexpected}" ]; then
				echo "ERROR: migration $(basename "${mig}") failed beyond already-applied statements:" >&2
				printf '%s\n' "${unexpected}" | head -n 5 >&2
				exit 1
			fi
			if [ "${tolerated}" -gt 0 ]; then
				echo "  ${tolerated} statement(s) of the migration were already applied (tolerated)"
			fi
		fi
	done
fi

echo "Retagging the demo database from ${dumpversion} to ${target}"
# step5.php, the final step of Dolibarr's own upgrade path. The tag must
# actually land: fail, not warn.
(cd "${DOLIBARR_HTDOCS}/install" && php step5.php "${dumpversion}" "${target}")

tagged=$("${mysql[@]}" "${DB_NAME}" -N -B -e "SELECT value FROM llx_const WHERE name = 'MAIN_VERSION_LAST_UPGRADE';")
if [ "${tagged}" != "${target}" ]; then
	echo "ERROR: step5 did not tag the demo database at ${target} (got '${tagged}')." >&2
	exit 1
fi

# The install pages are locked only now (inc.php locks them as soon as
# this file exists).
touch "${documents}/install.lock"

echo "Instance ready: htdocs=${DOLIBARR_HTDOCS}, data=${documents}"
