import { call } from "../rpc";

// 32_ledger.sql: the append-only money ledger. Record only: it shows what was earned, kept and paid; it never moves money.
// + is money the account is owed, - is money paid out. A mistake is fixed by a reversal row, never by an edit.
export type LedgerKind = "earning" | "commission" | "payout" | "reversal" | "refund";
export type LedgerRow = {
  id: string;
  at: string;
  kind: LedgerKind;
  amount: number;
  currency: string;
  note: string | null;
  /** job number (J-XXXXXX): the order code is never shown to a booster */
  job: string;
  reverses: string | null;
  /** staff view only */
  account?: "booster" | "house";
  user_id?: string | null;
  order_code?: string;
};
/** ready: an admin can pay it now. waiting: earned, but the client has not confirmed yet or a report is open (47). */
export type MyEarnings = {
  balance: number;
  earned: number;
  paid: number;
  ready?: number;
  waiting?: number;
  entries: LedgerRow[];
};
export type BoosterBalance = { user_id: string; name: string; earned: number; paid: number; balance: number };
export type LedgerAdmin = {
  commission_percent: number;
  house: number;
  owed: number;
  boosters: BoosterBalance[];
  entries: LedgerRow[];
};

export const myEarnings = (limit = 100) => call<"my_earnings", MyEarnings>("my_earnings", { p_limit: limit });
export const ledgerAdmin = (user?: string | null, limit = 200) =>
  call<"ledger_admin", LedgerAdmin>("ledger_admin", user ? { p_user: user, p_limit: limit } : { p_limit: limit });
export const commissionSave = (percent: number) =>
  call<"commission_save", number>("commission_save", { p_percent: percent });
export const ledgerSyncOrder = (order: string) => call("ledger_sync_order", { p_order: order });
export const ledgerBackfill = () => call<"ledger_backfill", number>("ledger_backfill");
