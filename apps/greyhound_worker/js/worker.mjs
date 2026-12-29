import { DurableObject } from "cloudflare:workers";

const dart = () => globalThis.greyhoundWorker;

const decide = (request, env) =>
  dart().decide(
    new URL(request.url).pathname,
    request.headers.get("Origin"),
    request.headers.get("Upgrade"),
    env.ALLOWED_ORIGINS ?? null,
  );

const refuse = ({ status, body }) => new Response(body, { status });

const encoder = new TextEncoder();

export class RoomDO extends DurableObject {
  #room;

  // Runs `handle` on the room. The first event after the object starts restores
  // the room first; the other events wait.
  #run(socket, handle) {
    if (this.#room) return handle(this.#room);
    return this.ctx.blockConcurrencyWhile(async () => {
      if (!this.#room) {
        const room = dart().createRoom(this.ctx.storage);
        const sockets = this.ctx.getWebSockets();
        if (socket && !sockets.includes(socket)) sockets.push(socket);
        await room.restore(sockets);
        this.#room = room;
      }
      handle(this.#room);
    });
  }

  async fetch(request) {
    const outcome = decide(request, this.env);
    if (!outcome.room) return refuse(outcome);
    const { 0: client, 1: server } = new WebSocketPair();
    await this.#run(null, (room) => {
      this.ctx.acceptWebSocket(server);
      room.accept(
        server,
        crypto.randomUUID(),
        outcome.room,
        request.headers.get("CF-Connecting-IP"),
      );
    });
    return new Response(null, { status: 101, webSocket: client });
  }

  webSocketMessage(socket, data) {
    const bytes =
      typeof data === "string" ? encoder.encode(data) : new Uint8Array(data);
    return this.#run(socket, (room) => room.message(socket, bytes));
  }

  webSocketClose(socket) {
    return this.#closed(socket);
  }

  webSocketError(socket) {
    return this.#closed(socket);
  }

  #closed(socket) {
    return this.#run(socket, (room) => {
      try {
        room.closed(socket);
      } finally {
        try {
          socket.close(1000);
        } catch {
          // Already closed.
        }
      }
    });
  }
}

export default {
  async fetch(request, env) {
    const outcome = decide(request, env);
    if (!outcome.room) return refuse(outcome);
    return env.ROOM.get(env.ROOM.idFromName(outcome.room)).fetch(request);
  },
};
