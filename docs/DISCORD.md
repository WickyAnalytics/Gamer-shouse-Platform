# Discord: one post per order

With the bot on, every **paid** order is one post in your channel. The post changes by itself:

🟢 Paid, needs a booster → 👤 Booster found → 🛠️ In progress → 📸 Proof sent → ⏰ Waiting for the client → ✅ Done.
It also shows ⏳ Waiting for payment (marked unpaid again), 💸 Refunded, 🚫 Cancelled and ⚠️ Problem reported.

An unpaid order is not in Discord. The owner and the Orders admins see it in the website bell.
With the bot off, the team webhook posts once when an order is paid. A webhook post cannot be edited.

## Turn the bot on (once)

Never paste a token or secret in a chat or in GitHub. They go only into the Supabase and website pages named here.

1. **Discord Developer Portal** (https://discord.com/developers/applications) → your application, or **New Application**.
   - **General Information**: copy the **Public Key**.
   - **Bot** → **Reset Token** → copy the token. (If a bot already works with an older token, resetting stops the old one.)
2. **Supabase** → **Edge Functions** → **Secrets**. Add these three, if they are missing:
   - `DISCORD_BOT_TOKEN`: the token
   - `DISCORD_PUBLIC_KEY`: the public key
   - `SYNC_SECRET`: a long random text you make up (20 letters and numbers or more). Keep it for step 5.
3. Developer Portal → **General Information** → **Interactions Endpoint URL**: paste the address of the `discord` function
   (Supabase → Edge Functions → `discord` → copy the URL) → **Save**. Discord accepts it only if the public key is right.
4. Invite the bot: Developer Portal → **OAuth2** → **URL Generator** → tick `bot`, then **View Channels**, **Send Messages**,
   **Embed Links** and **Read Message History** → open the link → choose your server. If the orders channel is private, add the bot to it.
5. Website → **Admin** page → **Discord bot**: paste the function URL and the same `SYNC_SECRET` → **Turn the bot on**.
6. Website → **Teams and Discord**: paste the **Channel ID** (Discord → Settings → Advanced → Developer Mode on; then right
   click the channel → Copy Channel ID) → **Save channel**.
7. To use the buttons under a post, each admin links their own Discord: website → **My orders** → **Link Discord**.

Test with a test order: place it (nothing in Discord, the bell rings), mark it paid (one post), assign a booster (the same post changes).

If nothing appears: run `supabase/read_only/discord_check.sql` in the SQL Editor (it only reads and shows no secrets), then look at Supabase → Edge Functions → `discord` → **Logs**. `401` = the two secrets differ. `403` = the bot is not in the channel.
