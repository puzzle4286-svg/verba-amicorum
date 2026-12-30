import { HttpError } from "./util";

/** The names the app can send. Anything else is refused, so the page can only show known looks. */
export const APPEARANCES = ["light", "dark", "black"] as const;
export const ACCENTS = [
  "teal", "blue", "violet", "amber", "rose", "indigo", "cyan",
  "green", "lime", "orange", "red", "pink", "brown", "slate",
] as const;
export const FONTS = ["gentium", "libertine", "slanted", "display", "biolinum", "lato", "typewriter"] as const;
export const INKS = ["auto", "light", "dark", "accent"] as const;
export const BACKGROUNDS = ["oldPaper", "caramel", "ocean", "grass", "sunset", "midnight", "blossom", "slate"] as const;

export interface Style {
  appearance: string;
  accent: string;
  font: string;
  bg: string;
  ink: string;
}

/** Same as the app's defaults. */
export const DEFAULT_STYLE: Style = { appearance: "dark", accent: "teal", font: "gentium", bg: "oldPaper", ink: "auto" };

const pick = (list: readonly string[], v: unknown): string => {
  if (typeof v === "string" && list.includes(v)) return v;
  throw new HttpError(400, "bad_style");
};

export function parseStyle(body: Record<string, unknown>): Style {
  return {
    appearance: pick(APPEARANCES, body.appearance),
    accent: pick(ACCENTS, body.accent),
    font: pick(FONTS, body.font),
    bg: pick(BACKGROUNDS, body.bg),
    // Older apps do not send it.
    ink: body.ink === undefined ? "auto" : pick(INKS, body.ink),
  };
}

/** What the sending page gets. Falls back to the defaults for anything missing or unknown. */
export function readStyle(stored: string): Style {
  try {
    const j = JSON.parse(stored) as Record<string, unknown>;
    return parseStyle(j);
  } catch {
    return DEFAULT_STYLE;
  }
}
