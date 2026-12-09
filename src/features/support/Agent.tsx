"use client";
import Link from "next/link";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import * as C from "@/lib/supabase/rpc/chat";
import { routes } from "@/lib/routes";
import { money } from "@/features/pricing/lib/money";
import { missing } from "./lib";

type Menu = { label: string; label_ar?: string; action: string; answer?: string; answer_ar?: string };
type Texts = Record<string, { en?: string; ar?: string }>;
type Settings = Record<string, unknown> & {
  ai_on?: boolean; bot?: string; ask_first?: boolean; menu?: Menu[]; bot_texts?: Texts; model?: string; effort?: string; prices?: Record<string, { in?: number; out?: number }>;
  handoff_topics?: string[]; budget_usd: number; month_cost: number; month_chats: number; month_ai_resolved: number; avg_rating?: number | null; in_hours?: boolean;
  support_webhook?: boolean; site_url?: string | null;
};
type Usage = { days: { day: string; replies: number; cost: number }[]; top: { id: string; client?: string; cost: number; tokens: number }[] } | null;

const ACTIONS: [string, string][] = [
  ["answer", "Fixed answer (write it below)"], ["services", "Prices and services (searches the catalog)"], ["track", "Track an order"], ["runs", "Upcoming runs"],
  ["payment", "How to pay (from Site & icons, or your answer below)"], ["faq", "Common questions (FAQ + knowledge base)"], ["human", "Talk to a human"],
];
const TEXT_NAMES: Record<string, string> = {
  choose: "First question (human or instant answers). {name} = first name", choose_human: "Button: talk to a human", choose_bot: "Button: instant answers", menu: "Main menu",
  more: "After an answer", menu_back: "Button: back to the menu", not_understood: "Did not understand", offer_human: "Second miss: offer a human", ask_game: "Prices: pick a game",
  pick_service: "Prices: list of services", no_results: "Prices: nothing found", service: "Prices: one service", ask_code: "Track: ask for the code",
  pick_order: "Track: signed-in client's orders", order_status: "Track: status ({code} {status} {payment})", order_link: "Track: someone else's code ({code})", runs: "Runs: list",
  no_runs: "Runs: none", faq: "Common questions: list", no_faq: "Common questions: none", payment: "How to pay: title", payment_none: "How to pay: nothing set in Site & icons",
};
const run = async <T,>(fn: () => Promise<T>, ok: string) => {
  try {
    const v = await fn();
    toast(ok);
    return { ok: true as const, v };
  } catch (e) {
    toast((e as Error).message || String(e), true);
    return { ok: false as const };
  }
};

export function Agent() {
  const qc = useQueryClient();
  const q = useQuery({
    queryKey: ["sup-settings"],
    queryFn: async () => {
      const [s, u, d] = await Promise.all([C.chatSettingsGet<Settings>(), C.chatUsageReport<Usage>().catch(() => null), C.chatBotDefaults<Texts>().catch(() => ({}) as Texts)]);
      return { s, u, d };
    },
  });
  const reload = () => qc.refetchQueries({ queryKey: ["sup-settings"] });
  if (q.error) return <p className="err" role="alert">{missing(q.error)}</p>;
  if (!q.data) return <p className="muted" aria-busy="true">Loading…</p>;
  const { s, u, d } = q.data;
  const pct = s.budget_usd > 0 ? Math.round((100 * s.month_cost) / s.budget_usd) : 0;
  return (
    <>
      <div className="sup-stats">
        <div><b>{money(+s.month_cost || 0)}</b><span>AI cost this month (budget {money(+s.budget_usd || 0)}, {pct}%)</span></div>
        <div><b>{s.month_chats}</b><span>chats this month</span></div>
        <div><b>{s.month_ai_resolved}</b><span>solved without a human</span></div>
        <div><b>{s.avg_rating ?? "–"}</b><span>average rating (90 days)</span></div>
      </div>
      {pct >= 80 ? (
        <p className="warn-b" role="alert">
          The AI has used {pct}% of this month’s budget.{pct >= 100 ? " New chats go straight to the team until you raise it." : ""}
        </p>
      ) : null}
      <Bot s={s} d={d} reload={reload} />
      <AgentForm s={s} reload={reload} />
      <Hook s={s} reload={reload} />
      {u ? (
        <section className="sup-usage">
          <h3>AI cost by day (this month)</h3>
          {u.days.length ? (
            <table className="tbl">
              <thead><tr><th scope="col">Day</th><th scope="col">Answers</th><th scope="col">Cost</th></tr></thead>
              <tbody>{u.days.map((x) => <tr key={x.day}><td>{x.day}</td><td>{x.replies}</td><td>{money(+x.cost)}</td></tr>)}</tbody>
            </table>
          ) : (
            <p className="muted">Nothing yet.</p>
          )}
          {u.top.length ? (
            <>
              <h3>Most expensive chats</h3>
              <ul className="plain">
                {u.top.map((t) => <li key={t.id}><Link href={routes.support("inbox", t.id)}>{t.client || "Client"}</Link> · {money(+t.cost)} · {t.tokens} tokens</li>)}
              </ul>
            </>
          ) : null}
        </section>
      ) : null}
    </>
  );
}

