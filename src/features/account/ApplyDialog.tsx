"use client";
import { useState } from "react";
import { create } from "zustand";
import { Dialog } from "@/components/ui/Dialog";
import { Button } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { GamePicker } from "@/components/ui/GamePicker";
import { applyAsBooster, applyAsTeam } from "@/lib/supabase/rpc/roles";
import { useAuth } from "@/features/auth/store";

// "Become a booster" application (legacy roles.openApply). An admin reviews it. A team is applied for by its leader.
const useApply = create<{ games: string[] | null; open: (games: string[]) => void; close: () => void }>((set) => ({
  games: null,
  open: (games) => set({ games }),
  close: () => set({ games: null }),
}));
export const openApply = (games: string[]) => useApply.getState().open(games);

export function ApplyDialog() {
  const { games, close } = useApply();
  const [team, setTeam] = useState(false);
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  return (
    <Dialog open={!!games} onOpenChange={(o) => !o && close()} title="Become a booster" hideTitle>
      <form
        className="dlg-form apply"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = new FormData(e.currentTarget),
            v = (k: string) => String(f.get(k) ?? "").trim();
          setBusy(true);
          setErr("");
          try {
            const common = {
              games: f.getAll("games").map(String),
              rank: v("rank"),
              experience: v("experience"),
              discord: v("discord"),
              note: v("note"),
            };
            if (!common.games.length) throw new Error("Pick the games you play");
            if (team) await applyAsTeam({ ...common, teamName: v("team_name"), teamSize: v("team_size") });
            else await applyAsBooster({ ...common, mode: "solo" });
            close();
            toast("Application sent. We'll get back to you.");
            await useAuth.getState().loadRole();
          } catch (er) {
            setErr((er as Error).message);
          } finally {
            setBusy(false);
          }
        }}
      >
        <h3>Become a booster</h3>
        <p className="muted">Tell us what you play. An admin reviews it. You&apos;ll see the answer on My orders.</p>
        <fieldset className="acct">
          <legend>How do you work?</legend>
          <label>
            <input type="radio" name="mode" value="solo" checked={!team} onChange={() => setTeam(false)} /> I&apos;m solo
          </label>
          <label>
            <input type="radio" name="mode" value="team" checked={team} onChange={() => setTeam(true)} /> I have a team (I lead it)
          </label>
        </fieldset>
        {team ? (
          <>
            <label>
              Team name
              <input name="team_name" required minLength={2} maxLength={60} autoComplete="off" />
            </label>
            <label>
              Team size
              <select name="team_size" required defaultValue="">
                <option value="" disabled>
                  Choose…
                </option>
                <option value="small">Small Team (2–5 members)</option>
                <option value="community">Community (10+ members)</option>
              </select>
            </label>
          </>
        ) : null}
        <GamePicker games={games ?? []} />
        <label>
          Rank, rating or level
          <input name="rank" maxLength={200} placeholder="e.g. Top 100 Gladiator, 3,200 M+ rating" />
        </label>
        <label>
          Experience
          <textarea name="experience" rows={3} maxLength={2000} placeholder="How long you have boosted, for which sites or teams, what you are best at" />
        </label>
        <label>
          Discord username
          <input name="discord" required maxLength={80} />
        </label>
        <label>
          Anything else (optional)
          <input name="note" maxLength={1000} />
        </label>
        <p className="err" role="alert">
          {err}
        </p>
        <div className="row">
          <Button onClick={close}>Cancel</Button>
          <Button variant="primary" type="submit" disabled={busy}>
            Send application
          </Button>
        </div>
      </form>
    </Dialog>
  );
}
