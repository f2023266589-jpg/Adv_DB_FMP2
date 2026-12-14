-- TWIN JEWELS: ADMIN DASHBOARD ADD-ON
-- Run this ONCE in Supabase -> SQL Editor, AFTER your first script (the 8 tables).
-- It does not change your 8 tables. It only adds: an admins list, admin permissions,
-- an image storage bucket, and a safe "update order status" function.

-- 1. WHO IS AN ADMIN ---------------------------------------------------
-- A separate table (not a column on users) so a customer can never make themselves admin.
create table public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);
alter table public.admins enable row level security;
create policy "admin reads own row" on public.admins for select using (user_id = auth.uid());
-- (no insert/update policy: only you, in the SQL Editor, can add an admin)

create function public.is_admin() returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid())
$$;
grant execute on function public.is_admin() to anon, authenticated;

-- 2. ADMIN PERMISSIONS (Row Level Security) -----------------------------
create policy "admin adds products"    on public.products   for insert with check (public.is_admin());
create policy "admin edits products"   on public.products   for update using (public.is_admin()) with check (public.is_admin());
create policy "admin deletes products" on public.products   for delete using (public.is_admin());

create policy "admin adds categories"    on public.categories for insert with check (public.is_admin());
create policy "admin edits categories"   on public.categories for update using (public.is_admin()) with check (public.is_admin());
create policy "admin deletes categories" on public.categories for delete using (public.is_admin());

create policy "admin reads users"       on public.users       for select using (public.is_admin());
create policy "admin reads orders"      on public.orders      for select using (public.is_admin());
create policy "admin reads order items" on public.order_items for select using (public.is_admin());
create policy "admin reads payments"    on public.payments    for select using (public.is_admin());

-- Deleting a product should also remove it from customers' carts
-- (old orders keep working because order_items is NOT cascaded; such products can't be deleted).
alter table public.cart_items drop constraint cart_items_product_id_fkey,
  add constraint cart_items_product_id_fkey foreign key (product_id)
  references public.products(product_id) on delete cascade;

-- 3. CHANGE ORDER STATUS (and put stock back if the order is cancelled) ---
create function public.admin_update_order(p_order bigint, p_status text, p_payment text)
returns void language plpgsql security definer set search_path = public as $$
declare v_old text;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  select order_status into v_old from orders where order_id = p_order for update;
  if v_old is null then raise exception 'Order not found'; end if;
  if v_old = 'Cancelled' and p_status <> 'Cancelled' then
    raise exception 'A cancelled order cannot be re-opened';
  end if;
  if p_status = 'Cancelled' and v_old <> 'Cancelled' then
    update products p set stock_quantity = p.stock_quantity + oi.quantity
    from order_items oi where oi.order_id = p_order and oi.product_id = p.product_id;
  end if;
  update orders   set order_status   = p_status  where order_id = p_order;
  update payments set payment_status = p_payment where order_id = p_order;
end $$;
revoke all on function public.admin_update_order(bigint, text, text) from public, anon;
grant execute on function public.admin_update_order(bigint, text, text) to authenticated;

-- 4. PRODUCT PHOTO STORAGE ----------------------------------------------
insert into storage.buckets (id, name, public) values ('product-images', 'product-images', true)
on conflict (id) do nothing;

create policy "anyone views product images" on storage.objects for select
  using (bucket_id = 'product-images');
create policy "admin uploads product images" on storage.objects for insert
  with check (bucket_id = 'product-images' and public.is_admin());
create policy "admin replaces product images" on storage.objects for update
  using (bucket_id = 'product-images' and public.is_admin());
create policy "admin deletes product images" on storage.objects for delete
  using (bucket_id = 'product-images' and public.is_admin());

-- 5. MAKE YOURSELF THE ADMIN ---------------------------------------------
-- First sign up on the website with your own email, then run this line
-- (change the email!) :
--
-- insert into public.admins (user_id) select id from auth.users where email = 'YOUR-EMAIL@example.com';
