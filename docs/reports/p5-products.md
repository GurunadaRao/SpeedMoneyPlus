# Module report — P5: loan products and charges

**Status:** products list done; form + charges themed (archive section-card split of the form = follow-up) · **Date:** 2026-12-03

## Delivered
- `admin/lib/features/catalog/presentation/screens/products_screen.dart` (archive AdminProductsScreen): "LOAN PRODUCTS (n)"
  header, **Add loan product**, search, responsive grid (max 360 px cards) of product cards — status badge
  (ACTIVE / DRAFT / RETIRED), title, "Up to ₹…", rate tiers by tenure, **Edit Product** pill. Read-only roles see cards
  without edit controls. Empty / no-match / error states.
- Product form and charges screens inherit the archive theme (Google Sans, colours, fields, buttons).
- Not ported: archive retire/delete icons — the server has no product delete; status (live/draft/inactive) is changed
  in the editor, which keeps the version check.

## Tests (`admin/test/features/catalog/catalog_test.dart`)
cards show status, max amount, sorted rates; writers get Add/Edit, support does not; search → "No Matching Products";
charges list + versioned edit; product form validation (existing). Result: **103 passed**, analyze clean.
