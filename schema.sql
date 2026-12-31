-- Rami's Fresh Store: database for Supabase (Postgres).
-- Run this whole file once in Supabase > SQL Editor > New query > Run.
-- Money is stored in cents (R30.00 = 3000) so there are no rounding errors.

create extension if not exists pgcrypto;

-- 1. Customers -------------------------------------------------------------
create table if not exists public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  full_name  text check (char_length(full_name) <= 120),
  phone      text check (char_length(phone) <= 30),
  created_at timestamptz not null default now()
);

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, left(coalesce(new.raw_user_meta_data->>'full_name', ''), 120))
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- 2. Products and delivery options (the catalogue) --------------------------
create table if not exists public.products (
  id          text primary key,
  name        text not null,
  description text not null default '',
  category    text not null,
  unit        text not null,
  price_cents integer not null check (price_cents >= 0),
  image       text not null default '',
  in_stock    boolean not null default true,
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);

create table if not exists public.delivery_options (
  id          text primary key,
  name        text not null,
  description text not null default '',
  fee_cents   integer not null check (fee_cents >= 0),
  needs_address boolean not null default true,
  active      boolean not null default true
);

-- 3. Orders ------------------------------------------------------------------
create table if not exists public.orders (
  id                  uuid primary key default gen_random_uuid(),
  ref                 text not null unique,
  user_id             uuid not null references auth.users(id) on delete restrict,
  status              text not null default 'pending'
                      check (status in ('pending','paid','failed','cancelled','delivered')),
  delivery_id         text not null references public.delivery_options(id),
  delivery_name       text not null,
  delivery_fee_cents  integer not null check (delivery_fee_cents >= 0),
  subtotal_cents      integer not null check (subtotal_cents >= 0),
  total_cents         integer not null check (total_cents >= 0),
  currency            text not null default 'ZAR' check (currency = 'ZAR'),
  phone               text check (char_length(phone) <= 30),
  address             jsonb not null default '{}'::jsonb,
  paystack_reference  text,
  created_at          timestamptz not null default now(),
  paid_at             timestamptz
);
create index if not exists orders_user_idx on public.orders (user_id, created_at desc);

create table if not exists public.order_items (
  id               uuid primary key default gen_random_uuid(),
  order_id         uuid not null references public.orders(id) on delete cascade,
  product_id       text not null references public.products(id),
  name             text not null,
  unit             text not null,
  unit_price_cents integer not null check (unit_price_cents >= 0),
  qty              integer not null check (qty between 1 and 50)
);
create index if not exists order_items_order_idx on public.order_items (order_id);

-- 4. Row Level Security: nothing is readable or writable unless a policy says so
alter table public.profiles         enable row level security;
alter table public.products         enable row level security;
alter table public.delivery_options enable row level security;
alter table public.orders           enable row level security;
alter table public.order_items      enable row level security;

create policy "catalogue is public"  on public.products         for select using (active);
create policy "delivery is public"   on public.delivery_options for select using (active);

create policy "own profile read"     on public.profiles for select to authenticated using (id = auth.uid());
create policy "own profile update"   on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- Customers can only READ their own orders. They can never insert or change one
-- directly: orders are created by create_order() below and marked paid by the
-- Paystack webhook (service role), so nobody can set their own price or status.
create policy "own orders read"      on public.orders for select to authenticated using (user_id = auth.uid());
create policy "own order items read" on public.order_items for select to authenticated
  using (exists (select 1 from public.orders o where o.id = order_id and o.user_id = auth.uid()));

-- 5. create_order(): prices come from this database, never from the browser
create or replace function public.create_order(
  p_items    jsonb,      -- [{"product_id":"apples","qty":2}, ...]
  p_delivery text,       -- delivery_options.id
  p_phone    text,
  p_address  jsonb
) returns table (id uuid, ref text, total_cents integer)
language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_del  public.delivery_options%rowtype;
  v_sub  integer := 0;
  v_ref  text;
  v_id   uuid;
  v_item jsonb;
  v_prod public.products%rowtype;
  v_qty  integer;
