"use client";
import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { useAuth, can } from "@/features/auth/store";
import { useStore } from "@/features/catalog/use-store";
import { openReviewFromChat } from "@/features/trust/admin/TrustDialogs";
import { chatCanned, chatMyPrefs } from "@/lib/supabase/table-reads";
import { supabase } from "@/lib/supabase/client";
import * as C from "@/lib/supabase/rpc/chat";
import { supportSuggest } from "@/lib/supabase/edge";
import { routes } from "@/lib/routes";
import { money } from "@/features/pricing/lib/money";
import { optLabels, parseOptions, pickedIdx, unitPrice } from "@/features/pricing/lib/options";
import { ago, day, downloadFile, FILTERS, STATUS, transcriptText, type Msg, type OpenChat, type Thread, type Transcript } from "./lib";

type Staff = { id: string; name: string };
type Prefs = { discord_ping?: boolean; sound?: boolean };
const run = async <T,>(fn: () => Promise<T>, ok?: string): Promise<{ ok: true; v: T } | { ok: false }> => {
  try {
    const v = await fn();
    if (ok) toast(ok);
    return { ok: true, v };
  } catch (e) {
    toast((e as Error).message || String(e), true);
    return { ok: false };
  }
};
function beep() {
  try {
    const AC = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    const a = new AC(), o = a.createOscillator(), g = a.createGain();
    o.frequency.value = 880;
    g.gain.value = 0.08;
    o.connect(g);
    g.connect(a.destination);
    o.start();
    o.stop(a.currentTime + 0.18);
    setTimeout(() => void a.close(), 400);
  } catch {}
}
const Tag = ({ t }: { t: { status: string; assigned_name?: string | null } }) => (
  <span className={`st-tag st-${t.status}`}>{t.status === "assigned" ? `Assigned to ${t.assigned_name || "?"}` : STATUS[t.status] || t.status}</span>
);

