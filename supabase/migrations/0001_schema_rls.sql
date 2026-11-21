-- SPEC 04 — Esquema base + RLS
-- Tablas: games, profiles, scores, contact_messages

-- games: catálogo (espejo de GAMES en lib/data.ts, sin best/plays)
create table public.games (
  id         text primary key,
  title      text not null,
  short      text not null,
  long       text not null,
  cat        text not null check (cat in ('ARCADE', 'PUZZLE', 'SHOOTER', 'VERSUS')),
  cover      text not null,
  color      text not null check (color in ('cyan', 'magenta', 'green', 'yellow')),
  created_at timestamptz not null default now()
);

-- profiles: 1:1 con auth.users
create table public.profiles (
  id         uuid primary key references auth.users (id) on delete cascade,
  username   text not null unique check (char_length(username) between 3 and 20),
  created_at timestamptz not null default now()
);

-- scores: un registro por partida
create table public.scores (
  id         bigint generated always as identity primary key,
  user_id    uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  game_id    text not null references public.games (id),
  score      integer not null check (score >= 0),
  created_at timestamptz not null default now()
);

create index scores_game_score_idx on public.scores (game_id, score desc);
create index scores_user_id_idx on public.scores (user_id);

-- contact_messages: mensajes del formulario de /acerca
create table public.contact_messages (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 1 and 80),
  email      text not null check (char_length(email) between 3 and 254),
  message    text not null check (char_length(message) between 1 and 2000),
  created_at timestamptz not null default now()
);

-- RLS activo en las 4 tablas
alter table public.games            enable row level security;
alter table public.profiles         enable row level security;
alter table public.scores           enable row level security;
alter table public.contact_messages enable row level security;

-- games: lectura pública
create policy "games_select_public"
  on public.games for select
  to anon, authenticated
  using (true);

-- profiles: lectura pública, update solo del propio perfil (insert solo vía trigger)
create policy "profiles_select_public"
  on public.profiles for select
  to anon, authenticated
  using (true);

create policy "profiles_update_own"
  on public.profiles for update
  to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

-- scores: lectura pública, insert solo con user_id = usuario autenticado
create policy "scores_select_public"
  on public.scores for select
  to anon, authenticated
  using (true);

create policy "scores_insert_own"
  on public.scores for insert
  to authenticated
  with check ((select auth.uid()) = user_id);

-- contact_messages: insert anónimo/autenticado, sin SELECT (límites en los CHECK)
create policy "contact_messages_insert_public"
  on public.contact_messages for insert
  to anon, authenticated
  with check (true);

-- Trigger: crea el perfil al registrarse un usuario
create function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, username)
  values (
    new.id,
    coalesce(
      nullif(new.raw_user_meta_data ->> 'username', ''),
      'player_' || left(new.id::text, 8)
    )
  );
  return new;
end;
$$;

-- La función solo debe ejecutarla el trigger, no la API
revoke execute on function public.handle_new_user() from public, anon, authenticated;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();
