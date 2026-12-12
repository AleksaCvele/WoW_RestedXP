import { describe, expect, it } from "vitest";
import { buildCharactersCsv, csvField, EXPORT_COLUMNS, isoLocal } from "../src/export";
import { mergeCharacters, parseRestedSyncFile, removeCharacter } from "../src/sync";
import { defaultState } from "../src/types";

const PATH = String.raw`C:\WoW\_forever_\WTF\Account\ACC\SavedVariables\RestedSync.lua`;

const file = `RestedSyncDB = {
  ["Kro Vek"] = { ["name"] = "Kro Vek", ["class"] = "WARRIOR", ["level"] = 20, ["maxXP"] = 9000,
    ["restedXP"] = 1500, ["restedPct"] = 16.666, ["spec"] = "Fury", ["talents"] = "5/11/0", ["timestamp"] = 1798000000 },
  ["Nixie Shadowrod"] = { ["name"] = "Nixie Shadowrod", ["class"] = "MAGE", ["level"] = 6, ["maxXP"] = 2000,
    ["restedXP"] = 100, ["restedPct"] = 5, ["timestamp"] = 1798000100 },
  ["Lydon Faol"] = { ["name"] = "Lydon Faol", ["realm"] = "Stormrage", ["class"] = "PRIEST", ["level"] = 20, ["maxXP"] = 9000,
    ["restedXP"] = 0, ["restedPct"] = 0, ["spec"] = "Holy", ["timestamp"] = 1798000200 },
}`;

function stateWithFile() {
  const state = defaultState();
  mergeCharacters(state, parseRestedSyncFile(file, PATH).characters);
  return state;
}

describe("character export", () => {
  it("reads spec and talents from the addon data", () => {
    const { characters } = parseRestedSyncFile(file, PATH);
    const kro = characters.find((c) => c.name === "Kro Vek")!;
    expect(kro.spec).toBe("Fury");
    expect(kro.talents).toBe("5/11/0");
    expect(characters.find((c) => c.name === "Nixie Shadowrod")!.spec).toBeUndefined();
  });

  it("writes one row per character, highest level first", () => {
    const lines = buildCharactersCsv(stateWithFile()).trimEnd().split("\r\n");
    expect(lines[0]).toBe(EXPORT_COLUMNS.join(","));
    expect(lines).toHaveLength(4);
    expect(lines[1]).toBe(`Kro Vek,,Warrior,20,Fury,5/11/0,${isoLocal(1798000000)},Forever,16.7`);
    expect(lines[2]).toBe(`Lydon Faol,Stormrage,Priest,20,Holy,,${isoLocal(1798000200)},Forever,0`);
    expect(lines[3]).toBe(`Nixie Shadowrod,,Mage,6,,,${isoLocal(1798000100)},Forever,5`);
  });

  it("leaves out removed characters", () => {
    const state = stateWithFile();
    removeCharacter(state, Object.values(state.characters).find((c) => c.name === "Nixie Shadowrod")!.key);
    expect(buildCharactersCsv(state)).not.toContain("Nixie");
  });

  it("quotes and defuses fields", () => {
    expect(csvField("Plain")).toBe("Plain");
    expect(csvField('Say "hi", friend')).toBe('"Say ""hi"", friend"');
    expect(csvField("=HYPERLINK()")).toBe("'=HYPERLINK()");
    expect(csvField(-3)).toBe("-3");
  });

  it("formats local time with its UTC offset", () => {
    expect(isoLocal(1798000000)).toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$/);
    expect(new Date(isoLocal(1798000000)).getTime()).toBe(1798000000 * 1000);
  });
});