export function Inbox({ thread }: { thread: string }) {
  const qc = useQueryClient();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const [filter, setFilter] = useState("open");
  const [q, setQ] = useState("");
  const [prefs, setPrefs] = useState<Prefs | null>(null);
  const list = useQuery({ queryKey: ["sup-list", filter, q], queryFn: () => C.chatInbox<Thread[]>(filter, q).then((r) => r ?? []), refetchInterval: () => (document.hidden ? false : 20000) });
  const staff = useQuery({ queryKey: ["sup-staff"], queryFn: () => C.chatStaffList<Staff[]>().then((r) => r ?? []) });
  const canned = useQuery({ queryKey: ["sup-canned"], queryFn: () => chatCanned(supabase()) });
  const myPrefs = useQuery({ queryKey: ["sup-prefs", uid], queryFn: () => chatMyPrefs(supabase(), uid) });
  const pr: Prefs = prefs ?? myPrefs.data ?? { discord_ping: false, sound: true };
  const reload = useCallback(() => {
    void qc.refetchQueries({ queryKey: ["sup-list"] });
    void qc.refetchQueries({ queryKey: ["sup-chat"] });
  }, [qc]);

  // a new chat waiting for a human: sound + desktop notification
  const seen = useRef<Set<string> | null>(null);
  useEffect(() => {
    if (!list.data) return;
    const w = new Set(list.data.filter((t) => t.status === "waiting").map((t) => t.id));
    const fresh = seen.current ? [...w].filter((id) => !seen.current!.has(id)) : [];
    const first = seen.current === null;
    seen.current = w;
    if (first || !fresh.length) return;
    if (pr.sound !== false) beep();
    try {
      if ("Notification" in window && Notification.permission === "granted") new Notification("A client is waiting for a human", { body: "Open the Support Inbox", tag: "gh-support" });
    } catch {}
  }, [list.data, pr.sound]);

  // Realtime: chat threads and new messages (row rules decide what arrives). The slow poll above backs it up.
  useEffect(() => {
    let deb: ReturnType<typeof setTimeout> | undefined;
    const ch = supabase()
      .channel("support-inbox")
      .on("postgres_changes", { event: "*", schema: "public", table: "chat_threads" }, () => {
        clearTimeout(deb);
        deb = setTimeout(reload, 250);
      })
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "chat_messages" }, () => {
        clearTimeout(deb);
        deb = setTimeout(reload, 250);
      })
      .subscribe();
    return () => {
      clearTimeout(deb);
      void supabase().removeChannel(ch);
    };
  }, [reload]);

  const [notif, setNotif] = useState(() => typeof Notification !== "undefined" && Notification.permission === "default");
  return (
    <div className={`ib ${thread ? "has-cur" : ""}`}>
      <div className="ib-list">
        <form
          id="ib-search"
          className="row l"
          role="search"
          onSubmit={(e) => {
            e.preventDefault();
            setQ((e.currentTarget.elements.namedItem("q") as HTMLInputElement).value.trim());
          }}
        >
          <input name="q" defaultValue={q} placeholder="Search name, e-mail, order, text" aria-label="Search chats" />
          <button className={btn("ghost sm")}>Search</button>
        </form>
        <div className="ib-filters" role="group" aria-label="Show">
          {FILTERS.map(([k, l]) => (
            <button key={k} type="button" className={`k-chip ${k === filter ? "on" : ""}`} aria-pressed={k === filter} onClick={() => setFilter(k)}>
              {l}
            </button>
          ))}
        </div>
        <div className="ib-prefs">
          <label className="ck">
            <input
              type="checkbox"
              checked={pr.sound !== false}
              onChange={(e) => {
                const n = { ...pr, sound: e.target.checked };
                setPrefs(n);
                void run(() => C.chatSetPrefs(!!n.discord_ping, n.sound !== false), "Saved");
              }}
            />{" "}
            Sound
          </label>
          <label className="ck">
            <input
              type="checkbox"
              checked={!!pr.discord_ping}
              onChange={(e) => {
                const n = { ...pr, discord_ping: e.target.checked };
                setPrefs(n);
                void run(() => C.chatSetPrefs(!!n.discord_ping, n.sound !== false), "Saved");
              }}
            />{" "}
            Ping me on Discord
          </label>
          {notif ? (
            <button
              type="button"
              className={btn("ghost sm")}
              onClick={async () => {
                try {
                  await Notification.requestPermission();
                } catch {}
                setNotif(false);
              }}
            >
              Turn on desktop alerts
            </button>
          ) : null}
        </div>
        {!list.data ? (
          <p className="muted" aria-busy="true">Loading…</p>
        ) : list.data.length ? (
          <ul className="ib-rows" aria-label="Conversations">
            {list.data.map((t) => (
              <li key={t.id}>
                <Link href={routes.support("inbox", t.id)} className={`ib-row ${t.status === "waiting" ? "is-waiting" : ""} ${t.id === thread ? "on" : ""}`} aria-current={t.id === thread ? "true" : undefined}>
                  <span className="ib-top">
                    <b>{t.client}</b>
                    {t.unread ? <i className="count" aria-label={`${t.unread} unread`}>{t.unread}</i> : null}
                    <span className="muted ib-time">{ago(t.last_message_at)}</span>
                  </span>
                  <span className="ib-tags">
                    <Tag t={t} />
                    {t.status === "waiting" && t.waiting_since ? <span className="muted">waiting {ago(t.waiting_since)}</span> : null}
                    {t.left ? <span className="muted">left a message ({t.left})</span> : null}
                  </span>
                  <span className="ib-meta muted">
                    {[t.game, t.cart_value ? `cart ${money(t.cart_value)}` : "", t.order ? `order ${t.order}` : "", t.signed_in ? "signed in" : "guest", t.lang === "ar" ? "Arabic" : ""].filter(Boolean).join(" · ")}
                  </span>
                  <span className="ib-prev" dir="auto">{t.preview || ""}</span>
                </Link>
              </li>
            ))}
          </ul>
        ) : (
          <p className="muted">No conversations here.</p>
        )}
      </div>
      <div className="ib-chat" aria-live="polite">
        {thread ? (
          <ChatView id={thread} staff={staff.data ?? []} canned={canned.data ?? []} reload={reload} />
        ) : (
          <div className="k-empty">
            <h3>Pick a conversation</h3>
            <p>Chats waiting for a human are at the top, highlighted.</p>
          </div>
        )}
      </div>
    </div>
  );
}

