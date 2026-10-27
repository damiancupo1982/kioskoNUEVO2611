/*
# Mark existing class products as requiring a professor

1. Purpose
- Correct the existing product catalog so class-related products participate in the professor workflow.
- This is a data correction only; it does not remove, rename, or overwrite any product prices.

2. Modified data
- `products.requires_professor`: set to `true` for active products whose name identifies a class or escuelita.
- Product names are matched case-insensitively using the terms `clase` or `escuelita`.
- Existing prices, stock, codes, descriptions, and other product fields remain unchanged.

3. Security
- No tables, columns, RLS policies, or grants are created or changed.
- The existing database trigger continues to use `requires_professor` as the authoritative class flag.

4. Important notes
- The operation is idempotent and safe to re-run.
- Future products should use the “Producto de clase: requiere profesor” checkbox instead of relying on their name.
*/

UPDATE public.products
SET requires_professor = true,
    updated_at = now()
WHERE active = true
  AND (
    lower(name) LIKE '%clase%'
    OR lower(name) LIKE '%escuelita%'
  );