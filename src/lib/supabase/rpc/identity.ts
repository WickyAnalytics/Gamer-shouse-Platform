import { call } from "../rpc";

// 52: the identity check (ID + selfie) for new boosters and sellers. The database decides who needs it and who may look.
export type IdentityState = "off" | "exempt" | "none" | "pending" | "verified" | "refused";
export type MyIdentity = {
  state: IdentityState;
  /** "booster", "seller" or both; null = nothing to verify for */
  role: string | null;
  submitted_at: string | null;
  decided_at: string | null;
  note: string | null;
};
export type DocType = "passport" | "id_card" | "driving_licence";
export const DOC_LABEL: Record<DocType, string> = {
  passport: "Passport",
  id_card: "ID card",
  driving_licence: "Driving licence",
};
export type IdentityRow = {
  user_id: string;
  email: string;
  name: string;
  role: string | null;
  status: Exclude<IdentityState, "off">;
  real_name: string | null;
  country: string | null;
  doc_type: DocType | null;
  submitted_at: string | null;
  decided_at: string | null;
  by: string | null;
  note: string | null;
  own: boolean;
};
export type IdentityList = {
  required: boolean;
  can_switch: boolean;
  pending: IdentityRow[];
  missing: IdentityRow[];
  done: IdentityRow[];
  /** photos that are not needed any more: the page deletes them */
  files_left: string[];
};

export const myIdentity = () => call<"my_identity", MyIdentity>("my_identity");
export const identitySubmit = (p: {
  name: string;
  country: string;
  docType: string;
  docs: string[];
  selfie: string;
  adult: boolean;
}) =>
  call("identity_submit", {
    p_name: p.name,
    p_country: p.country,
    p_doc_type: p.docType,
    p_docs: p.docs,
    p_selfie: p.selfie,
    p_adult: p.adult,
  });
export const identityList = () => call<"identity_list", IdentityList>("identity_list");
export const identityOpen = (user: string) =>
  call<"identity_open", { docs: string[]; selfie: string }>("identity_open", { p_user: user });
/** Returns the photos to delete. */
export const identityDecide = (user: string, ok: boolean, note?: string | null) =>
  call<"identity_decide", string[]>("identity_decide", { p_user: user, p_ok: ok, p_note: note || null });
export const identityAsk = (user: string, reason: string) => call("identity_ask", { p_user: user, p_reason: reason });
export const identityRequire = (on: boolean) => call("identity_require", { p_on: on });
