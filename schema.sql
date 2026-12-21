-- Kör hela filen i Supabase: SQL Editor → New query → klistra in → Run

create table if not exists public.lists (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null default 'Matlista',
  created_at timestamptz not null default now()
);

create table if not exists public.items (
  id uuid primary key,
  list_id uuid not null references public.lists(id) on delete cascade,
  text text not null check (char_length(text) between 1 and 200),
  tags text[] not null default '{}',
  done boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Ingen direktåtkomst till tabellerna för anonyma användare.
-- Allt går via funktionerna nedan, som kräver rätt listkod.
alter table public.lists enable row level security;
alter table public.items enable row level security;

create or replace function public.create_list(p_name text default 'Matlista')
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  c text := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
begin
  insert into public.lists (code, name)
  values (c, left(coalesce(nullif(trim(p_name), ''), 'Matlista'), 60));
  return c;
end $$;

create or replace function public.get_list(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  l public.lists;
  result jsonb;
begin
  select * into l from public.lists where code = upper(trim(p_code));
  if not found then
    raise exception 'not_found';
  end if;

  select coalesce(
           jsonb_agg(jsonb_build_object(
             'id', i.id, 'text', i.text, 'tags', to_jsonb(i.tags), 'done', i.done
           ) order by i.created_at desc),
           '[]'::jsonb)
    into result
    from public.items i
   where i.list_id = l.id;

  return jsonb_build_object('name', l.name, 'items', result);
end $$;

create or replace function public.save_item(
  p_code text, p_id uuid, p_text text, p_tags text[], p_done boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  lid uuid;
begin
  select id into lid from public.lists where code = upper(trim(p_code));
  if lid is null then
    raise exception 'not_found';
  end if;

  insert into public.items (id, list_id, text, tags, done)
  values (p_id, lid, p_text, coalesce(p_tags, '{}'), coalesce(p_done, false))
  on conflict (id) do update
    set text = excluded.text,
        tags = excluded.tags,
        done = excluded.done,
        updated_at = now()
    where public.items.list_id = lid;
end $$;

create or replace function public.delete_item(p_code text, p_id uuid)
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.items i
   using public.lists l
   where i.id = p_id
     and i.list_id = l.id
     and l.code = upper(trim(p_code));
$$;

create or replace function public.clear_done(p_code text)
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.items i
   using public.lists l
   where i.list_id = l.id
     and l.code = upper(trim(p_code))
     and i.done;
$$;

grant execute on function public.create_list(text) to anon, authenticated;
grant execute on function public.get_list(text) to anon, authenticated;
grant execute on function public.save_item(text, uuid, text, text[], boolean) to anon, authenticated;
grant execute on function public.delete_item(text, uuid) to anon, authenticated;
grant execute on function public.clear_done(text) to anon, authenticated;
