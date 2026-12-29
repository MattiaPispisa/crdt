declare namespace Cloudflare {
  interface GlobalProps {
    // `index.mjs` is plain JavaScript: only what the tests call.
    mainModule: { default: Required<Pick<ExportedHandler<Env>, "fetch">> };
  }
  interface Env {
    ROOM: DurableObjectNamespace;
    ALLOWED_ORIGINS: string;
  }
}
