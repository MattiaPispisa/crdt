# greyhound-markdown-server

The relay server of Greyhound Markdown, as a Cloudflare Worker. It stores the
changes of each room and sends them to the other clients.

## Run

    npm install
    npx wrangler dev        # ws://localhost:8787
    npm test
    npm run typecheck

If `npm install` cannot build `sharp` because a global libvips exists, use
`SHARP_IGNORE_GLOBAL_LIBVIPS=1 npm install`.

## Deploy

Run these commands in this folder, after `npm install`. Sign in once with
`npx wrangler login`.

### Staging

Staging is a second Worker, `greyhound-markdown-server-staging`, with its own
rooms.

    npx wrangler deploy --env staging

Wrangler prints its address,
`greyhound-markdown-server-staging.<subdomain>.workers.dev`.

### Checks

Read the logs in a second terminal:

    npx wrangler tail --env staging

Start two clients from `../client`, in two terminals, after a
`melos bootstrap`. Replace `<subdomain>` with yours. Keep `wss://` and add no
path.

    fvm flutter run -d chrome --web-port 5001 --dart-define=GREYHOUND_WS=wss://greyhound-markdown-server-staging.<subdomain>.workers.dev

    fvm flutter run -d chrome --web-port 5002 --dart-define=GREYHOUND_WS=wss://greyhound-markdown-server-staging.<subdomain>.workers.dev

Each client keeps a copy of its rooms. So, to test what the server stored:

- **Forget the room:** close it, then delete it from the device (in the list of
  rooms).
- **Read it again:** open `http://localhost:5001/#/room/<id>`.

#### Data and rollback

Do this check first. It needs the TypeScript server in `src/`. Use only the
first client, so that no other copy of the room exists.

**Forget the room before each publish or rollback.** A client with the room open
reconnects, and sends back what the server lost. The check would pass by
mistake.

1. Publish the TypeScript server:

       npx wrangler deploy src/index.ts --env staging

2. Create a room and note its id. Write `start`. Hold the `.` key until you have
   at least 300 characters, then write `end`. Each keystroke is one change. After
   200 changes, the client also uploads a snapshot.
3. Check the snapshot: open the Network tab of the browser, filter by WS and
   reload the page. The message with `"type":21` has a `snapshot` that is not
   `null`.
4. Forget the room. Publish the Dart server:

       npx wrangler deploy --env staging

   Read the room again. All the text is there. Write `dart`.
5. Forget the room. Go back to TypeScript:

       npx wrangler rollback --env staging

   Read the room again. All the text is there, `dart` included. Write `back`.
6. Forget the room. Publish Dart again:

       npx wrangler deploy --env staging

   Read the room again. All the text is there, `back` included.

#### The other checks

1. **Sync.** Open one room in both clients. Both see each other, and each one
   reads what the other writes.
2. **Sleep.** Wait more than one minute without writing. Then write in one
   client. The text arrives in the other, without reconnecting.
3. **Storage.** Close the room in both clients. In the first, forget it and
   read it again. The text is there.
4. **Duration and errors.** Leave a room open and idle for some minutes. In the
   Cloudflare dashboard, open the Durable Object of the staging Worker. Its
   active duration grows much less than the time that passed. The dashboard and
   `wrangler tail` show no errors.

### Production

    npx wrangler deploy

Wrangler warns that several environments exist. Without `--env`, it uses
production.

### Go back

    npx wrangler rollback               # production
    npx wrangler rollback --env staging

It goes back to the previous version. To choose an older one, pass its id from
`npx wrangler deployments list`. A rollback brings back the code, not the
data: what the rooms stored stays as it is.

### Delete staging

    npx wrangler delete --env staging

Keep `--env staging`: without it, the command deletes production.