function Message({ m, i, canReview, onReview }: { m: Msg; i: number; canReview: boolean; onReview: (i: number) => void }) {
  if (m.role === "system")
    return (
      <li className="cp-sys" dir="auto">
        {m.body} <span className="muted">· {day(m.at)}</span>
      </li>
    );
  const cls = m.role === "client" ? "me" : m.role === "internal_note" ? "note" : m.role === "admin" ? "staff" : "bot";
  const who = m.role === "client" ? m.name || "Client" : m.role === "ai" ? `${m.name || "AI"} (AI)` : m.role === "internal_note" ? `Internal note · ${m.name || ""}` : m.name || "Team";
  return (
    <li className={`cp-msg ${cls}`}>
      <span className="cp-who">{who} · {day(m.at)}</span>
      <p dir="auto">{m.body}</p>
      {(m.meta?.cards || []).map((c, k) =>
        c.type === "order" ? (
          <div className="cp-card" key={k}><b>Order {c.code}</b></div>
        ) : (
          <div className="cp-card" key={k}>
            <b>{c.title || ""}</b>
            {c.options_text ? <small>{c.options_text}</small> : null}
            <span>{c.quote_only ? "Quote" : <>{c.qty} × {money(c.unit_price)} = <b>{money(c.total)}</b></>}</span>
            {c.discount ? <small>code {c.discount}</small> : null}
          </div>
        ),
      )}
      {m.role === "internal_note" ? <small className="muted">The client can’t see this.</small> : null}
      {m.role === "client" && (m.body || "").length >= 10 && canReview ? (
        <button type="button" className="link-btn ib-mkrev" onClick={() => onReview(i)}>Make a review from this</button>
      ) : null}
    </li>
  );
}

