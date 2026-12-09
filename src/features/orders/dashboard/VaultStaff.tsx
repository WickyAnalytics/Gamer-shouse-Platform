"use client";
import { useEffect, useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { toast } from "@/components/ui/Toast";
import { orderLoginStatus, viewOrderLogin } from "@/lib/supabase/rpc/vault";
import { fmt } from "../types";

// Piloted orders: everyone with access to the order sees whether a login was given and who opened it. Only the assigned
// booster can open it, only while the order is in progress; the database checks this and logs every view. The login is
// shown for 60 seconds, then dropped from the page (legacy console.vaultStatus).
type St = {
  has?: boolean;
  hint?: string;
  deleted_at?: string | null;
  can_view?: boolean;
  views?: Array<{ at: string; name?: string }>;
};
type Login = { login?: string; password?: string; extra?: string };

export function VaultStaff({ orderId }: { orderId: string }) {
  const qc = useQueryClient();
  const q = useQuery({
    queryKey: ["vault-status", orderId],
    queryFn: () => orderLoginStatus<St>(orderId),
    retry: false,
    gcTime: 0,
  });
  const [out, setOut] = useState<null | { v?: Login; err?: string }>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  useEffect(() => () => clearTimeout(timer.current), []);
  const st = q.data;
  if (q.isError || !st || (!st.has && !(st.views || []).length)) return null;
  const open = async () => {
    try {
      const v = await viewOrderLogin(orderId);
      setOut({ v: v as Login });
      clearTimeout(timer.current);
      timer.current = setTimeout(() => {
        setOut(null);
        void qc.invalidateQueries({ queryKey: ["vault-status", orderId] });
      }, 60000);
    } catch (e) {
      setOut({ err: (e as Error).message });
    }
  };
  const copy = async (val: string) => {
    try {
      await navigator.clipboard.writeText(val);
      toast("Copied");
    } catch {
      toast("Copy failed. Select the text instead.", true);
    }
  };
  const row = (label: string, val?: string) =>
    val ? (
      <p className="vault-row">
        <span>{label}</span>
        <code>{val}</code>
        <button type="button" className={btn("ghost sm")} data-vcopy={val} onClick={() => void copy(val)}>
          Copy
        </button>
      </p>
    ) : null;
  const views = st.views || [];
  return (
    <div className="vault-staff" data-vault-oid={orderId} aria-live="polite">
      <div className="vault vault-s">
        <b>
          <Icon name="shield" size={16} /> Account login
        </b>{" "}
        {st.has ? (
          <span className="muted">given ({st.hint})</span>
        ) : (
          <span className="muted">deleted{st.deleted_at ? " " + fmt(st.deleted_at) : ""}</span>
        )}
        {st.can_view ? (
          <button type="button" className={btn("ghost sm")} data-vault-open onClick={() => void open()}>
            Show login
          </button>
        ) : st.has ? (
          <small className="muted">Only the assigned booster can open it while the order is in progress.</small>
        ) : null}
        <div data-vault-out>
          {out?.err ? <p className="err">{out.err}</p> : null}
          {out?.v ? (
            <>
              {row("Login", out.v.login)}
              {row("Password", out.v.password)}
              {out.v.extra ? (
                <p className="vault-row">
                  <span>Extra</span>
                  <span>{out.v.extra}</span>
                </p>
              ) : null}
              <small className="muted">Hidden again in 60 seconds. This view was logged.</small>
            </>
          ) : null}
        </div>
        {views.length ? (
          <details>
            <summary>
              Opened {views.length} time{views.length === 1 ? "" : "s"}
            </summary>
            <ul className="timeline">
              {views.map((v, i) => (
                <li key={i}>
                  <span className="muted">{fmt(v.at)}</span> {v.name || ""}
                </li>
              ))}
            </ul>
          </details>
        ) : null}
      </div>
    </div>
  );
}
