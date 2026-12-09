"use client";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { StaffGate } from "@/features/admin/StaffGate";
import { can, useAuth } from "@/features/auth/store";
import { routes } from "@/lib/routes";
import { Agent } from "./Agent";
import { Inbox } from "./Inbox";
import { Canned, KnowledgeBase, Transcripts } from "./Library";

const TABS: [string, string, string][] = [
  ["inbox", "Inbox", "chat"], ["agent", "Agent settings", "ai_agent"], ["kb", "Knowledge base", "ai_agent"], ["canned", "Canned replies", "chat"], ["data", "Transcripts", "chat"],
];
/** Support inbox, agent settings, knowledge base, canned replies and transcripts (legacy support.js; ?tab=&thread=). */
export function SupportPage() {
  const auth = useAuth();
  const sp = useSearchParams();
  const tabs = TABS.filter((t) => can(auth, t[2]));
  const want = sp.get("tab") ?? "";
  const tab = tabs.some((t) => t[0] === want) ? want : (tabs[0]?.[0] ?? "inbox");
  const thread = sp.get("thread") ?? "";
  return (
    <StaffGate ok={tabs.length > 0} title="Support" signedOutText="Sign in first." text="You need the Chat or AI agent permission. Ask the owner (Team & roles).">
      <section className="wrap hub support" aria-labelledby="sup-h">
        <div className="hub-head">
          <div>
            <h1 id="sup-h">Support</h1>
            <p className="muted">Every conversation with the assistant and the team. The assistant stops as soon as someone takes over.</p>
          </div>
        </div>
        <nav className="seg roles-tabs" aria-label="Support sections">
          {tabs.map(([k, l]) => (
            <Link key={k} className={k === tab ? "on" : ""} aria-current={k === tab ? "page" : undefined} href={routes.support(k)}>{l}</Link>
          ))}
        </nav>
        <div id="sup-body">
          {tab === "inbox" ? <Inbox thread={thread} /> : null}
          {tab === "agent" ? <Agent /> : null}
          {tab === "kb" ? <KnowledgeBase /> : null}
          {tab === "canned" ? <Canned /> : null}
          {tab === "data" ? <Transcripts /> : null}
        </div>
      </section>
    </StaffGate>
  );
}