function ChatView({ id, staff, canned, reload }: { id: string; staff: Staff[]; canned: { id: string; title: string; body: string }[]; reload: () => void }) {
  const auth = useAuth();
  const me = auth.session?.user.id;
  const q = useQuery({ queryKey: ["sup-chat", id], queryFn: () => C.chatOpen<OpenChat>(id), refetchInterval: () => (document.hidden ? false : 20000) });
  const c = q.data;
  const [mode, setMode] = useState<"reply" | "note">("reply");
  const [text, setText] = useState("");
  const [busy, setBusy] = useState(false);
  const [thinking, setThinking] = useState(false);
  const logRef = useRef<HTMLOListElement>(null);
  const n = c?.messages.length ?? 0;
  useEffect(() => {
    const l = logRef.current;
    if (l) l.scrollTop = l.scrollHeight;
  }, [n, id]);
  if (q.error) return <p className="err" role="alert">{(q.error as Error).message}</p>;
  if (!c) return <p className="muted" aria-busy="true">Loading…</p>;
  const t = c.thread;
  const mine = t.status === "assigned" && t.assigned_to === me;
  const canReview = can(auth, "content") || can(auth, "chat");
  const review = (i: number | "note") =>
    void openReviewFromChat(id, i === "note" ? t.rating_note : c.messages[i]?.body, t.rating || 5);
  const refresh = async () => {
    await q.refetch();
    reload();
  };
  return (
    <>
      <div className="ib-head">
        <Link className={btn("ghost sm") + " ib-back"} href={routes.support("inbox")}>← All chats</Link>
        <div>
          <h2>{t.guest_name || "Client"}</h2>
          <p className="muted">{[t.guest_email, t.client_id ? "signed in" : "guest", c.game_name, t.lang === "ar" ? "writes Arabic" : ""].filter(Boolean).join(" · ")}</p>
          <p>
            <Tag t={t} /> {t.rating ? <span className="muted">rated {t.rating}/5</span> : null}
            {t.rating_note ? <> <span className="muted">“{t.rating_note}”</span> {canReview ? <button type="button" className="link-btn ib-mkrev" onClick={() => review("note")}>Make a review from this</button> : null}</> : null}{" "}
            <span className="muted">AI cost {money(+(t.cost_usd ?? 0) || 0)}</span>
          </p>
        </div>
        <div className="ib-acts">
          {mine ? null : (
            <button type="button" className={btn("primary sm")} onClick={async () => (await run(() => C.chatTakeOver(id), "You took over. The AI stopped.")).ok && (await refresh())}>Take over</button>
          )}
          <label className="ib-assign">
            Assign to{" "}
            <select
              id="ib-assign"
              value={t.assigned_to ?? ""}
              onChange={async (e) => e.target.value && (await run(() => C.chatAssign(id, e.target.value), "Assigned")).ok && (await refresh())}
            >
              <option value="">Pick…</option>
              {staff.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
            </select>
          </label>
          {t.status !== "ai" ? <button type="button" className={btn("ghost sm")} onClick={async () => (await run(() => C.chatSetStatus(id, "ai"), "Updated")).ok && (await refresh())}>Give back to assistant</button> : null}
          {t.status !== "waiting" ? <button type="button" className={btn("ghost sm")} onClick={async () => (await run(() => C.chatSetStatus(id, "waiting"), "Updated")).ok && (await refresh())}>Mark waiting</button> : null}
          {t.status !== "resolved" ? <button type="button" className={btn("ghost sm")} onClick={async () => (await run(() => C.chatSetStatus(id, "resolved"), "Updated")).ok && (await refresh())}>Resolve</button> : null}
          <button
            type="button"
            className={btn("ghost sm")}
            onClick={async () => {
              const r = await run(() => C.chatExport<Transcript[]>(id));
              const tr = r.ok ? r.v?.[0] : null;
              if (tr) downloadFile(`chat-${tr.id.slice(0, 8)}.txt`, transcriptText(tr), "text/plain");
            }}
          >
            Export
          </button>
          {can(auth, "users") || auth.access.owner ? (
            <button
              type="button"
              className={btn("ghost sm") + " danger"}
              onClick={async () => {
                if (!confirm("Delete this whole conversation? This cannot be undone.")) return;
                if ((await run(() => C.chatDelete(id, null), "Deleted")).ok) {
                  reload();
                  location.assign(routes.support("inbox"));
                }
              }}
            >
              Delete
            </button>
          ) : null}
        </div>
      </div>
      {t.leave_via ? (
        <p className="ib-left">
          The client left a message: continue by <b>{t.leave_via === "email" ? "e-mail" : "Discord"}</b> at <b>{t.leave_contact}</b>.
        </p>
      ) : null}
      <div className="ib-body">
        <ol className="cp-log ib-log" id="ib-log" tabIndex={0} aria-label="Conversation" ref={logRef}>
          {c.messages.map((m, i) => <Message key={i} m={m} i={i} canReview={canReview} onReview={review} />)}
        </ol>
        <aside className="ib-side" aria-label="Client and actions">
          <Side c={c} id={id} refresh={refresh} />
        </aside>
      </div>
      <form
        id="ib-send"
        className="ib-send"
        onSubmit={async (e) => {
          e.preventDefault();
          const body = text.trim();
          if (!body) return;
          setBusy(true);
          const r = await run(() => C.chatStaffPost(id, body, mode === "note"));
          setBusy(false);
          if (r.ok) {
            setText("");
            await refresh();
          }
        }}
      >
        <div className="ib-mode" role="radiogroup" aria-label="Message type">
          <label className="ck"><input type="radio" name="mode" value="reply" checked={mode === "reply"} onChange={() => setMode("reply")} /> Reply to client</label>
          <label className="ck"><input type="radio" name="mode" value="note" checked={mode === "note"} onChange={() => setMode("note")} /> Internal note</label>
          {canned.length ? (
            <select
              id="ib-canned"
              aria-label="Canned reply"
              value=""
              onChange={(e) => {
                const x = canned.find((k) => k.id === e.target.value);
                if (x) setText((p) => (p ? p + "\n" : "") + x.body);
              }}
            >
              <option value="">Canned reply…</option>
              {canned.map((x) => <option key={x.id} value={x.id}>{x.title}</option>)}
            </select>
          ) : null}
          <button
            type="button"
            className={btn("ghost sm")}
            disabled={thinking}
            onClick={async () => {
              setThinking(true);
              const r = await run(() => supportSuggest(id, auth.session?.access_token ?? null));
              setThinking(false);
              if (r.ok) {
                setText(r.v);
                setMode("reply");
              }
            }}
          >
            {thinking ? "Thinking…" : "✨ Suggest a reply"}
          </button>
        </div>
        <label className="sr-only" htmlFor="ib-text">Message</label>
        <textarea
          id="ib-text"
          name="text"
          rows={3}
          maxLength={4000}
          dir="auto"
          value={text}
          onChange={(e) => setText(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
              e.preventDefault();
              e.currentTarget.form?.requestSubmit();
            }
          }}
          placeholder={mode === "note" ? "Only the team sees notes" : "Write to the client. Sending takes the chat over (the AI stops)."}
        />
        <button className={btn("primary")} disabled={busy}>{mode === "note" ? "Add note" : "Send"}</button>
      </form>
    </>
  );
}

