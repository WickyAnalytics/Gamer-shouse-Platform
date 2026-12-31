/** 46: the owner may decide about an order they are part of, but only with a written reason. The database asks for it
 *  ("write the reason …"); this shows the question once and sends the action again with the answer. */
export async function withOwnReason<T>(fn: (reason?: string) => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    const m = (e as Error).message;
    if (!/write the reason/i.test(m)) throw e;
    const why = window.prompt(`${m}\n\nYour reason (it is saved in the order history):`)?.trim();
    if (!why) throw new Error("Cancelled. Nothing was changed.");
    return fn(why);
  }
}
