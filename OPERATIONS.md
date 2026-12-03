# How the team works orders

**Order life cycle**
1. A customer adds services, enters name + Discord, chooses *pay before we start* or *pay after the work is done*, and sends the order. They get a code like `GH-3F9A27C1`.
2. The order is **Pending**. A message appears in your Discord orders channel.
3. A booster opens **Orders** (bottom bar or footer → Staff) and presses **Start work**. The order becomes **In progress** and is assigned to them.
4. When the job is done the booster presses **Mark completed**. Discord is updated and the customer's tracking page says the work is done.
5. An admin confirms money with **Mark paid** (the customer can pay first or after, so payment is separate from progress).
6. Completed orders can be **Archived**. They stay searchable under **Archive** and in **Export CSV**.

**Telling the customer** — open the order → **Details** → *Copy "job done" message*, paste it into Discord. The message includes their tracking link. The customer can also check status any time under **Track order**.

**Roles** — Booster: start/complete orders, internal notes. Admin/Owner: also payment, cancel, archive, reassign, delete, catalog, members.

**Custom requests** from the home page also become orders (no items, only the customer's description).

**Editing the catalog** (admins, signed in): every game page shows dashed buttons. *Add category*, *Add service*, *Import prices* (paste rows from Excel: Category, Service, Price, ETA, Notes), and Rename / Hide / Delete / ↑ ↓ on categories and services. Hidden items are only visible to staff.
Deleting a game keeps past orders (their details are saved inside the order).


## Marketplace: teams, choosing a team, who takes the order
**Teams** — owner: bottom bar → **Teams** (or the *Choose a team* section on the home page → **+ Add team**). Each team has a logo/emoji, one-line pitch, games, public Discord invite, its own Discord channel (webhook) and its own members (boosters/admins). Hide a team with *Show this team to clients* unticked.

**The client's side** — on the order form the client picks a team (only teams that play that game are listed) or leaves *No preference*. They can also open a team page (`#/team/<name>`) and press **Choose this team**.

**Discord message** (main channel, and the chosen team's channel too):
> 🆕 New order GH-XXXXXXXX · Pending
> **Sam** requested a service under the category **Gear Score Packages** from the game **Aion 2**.
> **Team:** Alpha Squad (chosen by the client, waiting for the team to accept)
> — or — **Team:** none chosen. The owner decides: take it or pass it to a team.

**Routing** (Orders page; the *Needs a team* counter shows what is waiting)
- Owner: **Take it** (your own team does it) or **Pass to team…** (pick any team). Order → Details → *Team doing this order* changes it later.
- A team that was chosen: sees the order with **Accept order** or **Pass back to the owner**. After accepting, its boosters **Start work → Mark completed**. A declined order goes back to the owner, with a Discord message.
- Teams only ever see orders requested from or assigned to them. Payment, cancel, archive and delete stay with the owner.

**Everything is editable** (owner, signed in): **Site & icons** (name, logo, *website icon*, colours, texts), **+ Game**, and on every game page *Edit game / Add category / Add service*. Games, categories and services each have an **icon** field (an emoji like 🗡️, or upload/paste an image).
