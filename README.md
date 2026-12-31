# Rami's Fresh Store: Online Store (test mode)

Online store for Rami's Fruits and Veggies, Pretoria. Built in the BrightLearn Web Development Bootcamp (Session 3).

- **Live site:** https://clinquant-basbousa-ad255a.netlify.app
- **Hosting:** Netlify. **Database and accounts:** Supabase. **Payments:** Paystack in TEST mode.
- **Features:** products load from the database, cart, customer sign-up and login, delivery options, Paystack test checkout, webhook marks the order as paid, "My orders" with Row Level Security.

## Folder guide
- `index.html`: the storefront
- `img/`: product photos and logo
- `supabase/schema.sql`: tables and security policies
- `supabase/functions/`: the `paystack-checkout` and `paystack-webhook` edge functions
- `README-SETUP.md`: setup steps

## Important
- No real money is taken. Live payments need Paystack account verification, which is not done.
- Only the public Supabase key is in `index.html`. The Paystack secret key is stored as a Supabase secret and is never in this repo.
- `schema.sql` is the first version. A few security fixes (search_path, RLS policy wording) were applied directly in the live database later.
- Delivery fees are example values.
