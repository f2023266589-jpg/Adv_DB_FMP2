# Twin Jewels – setup (5 steps)

1. **Supabase SQL Editor:** you already ran your first script (8 tables + checkout + sample data).
   Now run `sql/02_admin_dashboard.sql` once (admins list, admin permissions, photo storage, order-status function).
2. **Settings:** Supabase -> Project Settings -> API. Copy the *Project URL* and the *anon public* key into `config.js`.
   (Never use the service_role key in the website.)
3. **Auth setting for testing:** Authentication -> Providers -> Email -> turn OFF "Confirm email" (or confirm via the email link).
4. **Make yourself admin:** open the site, Sign Up with your email, then run in SQL Editor:
   `insert into public.admins (user_id) select id from auth.users where email = 'YOUR-EMAIL';`
   Log in again -> a gold DASHBOARD button appears in the navbar (admin.html).
5. **Run the site:** open the folder in VS Code and use the Live Server extension (or `npx serve .`). Opening index.html by double-click can also work, but a local server is safer.

Pages: index, shop, cart (checkout calls place_order), account (profile + order history), login, signup, about, help, admin (Overview, Products, Categories, Orders).
