// Switches for parts of the site that are built but not open yet. Plain constants on purpose: turning one on is a
// reviewed code change, not a setting anyone can flip by accident.
export const features = {
  /** The player-to-player marketplace (coins, items, accounts). OFF until real offers exist: no fake listings. */
  marketplace: false,
} as const;
