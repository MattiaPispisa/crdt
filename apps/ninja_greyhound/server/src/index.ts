import { RoomDO } from "./room";

export { RoomDO };

interface Env {
  ROOM: DurableObjectNamespace<RoomDO>;
  ALLOWED_ORIGINS?: string;
}

// Only a browser sends an Origin another site cannot forge. Native apps send
// none, so they pass.
function originAllowed(request: Request, env: Env): boolean {
  const origin = request.headers.get("Origin");
  if (!origin) return true;
  let hostname: string;
  try {
    hostname = new URL(origin).hostname;
  } catch {
    return false;
  }
  if (hostname === "localhost" || hostname === "127.0.0.1") return true;
  return (env.ALLOWED_ORIGINS ?? "")
    .split(",")
    .map((allowed) => allowed.trim())
    .includes(origin);
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const { pathname } = new URL(request.url);
    // The length is bounded because the id goes in the socket attachment, which
    // holds at most 16 KiB.
    const match = /^\/room\/([A-Za-z0-9_-]{1,128})$/.exec(pathname);
    if (!match) return new Response("not found", { status: 404 });
    if (!originAllowed(request, env)) {
      return new Response("origin not allowed", { status: 403 });
    }
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return new Response("expected websocket upgrade", { status: 426 });
    }
    return env.ROOM.get(env.ROOM.idFromName(match[1])).fetch(request);
  },
} satisfies ExportedHandler<Env>;
