import { expect, it } from "vitest";
import { Attempts, MAX_ADDRESSES } from "../src/attempts";

it("remembers a bounded number of addresses", () => {
  const attempts = new Attempts();
  for (let i = 0; i <= MAX_ADDRESSES; i += 1) attempts.fail(`ip-${i}`, 0);
  expect(attempts.size).toBe(MAX_ADDRESSES);
});