function Bot({ s, d, reload }: { s: Settings; d: Texts; reload: () => Promise<unknown> }) {
  const [menu, setMenu] = useState<Menu[]>(s.menu ?? []);
  const [mode, setMode] = useState(s.ai_on ? "ai" : (s.bot ?? "menu"));
  const [fallback, setFallback] = useState(s.bot === "off" ? "off" : "menu");
  const [ask, setAsk] = useState(!!s.ask_first);
  const bt = s.bot_texts ?? {};
  const set = (i: number, k: keyof Menu, v: string) => setMenu((m) => m.map((x, j) => (j === i ? { ...x, [k]: v } : x)));
  const mv = (i: number, by: number) => setMenu((m) => { const n = [...m]; [n[i], n[i + by]] = [n[i + by]!, n[i]!]; return n; });
  const radio = (val: string, title: string, text: string) => (
    <label className="ck bot-mode">
      <input type="radio" name="mode" value={val} checked={mode === val} onChange={() => setMode(val)} /> <span><b>{title}</b><small>{text}</small></span>
    </label>
  );
  return (
    <form
      id="sup-bot"
      className="sup-form"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = e.currentTarget;
        const texts: Texts = {};
        for (const k of Object.keys(d)) texts[k] = { en: ((f.elements.namedItem(`t_${k}_en`) as HTMLInputElement)?.value || "").trim(), ar: ((f.elements.namedItem(`t_${k}_ar`) as HTMLInputElement)?.value || "").trim() };
        const clean = menu.map((m) => ({ label: m.label.trim(), label_ar: (m.label_ar || "").trim(), action: m.action, answer: (m.answer || "").trim(), answer_ar: (m.answer_ar || "").trim() }));
        if ((await run(() => C.chatBotSave({ mode, fallback, ask_first: ask, menu: clean, bot_texts: texts } as never), "Assistant saved")).ok) await reload();
      }}
    >
      <fieldset>
        <legend>Who answers first</legend>
        {radio("menu", "Menu bot · free", "Numbered buttons (clients tap or type 1, 2, 3 …). Answers from your FAQ, knowledge base, catalog, runs and orders. No API key, no cost.")}
        {radio("ai", "Claude AI · paid per message", "Understands any question in English or Arabic. Needs the Claude API key and the support function (docs/SETUP.md, Phase 5).")}
        {radio("off", "Team only", "No bot. Every chat goes straight to the Support inbox.")}
        <label>
          When Claude AI is off duty or over budget
          <select name="fallback" value={fallback} onChange={(e) => setFallback(e.target.value)}>
            <option value="menu">The menu bot answers</option>
            <option value="off">The team answers</option>
          </select>
        </label>
        <label className="ck"><input type="checkbox" name="ask_first" checked={ask} onChange={(e) => setAsk(e.target.checked)} /> Menu bot: first ask the client “Talk to a human, or get instant answers?”</label>
      </fieldset>
      <fieldset>
        <legend>Menu buttons (the number is the order)</legend>
        <ol className="bot-menu">
          {menu.map((m, i) => (
            <li className="bot-row" key={i}>
              <div className="two">
                <label>Button {i + 1}<input value={m.label} maxLength={60} required onChange={(e) => set(i, "label", e.target.value)} /></label>
                <label>In Arabic (optional)<input value={m.label_ar || ""} maxLength={60} dir="rtl" onChange={(e) => set(i, "label_ar", e.target.value)} /></label>
              </div>
              <label>
                What it does
                <select value={m.action} onChange={(e) => set(i, "action", e.target.value)}>
                  {ACTIONS.map(([k, t]) => <option key={k} value={k}>{t}</option>)}
                </select>
              </label>
              <div className="two">
                <label>Answer<textarea rows={2} maxLength={2000} value={m.answer || ""} onChange={(e) => set(i, "answer", e.target.value)} /></label>
                <label>Answer in Arabic (optional)<textarea rows={2} maxLength={2000} dir="rtl" value={m.answer_ar || ""} onChange={(e) => set(i, "answer_ar", e.target.value)} /></label>
              </div>
              <div className="row">
                <button type="button" className={btn("ghost sm")} disabled={!i} aria-label={`Move button ${i + 1} up`} onClick={() => mv(i, -1)}>↑</button>
                <button type="button" className={btn("ghost sm")} disabled={i >= menu.length - 1} aria-label={`Move button ${i + 1} down`} onClick={() => mv(i, 1)}>↓</button>
                <button type="button" className={btn("ghost sm") + " danger"} onClick={() => setMenu((x) => x.filter((_, j) => j !== i))}>Remove</button>
              </div>
            </li>
          ))}
        </ol>
        {menu.length < 12 ? <button type="button" className={btn("ghost sm")} onClick={() => setMenu((m) => [...m, { label: "", action: "answer", answer: "" }])}>+ Add a button</button> : null}
        <p className="muted">
          Free text works too: the bot looks for the words in your FAQ, knowledge base and catalog, and recognises order codes. Handoff topics (below) always go to a human. After three misses in a row the chat goes to a human.
        </p>
      </fieldset>
      <details className="bot-texts">
        <summary>What the bot says (optional: leave empty to use the default)</summary>
        {Object.keys(d).map((k) => (
          <div className="two" key={k}>
            <label>{TEXT_NAMES[k] || k}<input name={`t_${k}_en`} defaultValue={bt[k]?.en || ""} placeholder={d[k]?.en || ""} maxLength={600} /></label>
            <label>In Arabic<input name={`t_${k}_ar`} defaultValue={bt[k]?.ar || ""} placeholder={d[k]?.ar || ""} maxLength={600} dir="rtl" /></label>
          </div>
        ))}
      </details>
      <button className={btn("primary")}>Save assistant</button>
    </form>
  );
}

