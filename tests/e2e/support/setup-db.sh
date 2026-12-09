#!/usr/bin/env bash
# Builds the local database the browser tests talk to (through mock-supabase.ts): the Supabase stand-in, every
# migration 01–18 exactly as shipped, then fixtures.sql. Local Postgres only. Never point this at Supabase.
set -euo pipefail
cd "$(dirname "$0")"
DB=${E2E_DB:-gh_e2e}
psql -v ON_ERROR_STOP=1 -qX -d postgres -c "drop database if exists $DB" -c "create database $DB" >/dev/null
run() { sed '/create extension if not exists pg_net/d' "$1" | psql -v ON_ERROR_STOP=1 -qX -d "$DB" >/dev/null 2>"/tmp/$DB.err" || { echo "FAILED: $1"; cat "/tmp/$DB.err"; exit 1; }; }
run ../../../supabase/tests/supabase_stub.sql
# 02_first_team.sql needs the owner account to exist first (as on the real project)
psql -qX -d "$DB" -c "insert into auth.users(id, email) values ('00000000-0000-0000-0000-00000000000a', 'mostafa_hussien350@yahoo.com')" >/dev/null
for f in ../../../supabase/[0-9][0-9]_*.sql; do run "$f"; done
run fixtures.sql
echo "e2e database $DB ready"
