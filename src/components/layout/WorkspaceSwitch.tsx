"use client";
import { useRouter } from "next/navigation";
import { homeOfWorkspace, WORKSPACE } from "@/lib/access";
import { rememberWorkspace } from "@/lib/workspace";
import { useAuth } from "@/features/auth/store";
import type { Ctx } from "@/features/auth/use-ctx";

/** Client, Booster, Seller, Staff: only for people who have more than one. It changes the menu, not what they may do. */
export function WorkspaceSwitch({ ctx, onPick }: { ctx: Ctx; onPick?: () => void }) {
  const router = useRouter();
  const uid = useAuth((s) => s.session?.user.id);
  if (ctx.workspaces.length < 2) return null;
  return (
    <div className="ws-switch" role="group" aria-label="Workspace">
      {ctx.workspaces.map((w) => (
        <button
          key={w}
          type="button"
          data-ws={w}
          aria-pressed={ctx.ws === w}
          onClick={() => {
            rememberWorkspace(uid, w);
            onPick?.();
            router.push(homeOfWorkspace(w, ctx.me)!);
          }}
        >
          {WORKSPACE[w]}
        </button>
      ))}
    </div>
  );
}
