"use client";
import { create } from "zustand";
import { Modal } from "@/components/ui/Dialog";
import { btn } from "@/components/ui/Button";

// Promise-style dialogs for the staff screens (legacy openEditor()/openSections()… that resolved when closed).
// Several can be open at once, e.g. the team editor over the Teams list (the old site had two <dialog>s).
type Entry = {
  id: number;
  label: string;
  className?: string;
  render: (done: (v: unknown) => void) => React.ReactNode;
  done: (v: unknown) => void;
};
const useDialogs = create<{ list: Entry[] }>(() => ({ list: [] }));
let n = 0;

export function openDialog<T>(
  label: string,
  render: (done: (v: T | null) => void) => React.ReactNode,
  className?: string,
): Promise<T | null> {
  return new Promise((resolve) => {
    const id = ++n;
    let closed = false;
    const done = (v: unknown) => {
      if (closed) return;
      closed = true;
      useDialogs.setState((s) => ({ list: s.list.filter((e) => e.id !== id) }));
      resolve((v ?? null) as T | null);
    };
    useDialogs.setState((s) => ({
      list: [...s.list, { id, label, className, render: render as Entry["render"], done }],
    }));
  });
}

export function DialogHost() {
  const list = useDialogs((s) => s.list);
  return (
    <>
      {list.map((e) => (
        <Modal key={e.id} open label={e.label} className={e.className} onOpenChange={(o) => !o && e.done(null)}>
          {e.render(e.done)}
        </Modal>
      ))}
    </>
  );
}

/** A small form dialog with Cancel / Save (legacy trust.dialog): `onSubmit` gets the form values; an error stays in
 *  the dialog, success closes it. */
export function formDialog(
  label: string,
  body: React.ReactNode,
  onSubmit: (v: Record<string, string>, f: HTMLFormElement) => Promise<unknown>,
) {
  return openDialog<true>(label, (done) => <FormDialog body={body} onSubmit={onSubmit} done={done} />);
}
function FormDialog({
  body,
  onSubmit,
  done,
}: {
  body: React.ReactNode;
  onSubmit: (v: Record<string, string>, f: HTMLFormElement) => Promise<unknown>;
  done: (v: true | null) => void;
}) {
  return (
    <form
      className="dlg-form editor"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = e.currentTarget,
          b = f.querySelector<HTMLButtonElement>("button:not([type=button])")!,
          err = f.querySelector<HTMLElement>(".err")!;
        b.disabled = true;
        try {
          await onSubmit(Object.fromEntries(new FormData(f)) as Record<string, string>, f);
          done(true);
        } catch (er) {
          err.textContent = (er as Error).message || "Could not save";
          b.disabled = false;
        }
      }}
    >
      <div className="ed-body">{body}</div>
      <p className="err" role="alert" />
      <div className="row">
        <button type="button" className={btn("ghost")} data-close onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary")}>Save</button>
      </div>
    </form>
  );
}
