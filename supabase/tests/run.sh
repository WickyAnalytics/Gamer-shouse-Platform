#!/usr/bin/env bash
# Runs every migration on a throwaway local Postgres database, runs the new ones twice (idempotency), then the SQL tests.
# Needs a local Postgres you can reach with psql (set PGHOST/PGUSER/etc. if needed). Never point this at Supabase.
set -euo pipefail
cd "$(dirname "$0")"
DB=${TEST_DB:-gh_test}
psql -v ON_ERROR_STOP=1 -qX -d postgres -c "drop database if exists $DB" -c "create database $DB" >/dev/null
run() { sed '/create extension if not exists pg_net/d' "$1" | psql -v ON_ERROR_STOP=1 -qX -d "$DB" >/dev/null 2>"/tmp/$DB.err" || { echo "FAILED: $1"; cat "/tmp/$DB.err"; exit 1; }; echo "ok   $1"; }
run supabase_stub.sql
psql -qX -d "$DB" -c "insert into auth.users(id, email) values ('00000000-0000-0000-0000-00000000000a', 'mostafa_hussien350@yahoo.com')" >/dev/null
for f in ../[0-9][0-9]_*.sql; do run "$f"; done
for f in ../0[8-9]_*.sql ../[1-9][0-9]_*.sql; do [ -e "$f" ] && run "$f"; done   # second run: new migrations must be idempotent
# 52: the older tests make their boosters by hand; test_identity.sql switches the identity check on again
psql -qX -d "$DB" -c "update public.identity_settings set required = false" >/dev/null
for t in test_*.sql; do
  if psql -v ON_ERROR_STOP=1 -qAtX -d "$DB" -f "$t" -o /dev/null >"/tmp/$DB.out" 2>&1; then echo "pass $t"; else echo "FAIL $t"; grep -v '^NOTICE' "/tmp/$DB.out"; exit 1; fi
done