function AgentForm({ s, reload }: { s: Settings; reload: () => Promise<unknown> }) {
  const v = (k: string) => String(s[k] ?? "");
  const pr = s.prices || {};
  return (
    <form
      id="sup-agent"
      className="sup-form"
      onSubmit={async (e) => {
        e.preventDefault();
        const x = Object.fromEntries(new FormData(e.currentTarget)) as Record<string, string>;
        const num = (k: string) => (x[k] === "" ? null : +x[k]!);
        const p = {
          model: x.model, effort: x.effort, agent_name: x.agent_name, avatar: x.avatar, welcome: x.welcome, tone: x.tone, instructions: x.instructions,
          handoff_topics: x.handoff_topics!.split("\n").map((t) => t.trim()).filter(Boolean), reply_time: x.reply_time, wait_minutes: num("wait_minutes"), max_discount: num("max_discount"),
          discount_code: x.discount_code, hours: x.hours, timezone: x.timezone, limit_thread: num("limit_thread"), limit_ip_hour: num("limit_ip_hour"), budget_usd: num("budget_usd"),
          prices: { "claude-haiku-5-5": { in: +x.p_h_in! || 0, out: +x.p_h_out! || 0 }, "claude-sonnet-5-5": { in: +x.p_s_in! || 0, out: +x.p_s_out! || 0 } },
        };
        if ((await run(() => C.chatSettingsSave(p as never), "Agent settings saved")).ok) await reload();
      }}
    >
      <fieldset>
        <legend>Name, welcome and Claude AI</legend>
        <div className="two">
          <label>Model<select name="model" defaultValue={s.model}><option value="claude-haiku-5-5">Claude Haiku 5.5 · low cost</option><option value="claude-sonnet-5-5">Claude Sonnet 5.5 · better answers</option></select></label>
          <label>Effort<select name="effort" defaultValue={s.effort}>{["low", "medium", "high"].map((x) => <option key={x}>{x}</option>)}</select></label>
        </div>
        <div className="two">
          <label>Name<input name="agent_name" defaultValue={v("agent_name")} maxLength={40} required /></label>
          <label>Avatar (an emoji, or an https:// picture link)<input name="avatar" defaultValue={v("avatar")} maxLength={500} /></label>
        </div>
        <label>Welcome message<textarea name="welcome" rows={2} maxLength={600} defaultValue={v("welcome")} /></label>
        <label>Tone<textarea name="tone" rows={2} maxLength={600} defaultValue={v("tone")} /></label>
        <label>Extra instructions<textarea name="instructions" rows={5} maxLength={6000} placeholder="e.g. Always mention our Discord for raid times." defaultValue={v("instructions")} /></label>
      </fieldset>
      <fieldset>
        <legend>Handoff to a human</legend>
        <label>Topics that always go to a human, one per line (English words match whole words; Arabic matches anywhere)<textarea name="handoff_topics" rows={5} defaultValue={(s.handoff_topics || []).join("\n")} /></label>
        <div className="two">
          <label>Usual reply time, shown after a handoff<input name="reply_time" defaultValue={v("reply_time")} maxLength={120} /></label>
          <label>Offer “leave a message” after (minutes without a reply)<input name="wait_minutes" type="number" min={1} max={240} defaultValue={v("wait_minutes")} /></label>
        </div>
      </fieldset>
      <fieldset>
        <legend>Discounts</legend>
        <div className="two">
          <label>Most the agent may mention (%; 0 = never talks about discounts)<input name="max_discount" type="number" min={0} max={90} defaultValue={v("max_discount")} /></label>
          <label>Code it may share (optional, from Discounts)<input name="discount_code" defaultValue={v("discount_code")} maxLength={40} /></label>
        </div>
      </fieldset>
      <fieldset>
        <legend>Working hours</legend>
        <label>When the AI answers, one per line like <code>Mon-Fri 10:00-22:00</code> or <code>Sat 20:00-02:00</code> (empty = always). Outside these hours chats go to the team.<textarea name="hours" rows={3} defaultValue={v("hours")} /></label>
        <label>Time zone (e.g. Africa/Cairo)<input name="timezone" defaultValue={v("timezone")} maxLength={60} /></label>
        <p className="muted">The AI is {s.in_hours ? <b>on duty</b> : <b>off duty</b>} right now.</p>
      </fieldset>
      <fieldset>
        <legend>Limits and budget</legend>
        <div className="two">
          <label>Client messages per chat<input name="limit_thread" type="number" min={5} max={1000} defaultValue={v("limit_thread")} /></label>
          <label>Messages per hour from one connection<input name="limit_ip_hour" type="number" min={5} max={2000} defaultValue={v("limit_ip_hour")} /></label>
        </div>
        <div className="two"><label>Monthly AI budget in USD (0 = AI off)<input name="budget_usd" type="number" min={0} step={1} defaultValue={v("budget_usd")} /></label><span /></div>
        <div className="two">
          <label>Haiku 5.5 price per million input tokens ($)<input name="p_h_in" type="number" min={0} step={0.01} defaultValue={pr["claude-haiku-5-5"]?.in ?? 0.1} /></label>
          <label>… per million output tokens ($)<input name="p_h_out" type="number" min={0} step={0.01} defaultValue={pr["claude-haiku-5-5"]?.out ?? 0.5} /></label>
        </div>
        <div className="two">
          <label>Sonnet 5.5 price per million input tokens ($)<input name="p_s_in" type="number" min={0} step={0.01} defaultValue={pr["claude-sonnet-5-5"]?.in ?? 2} /></label>
          <label>… per million output tokens ($)<input name="p_s_out" type="number" min={0} step={0.01} defaultValue={pr["claude-sonnet-5-5"]?.out ?? 10} /></label>
        </div>
      </fieldset>
      <button className={btn("primary")}>Save agent settings</button>
    </form>
  );
}

function Hook({ s, reload }: { s: Settings; reload: () => Promise<unknown> }) {
  return (
    <form
      id="sup-hook"
      className="sup-form"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
        const url = f.url!.value.trim();
        if ((await run(() => C.setSupportWebhook(url || (s.support_webhook ? null : ""), f.site!.value.trim()), "Discord settings saved")).ok) await reload();
      }}
    >
      <fieldset>
        <legend>Discord support channel</legend>
        <p className="muted">When a chat waits for a human we post a short note here (never what the client wrote). {s.support_webhook ? <b>A webhook is saved.</b> : "No webhook saved yet."}</p>
        <label>
          Webhook link (Discord → channel settings → Integrations → Webhooks → Copy URL). Leave empty and save to remove.
          <input name="url" type="password" autoComplete="off" placeholder={s.support_webhook ? "saved (type a new one to replace)" : "https://discord.com/api/webhooks/…"} />
        </label>
        <label>Your website link, for the “Open” link in the note<input name="site" defaultValue={s.site_url || ""} placeholder="https://…" autoComplete="off" /></label>
        <div className="row">
          <button className={btn("ghost")}>Save Discord settings</button>
          {s.support_webhook ? (
            <button type="button" className={btn("ghost") + " danger"} onClick={async () => (await run(() => C.setSupportWebhook("", null), "Webhook removed")).ok && (await reload())}>
              Remove webhook
            </button>
          ) : null}
        </div>
      </fieldset>
    </form>
  );
}