begin
  if v_user is null then raise exception 'Please sign in first.'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0
     or jsonb_array_length(p_items) > 40 then
    raise exception 'Your cart is empty or too large.';
  end if;

  select * into v_del from public.delivery_options where delivery_options.id = p_delivery and active;
  if not found then raise exception 'Choose a delivery option.'; end if;
  if v_del.needs_address and coalesce(trim(p_address->>'street'), '') = '' then
    raise exception 'Enter a delivery address.';
  end if;

  v_ref := 'RM-' || upper(substr(encode(gen_random_bytes(5), 'hex'), 1, 8));
  insert into public.orders (ref, user_id, delivery_id, delivery_name, delivery_fee_cents,
                             subtotal_cents, total_cents, phone, address)
  values (v_ref, v_user, v_del.id, v_del.name, v_del.fee_cents, 0, 0,
          left(p_phone, 30),
          jsonb_build_object('street', left(coalesce(p_address->>'street',''), 120),
                             'suburb', left(coalesce(p_address->>'suburb',''), 80),
                             'city',   left(coalesce(p_address->>'city',''), 80),
                             'code',   left(coalesce(p_address->>'code',''), 10),
                             'note',   left(coalesce(p_address->>'note',''), 200)))
  returning orders.id into v_id;

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_qty := (v_item->>'qty')::integer;
    select * into v_prod from public.products
      where products.id = v_item->>'product_id' and active and in_stock;
    if not found or v_qty is null or v_qty < 1 or v_qty > 50 then
      raise exception 'One of the items in your cart is not available.';
    end if;
    insert into public.order_items (order_id, product_id, name, unit, unit_price_cents, qty)
    values (v_id, v_prod.id, v_prod.name, v_prod.unit, v_prod.price_cents, v_qty);
    v_sub := v_sub + v_prod.price_cents * v_qty;
  end loop;

  update public.orders
     set subtotal_cents = v_sub, total_cents = v_sub + v_del.fee_cents
   where orders.id = v_id;

  return query select v_id, v_ref, v_sub + v_del.fee_cents;
end $$;

revoke all on function public.create_order(jsonb, text, text, jsonb) from public, anon;
grant execute on function public.create_order(jsonb, text, text, jsonb) to authenticated;

-- 6. Starting catalogue (edit prices to your real ones in Table Editor) -----
insert into public.delivery_options (id, name, description, fee_cents, needs_address) values
  ('local',   'Local delivery in Pretoria', 'Delivered to your door within Pretoria', 5000, true),
  ('pickup',  'Pickup point',               'Collect from an agreed pickup point',     3000, false),
  ('collect', 'Collect from Rami''s',       'Free. Collect from us in Pretoria',          0, false)
on conflict (id) do nothing;

insert into public.products (id, name, description, category, unit, price_cents, image) values
  ('apples',   'Apples',      'Crisp, sweet apples. Good for lunch boxes and snacking.',         'Fruit',      'kg',    3000, 'img/p-apples.jpg'),
  ('bananas',  'Bananas',     'Ripe bananas for breakfast, smoothies and baking.',               'Fruit',      'kg',    1800, 'img/p-bananas.jpg'),
  ('oranges',  'Oranges',     'Juicy oranges, full of vitamin C.',                               'Fruit',      'kg',    4000, 'img/p-oranges.jpg'),
  ('tomatoes', 'Tomatoes',    'Firm, red tomatoes for salads, stews and braais.',                'Vegetables', 'kg',    4000, 'img/p-tomatoes.jpg'),
  ('potatoes', 'Potatoes',    'All-round potatoes for mash, chips and roasting.',                'Vegetables', 'kg',    1300, 'img/p-potatoes.jpg'),
  ('onions',   'Onions',      'Everyday cooking onions.',                                        'Vegetables', 'kg',    2500, 'img/p-onions.jpg'),
  ('lettuce',  'Lettuce',     'Fresh, crunchy lettuce heads.',                                   'Greens',     'head',  2500, 'img/p-lettuce.jpg'),
  ('lemons', 'Lemons', 'Bright, juicy lemons for drinks, cooking and baking.', 'Fruit', 'kg', 3000, 'img/p-lemons.jpg'),
  ('pears', 'Pears', 'Sweet, soft pears. Ripe and ready to eat.', 'Fruit', 'kg', 3500, 'img/p-pears.jpg'),
  ('beetroot', 'Beetroot', 'Earthy beetroot with fresh leaves. Roast it, boil it or grate it raw.', 'Vegetables', 'kg', 1500, 'img/p-beetroot.jpg'),
  ('carrots', 'Carrots', 'Sweet, crunchy carrots with fresh tops.', 'Vegetables', 'kg', 1500, 'img/p-carrots.jpg'),
  ('cabbage', 'Cabbage', 'Fresh, crisp cabbage heads for salads, stir-fries and braai sides.', 'Vegetables', 'head', 3000, 'img/p-cabbage.jpg'),
  ('herbs',    'Fresh herbs', 'A fragrant bunch of fresh herbs. Ask us which are in today.',     'Greens',     '10g', 1200, 'img/p-herbs.jpg')
on conflict (id) do nothing;
