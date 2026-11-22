# File transfer (CAP-7)

## Why HTTP, not the WebSocket

- Frames over 64 KB are dropped by design. Phone files are usually megabytes.
- An upload inside the phone's ordered queue would block live frames for seconds.
- HTTP gives streaming, `Content-Length` and simple retries, and the TV can write straight to disk.

## Pattern

| Step | Rule |
| --- | --- |
| Duplicate check | The phone hashes the file (SHA-256) and asks `<module>.exists {sha256}` before uploading |
| Upload | `POST /<files>` with a raw body, `Content-Type`, `X-<File>-Name` and `X-<File>-Sha256`. Response `201 {id, …}` |
| Size limit | Per app (Drawing Aid: 20 MB). Larger bodies get `413` |
| Download | `GET /<files>/<id>/<variant>`, e.g. thumb / preview / full |
| Delete | `DELETE /<files>/<id>` (owner) or the equivalent request |
| Announce | After a successful upload the TV broadcasts `event {kind:"<module>.added", data:{id, …}}` |
| Derived files | Generated in a background isolate, so the TV UI thread never stalls |

## Authentication

- Every route except `/health` requires `Authorization: Bearer <token>`. The TV hashes the token and looks it up in `pairings`, with an in-memory hash → device cache instead of a DB hit per request.
- `401` without a valid token, `403` for owner-only actions.
- Never put the token in a URL. The phone's image and file loaders add the header.

## Storage on the TV

- Files go in the app's private files directory, with a DB row per file (`id, name, sha256, bytes, created_at, last_used_at` plus app fields).
- The X90K has about 4 GB for apps. Each app caps its storage. When the cap is reached, the owner gets an explicit "full" message with a cleanup action. Nothing is deleted silently.
