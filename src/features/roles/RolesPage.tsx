"use client";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { can, useAuth } from "@/features/auth/store";
import { currentAal, mfaEnroll, mfaFactors, mfaUnenroll, mfaVerify } from "@/features/auth/actions";
import { StaffGate } from "@/features/admin/StaffGate";
import { supabase } from "@/lib/supabase/client";
import { allTeams, auditLog, listPlatformInvites } from "@/lib/supabase/table-reads";
import * as R from "@/lib/supabase/rpc/roles";
import { routes } from "@/lib/routes";
import { download } from "@/features/hub/lib";
import { PermBoxes, RoleOptions, openEditRole, openSuspend, openTransfer } from "./RoleDialogs";
import { auditCsv, diff, presetName, ROLE_NAME, whenFmt, type AuditRow, type UserRow } from "./lib";

type App = {
  id: string; name?: string; email: string; discord?: string; created_at: string; mode: string; team_name?: string; team_id?: string;
  games: string[]; rank?: string; experience?: string; note?: string;
};
type Invite = { email: string; role: string; perms?: string[]; invited_at: string };
const friendly = (e: unknown) => {
  const m = (e as Error).message || String(e);
  return /function|does not exist|schema cache|404/i.test(m) ? "Run supabase/10_roles.sql in Supabase → SQL Editor, then reload." : m;
};
async function run<T>(fn: () => Promise<T>, ok?: string): Promise<{ ok: true; v: T } | { ok: false }> {
  try {
    const v = await fn();
    if (ok) toast(ok);
    return { ok: true, v };
  } catch (e) {
    toast((e as Error).message || String(e), true);
    return { ok: false };
  }
}

/** Admin → Team & roles (legacy roles.js, tabs by ?tab=). The database checks every action again. */
export function RolesPage() {
  const a = useAuth((s) => s.access);
  const auth = useAuth();
  const sp = useSearchParams();
  const canUsers = can(auth, "users"), canTeams = can(auth, "teams"), owner = !!a.owner;
  const tabs = (
    [
      canUsers && ["people", "People"],
      canUsers && ["invites", "Invites"],
      (canTeams || a.team_leader) && ["apps", "Booster applications"],
      ["security", "Two-factor sign-in"],
      owner && ["audit", "Audit log"],
    ] as ([string, string] | false)[]
  ).filter((x): x is [string, string] => !!x);
  const want = sp.get("tab") ?? "";
  const tab = tabs.some((t) => t[0] === want) ? want : tabs[0]![0];
  return (
    <StaffGate ok={auth.ready && !!auth.session} title="Team & roles" signedOutText="Sign in first." text="Sign in first.">
      <section className="wrap hub roles" aria-labelledby="roles-h">
        <div className="hub-head">
          <div>
            <h1 id="roles-h">Team &amp; roles</h1>
            <p className="muted">
              You are <b>{ROLE_NAME[a.role ?? ""] || (a.team_leader ? "a team leader" : "signed in")}</b>
              {a.role === "admin" ? ` with ${a.perms?.length || 0} permissions` : ""}.{" "}
              {a.mfa_required && a.needs_mfa && !a.mfa_ok ? (
                <>
                  <span className="badge s-pending">Two-factor code needed</span> Your admin rights are paused until you sign in with your authenticator code.
                </>
              ) : null}
            </p>
          </div>
        </div>
        <div className="seg roles-tabs" role="tablist">
          {tabs.map(([k, l]) => (
            <Link key={k} role="tab" className={k === tab ? "on" : ""} aria-selected={k === tab} href={routes.roles(k)}>
              {l}
            </Link>
          ))}
        </div>
        <div id="roles-body">
          {tab === "people" ? <People owner={owner} /> : null}
          {tab === "invites" ? <Invites owner={owner} /> : null}
          {tab === "apps" ? <Apps canTeams={canTeams} /> : null}
          {tab === "audit" ? <Audit /> : null}
          {tab === "security" ? <Security owner={owner} /> : null}
        </div>
      </section>
    </StaffGate>
  );
}

