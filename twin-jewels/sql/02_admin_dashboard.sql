-- TWIN JEWELS: ADMIN DASHBOARD ADD-ON
-- Run this ONCE in Supabase -> SQL Editor, AFTER your first script (the 8 tables).
-- It does not change your 8 tables. It only adds: an admins list, admin permissions,
-- an image storage bucket, and a safe "update order status" function.

-- 1. WHO IS AN ADMIN ---------------------------------------------------
-- A separate table (not a column on users) so a customer can never make themselves admin.
-- TWIN JEWELS: run this whole file once in Supabase -> SQL Editor -> New query -> Run
-- (Your proposal used MySQL. Supabase uses PostgreSQL, so the syntax is slightly different. The 8 tables are the same.)

-- 1. TABLES -----------------------------------------------------------
create table public.users (
  user_id   uuid primary key references auth.users(id) on delete cascade,
  full_name varchar(100) not null default '',
  email     varchar(100) not null unique,
  phone     varchar(20),
  address   text
);  -- password is NOT here: Supabase Auth saves it as a secure hash for us

create table public.categories (
  category_id   bigint generated always as identity primary key,
  category_name varchar(100) not null unique
);

create table public.products (
  product_id     bigint generated always as identity primary key,
  category_id    bigint not null references public.categories(category_id),
  product_name   varchar(100) not null,
  description    text,
  price          numeric(10,2) not null check (price >= 0),
  image          varchar(255),
  stock_quantity int not null default 0 check (stock_quantity >= 0)
);

create table public.cart (
  cart_id    bigint generated always as identity primary key,
  user_id    uuid not null unique references public.users(user_id) on delete cascade,
  created_at timestamptz default now()
);

create table public.cart_items (
  cart_item_id bigint generated always as identity primary key,
  cart_id      bigint not null references public.cart(cart_id) on delete cascade,
  product_id   bigint not null references public.products(product_id),
  quantity     int not null check (quantity > 0),
  unique (cart_id, product_id)
);

create table public.orders (
  order_id         bigint generated always as identity primary key,
  user_id          uuid not null references public.users(user_id),
  order_date       timestamptz default now(),
  total_amount     numeric(10,2) not null,
  delivery_address text not null,
  order_status     varchar(30) not null default 'Pending'
                   check (order_status in ('Pending','Shipped','Delivered','Cancelled'))
);

create table public.order_items (
  order_item_id bigint generated always as identity primary key,
  order_id      bigint not null references public.orders(order_id) on delete cascade,
  product_id    bigint not null references public.products(product_id),
  quantity      int not null check (quantity > 0),
  price         numeric(10,2) not null          -- price at the time of purchase
);

create table public.payments (
  payment_id     bigint generated always as identity primary key,
  order_id       bigint not null unique references public.orders(order_id),
  payment_method varchar(50) not null,
  payment_status varchar(30) not null default 'Pending'
                 check (payment_status in ('Pending','Paid','Failed')),
  amount         numeric(10,2) not null
);

-- 2. NEW SIGN-UP -> make the profile row + the cart row automatically ------
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.users (user_id, full_name, email)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name',''), new.email);
  insert into public.cart (user_id) values (new.id);
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

-- 3. SECURITY (Row Level Security): each customer sees only their own data --
alter table public.users       enable row level security;
alter table public.categories  enable row level security;
alter table public.products    enable row level security;
alter table public.cart        enable row level security;
alter table public.cart_items  enable row level security;
alter table public.orders      enable row level security;
alter table public.order_items enable row level security;
alter table public.payments    enable row level security;

create policy "anyone sees categories" on public.categories for select using (true);
create policy "anyone sees products"   on public.products   for select using (true);
create policy "own profile read"   on public.users for select using (user_id = auth.uid());
create policy "own profile update" on public.users for update using (user_id = auth.uid());
create policy "own cart" on public.cart for select using (user_id = auth.uid());
create policy "own cart items" on public.cart_items for all
  using (exists (select 1 from public.cart c where c.cart_id = cart_items.cart_id and c.user_id = auth.uid()))
  with check (exists (select 1 from public.cart c where c.cart_id = cart_items.cart_id and c.user_id = auth.uid()));
