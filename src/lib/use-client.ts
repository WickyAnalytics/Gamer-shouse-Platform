"use client";
import { useSyncExternalStore } from "react";

const noop = () => () => {};
/** A value only the browser knows (time zone, …): `fallback` while pre-rendering and hydrating, then the real one. */
export const useClientValue = <T,>(get: () => T, fallback: T): T => useSyncExternalStore(noop, get, () => fallback);
