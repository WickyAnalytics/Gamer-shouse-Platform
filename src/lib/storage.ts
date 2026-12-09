// localStorage helpers that never throw (private mode, full quota) and keep the old keys and formats, so the new
// site reads what the old one saved (and the other way round).
export const readRaw = (key: string): string | null => {
  try {
    return typeof localStorage === "undefined" ? null : localStorage.getItem(key);
  } catch {
    return null;
  }
};
export const writeRaw = (key: string, value: string | null) => {
  try {
    if (value === null) localStorage.removeItem(key);
    else localStorage.setItem(key, value);
  } catch {
    /* storage unavailable: keep working in memory */
  }
};
export const readJson = <T>(key: string, fallback: T): T => {
  try {
    const v = JSON.parse(readRaw(key) ?? "null") as T | null;
    return v ?? fallback;
  } catch {
    return fallback;
  }
};
export const writeJson = (key: string, value: unknown) => writeRaw(key, value == null ? null : JSON.stringify(value));

/** A zustand `persist` storage that stores ONE field of the state as plain JSON under the old key (no wrapper). */
export const plainJsonStorage = <S>(field: keyof S & string, fallback: unknown) => ({
  getItem: (name: string) => ({ state: { [field]: readJson(name, fallback) } as unknown as S, version: 0 }),
  setItem: (name: string, value: { state: S }) => writeJson(name, value.state[field]),
  removeItem: (name: string) => writeRaw(name, null),
});
