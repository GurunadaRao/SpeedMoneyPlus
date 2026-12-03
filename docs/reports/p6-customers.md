# Module report — P6: customers, dossier, profile edit requests

**Status:** done · **Date:** 2026-12-03

## Delivered (new in the admin app; archive AdminUsersScreen / AdminUserDetailScreen / AdminProfileRequestsScreen)
- **User Master Ledger** (`/admin/users`): exact 10-digit mobile lookup (phone index), status chips (onboarding, ready to
  apply, active, suspended, abandoned, erased), customer cards (avatar, name, masked phone + email, joined, status pill),
  paging.
- **Customer Profile Dossier** (`/admin/users/:uid`): header (avatar, name, masked contact, status), totals tiles (loans,
  open, outstanding, repaid), profile (DOB, gender, city/state, pincode, joined), all loan applications (same cards as the
  queues → open the loan), **Account Control** for `users.manage`: Suspend / Reactivate (reason, audited, customer told),
  **Erase personal data** (reason + type DELETE; loan/payment records kept as the law requires).
- **Profile Edit Requests** (`/admin/profile-requests`, `profile_edits.review`): status chips, request cards (fields,
  category, quoted reason, grant window, decision note), Approve → 2 h / 1 day / 3 days grant, Reject → note, open customer.
- Nav section "Customers": All Users, Profile Edit Requests.

## Server
No change — uses existing `/api/admin/customers[/:uid]`, `/users/:uid/{access,erase}`, `/profile-edit-requests/*`
(all covered by the server emulator suite: insights, compliance, flow).

## Tests (`admin/test/customers_test.dart`)
exact request paths/bodies (phone lookup, suspend, erase with `confirm: DELETE`, reject note) · ledger shows masked
contact + status, status chip queries the server · dossier totals/profile, suspend needs a reason, erase disabled until
"DELETE" typed exactly · no account control without `users.manage` · approve grants ~24 h, reject sends the note — 5 ✔
