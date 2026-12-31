"use client";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { openDialog } from "@/features/admin/dialog-host";

// "Discord & members" (legacy console.openTeamDialog): team name, Discord webhook, team code, bot channel and members.
// Every save is an RPC; the database checks that the caller is the team's admin.
export type TeamInfo = { id: string; name: string; site_url?: string | null; is_host?: boolean | null };
export type Member = { user_id: string; display_name: string; role: string };
export type DiscordStatus = { code?: string | null; channel?: string | null; bot?: boolean } | null;
export type TeamCb = {
  status: () => Promise<DiscordStatus>;
  setCode: (c: string) => Promise<unknown>;
  setChannel: (c: string) => Promise<unknown>;
  members: () => Promise<Member[]>;
  hookStatus: () => Promise<string | null>;
  saveTeam: (name: string, url: string) => Promise<unknown>;
  setHook: (u: string) => Promise<unknown>;
  test: () => Promise<unknown>;
  addMember: (email: string, role: string, name: string) => Promise<unknown>;
  removeMember: (uid: string) => Promise<unknown>;
};

function View({
  team: t0,
  members: m0,
  hook: h0,
  me,
  ds: d0,
  cb,
  done,
}: {
  team: TeamInfo;
  members: Member[];
  hook: string | null;
  me: string;
  ds: DiscordStatus;
  cb: TeamCb;
  done: () => void;
}) {
  const [team, setTeam] = useState(t0);
  const [members, setMembers] = useState(m0);
  const [hook, setHook] = useState(h0);
  const [ds, setDs] = useState(d0);
  const [msg, setMsg] = useState<{ t: string; ok?: boolean }>({ t: "" });
  const [n, redraw] = useState(0);
  const say = (t: string, ok = false) => setMsg({ t, ok });
  const run = async (fn: () => Promise<unknown>, okMsg: string) => {
    try {
      await fn();
      redraw((x) => x + 1);
      say(okMsg, true);
    } catch (e) {
      say((e as Error).message);
    }
  };
  const sub =
    (fn: (v: Record<string, string>) => Promise<unknown>, okMsg: string) => (e: React.FormEvent<HTMLFormElement>) => {
      e.preventDefault();
      const v = Object.fromEntries(new FormData(e.currentTarget)) as Record<string, string>;
      void run(() => fn(v), okMsg);
    };
  return (
    <div className="dlg-form editor" key={n}>
      <div className="ed-head">
        <ModalTitle asChild>
          <h3>Discord &amp; members{team.is_host ? "" : " · " + team.name}</h3>
        </ModalTitle>
        <button type="button" className="x" data-cancel aria-label="Close" onClick={done}>
          ×
        </button>
      </div>
      <div className="ed-body">
        <form
          id="tm-team"
          className="stack-f"
          onSubmit={sub(async (v) => {
            await cb.saveTeam(v.name!, v.site_url ?? "");
            setTeam({ ...team, name: v.name!, site_url: v.site_url });
          }, "Saved")}
        >
          <h4>Team</h4>
          <div className="two">
            <label>
              Team name
              <input name="name" defaultValue={team.name} required maxLength={80} />
            </label>
            <label>
              Website address (used in Discord links)
              <input
                name="site_url"
                defaultValue={team.site_url || ""}
                placeholder="https://yourname.github.io/yoursite/"
              />
            </label>
          </div>
          <div className="row l">
            <button className={btn("ghost sm")} type="submit">
              Save team
            </button>
          </div>
        </form>
        <form
          id="tm-hook"
          className="stack-f"
          onSubmit={sub(async (v) => {
            if (!v.url) throw new Error("Paste the webhook URL first");
            await cb.setHook(v.url);
            setHook(await cb.hookStatus());
          }, "Saved. Press “Send test message” to check it.")}
        >
          <h4>Discord order notifications</h4>
          <p className="muted">
            New orders and every status or payment change are posted to a Discord channel. In Discord: channel settings
            → Integrations → Webhooks → New webhook → Copy webhook URL.
          </p>
          <p>
            {hook ? (
              <>
                <span className="badge s-completed">Connected</span> <span className="muted">webhook {hook}</span>
              </>
            ) : (
              <span className="badge s-pending">Not connected</span>
            )}
          </p>
          <label>
            Webhook URL (stored privately, never shown again)
            <input name="url" type="password" placeholder="https://discord.com/api/webhooks/…" autoComplete="off" />
          </label>
          <div className="row l">
            <button className={btn("ghost sm")} type="submit">
              {hook ? "Replace webhook" : "Save webhook"}
            </button>
            {hook ? (
              <>
                <button
                  className={btn("ghost sm")}
                  type="button"
                  data-test
                  onClick={() =>
                    cb.test().then(
                      () => say("Test message sent. Check your Discord channel.", true),
                      (er: Error) => say(er.message),
                    )
                  }
                >
                  Send test message
                </button>
                <button
                  className={btn("ghost sm") + " danger-b"}
                  type="button"
                  data-unhook
                  onClick={() => {
                    if (confirm("Disconnect Discord notifications?"))
                      void run(async () => {
                        await cb.setHook("");
                        setHook(null);
                      }, "Disconnected");
                  }}
                >
                  Disconnect
                </button>
              </>
            ) : null}
          </div>
        </form>
        <form
          id="tm-code"
          className="stack-f"
          onSubmit={sub(async (v) => {
            if (!(v.code ?? "").trim()) throw new Error("Type the code you want, or press “Make a random one”");
            await cb.setCode(v.code!);
            setDs(await cb.status());
          }, "Code saved")}
        >
          <h4>Team code</h4>
          <p className="muted">
            Clients type this code in the order form to send the order to your team. They see your team name and members
            to confirm it. Share it only with people you want orders from.
          </p>
          {ds?.code ? (
            <p className="code-line">
              <b className="code-big" id="tm-code-val">
                {ds.code}
              </b>
              <button
                className={btn("ghost sm")}
                type="button"
                data-copy-code
                onClick={() =>
                  (navigator.clipboard?.writeText(ds.code!) || Promise.reject()).then(
                    () => say("Code copied", true),
                    () => say(ds.code!, true),
                  )
                }
              >
                Copy
              </button>
            </p>
          ) : (
            <p className="muted">Run supabase/07_codes_discord.sql to turn team codes on.</p>
          )}
          <div className="two">
            <label>
              Change the code (4 to 12 letters or numbers)
              <input
                name="code"
                maxLength={12}
                autoComplete="off"
                placeholder="e.g. GH2026"
                style={{ textTransform: "uppercase" }}
              />
            </label>
            <div className="row l" style={{ alignSelf: "end" }}>
              <button className={btn("ghost sm")} type="submit">
                Save code
              </button>
              <button
                className={btn("ghost sm")}
                type="button"
                data-newcode
                onClick={() => {
                  if (confirm("Make a new random code? The old code stops working straight away."))
                    void run(async () => {
                      await cb.setCode("");
                      setDs(await cb.status());
                    }, "New code ready");
                }}
              >
                Make a random one
              </button>
            </div>
          </div>
        </form>
        <form
          id="tm-chan"
          className="stack-f"
          onSubmit={sub(async (v) => {
            await cb.setChannel(v.channel ?? "");
            setDs(await cb.status());
          }, "Channel saved")}
        >
          <h4>Discord order message (with buttons)</h4>
          <p className="muted">
            {ds?.bot ? (
              <>
                The Discord bot is on. Each paid order becomes <b>one message</b> in the channel below. It updates itself,
                and admins and the team leader change the status with its buttons.
              </>
            ) : (
              "Optional. When the platform owner turns the Discord bot on, each paid order becomes one message that updates itself. Until then the webhook above posts once, when an order is paid."
            )}{" "}
            In Discord: turn on Developer Mode, right click the channel → Copy Channel ID.
          </p>
          <label>
            Channel ID
            <input
              name="channel"
              defaultValue={ds?.channel || ""}
              maxLength={25}
              inputMode="numeric"
              autoComplete="off"
              placeholder="e.g. 123456789012345678"
            />
          </label>
          <div className="row l">
            <button className={btn("ghost sm")} type="submit">
              Save channel
            </button>
          </div>
        </form>
        <div className="stack-f">
          <h4>Members</h4>
          <ul className="members">
            {members.map((m) => (
              <li key={m.user_id}>
                <span>
                  <b>{m.display_name}</b> <span className="badge">{m.role}</span>
                  {m.user_id === me ? <span className="muted"> (you)</span> : null}
                </span>
                {m.user_id === me ? null : (
                  <button
                    className={btn("ghost sm") + " danger-b"}
                    data-rm={m.user_id}
                    onClick={() => {
                      if (confirm("Remove this member? Their account stays, but they lose access."))
                        void run(async () => {
                          await cb.removeMember(m.user_id);
                          setMembers(await cb.members());
                        }, "Member removed");
                    }}
                  >
                    Remove
                  </button>
                )}
              </li>
            ))}
          </ul>
          <form
            id="tm-add"
            onSubmit={sub(async (v) => {
              const r = await cb.addMember(v.email!, v.role!, v.name!);
              setMembers(await cb.members());
              if (r === "invited")
                toast(`Invite saved. ${v.email} joins the team as soon as they sign up and confirm that e-mail.`);
            }, "Saved")}
          >
            <p className="muted">
              Type their e-mail. If they have no account yet, they join automatically when they sign up and confirm that
              e-mail address.
            </p>
            <div className="three">
              <label>
                Email
                <input name="email" type="email" required />
              </label>
              <label>
                Name shown
                <input name="name" required maxLength={60} />
              </label>
              <label>
                Role
                <select name="role">
                  <option value="booster">Booster (works orders)</option>
                  <option value="admin">Admin (catalog, payments)</option>
                  <option value="owner">Owner</option>
                </select>
              </label>
            </div>
            <div className="row l">
              <button className={btn("ghost sm")} type="submit">
                Add member
              </button>
            </div>
          </form>
        </div>
      </div>
      <p className={"err" + (msg.ok ? " ok" : "")} id="ed-err" role="alert">
        {msg.t}
      </p>
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={done}>
          Close
        </button>
      </div>
    </div>
  );
}

export const openTeamDialog = (
  team: TeamInfo,
  members: Member[],
  hook: string | null,
  me: string,
  ds: DiscordStatus,
  cb: TeamCb,
) =>
  openDialog<null>("Discord & members", (done) => (
    <View team={team} members={members} hook={hook} me={me} ds={ds} cb={cb} done={() => done(null)} />
  ));
