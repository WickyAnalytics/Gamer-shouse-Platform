"use client";
import { Fragment, useRef, useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { AdminIcon } from "@/components/ui/Media";
import { toast } from "@/components/ui/Toast";
import { color } from "@/lib/color";
import { isVideo } from "@/lib/url";
import { openDialog } from "@/features/admin/dialog-host";
import { uploadFile } from "@/features/admin/admin-writes";
import { SCHEMA, type EditKind, type Field } from "./schema";

// The schema-driven editor (legacy admin.openEditor): one dialog for every kind, fields from schema.ts.
// Resolves with the edited data, or null when cancelled. Competitor prices (lists.ref) go to the admin-only table.
export type Ref = { ref_price?: number | string | null; ref_note?: string | null };
export type EditorLists = { category?: string[]; ref?: Ref };
export type Data = Record<string, unknown>;
const asText = (v: unknown) => (v == null ? "" : String(v));
const asList = (v: unknown) => (Array.isArray(v) ? v.map(String) : []);

function MediaField({ f, v }: { f: Field; v: unknown }) {
  const [val, setVal] = useState(asText(v));
  const [st, setSt] = useState("");
  const id = "f_" + f.k,
    vid = isVideo(val);
  const onFile = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const input = e.currentTarget,
      file = input.files?.[0];
    if (!file) return;
    setSt("Uploading…");
    try {
      setVal(await uploadFile(file));
    } catch (err) {
      toast("Upload failed: " + (err as Error).message, true);
    }
    setSt("");
    input.value = "";
  };
  return (
    <div className="field" data-k={f.k} data-type={f.type}>
      <label htmlFor={id}>{f.label}</label>
      <div className="up">
        <input
          id={id}
          value={val}
          onChange={(e) => setVal(e.target.value)}
          placeholder={f.type === "icon" ? "Emoji (🎮) or an image link, or upload" : "Paste a link, or upload"}
        />
        <label className={btn("ghost sm")}>
          Upload
          <input
            type="file"
            hidden
            accept={f.type === "media" ? "image/*,video/mp4,video/webm" : "image/*"}
            onChange={onFile}
          />
        </label>
      </div>
      {f.type === "icon" ? (
        <>
          <span className="prev-ic">
            <AdminIcon value={val} className="big" />
          </span>
          <small className="ust">{st}</small>
        </>
      ) : (
        <>
          {/* eslint-disable-next-line @next/next/no-img-element -- live preview of any pasted or uploaded link */}
          <img className="prev" src={vid || !val ? undefined : val} alt="" hidden={!val || vid} />
          <small className="ust">{st || (vid ? "Video: plays muted on a loop" : "")}</small>
        </>
      )}
    </div>
  );
}

function FieldView({ f, v, lists }: { f: Field; v: unknown; lists: EditorLists }) {
  const id = "f_" + f.k;
  const L = (inner: React.ReactNode) => (
    <div className="field" data-k={f.k} data-type={f.type}>
      <label htmlFor={id}>{f.label}</label>
      {inner}
    </div>
  );
  switch (f.type) {
    case "textarea":
      return L(<textarea id={id} rows={f.rows || 3} defaultValue={asText(v)} />);
    case "lines":
      return L(<textarea id={id} rows={f.rows || 4} defaultValue={asList(v).join("\n")} />);
    case "tags":
      return L(<input id={id} defaultValue={asList(v).join(", ")} />);
    case "bool":
      return (
        <div className="field check" data-k={f.k} data-type="bool">
          <label>
            <input type="checkbox" defaultChecked={!!v} /> {f.label}
          </label>
        </div>
      );
    case "select":
      return L(
        <select id={id} defaultValue={asText(v) || f.options![0]}>
          {f.options!.map((o) => (
            <option key={o}>{o}</option>
          ))}
        </select>,
      );
    case "color":
      return L(<input id={id} type="color" defaultValue={color(v, f.dflt)} className="clr" />);
    case "image":
    case "media":
    case "icon":
      return <MediaField f={f} v={v} />;
    default:
      return L(
        <>
          <input id={id} defaultValue={asText(v)} required={f.req} list={f.list ? `dl_${f.list}` : undefined} />
          {f.list ? (
            <datalist id={`dl_${f.list}`}>
              {((lists as Record<string, unknown>)[f.list] as string[] | undefined)?.map((o) => (
                <option key={o} value={o} />
              ))}
            </datalist>
          ) : null}
        </>,
      );
  }
}

