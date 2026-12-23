-- ============================================================================
-- Unimate legacy ("v1") schema rebuild
--
-- Recreates the original database schema this app was built against:
--   profiles, categories, listings, listing_images, listing_videos, chats,
--   messages, deals, listing_reviews, saved_listings, admins,
--   push_subscriptions
-- plus RLS policies, triggers, admin RPCs, realtime and storage buckets.
--
-- Idempotent: safe to re-run.
-- ============================================================================

-- ---------------------------------------------------------------- helpers --
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ----------------------------------------------------------------- tables --
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  avatar_url text,
  bio text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text,
  slug text,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references auth.users(id) on delete cascade,
  category_id uuid references public.categories(id) on delete set null,
  title text not null,
  description text,
  short_description text,
  price numeric not null default 0,
  currency text not null default 'BDT',
  condition text,
  negotiable boolean not null default false,
  location text,
  stock_count integer not null default 1,
  attributes jsonb not null default '{}'::jsonb,
  offer_percent numeric,
  original_price numeric,
  image_url text,
  image_urls jsonb not null default '[]'::jsonb,
  status text not null default 'active',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.listing_images (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  image_url text not null,
  is_primary boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.listing_videos (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  video_url text not null,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.chats (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid references public.listings(id) on delete cascade,
  buyer_id uuid not null references auth.users(id) on delete cascade,
  seller_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint chats_listing_buyer_key unique (listing_id, buyer_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid not null references public.chats(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid references auth.users(id) on delete set null,
  text text not null default '',
  media_url text,
  media_type text,
  is_read boolean not null default false,
  is_deleted boolean not null default false,
  is_edited boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.deals (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid references public.chats(id) on delete set null,
  listing_id uuid references public.listings(id) on delete set null,
  buyer_id uuid not null references auth.users(id) on delete cascade,
  seller_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'completed',
  created_at timestamptz not null default now()
);

create table if not exists public.listing_reviews (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  reviewer_id uuid not null references auth.users(id) on delete cascade,
  rating integer not null check (rating between 1 and 5),
  review_text text,
  created_at timestamptz not null default now()
);

create table if not exists public.saved_listings (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint saved_listings_user_listing_key unique (user_id, listing_id)
);

create table if not exists public.admins (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique,
  p256dh text,
  auth text,
  user_agent text,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------- indexes --
create index if not exists listings_seller_id_idx on public.listings (seller_id);
create index if not exists listings_category_id_idx on public.listings (category_id);
create index if not exists listings_status_idx on public.listings (status);
create index if not exists listing_images_listing_id_idx on public.listing_images (listing_id);
create index if not exists listing_videos_listing_id_idx on public.listing_videos (listing_id);
create index if not exists chats_buyer_id_idx on public.chats (buyer_id);
create index if not exists chats_seller_id_idx on public.chats (seller_id);
create index if not exists chats_listing_id_idx on public.chats (listing_id);
create index if not exists messages_chat_id_idx on public.messages (chat_id);
create index if not exists messages_chat_unread_idx on public.messages (chat_id, is_read);
create index if not exists deals_buyer_id_idx on public.deals (buyer_id);
create index if not exists deals_seller_id_idx on public.deals (seller_id);
create index if not exists deals_chat_id_idx on public.deals (chat_id);
create index if not exists listing_reviews_listing_id_idx on public.listing_reviews (listing_id);
create index if not exists saved_listings_user_id_idx on public.saved_listings (user_id);
create index if not exists saved_listings_listing_id_idx on public.saved_listings (listing_id);
create index if not exists push_subscriptions_user_id_idx on public.push_subscriptions (user_id);

-- ----------------------------------------------------- RLS helper functions
create or replace function public.is_admin()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (select 1 from public.admins a where a.user_id = auth.uid());
$$;

create or replace function public.is_chat_participant(p_chat_id uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (
    select 1 from public.chats c
    where c.id = p_chat_id
      and (c.buyer_id = auth.uid() or c.seller_id = auth.uid())
  );
$$;

create or replace function public.is_listing_owner(p_listing_id uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (
    select 1 from public.listings l
    where l.id = p_listing_id and l.seller_id = auth.uid()
  );
$$;

grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_chat_participant(uuid) to authenticated;
grant execute on function public.is_listing_owner(uuid) to authenticated;

-- ------------------------------------------------------- updated_at triggers
drop trigger if exists profiles_set_updated_at on public.profiles;
create trigger profiles_set_updated_at before update on public.profiles
  for each row execute function public.set_updated_at();

drop trigger if exists listings_set_updated_at on public.listings;
create trigger listings_set_updated_at before update on public.listings
  for each row execute function public.set_updated_at();

-- ----------------------------------------------- new-user profile trigger --
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, full_name, avatar_url)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', ''),
    new.raw_user_meta_data->>'avatar_url'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ------------------------------------------------ message recipient trigger
create or replace function public.set_message_recipient()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_buyer uuid;
  v_seller uuid;
begin
  if new.recipient_id is null then
    select c.buyer_id, c.seller_id into v_buyer, v_seller
      from public.chats c where c.id = new.chat_id;
    if new.sender_id = v_buyer then
      new.recipient_id := v_seller;
    elsif new.sender_id = v_seller then
      new.recipient_id := v_buyer;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists messages_set_recipient on public.messages;
create trigger messages_set_recipient before insert on public.messages
  for each row execute function public.set_message_recipient();

-- -------------------------------------------------------------------- RPCs -
create or replace function public.get_auth_users()
returns table (id uuid, email text, last_sign_in_at timestamptz)
language sql
security definer
stable
set search_path = public
as $$
  select u.id, u.email::text, u.last_sign_in_at
  from auth.users u
  where exists (select 1 from public.admins a where a.user_id = auth.uid())
  order by u.created_at desc;
$$;

create or replace function public.delete_auth_user(target_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.admins a where a.user_id = auth.uid()) then
    raise exception 'Not authorized';
  end if;
  if target_user_id = auth.uid() then
    raise exception 'You cannot delete your own account';
  end if;
  delete from auth.users where id = target_user_id;
end;
$$;

revoke all on function public.get_auth_users() from public, anon;
grant execute on function public.get_auth_users() to authenticated;
revoke all on function public.delete_auth_user(uuid) from public, anon;
grant execute on function public.delete_auth_user(uuid) to authenticated;

-- --------------------------------------------------------------- RLS enable
alter table public.profiles enable row level security;
alter table public.categories enable row level security;
alter table public.listings enable row level security;
alter table public.listing_images enable row level security;
alter table public.listing_videos enable row level security;
alter table public.chats enable row level security;
alter table public.messages enable row level security;
alter table public.deals enable row level security;
alter table public.listing_reviews enable row level security;
alter table public.saved_listings enable row level security;
alter table public.admins enable row level security;
alter table public.push_subscriptions enable row level security;

-- ---------------------------------------------------------------- policies --
-- profiles
drop policy if exists "Profiles are viewable by authenticated users" on public.profiles;
create policy "Profiles are viewable by authenticated users" on public.profiles
  for select to authenticated using (true);
drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile" on public.profiles
  for insert to authenticated with check (id = auth.uid());
drop policy if exists "Users can update own profile" on public.profiles;
create policy "Users can update own profile" on public.profiles
  for update to authenticated
  using (id = auth.uid() or public.is_admin())
  with check (id = auth.uid() or public.is_admin());
drop policy if exists "Users can delete own profile" on public.profiles;
create policy "Users can delete own profile" on public.profiles
  for delete to authenticated using (id = auth.uid() or public.is_admin());

-- categories
drop policy if exists "Categories are viewable by authenticated users" on public.categories;
create policy "Categories are viewable by authenticated users" on public.categories
  for select to authenticated using (true);
drop policy if exists "Admins can manage categories" on public.categories;
create policy "Admins can manage categories" on public.categories
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- listings
drop policy if exists "Active listings are viewable" on public.listings;
create policy "Active listings are viewable" on public.listings
  for select to authenticated
  using (status = 'active' or seller_id = auth.uid() or public.is_admin());
drop policy if exists "Users can create own listings" on public.listings;
create policy "Users can create own listings" on public.listings
  for insert to authenticated with check (seller_id = auth.uid());
drop policy if exists "Sellers can update own listings" on public.listings;
create policy "Sellers can update own listings" on public.listings
  for update to authenticated
  using (seller_id = auth.uid() or public.is_admin())
  with check (seller_id = auth.uid() or public.is_admin());
drop policy if exists "Sellers can delete own listings" on public.listings;
create policy "Sellers can delete own listings" on public.listings
  for delete to authenticated using (seller_id = auth.uid() or public.is_admin());

-- listing_images
drop policy if exists "Listing images are viewable" on public.listing_images;
create policy "Listing images are viewable" on public.listing_images
  for select to authenticated using (true);
drop policy if exists "Listing owners can manage images" on public.listing_images;
create policy "Listing owners can manage images" on public.listing_images
  for all to authenticated
  using (public.is_listing_owner(listing_id) or public.is_admin())
  with check (public.is_listing_owner(listing_id) or public.is_admin());

-- listing_videos
drop policy if exists "Listing videos are viewable" on public.listing_videos;
create policy "Listing videos are viewable" on public.listing_videos
  for select to authenticated using (true);
drop policy if exists "Listing owners can manage videos" on public.listing_videos;
create policy "Listing owners can manage videos" on public.listing_videos
  for all to authenticated
  using (public.is_listing_owner(listing_id) or public.is_admin())
  with check (public.is_listing_owner(listing_id) or public.is_admin());

-- chats
drop policy if exists "Chats are viewable by participants" on public.chats;
create policy "Chats are viewable by participants" on public.chats
  for select to authenticated
  using (buyer_id = auth.uid() or seller_id = auth.uid() or public.is_admin());
drop policy if exists "Buyers can start chats" on public.chats;
create policy "Buyers can start chats" on public.chats
  for insert to authenticated with check (buyer_id = auth.uid());
drop policy if exists "Participants can update chats" on public.chats;
create policy "Participants can update chats" on public.chats
  for update to authenticated
  using (buyer_id = auth.uid() or seller_id = auth.uid())
  with check (buyer_id = auth.uid() or seller_id = auth.uid());
drop policy if exists "Participants can delete chats" on public.chats;
create policy "Participants can delete chats" on public.chats
  for delete to authenticated
  using (buyer_id = auth.uid() or seller_id = auth.uid());

-- messages
drop policy if exists "Messages are viewable by chat participants" on public.messages;
create policy "Messages are viewable by chat participants" on public.messages
  for select to authenticated
  using (public.is_chat_participant(chat_id) or public.is_admin());
drop policy if exists "Participants can send messages" on public.messages;
create policy "Participants can send messages" on public.messages
  for insert to authenticated
  with check (sender_id = auth.uid() and public.is_chat_participant(chat_id));
drop policy if exists "Participants can update messages" on public.messages;
create policy "Participants can update messages" on public.messages
  for update to authenticated
  using (public.is_chat_participant(chat_id))
  with check (public.is_chat_participant(chat_id));
drop policy if exists "Senders can delete own messages" on public.messages;
create policy "Senders can delete own messages" on public.messages
  for delete to authenticated using (sender_id = auth.uid());

-- deals
drop policy if exists "Deals are viewable by participants" on public.deals;
create policy "Deals are viewable by participants" on public.deals
  for select to authenticated
  using (buyer_id = auth.uid() or seller_id = auth.uid() or public.is_admin());
drop policy if exists "Participants can create deals" on public.deals;
create policy "Participants can create deals" on public.deals
  for insert to authenticated with check (buyer_id = auth.uid() or seller_id = auth.uid());
drop policy if exists "Participants can update deals" on public.deals;
create policy "Participants can update deals" on public.deals
  for update to authenticated
  using (buyer_id = auth.uid() or seller_id = auth.uid())
  with check (buyer_id = auth.uid() or seller_id = auth.uid());
drop policy if exists "Participants can delete deals" on public.deals;
create policy "Participants can delete deals" on public.deals
  for delete to authenticated
  using (buyer_id = auth.uid() or seller_id = auth.uid() or public.is_admin());

-- listing_reviews
drop policy if exists "Reviews are viewable" on public.listing_reviews;
create policy "Reviews are viewable" on public.listing_reviews
  for select to authenticated using (true);
drop policy if exists "Users can create own reviews" on public.listing_reviews;
create policy "Users can create own reviews" on public.listing_reviews
  for insert to authenticated with check (reviewer_id = auth.uid());
drop policy if exists "Reviewers can update own reviews" on public.listing_reviews;
create policy "Reviewers can update own reviews" on public.listing_reviews
  for update to authenticated
  using (reviewer_id = auth.uid() or public.is_admin())
  with check (reviewer_id = auth.uid() or public.is_admin());
drop policy if exists "Reviewers can delete own reviews" on public.listing_reviews;
create policy "Reviewers can delete own reviews" on public.listing_reviews
  for delete to authenticated using (reviewer_id = auth.uid() or public.is_admin());

-- saved_listings (same rules as 20260322_saved_listings.sql)
drop policy if exists "Users can view own saves" on public.saved_listings;
create policy "Users can view own saves" on public.saved_listings
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists "Users can insert own saves" on public.saved_listings;
create policy "Users can insert own saves" on public.saved_listings
  for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists "Users can delete own saves" on public.saved_listings;
create policy "Users can delete own saves" on public.saved_listings
  for delete to authenticated using (auth.uid() = user_id);
drop policy if exists "Anyone can count saves" on public.saved_listings;
create policy "Anyone can count saves" on public.saved_listings
  for select to authenticated using (true);

-- admins
drop policy if exists "Users can view own admin row" on public.admins;
create policy "Users can view own admin row" on public.admins
  for select to authenticated using (user_id = auth.uid() or public.is_admin());
drop policy if exists "Admins can add admins" on public.admins;
create policy "Admins can add admins" on public.admins
  for insert to authenticated with check (public.is_admin());
drop policy if exists "Admins can update admins" on public.admins;
create policy "Admins can update admins" on public.admins
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "Admins can delete admins" on public.admins;
create policy "Admins can delete admins" on public.admins
  for delete to authenticated using (public.is_admin());

-- push_subscriptions
drop policy if exists "Users manage own push subscriptions" on public.push_subscriptions;
create policy "Users manage own push subscriptions" on public.push_subscriptions
  for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ----------------------------------------------------------------- grants --
grant usage on schema public to authenticated;
grant select, insert, update, delete on
  public.profiles, public.categories, public.listings, public.listing_images,
  public.listing_videos, public.chats, public.messages, public.deals,
  public.listing_reviews, public.saved_listings, public.admins,
  public.push_subscriptions
to authenticated;

revoke all on
  public.profiles, public.categories, public.listings, public.listing_images,
  public.listing_videos, public.chats, public.messages, public.deals,
  public.listing_reviews, public.saved_listings, public.admins,
  public.push_subscriptions
from anon;

-- ---------------------------------------------------------------- realtime --
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages'
     ) then
    execute 'alter publication supabase_realtime add table public.messages';
  end if;
end;
$$;

-- ---------------------------------------------------------------- storage --
insert into storage.buckets (id, name, public)
values
  ('avatars', 'avatars', true),
  ('chat-media', 'chat-media', true),
  ('listing-images', 'listing-images', true)
on conflict (id) do update set public = true;

drop policy if exists "Public media is readable" on storage.objects;
create policy "Public media is readable" on storage.objects
  for select to authenticated
  using (bucket_id in ('avatars', 'chat-media', 'listing-images'));

drop policy if exists "Authenticated users can upload media" on storage.objects;
create policy "Authenticated users can upload media" on storage.objects
  for insert to authenticated
  with check (bucket_id in ('avatars', 'chat-media', 'listing-images'));

drop policy if exists "Owners can update media" on storage.objects;
create policy "Owners can update media" on storage.objects
  for update to authenticated
  using (bucket_id in ('avatars', 'chat-media', 'listing-images') and owner = auth.uid())
  with check (bucket_id in ('avatars', 'chat-media', 'listing-images') and owner = auth.uid());

drop policy if exists "Owners can delete media" on storage.objects;
create policy "Owners can delete media" on storage.objects
  for delete to authenticated
  using (bucket_id in ('avatars', 'chat-media', 'listing-images') and owner = auth.uid());

-- ------------------------------------------------------- starter categories -
insert into public.categories (name, slug, description, sort_order)
select v.name, v.slug, v.description, v.sort_order
from (values
  ('Books & Stationery', 'books-stationery', 'Textbooks, novels, notebooks and stationery', 1),
  ('Electronics', 'electronics', 'Phones, laptops, accessories and gadgets', 2),
  ('Furniture', 'furniture', 'Dorm and room furniture', 3),
  ('Clothing & Accessories', 'clothing-accessories', 'Clothes, shoes and accessories', 4),
  ('Sports & Fitness', 'sports-fitness', 'Sports gear and fitness equipment', 5),
  ('Other', 'other', 'Everything else', 6)
) as v(name, slug, description, sort_order)
where not exists (select 1 from public.categories);

-- Ask PostgREST to pick up the new schema immediately
notify pgrst, 'reload schema';
