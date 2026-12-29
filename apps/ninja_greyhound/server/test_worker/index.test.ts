import { exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { openRoom } from "./peer";

describe("GET /room/:id", () => {
  it.each([
    [undefined, 101],
    ["https://mattiapispisa.it", 101],
    ["http://localhost:5001", 101],
    ["https://evil.example", 403],
    ["https://mattiapispisa.it.evil.example", 403],
    ["null", 403],
  ])("the origin %s gets %i", async (origin, status) => {
    const response = await openRoom("/room/origins", { origin });
    expect(response.status).toBe(status);
    response.webSocket?.accept();
    response.webSocket?.close();
  });

  it.each(["/", "/room/", "/room/a/b", "/room/a%20b", `/room/${"a".repeat(129)}`])(
    "%s is not a room",
    async (path) => {
      expect((await openRoom(path)).status).toBe(404);
    },
  );

  it("a plain request is asked to upgrade", async () => {
    const response = await exports.default.fetch("http://signaling.test/room/a");
    expect(response.status).toBe(426);
  });
});
