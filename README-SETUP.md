# Rami's Fresh Store: going live with Supabase and Paystack (test mode)

"Supabase" is pronounced "soo-pa-base". It gives you the database and the customer logins.
Everything below uses free plans.

## What is in this folder
- `index.html` and `img/`: the store website.
- `supabase/schema.sql`: the database (products, delivery options, orders, order items) with security rules.
- `supabase/functions/paystack-checkout`: starts a Paystack payment using the price saved in the database.
- `supabase/functions/paystack-webhook`: Paystack tells this function a payment worked, and it marks the order paid.

Until you finish the steps, `index.html` runs as a **preview**: accounts and orders stay in the browser and payment is simulated.

## Step 1. Create the database
1. Go to supabase.com, sign in with GitHub, press **New project**. Name it `ramis-store`, choose a strong database password (save it) and the region **Africa (Cape Town)** if offered.
2. Wait for the project to finish setting up.
3. Open **SQL Editor > New query**, paste all of `supabase/schema.sql`, press **Run**. You should see "Success".
4. Open **Table Editor > products** and check the 8 products. Change names, prices (in cents: R30.00 is 3000) and descriptions to the real ones.
5. Open **Table Editor > delivery_options** and set your real delivery fees.

## Step 2. Connect the website
1. In Supabase open **Project Settings > API**. Copy the **Project URL** and the **publishable (anon) key**.
2. Open `index.html`, find `var CONFIG = { supabaseUrl: '', supabaseKey: '' };` and paste them between the quotes.
3. Never paste a secret or service_role key into the website. Only the publishable key goes there.

## Step 3. Customer sign-up and login
1. **Authentication > Providers > Email**: keep Email switched on.
2. While testing, you can switch off **Confirm email** so new customers can log in at once. Before real launch, switch it on and set up your own email sender (Resend) under **Authentication > SMTP Settings**, because Supabase's built-in email sender is only for testing.
3. After you host the site (Step 6), set **Authentication > URL Configuration > Site URL** to your site address.

## Step 4. Paystack test account
1. Create a free account at paystack.com and stay in **Test mode**.
2. **Settings > API Keys & Webhooks**: copy the **Test Secret Key** (starts with `sk_test_`).
3. Check that your Paystack account can take **ZAR (rand)**. Paystack supports it for businesses registered in South Africa. If your account is set up in another country, ask Paystack support or register the business as South African.
4. Paystack test card: **4084 0840 8408 4081**, any future expiry, CVV **408**.

## Step 5. Deploy the two functions
Install Node.js, then run these in a terminal inside this folder (replace `YOUR-REF` with the code in your Supabase project URL):

```
npx supabase login
npx supabase link --project-ref YOUR-REF
npx supabase secrets set PAYSTACK_SECRET_KEY=sk_test_xxxxxxxx SITE_URL=https://your-site-address
npx supabase functions deploy paystack-checkout
npx supabase functions deploy paystack-webhook --no-verify-jwt
```

Then in Paystack, **Settings > API Keys & Webhooks > Test Webhook URL**, paste:
`https://YOUR-REF.supabase.co/functions/v1/paystack-webhook`

## Step 6. Put the website online
Drag this whole folder (the one containing `index.html` and `img`) onto **netlify.com/drop**, or upload it to Vercel or GoDaddy hosting. Put the address you get into `SITE_URL` (Step 5) and the Supabase Site URL (Step 3).

## Step 7. Test the whole journey
1. Create a customer account. 2. Add products to the cart. 3. Choose a delivery method and pay with the test card. 4. You return to **My orders**: status becomes **PAID** within seconds. 5. In Supabase **Table Editor > orders** you see the order with its delivery method.

## How it stays safe
- Customers can only read their own orders (Row Level Security). They cannot create or change an order directly.
- Prices are read from the database when an order is created and again when payment starts, so the browser cannot change what is charged.
- The webhook checks Paystack's signature and the amount before marking an order paid.
- The Paystack secret key and the service role key live only in Supabase secrets.

## Before you take real money
Activate your Paystack account (business and bank details), switch to live keys, finish the returns, privacy and delivery policies in the site (the drafts are on the Policies page), and follow POPIA for customer data.

## Faster option
Claude has a Supabase connector. If you connect it in your Claude settings, Claude can create the project and run `schema.sql` for you. You would still add your own Paystack keys and host the site.
