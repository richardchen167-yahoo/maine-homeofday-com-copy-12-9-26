/*
# Fix homes2_normalized view to use SECURITY INVOKER

## Summary
Changes the homes2_normalized view from SECURITY DEFINER (default) to SECURITY INVOKER
so it respects the RLS policies of the querying user (anon/authenticated) instead
of the view creator's privileges. This prevents the view from bypassing RLS.

## Security
- View now runs with the privileges of the caller (anon/authenticated)
- RLS policies on the homes2 base table are enforced
*/

ALTER VIEW homes2_normalized SET (security_invoker = true);