# APNA KAAM Marketplace

Urdu-first local services marketplace. Customers post work requests; verified providers accept jobs; requests move through requested → accepted → in_progress → completed. Payment remains pending until admin confirms it. The agreed platform commission is 5% of a completed and paid job.

## Stack
- React 18 + Vite
- Supabase Auth and Postgres with RLS
- Vercel deployment

## Environment
- VITE_SUPABASE_URL
- VITE_SUPABASE_ANON_KEY (use the Supabase publishable/anon key only; never use service_role in browser)

## Important operational notes
- Provider verification is admin-controlled through Supabase app_metadata role.
- Admin payment confirmation is required before a payment is considered paid.
- No automatic Easypaisa/JazzCash settlement is implemented. Selecting those methods records a pending payment only.
- Cash commission capture and provider wallet enforcement depend on the existing database triggers and feature flag. Wallet enforcement remains staged off until the funding workflow is tested.
- Admin accounts must be assigned app_metadata.role = "admin" securely through Supabase Auth admin tooling; never allow users to self-assign roles.