type Svc = { id: string; visible?: boolean; data: { title: string; category?: string; game?: string; price?: unknown; options?: ReadonlyArray<unknown> } };
function Side({ c, id, refresh }: { c: OpenChat; id: string; refresh: () => Promise<void> }) {
  const t = c.thread;
  const raw = useStore().data?.catalog.items;
  const items = useMemo(() => (raw ?? []) as unknown as { id: string; kind: string; visible?: boolean; data: Record<string, unknown> }[], [raw]);
  const services = useMemo(() => items.filter((r) => r.kind === "service") as unknown as Svc[], [items]);
  const gameName = (slug?: string) => (items.find((r) => r.kind === "game" && r.data.slug === slug)?.data.name as string) || slug || "";
  const [svc, setSvc] = useState("");
  const [picks, setPicks] = useState<unknown[]>([]);
  const [qty, setQty] = useState(1);
  const [quote, setQuote] = useState(""); // price per unit staff set for a service without a fixed price
  const [disc, setDisc] = useState("");
  const [find, setFind] = useState("");
  const sv = services.find((s) => s.id === svc);
  const gs = sv ? parseOptions(sv.data.options) : [];
  const sel = sv ? pickedIdx(gs, picks) : [];
  const unit = sv ? unitPrice(sv, picks) : null;
  const list = services.filter((s) => !find || `${s.data.title} ${s.data.category} ${gameName(s.data.game)}`.toLowerCase().includes(find.toLowerCase())).slice(0, 200);
  const cartText = (t.cart || []).map((x) => {
    const r = services.find((s) => s.id === x.id);
    return r ? `${x.qty || 1} × ${r.data.title}` : x.run ? `${x.qty || 1} seat(s) on a run` : "";
  }).filter(Boolean);
  const line = sv ? { id: sv.id, qty, opts: optLabels(sv, picks), game: sv.data.game } : null;
  const setPick = (i: number, v: unknown) => setPicks((p) => { const n = [...p]; n[i] = v; return n; });
  return (
    <>
      <section>
        <h3>Client</h3>
        <ul className="plain">
          {c.profile ? <li>Account: {c.profile.name || ""}{c.profile.discord ? ` · Discord ${c.profile.discord}` : ""}</li> : null}
          {t.page ? <li>Page: <code>{t.page}</code></li> : null}
          {t.cart_value ? <li>Cart: <b>{money(t.cart_value)}</b>{cartText.length ? <><br /><small>{cartText.map((x, i) => <span key={i}>{x}<br /></span>)}</small></> : null}</li> : null}
          {c.order ? <li>Linked order: <Link href={routes.track(c.order)}>{c.order}</Link></li> : null}
        </ul>
        {c.orders?.length ? (
          <>
            <h4>Their orders</h4>
            <ul className="plain ib-orders">
              {c.orders.map((o) => (
                <li key={o.code}><Link href={routes.track(o.code)}>{o.code}</Link> <span className="muted">{o.game || ""} · {o.status} · {o.payment} · {money(o.total)}</span></li>
              ))}
            </ul>
          </>
        ) : (
          <p className="muted">No orders found for this client.</p>
        )}
      </section>
      <section>
        <h3>Quote or order</h3>
        <form id="ib-quote" className="ib-quote" onSubmit={(e) => e.preventDefault()}>
          <label>Find a service<input id="ib-q" value={find} onChange={(e) => setFind(e.target.value)} placeholder="Type to filter" autoComplete="off" /></label>
          <label>
            Service
            <select id="ib-svc" value={svc} onChange={(e) => { setSvc(e.target.value); setPicks([]); }}>
              <option value="">Pick a service…</option>
              {list.map((s) => <option key={s.id} value={s.id}>{gameName(s.data.game)} · {s.data.title}{s.visible ? "" : " (hidden)"}</option>)}
            </select>
          </label>
          {gs.map((g, i) =>
            g.range ? (
              <fieldset className="ib-range" key={i}>
                <legend>{g.name}</legend>
                <label>From<input type="number" min={g.range.min} max={g.range.max} step={g.range.step} value={String(sel[i]).split("-")[0]} onChange={(e) => setPick(i, `${e.target.value}-${String(sel[i]).split("-")[1]}`)} /></label>
                <label>To<input type="number" min={g.range.min} max={g.range.max} step={g.range.step} value={String(sel[i]).split("-")[1]} onChange={(e) => setPick(i, `${String(sel[i]).split("-")[0]}-${e.target.value}`)} /></label>
              </fieldset>
            ) : g.addon ? (
              <fieldset key={i}>
                <legend>{g.name}</legend>
                {g.choices.map((ch, k) => (
                  <label className="ck" key={k}>
                    <input type="checkbox" checked={(sel[i] as number[]).includes(k)} onChange={(e) => setPick(i, e.target.checked ? [...(sel[i] as number[]), k] : (sel[i] as number[]).filter((x) => x !== k))} /> {ch.label}
                  </label>
                ))}
              </fieldset>
            ) : (
              <label key={i}>
                {g.name}
                <select value={sel[i] as number} onChange={(e) => setPick(i, +e.target.value)}>
                  {g.choices.map((ch, k) => <option key={k} value={k}>{ch.label}</option>)}
                </select>
              </label>
            ),
          )}
          <div className="two">
            <label>Quantity<input type="number" id="ib-qty" min={1} max={99} value={qty} onChange={(e) => setQty(Math.max(1, Math.min(99, +e.target.value || 1)))} /></label>
            <label>Discount code<input id="ib-disc" value={disc} maxLength={30} autoComplete="off" onChange={(e) => setDisc(e.target.value.trim().toUpperCase())} /></label>
          </div>
          {sv && unit === null ? (
            <label>
              Your price per unit (USD), needed: this service has no fixed price
              <input type="number" id="ib-quote" min={0.01} max={100000} step={0.01} value={quote} onChange={(e) => setQuote(e.target.value)} />
            </label>
          ) : null}
          {sv ? (
            <p className="muted">
              {unit === null
                ? `Total ${+quote > 0 ? money(+(+quote * qty).toFixed(2)) : "—"}. Only admins with the Orders or Catalog permission can set a price.`
                : `Estimate ${money(+(unit * qty).toFixed(2))}. The database prices it again when you send.`}
            </p>
          ) : null}
          <div className="row">
            <button
              type="button"
              className={btn("ghost sm")}
              disabled={!sv || unit === null}
              title={sv && unit === null ? "This service has no fixed price: set your price and press Create order" : undefined}
              onClick={async () =>
                line && sv &&
                (await run(() => C.chatStaffPost(id, `Here is your quote for ${sv.data.title}. Tap “Add to cart”, then Review & checkout.`, false, { cards: [{ type: "cart", line, discount: disc || null }] } as never), "Quote sent")).ok &&
                (await refresh())
              }
            >
              Send quote to client
            </button>
            <button
              type="button"
              className={btn("primary sm")}
              disabled={!sv || (unit === null && !(+quote > 0))}
              onClick={async () => {
                const priced = unit === null ? ` at ${money(+quote)} each` : "";
                if (!line || !sv || !confirm(`Create an order for ${sv.data.title} × ${qty}${priced} for this client?`)) return;
                const r = await run(() => (unit === null ? C.chatQuoteOrder(id, [line] as never, +quote, "", disc) : C.chatCreateOrder(id, [line] as never, "", disc, "")));
                if (r.ok) {
                  toast(`Order ${r.v} created`);
                  await refresh();
                }
              }}
            >
              Create order
            </button>
          </div>
          <button
            type="button"
            className={btn("ghost sm")}
            onClick={async () => {
              const msgs = c.messages.filter((m) => m.role === "client").slice(-6).map((m) => m.body).join("\n");
              const notes = prompt("Custom request notes (the client's last messages are filled in):", msgs.slice(0, 2500));
              if (notes == null) return;
              const r = await run(() => C.chatCreateOrder(id, [], notes, null, ""));
              if (r.ok) {
                toast(`Custom request ${r.v} created`);
                await refresh();
              }
            }}
          >
            Convert chat to custom request
          </button>
        </form>
      </section>
    </>
  );
}
