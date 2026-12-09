"use client";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { openDialog } from "@/features/admin/dialog-host";
import * as R from "@/lib/supabase/rpc/roles";
import { PERM_INFO, PRESETS, type UserRow } from "./lib";

export function PermBoxes({ sel, set }: { sel: string[]; set: (v: string[]) => void }) {
  return (
    <>
      <div className="row l preset-row">
        <span className="muted">Presets:</span>
        {PRESETS.map(([k, l, p]) => (
          <button key={k} type="button" className={btn("ghost sm")} data-preset={k} onClick={() => set(p)}>
            {l}
          </button>
        ))}
      </div>
      <fieldset className="perm-grid">
        <legend>Permissions</legend>
        {PERM_INFO.map(([k, l, h]) => (
          <label className="chk" key={k}>
            <input type="checkbox" name="perm" value={k} checked={sel.includes(k)} onChange={(e) => set(e.target.checked ? [...sel, k] : sel.filter((x) => x !== k))} />{" "}
            <span>
              <b>{l}</b> <small className="muted">{h}</small>
            </span>
          </label>
        ))}
      </fieldset>
    </>
  );
}
export const RoleOptions = ({ owner, withClient = true }: { owner: boolean; withClient?: boolean }) => (
  <>
    {withClient ? <option value="client">Client (no staff role)</option> : null}
    <option value="support">Support agent: chats, sees orders</option>
    {owner ? <option value="admin">Admin: the permissions you tick</option> : null}
  </>
);

export function openEditRole(u: UserRow, owner: boolean) {
  return openDialog<boolean>("Role", (done) => <EditRole u={u} owner={owner} done={done} />);
}
function EditRole({ u, owner, done }: { u: UserRow; owner: boolean; done: (v: boolean | null) => void }) {
  const [role, setRole] = useState(u.role || "client");
  const [perms, setPerms] = useState<string[]>(u.perms || []);
  const [err, setErr] = useState("");
  return (
    <form
      className="dlg-form editor"
      onSubmit={async (e) => {
        e.preventDefault();
        if (role === "admin" && !perms.length) return setErr("Tick at least one permission.");
        try {
          await R.setPlatformRole(u.id, role, role === "admin" ? perms : null, null);
          toast("Role saved");
          done(true);
        } catch (er) {
          toast((er as Error).message, true);
        }
      }}
    >
      <ModalTitle asChild>
        <h3>Role for {u.name || u.email}</h3>
      </ModalTitle>
      <p className="muted">{u.email}</p>
      <label>
        Role
        <select name="role" value={role} onChange={(e) => setRole(e.target.value)}>
          <RoleOptions owner={owner} />
        </select>
      </label>
      {role === "admin" ? (
        <div className="admin-only">
          <PermBoxes sel={perms} set={setPerms} />
        </div>
      ) : null}
      {owner ? null : <p className="muted">Only the Owner can make someone an Admin.</p>}
      <p className="err" role="alert">
        {err}
      </p>
      <div className="row">
        <button type="button" className={btn("ghost")} data-close onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary")}>Save</button>
      </div>
    </form>
  );
}

export function openSuspend(u: UserRow) {
  return openDialog<boolean>("Suspend", (done) => (
    <form
      className="dlg-form"
      onSubmit={async (e) => {
        e.preventDefault();
        try {
          await R.setSuspended(u.id, true, (e.currentTarget.elements.namedItem("reason") as HTMLInputElement).value);
          toast("Suspended");
          done(true);
        } catch (er) {
          toast((er as Error).message, true);
        }
      }}
    >
      <ModalTitle asChild>
        <h3>Suspend {u.name || u.email}?</h3>
      </ModalTitle>
      <p className="muted">They keep their orders, but can&apos;t place new ones, chat, or use any staff or team rights until you unsuspend them.</p>
      <label>
        Reason (only staff see it)
        <input name="reason" maxLength={300} />
      </label>
      <div className="row">
        <button type="button" className={btn("ghost")} data-close onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary") + " danger-b"}>Suspend</button>
      </div>
    </form>
  ));
}

export function openTransfer(u: UserRow) {
  return openDialog<boolean>("Transfer ownership", (done) => (
    <form
      className="dlg-form"
      onSubmit={async (e) => {
        e.preventDefault();
        try {
          await R.transferOwnership(u.id, (e.currentTarget.elements.namedItem("confirm") as HTMLInputElement).value);
          toast("Ownership transferred");
          done(true);
        } catch (er) {
          toast((er as Error).message, true);
        }
      }}
    >
      <ModalTitle asChild>
        <h3>Make {u.name || u.email} the Owner?</h3>
      </ModalTitle>
      <p>
        The Owner can do everything, including taking your rights away. You become a <b>Full admin</b>. Only the new Owner can give ownership back.
      </p>
      <label>
        Type <b>{u.email}</b> to confirm
        <input name="confirm" autoComplete="off" spellCheck={false} />
      </label>
      <div className="row">
        <button type="button" className={btn("ghost")} data-close onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary") + " danger-b"}>Transfer ownership</button>
      </div>
    </form>
  ));
}