create policy "own orders" on public.orders for select using (user_id = auth.uid());
create policy "own order items" on public.order_items for select
  using (exists (select 1 from public.orders o where o.order_id = order_items.order_id and o.user_id = auth.uid()));
create policy "own payments" on public.payments for select
  using (exists (select 1 from public.orders o where o.order_id = payments.order_id and o.user_id = auth.uid()));
-- Orders, order items and payments can only be created by place_order() below.

-- 4. CHECKOUT: cart -> order -> items -> payment -> stock down -> cart empty.
--    It runs as ONE safe step, so stock is never sold twice and prices are saved.
create function public.place_order(p_address text, p_method text) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_cart bigint; v_order bigint; v_total numeric(10,2); r record;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if coalesce(trim(p_address),'') = '' then raise exception 'Delivery address is required'; end if;
  select cart_id into v_cart from cart where user_id = auth.uid();
  if not exists (select 1 from cart_items where cart_id = v_cart) then raise exception 'Your cart is empty'; end if;

  for r in select p.product_name, ci.quantity, p.stock_quantity
           from cart_items ci join products p on p.product_id = ci.product_id
           where ci.cart_id = v_cart for update of p loop
    if r.quantity > r.stock_quantity then raise exception 'Not enough stock for %', r.product_name; end if;
  end loop;

  select sum(ci.quantity * p.price) into v_total
  from cart_items ci join products p on p.product_id = ci.product_id where ci.cart_id = v_cart;

  insert into orders (user_id, total_amount, delivery_address)
  values (auth.uid(), v_total, p_address) returning order_id into v_order;

  insert into order_items (order_id, product_id, quantity, price)
  select v_order, ci.product_id, ci.quantity, p.price
  from cart_items ci join products p on p.product_id = ci.product_id where ci.cart_id = v_cart;

  update products p set stock_quantity = p.stock_quantity - ci.quantity
  from cart_items ci where ci.product_id = p.product_id and ci.cart_id = v_cart;

  insert into payments (order_id, payment_method, payment_status, amount)
  values (v_order, p_method, 'Pending', v_total);

  delete from cart_items where cart_id = v_cart;
  return v_order;
end $$;
revoke all on function public.place_order(text, text) from public, anon;
grant execute on function public.place_order(text, text) to authenticated;

-- 5. SAMPLE DATA (random pictures from picsum.photos; replace later with real photos)
insert into public.categories (category_name) values ('Rings'),('Earrings'),('Necklaces'),('Bracelets');

insert into public.products (category_id, product_name, description, price, image, stock_quantity)
select c.category_id, v.n, v.d, v.p, 'https://picsum.photos/seed/' || v.s || '/600/600', v.q
from (values
  ('Rings','Twin Halo Ring','Silver-tone ring with a shiny centre stone. Size 6-9.',4500,'tj-ring-1',10),
  ('Rings','Rose Gold Duo Band','Two thin bands joined as one. Size 6-9.',5200,'tj-ring-2',8),
  ('Rings','Moonlight Solitaire','Simple ring with one clear stone.',6800,'tj-ring-3',3),
  ('Earrings','Twin Pearl Studs','A matching pair of pearl studs.',2800,'tj-ear-1',15),
  ('Earrings','Mirror Drop Earrings','Long drops that mirror each other.',3600,'tj-ear-2',9),
  ('Earrings','Silver Hoop Pair','Light silver hoops for every day.',2400,'tj-ear-3',0),
  ('Necklaces','Double Chain Necklace','Two fine chains, one rose and one silver.',7500,'tj-neck-1',6),
  ('Necklaces','Best Friend Heart Set','Two half hearts that fit together. Set of 2.',5900,'tj-neck-2',12),
  ('Necklaces','Pearl Strand Necklace','Classic pearl strand, 18 inch.',9800,'tj-neck-3',4),
  ('Bracelets','Twin Charm Bracelet','Chain bracelet with two tiny charms.',4200,'tj-brace-1',11),
  ('Bracelets','Matching Cuff Set','Two cuffs, one for each twin. Set of 2.',6400,'tj-brace-2',7),
  ('Bracelets','Rose Bead Bracelet','Stretch bracelet with rose beads.',1900,'tj-brace-3',20)
) as v(cat, n, d, p, s, q)
join public.categories c on c.category_name = v.cat;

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
