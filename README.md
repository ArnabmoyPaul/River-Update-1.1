# CMMS River

Shelter maintenance tracking: a Flutter field app backed by a Node/Express +
MySQL API.

- **`riverApp/`** — Flutter app (Android/Windows). See `riverApp/README.md`.
- **`riverBackend/`** — Node/Express API + MySQL schema. See
  `riverBackend/README.md` for setup (this is where the database schema and
  `.env.example` live — start here to stand up a backend on a new machine).

## Quick start

1. Backend: `cd riverBackend`, follow its README (`npm install`, configure
   `.env`, import `schema.sql`, `npm start`).
2. Frontend: `cd riverApp`, `flutter pub get`, `flutter run`. The app expects
   the backend over HTTPS with a pinned TLS certificate — see
   "Connecting the Flutter app" in `riverBackend/README.md` before you try to
   log in from the app.

## Design reference

`riverApp/DESIGN.md` (task list, roles/permissions, screen-by-screen spec)
is the source of truth for product behavior.
