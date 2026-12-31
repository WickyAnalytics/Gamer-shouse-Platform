// The Discord bot (Edge Function) with 50_discord_one_post_and_ranks.sql: nothing for an unpaid order, then one post, edited.
import { describe, expect, it } from "vitest";
// @ts-expect-error plain JS that also runs in the Edge Function
import { makeHandler } from "../../supabase/functions/discord/core.js";

const ID = "00000000-0000-0000-0000-000000000001";
const order = { order_id: ID, status: "pending", payment: "unpaid", archived: false, has_team: true, channel_id: null as string | null, sent_channel_id: null as string | null, message_id: null as string | null, message: { embeds: [{ title: "x" }] } };

function setup() {
  const o = structuredClone(order), discord: string[] = [];
  const res = (v: unknown) => new Response(JSON.stringify(v), { status: 200 });
  const fetchFn = async (url: string, init: { method: string; body?: string }) => {
    const b = init.body ? JSON.parse(init.body) : {};
    if (url.includes("discord_order_payload")) return res(o);
    if (url.includes("discord_claim_message")) return ((o.message_id = "pending:1"), res(true));
    if (url.includes("discord_store_message")) return ((o.message_id = b.p_message || null), (o.sent_channel_id = b.p_channel || null), res(null));
    discord.push(init.method);
    return res({ id: "999" });
  };
  const handle = makeHandler({ SUPABASE_URL: "https://db.test", SUPABASE_SERVICE_ROLE_KEY: "k", DISCORD_BOT_TOKEN: "t", SYNC_SECRET: "s" }, fetchFn);
  const upsert = () => handle(new Request("https://fn.test", { method: "POST", headers: { "x-sync-secret": "s" }, body: JSON.stringify({ op: "upsert", order_id: ID }) }));
  return { o, discord, upsert };
}

describe("Discord bot", () => {
  it("skips an unpaid order, posts once when it is paid, then edits that post", async () => {
    const { o, discord, upsert } = setup();
    expect((await upsert()).status).toBe(200);
    expect(discord).toEqual([]);
    Object.assign(o, { payment: "paid", channel_id: "123" });
    await upsert();
    Object.assign(o, { status: "in_progress" });
    await upsert();
    Object.assign(o, { payment: "unpaid" });
    await upsert();
    expect(discord).toEqual(["POST", "PATCH", "PATCH"]);
  });
});