function People({ owner }: { owner: boolean }) {
  const qc = useQueryClient();
  const [f, setF] = useState({ q: "", filter: "all" });
  const key = ["roles-users", f.q, f.filter];
  const q = useQuery({ queryKey: key, queryFn: () => R.adminUsers<UserRow>(f.q, f.filter) });
  const reload = () => qc.refetchQueries({ queryKey: ["roles-users"] });
  const list = q.data;
  return (
    <>
      {q.error ? <p className="err">{friendly(q.error)}</p> : null}
      <form
        id="ro-search"
        className="row l roles-search"
        role="search"
        onSubmit={(e) => {
          e.preventDefault();
          const el = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
          setF({ q: el.q!.value.trim(), filter: el.filter!.value });
        }}
      >
        <input name="q" defaultValue={f.q} placeholder="Search e-mail, name or Discord" aria-label="Search users" />
        <select name="filter" defaultValue={f.filter} aria-label="Show">
          {[["all", "Everyone"], ["staff", "Owner, admins, support"], ["boosters", "Boosters and teams"], ["suspended", "Suspended"]].map(([v, l]) => (
            <option key={v} value={v}>{l}</option>
          ))}
        </select>
        <button className={btn("primary sm")}>Search</button>
      </form>
      {!list ? (
        <p className="muted">Loading…</p>
      ) : !list.length ? (
        <p className="muted">Nobody found.</p>
      ) : (
        <div className="table-wrap">
          <table className="ledger-t roles-t">
            <thead><tr><th>Person</th><th>Role</th><th>Teams</th><th>2FA</th><th><span className="sr">Actions</span></th></tr></thead>
            <tbody>
              {list.map((u) => (
                <tr key={u.id} data-user={u.id}>
                  <td>
                    <b>{u.name || u.email.split("@")[0]}</b>
                    <br />
                    <small className="muted">{u.email}{u.discord ? ` · ${u.discord}` : ""}{u.confirmed ? "" : " · e-mail not confirmed"}</small>
                    {u.suspended ? <><br /><span className="badge s-cancelled">Suspended</span> <small className="muted">{u.suspended_reason || ""}</small></> : null}
                  </td>
                  <td>
                    {u.role ? <span className={`badge role-${u.role}`}>{ROLE_NAME[u.role] || u.role}</span> : <span className="badge">Client</span>}
                    {u.role === "admin" ? <><br /><small className="muted">{presetName(u)}</small></> : null}
                  </td>
                  <td>
                    {u.teams.length ? (
                      u.teams.map((t, i) => (
                        <div key={i}>
                          {t.name} <small className="muted">{t.type === "solo" ? "solo booster" : t.role === "booster" ? "booster" : "leader"}</small>
                        </div>
                      ))
                    ) : (
                      <small className="muted">{u.orders ? `${+u.orders} orders` : "none"}</small>
                    )}
                  </td>
                  <td>{u.mfa ? <span title="Authenticator app set up">✓</span> : <small className="muted">no</small>}</td>
                  <td className="roles-act">
                    {u.role === "owner" ? null : (
                      <>
                        <button className={btn("ghost sm")} onClick={async () => (await openEditRole(u, owner)) && (await reload())}>Role</button>
                        <button
                          className={btn("ghost sm")}
                          onClick={async () => {
                            if (u.suspended) {
                              if ((await run(() => R.setSuspended(u.id, false), "Account active again")).ok) await reload();
                            } else if (await openSuspend(u)) await reload();
                          }}
                        >
                          {u.suspended ? "Unsuspend" : "Suspend"}
                        </button>
                      </>
                    )}{" "}
                    {owner && u.role !== "owner" && u.confirmed && !u.suspended ? (
                      <button
                        className={btn("ghost sm") + " danger-b"}
                        onClick={async () => {
                          if (await openTransfer(u)) {
                            await useAuth.getState().loadRole();
                            location.reload();
                          }
                        }}
                      >
                        Make Owner…
                      </button>
                    ) : null}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

function Invites({ owner }: { owner: boolean }) {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["roles-invites"], queryFn: () => listPlatformInvites(supabase()) as unknown as Promise<Invite[]> });
  const [role, setRole] = useState("support");
  const [perms, setPerms] = useState<string[]>([]);
  const [err, setErr] = useState("");
  const reload = () => qc.refetchQueries({ queryKey: ["roles-invites"] });
  const list = q.data;
  return (
    <>
      {q.error ? <p className="err">{friendly(q.error)}</p> : null}
      <form
        id="ro-invite"
        className="card stack-f"
        onSubmit={async (e) => {
          e.preventDefault();
          setErr("");
          const form = e.currentTarget;
          if (role === "admin" && !perms.length) return setErr("Tick at least one permission.");
          const r = await run(() => R.invitePlatformRole((form.elements.namedItem("email") as HTMLInputElement).value.trim(), role, role === "admin" ? perms : null, null));
          if (r.ok) {
            toast(r.v === "granted" ? "They already had an account: role given." : "Invite saved. The role is given when they sign up and confirm this e-mail.");
            form.reset();
            setPerms([]);
            await reload();
          }
        }}
      >
        <h3>Invite by e-mail</h3>
        <p className="muted">If they already have an account the role is given now. Otherwise it is given when they sign up and confirm this e-mail address.</p>
        <div className="two">
          <label>E-mail<input name="email" type="email" required autoComplete="off" /></label>
          <label>
            Role
            <select name="role" value={role} onChange={(e) => setRole(e.target.value)}>
              <RoleOptions owner={owner} withClient={false} />
            </select>
          </label>
        </div>
        {role === "admin" ? <div className="admin-only"><PermBoxes sel={perms} set={setPerms} /></div> : null}
        <div className="row l"><button className={btn("primary sm")}>Send invite</button></div>
        <p className="err" role="alert">{err}</p>
      </form>
      <h3 className="sec-h">Waiting to sign up</h3>
      {!list ? (
        <p className="muted">Loading…</p>
      ) : !list.length ? (
        <p className="muted">No open invites.</p>
      ) : (
        <ul className="plain-list">
          {list.map((i) => (
            <li key={i.email}>
              <b>{i.email}</b> · {ROLE_NAME[i.role] || i.role}
              {i.role === "admin" ? <> <small className="muted">{(i.perms || []).join(", ")}</small></> : null} · <small className="muted">{whenFmt(i.invited_at)}</small>{" "}
              <button className={btn("ghost sm")} onClick={async () => (await run(() => R.cancelPlatformInvite(i.email), "Invite cancelled")).ok && (await reload())}>Cancel</button>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function Apps({ canTeams }: { canTeams: boolean }) {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["roles-apps"], queryFn: () => R.applications<App>("pending") });
  const teams = useQuery({ queryKey: ["roles-teams"], enabled: canTeams, queryFn: async () => (await allTeams(supabase())).filter((t) => t.type !== "solo") });
  const list = q.data;
  const decide = async (a: App, card: HTMLElement, k: "approve" | "reject", b: HTMLButtonElement) => {
    const team = (card.querySelector("[name=team]") as HTMLSelectElement | null)?.value || null,
      note = (card.querySelector("[name=note]") as HTMLInputElement).value;
    if (k === "reject" && !confirm("Reject this application?")) return;
    b.disabled = true;
    const r = await run(() => R.reviewApplication(a.id, k, team, note), k === "approve" ? "Approved. They have booster access the next time they sign in." : "Rejected");
    b.disabled = false;
    if (r.ok) await qc.refetchQueries({ queryKey: ["roles-apps"] });
  };
  return (
    <>
      {q.error ? <p className="err">{friendly(q.error)}</p> : null}
      <p className="muted">{canTeams ? "All applications waiting for a decision." : "People who asked to join your team with your team code."}</p>
      {!list ? (
        <p className="muted">Loading…</p>
      ) : !list.length ? (
        <div className="empty">
          <h3>Nothing waiting</h3>
          <p>New applications appear here. Clients apply from <i>My orders → Become a booster</i>.</p>
        </div>
      ) : (
        list.map((a) => (
          <article className="card app-card" key={a.id} data-app={a.id}>
            <div className="row l"><b>{a.name || a.email}</b><small className="muted">{a.email} · Discord {a.discord || "-"} · {whenFmt(a.created_at)}</small></div>
            <p>
              {a.mode === "solo" ? <span className="badge">Solo booster</span> : <span className="badge">Join {a.team_name || "a team"}</span>}{" "}
              {a.games.map((g) => <span className="chip" key={g}>{g} </span>)}
            </p>
            {a.rank ? <p><b>Rank / rating:</b> {a.rank}</p> : null}
            {a.experience ? <p><b>Experience:</b> {a.experience}</p> : null}
            {a.note ? <p><b>Note:</b> {a.note}</p> : null}
            <div className="row l">
              {canTeams ? (
                <label className="inline">
                  Place in
                  <select name="team">
                    <option value="">{a.mode === "solo" ? "Solo (own team)" : a.team_name || "Requested team"}</option>
                    {(teams.data ?? []).filter((t) => t.id !== a.team_id).map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}
                  </select>
                </label>
              ) : null}
              <input name="note" placeholder="Note to keep (optional)" maxLength={300} aria-label="Decision note" />
              <button className={btn("primary sm")} onClick={(e) => void decide(a, e.currentTarget.closest("article")!, "approve", e.currentTarget)}>Approve</button>
              <button className={btn("ghost sm") + " danger-b"} onClick={(e) => void decide(a, e.currentTarget.closest("article")!, "reject", e.currentTarget)}>Reject</button>
            </div>
          </article>
        ))
      )}
    </>
  );
}

function Security({ owner }: { owner: boolean }) {
  const a = useAuth((s) => s.access);
  const qc = useQueryClient();
  const f = useQuery({ queryKey: ["roles-mfa"], queryFn: mfaFactors });
  const aal = useQuery({ queryKey: ["roles-aal"], queryFn: currentAal });
  const [enroll, setEnroll] = useState<Awaited<ReturnType<typeof mfaEnroll>> | null>(null);
  const reload = () => qc.refetchQueries({ queryKey: ["roles-mfa"] });
  const verified = (f.data ?? []).filter((x) => x.status === "verified");
  // The QR is an SVG picture from Supabase. An <img> never runs scripts inside an SVG, and we only accept an image data URL.
  const qr = enroll?.totp?.qr_code ?? "";
  const qrOk = /^data:image\/svg\+xml[;,]/i.test(qr);
  return (
    <>
      {f.error ? <p className="err">{friendly(f.error)}</p> : null}
      <div className="card stack-f">
        <h3>Your authenticator app</h3>
        <p className="muted">
          Use an app like Google Authenticator, Microsoft Authenticator or 1Password. After setup, signing in asks for a 6-digit code.
          {a.needs_mfa ? <> <b>Owners, admins and team leaders need this.</b></> : null}
        </p>
        <p>
          This session:{" "}
          {aal.data === "aal2" ? <span className="badge s-completed">signed in with a code</span> : <span className="badge s-pending">password only</span>}
        </p>
        {!f.data ? (
          <p className="muted">Loading…</p>
        ) : verified.length ? (
          <>
            <ul className="plain-list">
              {verified.map((x) => (
                <li key={x.id}>
                  ✓ {x.friendly_name || "Authenticator"} <small className="muted">added {whenFmt(x.created_at)}</small>{" "}
                  <button
                    className={btn("ghost sm") + " danger-b"}
                    onClick={async () => {
                      if (!confirm("Remove this authenticator? While the 2FA rule is on you lose admin rights until you set up a new one.")) return;
                      if ((await run(() => mfaUnenroll(x.id), "Removed")).ok) await reload();
                    }}
                  >
                    Remove
                  </button>
                </li>
              ))}
            </ul>
            {aal.data !== "aal2" ? (
              <button
                className={btn("primary sm")}
                onClick={async () => {
                  const code = prompt("6-digit code from your authenticator app");
                  if (!code) return;
                  if ((await run(() => mfaVerify(verified[0]!.id, code), "Signed in with a code")).ok) location.reload();
                }}
              >
                Enter a code now
              </button>
            ) : null}
          </>
        ) : enroll ? (
          <div className="mfa-setup">
            {qrOk ? (
              // eslint-disable-next-line @next/next/no-img-element
              <img id="mfa-qr" src={qr} alt="QR code to scan with your authenticator app" width={180} height={180} />
            ) : null}
            <div>
              <p>
                1. Scan the QR code with your app, or type this key: <code className="mfa-secret">{enroll.totp?.secret || ""}</code>
              </p>
              <form
                id="ro-mfa"
                className="row l"
                onSubmit={async (e) => {
                  e.preventDefault();
                  const code = (e.currentTarget.elements.namedItem("code") as HTMLInputElement).value;
                  if ((await run(() => mfaVerify(enroll.id, code), "Two-factor sign-in is on")).ok) {
                    setEnroll(null);
                    location.reload();
                  }
                }}
              >
                <label>2. Type the 6-digit code<input name="code" inputMode="numeric" autoComplete="one-time-code" maxLength={7} required /></label>
                <button className={btn("primary sm")}>Turn on</button>
              </form>
            </div>
          </div>
        ) : (
          <button
            className={btn("primary sm")}
            onClick={async () => {
              const r = await run(() => mfaEnroll());
              if (r.ok) setEnroll(r.v);
            }}
          >
            Set up two-factor sign-in
          </button>
        )}
      </div>
      {owner || a.role === "owner" ? <MfaRule on={!!a.mfa_required} /> : null}
    </>
  );
}
function MfaRule({ on }: { on: boolean }) {
  return (
    <div className="card stack-f">
      <h3>Rule for the whole site</h3>
      <label className="chk">
        <input
          type="checkbox"
          id="mfa-rule"
          checked={on}
          onChange={async (e) => {
            const next = e.target.checked;
            const r = await run(() => R.setMfaRequired(next), next ? "Two-factor rule is on" : "Two-factor rule is off");
            if (r.ok) await useAuth.getState().loadRole();
          }}
        />{" "}
        Owners, admins and team leaders must sign in with a code. Without it they keep booster or client rights only.
      </label>
      <p className="muted">
        You can turn this on only from a session where you signed in with a code, so you can&apos;t lock yourself out. Lost your phone? Another admin can&apos;t remove it for you: in Supabase → Authentication → Users → your user → remove the factor.
      </p>
    </div>
  );
}

function Audit() {
  const [search, setSearch] = useState("");
  const [more, setMore] = useState<AuditRow[]>([]);
  const q = useQuery({ queryKey: ["roles-audit", search], queryFn: () => auditLog(supabase(), 100, null, search) as unknown as Promise<AuditRow[]> });
  const list = q.data ? [...q.data, ...more] : undefined;
  return (
    <>
      {q.error ? <p className="err">{friendly(q.error)}</p> : null}
      <form
        id="ro-audit"
        className="row l roles-search"
        onSubmit={(e) => {
          e.preventDefault();
          setMore([]);
          setSearch((e.currentTarget.elements.namedItem("q") as HTMLInputElement).value.trim());
        }}
      >
        <input name="q" defaultValue={search} placeholder="Filter, e.g. role, money, suspension" aria-label="Filter actions" />
        <button className={btn("ghost sm")}>Filter</button>
        <button type="button" className={btn("ghost sm")} onClick={() => download(`audit-${new Date().toISOString().slice(0, 10)}.csv`, auditCsv(list ?? []))}>
          Export CSV
        </button>
      </form>
      {!list ? (
        <p className="muted">Loading…</p>
      ) : !list.length ? (
        <p className="muted">Nothing logged yet.</p>
      ) : (
        <>
          <div className="table-wrap">
            <table className="ledger-t audit-t">
              <thead><tr><th>When</th><th>Who</th><th>What</th><th>Before → after</th></tr></thead>
              <tbody>
                {list.map((r) => (
                  <tr key={r.id}>
                    <td><small>{whenFmt(r.at)}</small></td>
                    <td>{r.actor_email || ""}<br /><small className="muted">{r.note || ""}</small></td>
                    <td><b>{r.action}</b><br /><small className="muted">{r.target_type || ""} {r.target_id || ""}</small></td>
                    <td><small className="mono">{diff(r.before, r.after)}</small></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {list.length >= 100 ? (
            <button
              className={btn("ghost sm")}
              onClick={async () => {
                const r = await run(() => auditLog(supabase(), 100, list[list.length - 1]!.id, search) as unknown as Promise<AuditRow[]>);
                if (r.ok) setMore((m) => [...m, ...r.v]);
              }}
            >
              Older entries
            </button>
          ) : null}
        </>
      )}
    </>
  );
}
