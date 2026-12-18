import { call } from "../rpc";

// 31_notifications.sql: the bell. A message is written by the database when an order changes; nobody writes one directly.
export type Notice = {
  id: string;
  kind: string;
  title: string;
  body: string | null;
  /** an in-site path such as /jobs/ or /track/?code=… */
  link: string | null;
  created_at: string;
  read: boolean;
};
export type MyNotifications = { unread: number; items: Notice[] };

export const myNotifications = (limit = 30) =>
  call<"my_notifications", MyNotifications>("my_notifications", { p_limit: limit });
/** Marks the given messages read; with no ids, all of the caller's messages. Returns how many changed. */
export const notificationsRead = (ids?: string[]) =>
  call<"notifications_read", number>("notifications_read", ids?.length ? { p_ids: ids } : {});
