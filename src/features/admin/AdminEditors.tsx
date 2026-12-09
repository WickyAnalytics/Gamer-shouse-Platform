"use client";
import { useEffect, useRef } from "react";
import { useRouter } from "next/navigation";
import { toast } from "@/components/ui/Toast";
import { openCatalogImport } from "@/features/catalog/tools/CatalogImport";
import { openBulkEdit } from "@/features/catalog/tools/BulkEdit";
import { loadRefs } from "@/lib/supabase/table-reads";
import { routes } from "@/lib/routes";
import {
  saveTeam,
  deleteTeam,
  discordStatus,
  setTeamCode,
  setTeamChannel,
  webhookStatus,
  updateTeam,
  setWebhook,
  testDiscord,
  addMember,
  removeMember,
  type TeamInput,
} from "@/lib/supabase/rpc/teams";
import { openTeamDialog, type DiscordStatus, type Member, type TeamInfo } from "@/features/orders/dashboard/TeamDialog";
import { saveRun, deleteRun } from "@/lib/supabase/rpc/runs";
import { reviewFeature, reviewReply, setBoosterVisible } from "@/lib/supabase/rpc/trust";
import { supabase } from "@/lib/supabase/client";
import { loadMembers, loadRef } from "@/lib/supabase/table-reads";
import { can, useAuth } from "@/features/auth/store";
import { catRows, categoryNames, rowsOf, slugify } from "@/features/catalog/lib/catalog";
import type { ItemRow, ServiceRow } from "@/features/catalog/types";
import { seedImportRows } from "@/features/catalog/load";
import { useReloadStore, useStore, type Store } from "@/features/catalog/use-store";
import { openEditor, type Data, type EditorLists, type Ref } from "@/features/catalog/editor/ItemEditor";
import type { EditKind } from "@/features/catalog/editor/schema";
import { HOME_SECTIONS, homeOrder } from "@/features/homepage/lib/sections";
import { openRunEditor } from "@/features/runs/RunEditor";
import { useRefreshRuns } from "@/features/runs/use-runs";
import type { Run } from "@/features/runs/lib/runs";
import { DialogHost, formDialog } from "./dialog-host";
import { openDiscounts, openImport, openSections, openTeamsManager, type TeamAct } from "./StorefrontDialogs";
import { bulkInsert, createItem, deleteItem, deleteItems, saveRef, updateItem } from "./admin-writes";
import { useAdminActions, type AdminAction, type ItemAct } from "./actions";

// The storefront editors (legacy app.js act() and its helpers). Loaded only for editors (see AdminLoader), it
// registers the handlers the editor buttons on public pages call. The database checks every save again.

type Row = ItemRow & { id: string; sort_order: number; visible: boolean };
const guard = async (fn: () => Promise<unknown>) => {
  try {
    await fn();
  } catch (e) {
    toast((e as Error).message || String(e), true);
  }
};
const nextOrder = (list: Array<{ sort_order: number }>) => Math.max(-1, ...list.map((r) => r.sort_order)) + 1;
/** The game of the page on screen (legacy curGame): /game/<slug>/ or the game of /service/<id>/. */
function curGameSlug(st: Store | undefined) {
  const base = process.env.NEXT_PUBLIC_BASE_PATH ?? "";
  const seg = location.pathname
    .slice(location.pathname.startsWith(base) ? base.length : 0)
    .split("/")
    .filter(Boolean)
    .map(decodeURIComponent);
  if (seg[0] === "game") return seg[1] ?? "";
  if (seg[0] === "service")
    return String(rowsOf({ items: st?.catalog.items ?? [] }, "service").find((r) => r.id === seg[1])?.data.game ?? "");
  return "";
}

