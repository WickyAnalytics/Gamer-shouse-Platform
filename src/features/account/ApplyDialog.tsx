"use client";
import { useState } from "react";
import { create } from "zustand";
import { Dialog } from "@/components/ui/Dialog";
import { Button } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { applyAsBooster } from "@/lib/supabase/rpc/roles";
import { useAuth } from "@/features/auth/store";

// "Become a booster" application (legacy roles.openApply). An admin or the team leader reviews it.
const useApply = create<{ games: string[] | null; open: (games: string[]) => void; close: () => void }>((set) => ({
  games: null,
  open: (games) => set({ games }),
  close: () => set({ games: null }),
}));
export const openApply = (games: string[]) => useApply.getState().open(games);

export function ApplyDialog() {
  const { games, close } = useApply();
  const [join, setJoin] = useState(false);
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  return (
    <Dialog open={!!games} onOpenChange={(o) => !o && close()} title="Become a booster" hideTitle>
      <form
        className="dlg-form editor"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = new FormData(e.currentTarget),
            v = (k: string) => String(f.get(k) ?? "").trim();
          setBusy(true);
          setErr("");
          try {
            await applyAsBooster({
              mode: join ? "join" : "solo",
              teamCode: v("code"),
              games: v("games")
                .split(",")
                .map((s) => s.trim())
                .filter(Boolean),
              rank: v("rank"),
              experience: v("experience"),
              discord: v("discord"),
              note: v("note"),
            });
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
        <p className="muted">Tell us what you play. An admin, or the leader of the team you want to join, reviews it. You&apos;ll see the answer on My orders.</p>
        <fieldset className="acct">
          <legend>How do you want to work?</legend>
          <label>
            <input type="radio" name="mode" value="solo" checked={!join} onChange={() => setJoin(false)} /> On my own (solo booster)
          </label>
          <label>
            <input type="radio" name="mode" value="join" checked={join} onChange={() => setJoin(true)} /> Join a team (I have its team code)
          </label>
        </fieldset>
        <label className="tcode-only" hidden={!join}>
          Team code
          <input name="code" maxLength={12} autoComplete="off" style={{ textTransform: "uppercase" }} required={join} />
        </label>
        <label>
          Games you play (comma separated)
          <input name="games" required list="apply-games" placeholder="AION 2, World of Warcraft" />
          <datalist id="apply-games">
            {(games ?? []).map((g) => (
              <option key={g} value={g} />
            ))}
          </datalist>
        </label>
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
