import { call } from "../rpc";
import type { Json } from "@/types/database";

// 11_catalog.sql: whole-catalog import (dry run first) and spreadsheet saves. Permission "catalog" checked in SQL.
export const importCatalog = <T = Json>(p: Json, dry = true, team?: string) =>
  call<"import_catalog", T>("import_catalog", { p, p_dry_run: dry, ...(team ? { p_team: team } : {}) });
export const saveCatalogRows = <T = Json>(rows: Json) => call<"save_catalog_rows", T>("save_catalog_rows", { p_rows: rows });
