"use client";
import { toast } from "@/components/ui/Toast";
import { formDialog } from "@/features/admin/dialog-host";
import * as T from "@/lib/supabase/rpc/trust";
import { boostersPublic } from "@/lib/supabase/rpc/trust";
import { supabase } from "@/lib/supabase/client";
import { loadTeams } from "@/lib/supabase/table-reads";
import { money } from "@/features/pricing/lib/money";

export type AdminReview = {
  id: string; status: string; rating: number; body: string; author: string; game?: string | null; service?: string | null; team_id?: string | null; booster_slug?: string | null;
  team?: { slug: string; name: string } | null; verified?: boolean; source?: string; order_code?: string | null; thread_id?: string | null; reply?: string | null;
  featured_home?: boolean; featured_team?: boolean; can_edit?: boolean; can_moderate?: boolean; can_feature_team?: boolean; at?: string; booster?: { slug: string; name: string } | null;
};
type Team = { id: string; name: string };
type Booster = { slug: string; name: string };
async function lists(): Promise<{ teams: Team[]; boosters: Booster[] }> {
  const [teams, boosters] = await Promise.all([loadTeams(supabase()).catch(() => []), boostersPublic<Booster[]>().catch(() => [])]);
  return { teams, boosters: boosters ?? [] };
}
const Stars = ({ val }: { val: number }) => (
  <fieldset className="tr-stars">
    <legend>Stars</legend>
    {[1, 2, 3, 4, 5].map((n) => (
      <label key={n}>
        <input type="radio" name="rating" value={n} defaultChecked={+val === n} required /> {n}★
      </label>
    ))}
  </fieldset>
);
const TeamSelect = ({ teams, val }: { teams: Team[]; val?: string | null }) => (
  <label>
    Team
    <select name="team_id" defaultValue={val ?? ""}>
      <option value="">None</option>
      {teams.map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}
    </select>
  </label>
);
const BoosterSelect = ({ boosters, val }: { boosters: Booster[]; val?: string | null }) => (
  <label>
    Booster
    <select name="booster" defaultValue={val ?? ""}>
      <option value="">None</option>
      {boosters.map((b) => <option key={b.slug} value={b.slug}>{b.name}</option>)}
    </select>
  </label>
);

/** Staff make a review from a chat (used by the Support inbox). */
export async function openReviewFromChat(thread: string, text: string | null | undefined, rating: number) {
  const { teams, boosters } = await lists();
  return formDialog(
    "Make a review from this chat",
    <>
      <h3>Make a review from this chat</h3>
      <p className="muted">Use the client’s own words. You can shorten them, but not change them. The review is published at once and marked “Verified order” if this client has a completed order.</p>
      <label>Review<textarea name="body" rows={4} maxLength={2000} required dir="auto" defaultValue={text || ""} /></label>
      <Stars val={rating || 5} />
      <label>Name shown (optional)<input name="author" maxLength={60} placeholder="first name and initial" /></label>
      <div className="two"><TeamSelect teams={teams} /><BoosterSelect boosters={boosters} /></div>
      <label>Game (optional)<input name="game" maxLength={80} /></label>
    </>,
    async (x) => {
      await T.reviewFromChat(thread, x.body!, +x.rating!, x.team_id, x.booster, x.game, x.author);
      toast("Review published");
    },
  );
}

export async function openReviewEditor(r: AdminReview | null, done: () => void) {
  const { teams, boosters } = await lists();
  const locked = !!r && !r.can_edit;
  const ok = await formDialog(
    r ? "Edit review" : "Add a review",
    <>
      <h3>{r ? "Edit review" : "Add a review"}</h3>
      {locked ? (
        <p className="muted">A client wrote this review: you can change the team, booster and game, not their words.</p>
      ) : (
        <p className="muted">Reviews you add are not marked “Verified order”.</p>
      )}
      <label>Customer name<input name="author" defaultValue={r?.author || ""} maxLength={60} required readOnly={locked} /></label>
      <label>Review<textarea name="body" rows={4} maxLength={2000} required dir="auto" readOnly={locked} defaultValue={r?.body || ""} /></label>
      {locked ? <input type="hidden" name="rating" value={r!.rating} /> : <Stars val={r?.rating || 5} />}
      <div className="two">
        <label>Game<input name="game" defaultValue={r?.game || ""} maxLength={80} /></label>
        <label>Service (optional)<input name="service" defaultValue={r?.service || ""} maxLength={160} /></label>
      </div>
      <div className="two"><TeamSelect teams={teams} val={r?.team_id} /><BoosterSelect boosters={boosters} val={r?.booster_slug} /></div>
    </>,
    async (x) => {
      await T.adminReviewSave({ id: r?.id || null, author: x.author!, body: x.body!, rating: +x.rating!, game: x.game!, service: x.service!, team_id: x.team_id || null, booster: x.booster! });
      toast("Saved");
    },
  );
  if (ok) done();
}

export async function openResolve(id: string, total: number, canPay: boolean, done: () => void) {
  const ok = await formDialog(
    "Decide this problem report",
    <>
      <h3>Decide this problem report</h3>
      <fieldset>
        <legend>Decision</legend>
        <label className="ck"><input type="radio" name="res" value="full_refund" required /> Full refund ({money(total)}){canPay ? "" : <small className="muted"> needs the Payments permission</small>}</label>
        <label className="ck"><input type="radio" name="res" value="partial_refund" /> Partial refund</label>
        <label className="ck"><input type="radio" name="res" value="redo" /> Redo the order (it goes back to “In progress”)</label>
        <label className="ck"><input type="radio" name="res" value="reject" /> Reject</label>
      </fieldset>
      <label>Partial refund amount ($)<input name="amount" type="number" min="0.01" step="0.01" max={total} /></label>
      <label>Message to the client (optional)<textarea name="note" rows={3} maxLength={1000} /></label>
      <p className="muted small">The client sees the decision in their chat. A refund decision moves no money: it opens a waiting refund in the Refunds tab, and the booster or seller can’t be paid until you record it as sent. A partial refund of a marketplace sale lowers the seller’s share. A refund decision can’t be taken back.</p>
    </>,
    async (x) => {
      await T.resolveDispute(id, x.res!, x.res === "partial_refund" ? +x.amount! : null, x.note);
      toast("Decision saved");
    },
  );
  if (ok) done();
}