export default function AdminEditors() {
  const store = useStore().data;
  const reload = useReloadStore();
  const refreshRuns = useRefreshRuns();
  const router = useRouter();
  const ref = useRef(store);
  useEffect(() => {
    ref.current = store;
  }, [store]);

  useEffect(() => {
    const st = () => ref.current!;
    const items = () => (st()?.catalog.items ?? []) as Row[];
    const rows = <K extends ItemRow["kind"]>(k: K) => items().filter((r) => r.kind === k);
    const gameServices = (slug: string) => rows("service").filter((r) => (r as ServiceRow).data.game === slug);
    const gameCats = (slug: string) => catRows({ items: items() }, slug) as Row[];
    const game = (idOrSlug?: unknown) => {
      const s = idOrSlug ?? curGameSlug(st());
      return rows("game").find((g) => g.id === s || (g.data as { slug?: string }).slug === s);
    };
    const findRow = (id: string) => items().find((r) => r.id === id);
    const hasSiteRow = () => !!st()?.catalog.site.id && !String(st()?.catalog.site.id).startsWith("seed");
    const done = async () => {
      await reload();
    };
    async function createMissingCategories(slug: string, names: string[]) {
      const known = new Set(gameCats(slug).map((r) => (r.data as { name?: string }).name));
      const fresh = [...new Set(names)].filter((n) => n && !known.has(n));
      if (!fresh.length) return;
      let n = nextOrder(gameCats(slug));
      await bulkInsert(fresh.map((name) => ({ kind: "category", data: { game: slug, name }, sort_order: n++ })));
    }
    const saveSite = async (d: Data) => {
      const s = st().catalog.site;
      if (hasSiteRow()) await updateItem(s.id, { data: d as never });
      else await createItem("site", d, 0);
    };
    async function teamAction(kind: TeamAct, tid?: string) {
      const cur = (st()?.teams ?? []).find((t) => t.id === tid);
      if (kind === "add-team" || kind === "edit-team") {
        const d = await openEditor("team", cur ? { ...cur } : { listed: true, games: [] }, !cur);
        if (!d) return;
        return guard(async () => {
          await saveTeam(cur?.id ?? null, d as unknown as TeamInput);
          await done();
          toast("Team saved");
        });
      }
      if (kind === "team-settings" && cur) return useAdminActions.getState().handlers.team?.(cur.id);
      if (
        kind === "del-team" &&
        cur &&
        confirm(`Delete the team “${cur.name}”? Its orders are kept and go back to “no team yet”.`)
      )
        return guard(async () => {
          await deleteTeam(cur.id);
          if (location.pathname.includes("/team/")) router.push(routes.home());
          await done();
          toast("Team deleted");
        });
    }
    const runTeams = () => {
      const a = useAuth.getState(),
        teams = st()?.teams ?? [];
      return can(a, "catalog") || a.isPlatform
        ? teams
        : teams.filter((t) => a.memberships.some((m) => m.team_id === t.id && ["owner", "admin"].includes(m.role)));
    };
    async function editRun(run: Run | null, gameSlug = "") {
      const res = await openRunEditor({ items: items() }, run, { game: gameSlug, teams: runTeams() });
      if (!res) return;
      return guard(async () => {
        if ("del" in res) await deleteRun(res.del);
        else await saveRun(res.p as never, res.weeks);
        await refreshRuns();
        toast("del" in res ? "Run deleted" : "Run saved");
      });
    }
    async function editRow(row: Row) {
      const lists: EditorLists =
        row.kind === "service"
          ? { category: categoryNames({ items: items() }, String((row.data as { game?: string }).game), true) }
          : {};
      if (row.kind === "service" && can(useAuth.getState(), "catalog"))
        lists.ref = ((await loadRef(supabase(), row.id).catch(() => ({}))) ?? {}) as Ref;
      const d = await openEditor(row.kind as EditKind, row.data as Data, false, lists);
      if (!d) return;
      const r = d._ref as Ref | undefined;
      delete d._ref;
      await guard(async () => {
        const rd = row.data as { name?: string; game?: string };
        if (row.kind === "category" && d.name !== rd.name)
          await Promise.all(
            gameServices(String(rd.game))
              .filter((s) => (s.data as { category?: string }).category === rd.name)
              .map((s) => updateItem(s.id, { data: { ...(s.data as object), category: d.name } as never })),
          );
        if (row.kind === "service") await createMissingCategories(String(rd.game), [String(d.category)]);
        await updateItem(row.id, { data: d as never });
        if (r) await saveRef(row.id, r as { ref_price?: number | null; ref_note?: string | null });
        await done();
        toast("Saved");
      });
    }

    const h: Partial<Record<AdminAction, (arg?: unknown) => Promise<void> | void>> = {
      "edit-site": async () => {
        const d = await openEditor("site", st().catalog.site.data as Data);
        if (d)
          await guard(async () => {
            await saveSite(d);
            await done();
            toast("Saved");
          });
      },
      "home-sections": async () => {
        const s = st().catalog.site;
        const order = await openSections(homeOrder(s.data), HOME_SECTIONS);
        if (!order) return;
        await guard(async () => {
          await saveSite({ ...(s.data as Data), home_sections: order });
          await done();
          toast("Homepage saved");
        });
      },
      "import-catalog": () => {
        void openCatalogImport(useAuth.getState().team?.slug, done);
      },
      grid: async (slug) => {
        const g = game(slug);
        if (!g) return;
        const gs = (g.data as { slug: string }).slug;
        const svcs = (gameServices(gs) as ServiceRow[])
          .slice()
          .sort((a, b) => String(a.data.category || "").localeCompare(String(b.data.category || "")) || a.sort_order - b.sort_order);
        if (!svcs.length) return void toast("This game has no services yet. Add or import some first.", true);
        const refs = Object.fromEntries(
          ((await loadRefs(supabase(), svcs.map((r) => r.id)).catch(() => [])) as { item_id: string; ref_price: number | null }[]).map((x) => [x.item_id, x]),
        );
        await openBulkEdit({
          gameName: String((g.data as { name?: string }).name ?? gs),
          cats: categoryNames({ items: items() }, gs, true),
          rows: svcs.map((r) => ({
            id: r.id,
            title: String(r.data.title ?? ""),
            category: String(r.data.category ?? ""),
            price: String(r.data.price ?? ""),
            eta: String((r.data as { eta?: unknown }).eta ?? ""),
            badge: String((r.data as { badge?: unknown }).badge ?? ""),
            visible: !!r.visible,
            ref_price: refs[r.id]?.ref_price != null ? String(refs[r.id]!.ref_price) : "",
          })),
          ensureCats: (names) => createMissingCategories(gs, names),
          done,
        });
      },
      "import-starter": () =>
        guard(async () => {
          const r = seedImportRows();
          await bulkInsert(hasSiteRow() ? r.filter((x) => x.kind !== "site") : r); // one site row per team already exists
          await done();
          toast("Starter content imported");
        }),
      team: async (arg) => {
        const auth = useAuth.getState();
        const t =
          (st()?.teams ?? []).find((x) => x.id === (arg ?? auth.team?.id)) ??
          (auth.team ? { ...auth.team, is_host: true } : null);
        if (!t) return;
        await guard(async () => {
          const mine = async () =>
            ((await loadMembers(supabase())) as Member[]).filter(
              (m) => (m as Member & { team_id: string }).team_id === t.id,
            );
          const [all, hook, ds] = await Promise.all([
            mine(),
            webhookStatus(t.id) as Promise<string | null>,
            discordStatus(t.id).catch(() => null) as Promise<DiscordStatus>,
          ]);
          await openTeamDialog({ ...t } as TeamInfo, all, hook, auth.session?.user.id ?? "", ds, {
            status: () => discordStatus(t.id) as Promise<DiscordStatus>,
            setCode: (c) => setTeamCode(c, t.id),
            setChannel: (c) => setTeamChannel(c, t.id),
            members: mine,
            hookStatus: () => webhookStatus(t.id) as Promise<string | null>,
            saveTeam: async (n, u) => {
              await updateTeam(n, u, t.id);
              await useAuth.getState().loadTeam();
            },
            setHook: (u) => setWebhook(u, t.id),
            test: () => testDiscord(t.id),
            addMember: (e, r, n) => addMember(e, r, n, t.id),
            removeMember: (u) => removeMember(u, t.id),
          });
          await done();
        });
      },
      discounts: () => void openDiscounts(),
      teams: () => void openTeamsManager(teamAction),
      "add-team": () => teamAction("add-team"),
      "edit-team": (id) => teamAction("edit-team", id as string),
      "team-settings": (id) => teamAction("team-settings", id as string),
      "del-team": (id) => teamAction("del-team", id as string),
      "add-category": async (slug) => {
        const g = game(slug);
        if (!g) return;
        const gs = (g.data as { slug: string }).slug;
        const d = await openEditor("category", { game: gs }, true);
        if (!d) return;
        await guard(async () => {
          await createItem("category", d, nextOrder(gameCats(gs)));
          await done();
          toast("Category added");
        });
      },
      add: async (kind) => addItem(String(kind), ""),
      "add-game": async () => addItem("game", ""),
      "add-in-cat": async (cat) => addItem("service", String(cat)),
      "edit-game": async (id) => {
        const g = game(id);
        if (!g) return;
        const d = await openEditor("game", g.data as Data);
        if (d)
          await guard(async () => {
            await updateItem(g.id, { data: d as never });
            await done();
            toast("Saved");
          });
      },
      "edit-service": async (id) => {
        const r = findRow(String(id));
        if (r) await editRow(r);
      },
      "hide-game": (id) => {
        const g = game(id);
        if (!g) return;
        return guard(async () => {
          await updateItem(g.id, { visible: !g.visible });
          await done();
          toast(g.visible ? "Hidden from public" : "Now public");
        });
      },
      "del-game": async (id) => {
        const g = game(id);
        if (!g) return;
        const d = g.data as { name: string; slug: string };
        if (
          !confirm(
            `Delete “${d.name}” with all its categories and services? This cannot be undone.\n(Existing orders are kept.)`,
          )
        )
          return;
        await guard(async () => {
          await deleteItems([...gameServices(d.slug), ...gameCats(d.slug)].map((r) => r.id));
          await deleteItem(g.id);
          router.push(routes.home());
          await done();
          toast("Game deleted");
        });
      },
      "import-prices": async (slug) => {
        const g = game(slug);
        if (!g) return;
        const d = g.data as { name: string; slug: string };
        const list = await openImport(d.name);
        if (!list) return;
        await guard(async () => {
          await createMissingCategories(
            d.slug,
            list.map((r) => r.category),
          );
          let n = nextOrder(gameServices(d.slug));
          await bulkInsert(list.map((x) => ({ kind: "service", data: { ...x, game: d.slug }, sort_order: n++ })));
          await done();
          toast(`${list.length} services imported`);
        });
      },
      "cat-up": (id) => moveCat(String(id), -1),
      "cat-down": (id) => moveCat(String(id), 1),
      "run-new": (g) => editRun(null, String(g ?? "")),
      "run-edit": (id) => {
        const run = ((st()?.runs ?? []) as unknown as Run[]).find((x) => x.id === id);
        if (run) return editRun(run);
      },
      "tr-feature": async (a) => {
        const { id, on, done: after } = a as { id: string; on: boolean; done?: () => void };
        await guard(async () => {
          await reviewFeature(id, "team", on);
          toast(on ? "Highlighted" : "Highlight removed");
          after?.();
        });
      },
      "tr-reply": async (a) => {
        const { id, reply, done: after } = a as { id: string; reply?: string | null; done?: () => void };
        await formDialog(
          "Public reply",
          <>
            <h3>Public reply</h3>
            <p className="muted">Shown under the review. Leave it empty to remove your reply.</p>
            <label>
              Reply
              <textarea name="reply" rows={4} maxLength={1000} dir="auto" defaultValue={reply || ""} />
            </label>
          </>,
          async (x) => {
            await reviewReply(id, x.reply ?? "");
            toast("Reply saved");
            after?.();
          },
        );
      },
      "hide-booster": async (a) => {
        const { slug, on, done: after } = a as { slug: string; on: boolean; done?: () => void };
        await guard(async () => {
          await setBoosterVisible(slug, on);
          toast("Saved");
          after?.();
        });
      },
    };

    async function addItem(kind: string, cat: string) {
      let base: Data = {},
        lists: EditorLists = {};
      const g = game();
      const gs = (g?.data as { slug?: string } | undefined)?.slug ?? "";
      if (kind === "service") {
        if (!g) return;
        base = { game: gs, includes: [], category: cat };
        lists = {
          category: categoryNames({ items: items() }, gs, true),
          ...(can(useAuth.getState(), "catalog") ? { ref: {} } : {}),
        };
      }
      if (kind === "game") base = { status: "Live", accent: "#7fb2ff" };
      const d = await openEditor(kind as EditKind, base, true, lists);
      if (!d) return;
      await guard(async () => {
        if (kind === "game") {
          let slug = slugify(d.name),
            n = 2;
          while (rows("game").some((x) => (x.data as { slug?: string }).slug === slug))
            slug = slugify(d.name) + "-" + n++;
          await createItem("game", { ...d, slug }, nextOrder(rows("game")));
          await done();
          router.push(routes.game(slug));
          toast("Game added. Add categories and services, or import a price list.");
        } else if (kind === "service") {
          await createMissingCategories(gs, [String(d.category)]);
          const sib = gameServices(gs).filter((r) => (r.data as { category?: string }).category === d.category);
          const r = d._ref as Ref | undefined;
          delete d._ref;
          const row = (await createItem("service", d, nextOrder(sib))) as { id: string } | undefined;
          if (r && row) await saveRef(row.id, r as { ref_price?: number | null; ref_note?: string | null });
          await done();
          toast("Service added");
        } else {
          await createItem(kind, d, nextOrder(rows(kind as ItemRow["kind"])));
          await done();
          toast("Added");
        }
      });
    }
    async function moveCat(id: string, d: number) {
      const g = game();
      if (!g) return;
      await guard(async () => {
        const list = gameCats((g.data as { slug: string }).slug).sort((x, y) => x.sort_order - y.sort_order),
          i = list.findIndex((r) => r.id === id),
          j = i + d;
        if (i < 0 || j < 0 || j >= list.length) return;
        [list[i], list[j]] = [list[j]!, list[i]!];
        await Promise.all(list.map((r, n) => (r.sort_order !== n ? updateItem(r.id, { sort_order: n }) : null)));
        await done();
      });
    }
    // ↑ ↓ Hide Edit Delete on a row (legacy act() for rows)
    const item = async (a: ItemAct, r0: { id: string }) => {
      const row = findRow(r0.id);
      if (!row) return;
      const rd = row.data as {
        game?: string;
        category?: string;
        name?: string;
        title?: string;
        question?: string;
        author?: string;
      };
      if (a === "edit") return editRow(row);
      if (a === "hide")
        return guard(async () => {
          await updateItem(row.id, { visible: !row.visible });
          await done();
          toast(row.visible ? "Hidden from public" : "Now public");
        });
      if (a === "del") {
        const svcs =
          row.kind === "category"
            ? gameServices(String(rd.game)).filter(
                (s) => ((s.data as { category?: string }).category || "Other") === rd.name,
              )
            : [];
        const label = rd.title || rd.name || rd.question || rd.author || "this item";
        if (
          confirm(`Delete “${label}”${svcs.length ? ` and its ${svcs.length} services` : ""}? This cannot be undone.`)
        )
          await guard(async () => {
            await deleteItems(svcs.map((s) => s.id));
            await deleteItem(row.id);
            await done();
            toast("Deleted");
          });
        return;
      }
      // up / down
      await guard(async () => {
        const list =
          row.kind === "service"
            ? gameServices(String(rd.game)).filter(
                (r) => ((r.data as { category?: string }).category || "Other") === (rd.category || "Other"),
              )
            : rows(row.kind);
        const i = list.indexOf(row),
          j = a === "up" ? i - 1 : i + 1;
        if (j < 0 || j >= list.length) return;
        const a1 = row.sort_order,
          b1 = list[j]!.sort_order;
        if (a1 === b1) {
          [list[i], list[j]] = [list[j]!, list[i]!];
          const base = Math.min(...list.map((r) => r.sort_order));
          await Promise.all(list.map((r, n) => updateItem(r.id, { sort_order: base + n })));
        } else await Promise.all([updateItem(row.id, { sort_order: b1 }), updateItem(list[j]!.id, { sort_order: a1 })]);
        await done();
      });
    };
    useAdminActions.getState().register(h, item);
  }, [reload, refreshRuns, router]);

  return <DialogHost />;
}
