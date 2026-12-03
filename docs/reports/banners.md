# Module report — Home banners

**Status:** done · **Date:** 2026-12-03

## What it does
An admin uploads a picture with a title, optional subtitle, badge pill and button; once switched on, it shows in the
customer app's home carousel. Order and an optional start/end window control what is live.

## Pieces
| Layer | Files |
| --- | --- |
| Server | `server/src/content/banners.service.js`, `banners.routes.js` (public), `admin/ops.routes.js` (admin CRUD + image) |
| Admin app | `admin/lib/features/banners/**` (model, repository, list screen, editor), route + nav entry "Content → Home Banners" |
| Customer app | `customer/lib/features/home/presentation/providers/home_state.dart` (`bannersFromJson`), `parallax_promo_carousel.dart` (picture layer + badge) |

## API
| Method | Path | Who |
| --- | --- | --- |
| GET | `/api/admin/banners` | `loans.read` |
| POST / PUT / DELETE | `/api/admin/banners[/:id]` | `content.manage` (admin, super_admin) |
| PUT | `/api/admin/banners/:id/image` (raw JPEG/PNG/WebP body) | `content.manage` |
| GET | `/api/banners` | public — live, in window, ordered |
| GET | `/api/banners/:id/image?v=N` | public — immutable cache |

## Rules enforced (server)
- Picture bytes are checked (magic bytes), not the declared type; SVG/HTML refused; ≤ 700 KB.
- A banner cannot go live without a picture; new banners start hidden; max 20 banners.
- Button = label **and** destination, or neither; destinations are a fixed list of in-app screens (no outside URLs).
- Public reply exposes only `bannerId, title, subtitle, badgeText, ctaLabel, ctaRoute, imageUrl`.
- Every change is audited (`banner_created/updated/deleted/image_set`).

## Tests
| Suite | Cases |
| --- | --- |
| `server/test/integration/banners.test.js` (emulator) | create hidden; label-without-destination 400; support role 403; live-without-picture 409; SVG 415; oversize 413; upload → versioned URL; hidden not in carousel; live in carousel; no internal fields leak; picture public + immutable + byte-identical; future window hides; delete removes picture; bad id 404 |
| `admin/test/banners_test.dart` | live banner needs title + picture (nothing sent); button needs text + destination; new hidden banner = create(hidden) → update |
| `customer/test/home_banners_test.dart` | mapping to absolute URLs + app routes; unknown destination never becomes a link; malformed / empty reply → none (default banner kept) |

Results: server banners ✔ · admin `flutter test` 90 ✔ · customer `flutter test` 68 ✔ · analyzers clean.

## Known limits
- Pictures live in Firestore (≤ 700 KB). Move to object storage + CDN if banners grow large or numerous.
- Start/end dates are supported by the API; the admin editor does not expose them yet.
