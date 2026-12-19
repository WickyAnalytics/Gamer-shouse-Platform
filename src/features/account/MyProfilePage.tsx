"use client";
/* eslint-disable @next/next/no-img-element -- profile pictures come from any host; static export can't optimise them */
import Link from "next/link";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { GamePicker } from "@/components/ui/GamePicker";
import { useShell } from "@/features/catalog/use-shell";
import { useAuth } from "@/features/auth/store";
import { StaffGate } from "@/features/admin/StaffGate";
import { supabase } from "@/lib/supabase/client";
import { uploadFile } from "@/lib/supabase/storage";
import { myBoosterProfile, saveMyBoosterProfile } from "@/lib/supabase/rpc/trust";
import { routes } from "@/lib/routes";
import { safeUrl } from "@/lib/url";

type Profile = {
  display_name?: string; slug?: string; bio?: string; games?: string[]; roles?: string; rank?: string; region?: string; avatar?: string; banner?: string;
  gallery?: string[]; visible?: boolean; views?: number;
};
type Mine = { allowed?: boolean; profile?: Profile | null; suggested_name?: string };

/** "My public profile" for boosters (legacy trust.myHtml, #/me/profile). Saves through save_my_booster_profile. */
export function MyProfilePage() {
  const signed = useAuth((s) => !!s.session);
  return (
    <StaffGate ok={signed} title="My public profile" signedOutText="Sign in with your booster account.">
      <Form />
    </StaffGate>
  );
}

function Pic({ name, label, val, set, uid }: { name: string; label: string; val: string; set: (v: string) => void; uid: string }) {
  const [busy, setBusy] = useState(false);
  const src = safeUrl(val);
  return (
    <div className="tr-pic">
      <span>{src ? <img className="tr-prev" src={src} alt="" /> : <span className="tr-prev tr-ph" aria-hidden="true" />}</span>
      <label>{label} link<input name={name} value={val} maxLength={500} placeholder="https://…" onChange={(e) => set(e.target.value)} /></label>
      <label className="tr-up">
        Upload
        <input
          type="file"
          accept="image/*"
          disabled={busy}
          onChange={async (e) => {
            const f = e.target.files?.[0];
            if (!f) return;
            setBusy(true);
            try {
              set(await uploadFile(supabase(), f, `boosters/${uid}`));
              toast("Uploaded");
            } catch (er) {
              toast((er as Error).message, true);
            }
            setBusy(false);
            e.target.value = "";
          }}
        />
      </label>
    </div>
  );
}

function Form() {
  const qc = useQueryClient();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const q = useQuery({ queryKey: ["my-profile", uid], queryFn: () => myBoosterProfile<Mine>() });
  if (q.error) return <div className="wrap narrow"><h1>My public profile</h1><p className="err">{(q.error as Error).message}</p></div>;
  if (!q.data) return <div className="wrap narrow"><p className="muted" aria-busy="true">Loading…</p></div>;
  const m = q.data;
  if (!m.allowed)
    return (
      <div className="wrap narrow empty page-nf">
        <h1>My public profile</h1>
        <p>Public profiles are for boosters. Apply as a booster first (My orders → Become a booster).</p>
      </div>
    );
  return <ProfileForm key={m.profile?.slug ?? "new"} m={m} uid={uid} onSaved={() => qc.refetchQueries({ queryKey: ["my-profile", uid] })} />;
}

function ProfileForm({ m, uid, onSaved }: { m: Mine; uid: string; onSaved: () => Promise<unknown> }) {
  const p: Profile = m.profile || { display_name: m.suggested_name || "", visible: true, games: [], gallery: [] };
  const [avatar, setAvatar] = useState(p.avatar || "");
  const [banner, setBanner] = useState(p.banner || "");
  const [gallery, setGallery] = useState((p.gallery || []).join("\n"));
  const [busy, setBusy] = useState(false);
  const games = useShell().games.map((g) => g.data.name ?? "").filter(Boolean);
  return (
    <div className="wrap narrow tr-me">
      <h1>My public profile</h1>
      <p className="lead">Clients see this page when they look at your team or your reviews. Your stats and rating come from your orders and reviews.</p>
      {m.profile ? (
        <p>
          <Link className={btn("ghost sm")} href={routes.booster(p.slug!)}>See my page</Link> <span className="muted">{+(p.views || 0)} views</span>
        </p>
      ) : null}
      <form
        id="tr-me"
        className="sup-form"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = e.currentTarget, x = Object.fromEntries(new FormData(f)) as Record<string, string>;
          setBusy(true);
          try {
            await saveMyBoosterProfile({
              ...x,
              avatar, banner,
              visible: (f.elements.namedItem("visible") as HTMLInputElement).checked,
              games: new FormData(f).getAll("games").map(String),
              gallery: gallery.split("\n").map((s) => s.trim()).filter(Boolean),
            });
            toast("Profile saved");
            await onSaved();
          } catch (er) {
            toast((er as Error).message, true);
          }
          setBusy(false);
        }}
      >
        <fieldset>
          <legend>About you</legend>
          <div className="two">
            <label>Name clients see<input name="display_name" defaultValue={p.display_name || ""} maxLength={60} required /></label>
            <label>Link name (letters, numbers, dashes)<input name="slug" defaultValue={p.slug || ""} maxLength={40} pattern="[a-z0-9\-]{3,40}" placeholder="made from your name" /></label>
          </div>
          <label>Bio<textarea name="bio" rows={4} maxLength={2000} dir="auto" defaultValue={p.bio || ""} /></label>
          <div className="two">
            <GamePicker games={games} initial={p.games || []} />
            <label>Classes / roles<input name="roles" defaultValue={p.roles || ""} maxLength={200} placeholder="e.g. Tank, Healer" /></label>
          </div>
          <div className="two">
            <label>Rank or best achievement<input name="rank" defaultValue={p.rank || ""} maxLength={120} /></label>
            <label>Region<input name="region" defaultValue={p.region || ""} maxLength={60} placeholder="e.g. EU" /></label>
          </div>
        </fieldset>
        <fieldset>
          <legend>Pictures</legend>
          <Pic name="avatar" label="Photo" val={avatar} set={setAvatar} uid={uid} />
          <Pic name="banner" label="Banner (wide picture)" val={banner} set={setBanner} uid={uid} />
          <label>Gallery: one link per line (pictures or short videos, up to 12)<textarea name="gallery" rows={4} value={gallery} onChange={(e) => setGallery(e.target.value)} /></label>
          <label className="tr-up">
            Add a picture to the gallery
            <input
              type="file"
              accept="image/*,video/mp4,video/webm"
              onChange={async (e) => {
                const f = e.target.files?.[0];
                if (!f) return;
                try {
                  const url = await uploadFile(supabase(), f, `boosters/${uid}`);
                  setGallery((g) => [g.trim(), url].filter(Boolean).join("\n"));
                  toast("Uploaded");
                } catch (er) {
                  toast((er as Error).message, true);
                }
                e.target.value = "";
              }}
            />
          </label>
        </fieldset>
        <label className="ck"><input type="checkbox" name="visible" defaultChecked={p.visible !== false} /> Show my page to visitors</label>
        <button className={btn("primary")} disabled={busy}>Save my profile</button>
      </form>
    </div>
  );
}
