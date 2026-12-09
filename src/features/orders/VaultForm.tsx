"use client";
import { useEffect, useState } from "react";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { toast } from "@/components/ui/Toast";
import { backendEnabled } from "@/lib/env";
import { deleteOrderLogin, orderLoginState, setOrderLogin } from "@/lib/supabase/rpc/vault";

export type VaultState = { has?: boolean; hint?: string | null; can_set?: boolean; views?: number };

/**
 * Account login for piloted orders (legacy render.vaultForm). The login is encrypted in the database
 * (13_runs_checkout.sql); this form only sends it and shows the hint. The password is never read back here, and
 * nothing is stored in the browser: the fields are cleared after saving.
 */
export function VaultForm({ code, st }: { code: string; st: VaultState | null }) {
  const [state, setState] = useState<VaultState | null>(st);
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  const has = !!state?.has;
  if (state && !state.can_set && !has) return null;
  const refresh = async (fallback: VaultState | null) =>
    setState(await orderLoginState<VaultState>(code).catch(() => fallback));
  const submit = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const f = e.currentTarget;
    setErr("");
    if (!f.checkValidity()) return f.reportValidity();
    const v = (n: string) => (f.elements.namedItem(n) as HTMLInputElement).value;
    setBusy(true);
    try {
      await setOrderLogin(code, v("login"), v("password"), v("extra"));
      f.reset();
      await refresh({ has: true, hint: "saved", can_set: true });
      toast("Login saved securely");
    } catch (er) {
      setErr((er as Error).message);
    }
    setBusy(false);
  };
  const remove = async () => {
    if (!confirm("Remove the saved login from this order?")) return;
    try {
      await deleteOrderLogin(code);
      await refresh(null);
      toast("Login removed");
    } catch (er) {
      toast((er as Error).message || "Something went wrong", true);
    }
  };
  return (
    <section className="vault" aria-labelledby={`vault-h-${code}`}>
      <h3 id={`vault-h-${code}`}>
        <Icon name="shield" size={18} /> Account login for piloted orders
      </h3>
      <p className="muted vault-note">
        <Icon name="shield" size={14} /> Encrypted. Only the booster assigned to your order can open it, and only while
        the order is in progress. Every view is logged, and it is deleted automatically when the order is completed.
        Never send passwords in the chat or on Discord.
      </p>
      {has ? (
        <p className="ok">
          Saved: <b>{state?.hint}</b>
          {state?.views ? ` · opened ${state.views} time${state.views === 1 ? "" : "s"}` : " · not opened yet"}
        </p>
      ) : null}
      {!state || state.can_set ? (
        <form className="vault-form" data-vault-code={code} autoComplete="off" onSubmit={(e) => void submit(e)}>
          <div className="two">
            <label>
              Login or e-mail
              <input name="login" required maxLength={200} autoComplete="off" spellCheck={false} />
            </label>
            <label>
              Password
              <input name="password" type="password" required maxLength={200} autoComplete="new-password" />
            </label>
          </div>
          <label>
            Extra (optional)
            <input name="extra" maxLength={500} placeholder="e.g. how to get the 2FA code, character name" />
          </label>
          <p className="err" role="status">
            {err}
          </p>
          <div className="row l">
            <button className={btn("primary sm")} type="submit" disabled={busy}>
              {has ? "Replace login" : "Save login securely"}
            </button>
            {has ? (
              <button type="button" className={btn("ghost sm")} data-vault-del={code} onClick={() => void remove()}>
                Remove
              </button>
            ) : null}
          </div>
        </form>
      ) : null}
    </section>
  );
}

/** Track page: the vault box for open orders loads its state first (legacy fillVault). */
export function VaultBox({ code }: { code: string }) {
  const [st, setSt] = useState<VaultState | null | "none">("none");
  useEffect(() => {
    if (!backendEnabled) return;
    let alive = true;
    orderLoginState<VaultState>(code).then(
      (s) => alive && setSt(s),
      () => alive && setSt(null),
    );
    return () => {
      alive = false;
    };
  }, [code]);
  return (
    <div id="vault-box" data-code={code}>
      {st !== "none" && st !== null ? <VaultForm key={JSON.stringify(st)} code={code} st={st} /> : null}
    </div>
  );
}
