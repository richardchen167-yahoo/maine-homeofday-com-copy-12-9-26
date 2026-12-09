/*
# Refresh API schema for corrected location function

## Summary
Signals the Supabase API layer to reload its schema cache after replacing
`get_all_locations()`. This ensures the browser can immediately call the
corrected State, County, and City location function.

## Security
No tables, rows, policies, or permissions are changed.
*/

NOTIFY pgrst, 'reload schema';
