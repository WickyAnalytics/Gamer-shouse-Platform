"use client";
import { useImperativeHandle, useRef, useState } from "react";
import { Icon } from "@/components/ui/Icon";
import { AdminIcon } from "@/components/ui/Media";
import { teamByCode } from "@/lib/supabase/rpc/teams";
import { TeamBadge } from "@/features/catalog/components/GameArt";

// The client types the code their team gave them and sees the team and its members before sending (legacy
// app.checkCode + render.renderTeamCheck). The database checks the code again when the order is created.
type TeamHit = { name: string; logo?: string | null; members?: Array<{ name: string; role?: string }> };
type State = "empty" | "short" | "wait" | "bad" | "err" | "ok";
export const cleanCode = (s: unknown) =>
  String(s || "")
    .toUpperCase()
    .replace(/[^A-Z0-9]/g, "")
    .slice(0, 12);

export type TeamCodeHandle = { forSubmit: () => Promise<{ code: string; name: string }>; reset: () => void };

export function TeamCodeField({ label = "Team code (optional)", ref }: { label?: string; ref?: React.Ref<TeamCodeHandle> }) {
  const [value, setValue] = useState("");
  const [state, setState] = useState<State>("empty");
  const [team, setTeam] = useState<TeamHit | null>(null);
  const input = useRef<HTMLInputElement>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const latest = useRef("");

  async function check(code: string): Promise<State> {
    latest.current = code;
    if (!code) {
      setState("empty");
      setTeam(null);
      return "empty";
    }
    if (code.length < 4) {
      setState("short");
      return "short";
    }
    setState("wait");
    try {
      const t = await teamByCode<TeamHit>(code);
      if (latest.current !== code) return "wait";
      setTeam(t);
      const s: State = t ? "ok" : "bad";
      setState(s);
      return s;
    } catch {
      if (latest.current === code) setState("err");
      return "err";
    }
  }
  useImperativeHandle(ref, () => ({
    async forSubmit() {
      const code = cleanCode(value);
      if (!code) return { code: "", name: "" };
      const s = state === "ok" || state === "err" ? state : await check(code);
      if (s === "bad" || s === "short") {
        input.current?.focus();
        throw new Error("That team code isn’t right. Fix it, or clear the box and the owner will pick a team.");
      }
      return { code, name: s === "ok" ? (team?.name ?? "") : "" };
    },
    reset() {
      setValue("");
      void check("");
    },
  }));

  const lead = (team?.members ?? []).filter((m) => m.role === "Team leader"),
    boost = (team?.members ?? []).filter((m) => m.role !== "Team leader");
  return (
    <div className="tcode" data-tcode data-state={state}>
      <label>
        {label}
        <input
          ref={input}
          name="team"
          maxLength={12}
          autoComplete="off"
          autoCapitalize="characters"
          spellCheck={false}
          inputMode="text"
          placeholder="Paste the code your team gave you"
          aria-describedby="tcode-out"
          value={value}
          onChange={(e) => {
            const v = cleanCode(e.target.value);
            setValue(v);
            clearTimeout(timer.current);
            timer.current = setTimeout(() => void check(v), 350);
          }}
        />
      </label>
      <div className="tcode-out" id="tcode-out" role="status" aria-live="polite">
        {state === "empty" && (
          <p className="muted">Leave it empty and the owner picks the best team. Your team gave you a code? Type it and we show who you are ordering from.</p>
        )}
        {state === "short" && <p className="muted">Keep typing… codes have 4 to 12 letters and numbers.</p>}
        {state === "wait" && (
          <p className="tc-wait">
            <i className="spin" /> Checking the code…
          </p>
        )}
        {state === "bad" && (
          <p className="tc-bad">
            <Icon name="x" size={16} /> No team uses this code. Check each letter and number, or ask your team for the code.
          </p>
        )}
        {state === "err" && (
          <p className="tc-bad">
            <Icon name="x" size={16} /> We could not check the code right now. You can still send the order without it.
          </p>
        )}
        {state === "ok" && team && (
          <div className="tc-ok">
            <div className="tc-head">
              {team.logo ? <AdminIcon value={team.logo} className="tc-logo" /> : <TeamBadge name={team.name} className="tc-logo" />}
              <div>
                <b>
                  <Icon name="check" size={16} /> {team.name}
                </b>
                <small>Is this your team? Check the names below before you send.</small>
              </div>
            </div>
            {lead.length > 0 && (
              <p className="tc-row">
                <span>Team leader</span>
                {lead.map((m, i) => (
                  <em key={i}>{m.name}</em>
                ))}
              </p>
            )}
            {boost.length > 0 && (
              <p className="tc-row">
                <span>Boosters ({boost.length})</span>
                {boost.slice(0, 12).map((m, i) => (
                  <em key={i}>{m.name}</em>
                ))}
                {boost.length > 12 && <em>+{boost.length - 12}</em>}
              </p>
            )}
          </div>
        )}
      </div>
    </div>
  );
}