// competitor price: stored in the admin-only table (item_private), never in the public service row
function RefBlock({ r }: { r: Ref }) {
  const [msg, setMsg] = useState("");
  const use = (e: React.MouseEvent<HTMLButtonElement>) => {
    const f = e.currentTarget.closest("form")!;
    const ref = parseFloat(f.querySelector<HTMLInputElement>("#ref_price")!.value),
      pc = parseFloat(f.querySelector<HTMLInputElement>("#ref_pct")!.value) || 0,
      out = f.querySelector<HTMLInputElement>("#f_price")!;
    if (!(ref > 0)) return setMsg("Type the competitor price first.");
    out.value = String(Math.round(ref * (1 - pc / 100) * 100) / 100);
    setMsg(`Price set to $${out.value}. Save to keep it.`);
    out.focus();
  };
  return (
    <div className="ref-box" role="group" aria-labelledby="ref_h">
      <p id="ref_h">
        <b>Competitor price</b> <small className="muted">only admins with the Catalog permission see this</small>
      </p>
      <div className="ref-row">
        <label>
          ${" "}
          <input
            id="ref_price"
            inputMode="decimal"
            defaultValue={asText(r.ref_price)}
            aria-label="Competitor price in USD"
            size={8}
          />
        </label>
        <span>
          Use −
          <input
            id="ref_pct"
            type="number"
            min={0}
            max={90}
            step={1}
            defaultValue={10}
            aria-label="Percent below the competitor price"
            size={3}
          />
          % of this
        </span>
        <button type="button" className={btn("ghost sm")} data-ref-use onClick={use}>
          Set our price
        </button>
      </div>
      <label className="ref-note">
        Private note{" "}
        <input id="ref_note" defaultValue={r.ref_note || ""} placeholder="e.g. their price for Heroic, EU" />
      </label>
      <p className="muted" id="ref_msg" role="status" aria-live="polite">
        {msg}
      </p>
    </div>
  );
}

/** Reads a legacy-style form: every `.field` by its data-k / data-type. */
export function readFields(f: HTMLElement): Data {
  const out: Data = {};
  for (const fd of f.querySelectorAll<HTMLElement>(".field")) {
    const k = fd.dataset.k!,
      t = fd.dataset.type,
      first = fd.querySelector<HTMLInputElement>("input,textarea,select")!;
    out[k] =
      t === "bool"
        ? first.checked
        : t === "lines"
          ? first.value
              .split("\n")
              .map((s) => s.trim())
              .filter(Boolean)
          : t === "tags"
            ? first.value
                .split(",")
                .map((s) => s.trim())
                .filter(Boolean)
            : first.value.trim();
  }
  return out;
}

function EditorForm({
  kind,
  data,
  isNew,
  lists,
  done,
}: {
  kind: EditKind;
  data: Data;
  isNew: boolean;
  lists: EditorLists;
  done: (v: Data | null) => void;
}) {
  const S = SCHEMA[kind];
  const err = useRef<HTMLParagraphElement>(null);
  const submit = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const f = e.currentTarget,
      out: Data = {};
    if (lists.ref) {
      const v = f.querySelector<HTMLInputElement>("#ref_price")!.value.trim(),
        n = parseFloat(v);
      if (v && !(n >= 0)) {
        if (err.current) err.current.textContent = "Competitor price must be a number.";
        return;
      }
      out._ref = { ref_price: v ? n : null, ref_note: f.querySelector<HTMLInputElement>("#ref_note")!.value.trim() };
    }
    done({ ...data, ...out, ...readFields(f) });
  };
  return (
    <form className="dlg-form editor" onSubmit={submit}>
      <div className="ed-head">
        <ModalTitle asChild>
          <h3>
            {isNew ? "Add" : "Edit"} {S.label.toLowerCase()}
          </h3>
        </ModalTitle>
        <button type="button" className="x" data-cancel aria-label="Close" onClick={() => done(null)}>
          ×
        </button>
      </div>
      <div className="ed-body">
        {S.fields.map((f) => (
          <Fragment key={f.k}>
            <FieldView f={f} v={data[f.k]} lists={lists} />
            {f.k === "price" && lists.ref ? <RefBlock r={lists.ref} /> : null}
          </Fragment>
        ))}
      </div>
      <p className="err" id="ed-err" role="alert" ref={err} />
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary")} type="submit">
          Save
        </button>
      </div>
    </form>
  );
}

export function openEditor(kind: EditKind, data: Data = {}, isNew = false, lists: EditorLists = {}) {
  return openDialog<Data>(`${isNew ? "Add" : "Edit"} ${SCHEMA[kind].label.toLowerCase()}`, (done) => (
    <EditorForm kind={kind} data={data} isNew={isNew} lists={lists} done={done} />
  ));
}
