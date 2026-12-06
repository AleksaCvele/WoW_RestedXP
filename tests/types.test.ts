import { describe, expect, it } from "vitest";
import { normalizeState } from "../src/types";

describe("normalizeState", () => {
  it("falls back to the class crest for the removed race + class avatar style", () => {
    const state = normalizeState({ settings: { avatarMode: "raceClass" } });
    expect(state.settings.avatarMode).toBe("class");
  });

  it("keeps the supported avatar styles", () => {
    expect(normalizeState({ settings: { avatarMode: "portrait" } }).settings.avatarMode).toBe("portrait");
    expect(normalizeState({ settings: { avatarMode: "class" } }).settings.avatarMode).toBe("class");
    expect(normalizeState({}).settings.avatarMode).toBe("class");
  });

  it("defaults to a bottom-right flyout and keeps valid window settings", () => {
    const fresh = normalizeState({}).settings;
    expect(fresh.desktopWidget).toBe(false);
    expect(fresh.corner).toBe("bottom-right");
    const saved = normalizeState({ settings: { desktopWidget: true, corner: "top-left" } }).settings;
    expect(saved.desktopWidget).toBe(true);
    expect(saved.corner).toBe("top-left");
    expect(normalizeState({ settings: { corner: "middle" } }).settings.corner).toBe("bottom-right");
  });
});
