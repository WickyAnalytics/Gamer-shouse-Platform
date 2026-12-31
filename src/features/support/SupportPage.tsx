"use client";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { RoleGate } from "@/features/auth/RoleGate";
import { useTab } from "@/features/auth/use-tab";
import { routes } from "@/lib/routes";
import { Agent } from "./Agent";
import { Inbox } from "./Inbox";
import { Canned, KnowledgeBase, Transcripts } from "./Library";

const LABEL: Record<string, string> = { inbox: "Inbox", agent: "Agent settings", kb: "Knowledge base", canned: "Canned replies", data: "Transcripts" };
/** Support inbox, agent settings, knowledge base, canned replies and transcripts (legacy support.js; ?tab=&thread=). */
export function SupportPage() {
  const sp = useSearchParams();
  const { tab, tabs } = useTab("/support/", sp.get("tab"));
  const thread = sp.get("thread") ?? "";
  return (
    <RoleGate path={routes.support(tab, thread)} title="Support">
      <section className="wrap hub support" aria-labelledby="sup-h">
        <div className="hub-head">
          <div>
            <h1 id="sup-h">Support</h1>
            <p className="muted">Every conversation with the assistant and the team. The assistant stops as soon as someone takes over.</p>
          </div>
        </div>
        <nav className="seg roles-tabs" aria-label="Support sections">
          {tabs.map((k) => (
            <Link key={k} className={k === tab ? "on" : ""} aria-current={k === tab ? "page" : undefined} href={routes.support(k)}>{LABEL[k]}</Link>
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
    </RoleGate>
  );
}
