declare namespace Cloudflare {
  interface GlobalProps {
    mainModule: typeof import("../src/index");
  }
  interface Env {
    ROOM: DurableObjectNamespace<import("../src/room").RoomDO>;
    ALLOWED_ORIGINS: string;
  }
}
