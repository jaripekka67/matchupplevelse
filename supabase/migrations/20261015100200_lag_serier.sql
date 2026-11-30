-- Migration 2: lag (teams/subteams), truppmedlemskap, serier och rollhjälpare som
-- beror på lag. Bygger på migration 1 (clubs, club_members, is_superadmin/is_admin/is_active).
--
-- Appen används bara för spelformer upp till 7 mot 7. Det bärs av subteams.game_format
-- som har en CHECK som bara tillåter 3v3, 5v5 och 7v7.

-- ---------------------------------------------------------------------------
-- Tabeller
-- ---------------------------------------------------------------------------

-- Ett lag (truppnivå) hör till en förening. "Lagledare" är medlemmar i team_members.
create table matchupplevelse.teams (
  id      uuid primary key default gen_random_uuid(),
  club_id uuid not null references matchupplevelse.clubs (id) on delete cascade,
  name    text not null,
  unique (club_id, name)
);

create index teams_club_id_idx on matchupplevelse.teams (club_id);

create table matchupplevelse.team_members (
  user_id    uuid not null references auth.users (id) on delete cascade,
  team_id    uuid not null references matchupplevelse.teams (id) on delete cascade,
  head_coach boolean not null default false,
  primary key (user_id, team_id)
);

create index team_members_team_id_idx on matchupplevelse.team_members (team_id);

-- Undergrupp/åldersgrupp i ett lag, med spelform och FOGIS-id. Matcher hör till ett subteam.
-- game_format begränsas till ungdomsspelformer (upp till 7 mot 7).
create table matchupplevelse.subteams (
  id            uuid not null default gen_random_uuid(),
  team_id       uuid not null references matchupplevelse.teams (id) on delete cascade,
  name          text not null,
  game_format   text not null check (game_format in ('3v3', '5v5', '7v7')),
  fogis_team_id text,                                   -- lagets id hos förbundet (FOGIS)
  created_at    timestamptz not null default now(),
  primary key (id),
  -- Sammansatt nyckel så att matcher kan ha FK mot (id, team_id) och hållas i rätt lag.
  unique (id, team_id)
);

create index subteams_team_id_idx on matchupplevelse.subteams (team_id);

-- En serie (tävling) som ett lags matcher spelas i. competition_id är förbundets id.
create table matchupplevelse.series (
  id             uuid primary key default gen_random_uuid(),
  team_id        uuid not null references matchupplevelse.teams (id) on delete cascade,
  competition_id text not null,
  name           text not null,
  season         text,
  created_at     timestamptz not null default now(),
  unique (team_id, competition_id)
);

create index series_team_id_idx on matchupplevelse.series (team_id);

-- ---------------------------------------------------------------------------
-- Rollhjälpare (SECURITY DEFINER, läcker inte: returnerar null/false om anroparen
-- saknar åtkomst till föreningen).
-- ---------------------------------------------------------------------------

-- Truppens förening. Null om anroparen inte är aktiv i den föreningen.
create or replace function matchupplevelse.team_club(t uuid)
returns uuid
language sql stable security definer
set search_path = matchupplevelse
as $$
  select club_id from matchupplevelse.teams
  where id = t and matchupplevelse.is_active(club_id)
$$;

-- Föreningsadmin/superadmin, eller medlem i laget och i lagets förening.
create or replace function matchupplevelse.in_team(t uuid)
returns boolean
language sql stable security definer
set search_path = matchupplevelse
as $$
  select matchupplevelse.is_admin(matchupplevelse.team_club(t))
      or (
        matchupplevelse.is_active(matchupplevelse.team_club(t))
        and exists (
          select 1 from matchupplevelse.team_members
          where user_id = auth.uid() and team_id = t
        )
      )
$$;

revoke execute on function matchupplevelse.team_club(uuid) from public, anon;
revoke execute on function matchupplevelse.in_team(uuid)   from public, anon;
grant  execute on function matchupplevelse.team_club(uuid) to authenticated;
grant  execute on function matchupplevelse.in_team(uuid)   to authenticated;

-- ---------------------------------------------------------------------------
-- Triggers som håller föreningarna isär
-- ---------------------------------------------------------------------------

-- En lagmedlem måste vara medlem i lagets förening. Oberoende av vem som anropar
-- (joinar club_members mot teams i stället för att gå via team_club, som kräver åtkomst).
create or replace function matchupplevelse.team_members_check_club()
returns trigger
language plpgsql security definer
set search_path = matchupplevelse
as $$
begin
  if not exists (
    select 1
    from matchupplevelse.club_members cm
    join matchupplevelse.teams t on t.club_id = cm.club_id
    where cm.user_id = new.user_id and t.id = new.team_id
  ) then
    raise exception 'Användaren är inte medlem i lagets förening'
      using errcode = '23514';
  end if;
  return new;
end $$;

create trigger team_members_check_club
  before insert or update of user_id, team_id on matchupplevelse.team_members
  for each row execute function matchupplevelse.team_members_check_club();

-- Tas en användare bort ur föreningen försvinner även hens lagrader där.
create or replace function matchupplevelse.club_members_cleanup_teams()
returns trigger
language plpgsql security definer
set search_path = matchupplevelse
as $$
begin
  delete from matchupplevelse.team_members
  where user_id = old.user_id
    and team_id in (select id from matchupplevelse.teams where club_id = old.club_id);
  return old;
end $$;

create trigger club_members_cleanup_teams
  after delete on matchupplevelse.club_members
  for each row execute function matchupplevelse.club_members_cleanup_teams();

-- Ett lag får inte flyttas till en annan förening.
create or replace function matchupplevelse.teams_lock_club()
returns trigger
language plpgsql
as $$
begin
  if new.club_id is distinct from old.club_id then
    raise exception 'Ett lag kan inte flyttas till en annan förening'
      using errcode = '23514';
  end if;
  return new;
end $$;

create trigger teams_lock_club
  before update of club_id on matchupplevelse.teams
  for each row execute function matchupplevelse.teams_lock_club();

-- Triggerfunktioner ska aldrig kunna anropas via API:t.
revoke execute on function matchupplevelse.team_members_check_club()    from public, anon, authenticated;
revoke execute on function matchupplevelse.club_members_cleanup_teams() from public, anon, authenticated;
revoke execute on function matchupplevelse.teams_lock_club()            from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- RLS
--   Aktiva medlemmar i laget läser; bara föreningsadmin/superadmin skriver lag,
--   subteams och serier.
-- ---------------------------------------------------------------------------

alter table matchupplevelse.teams        enable row level security;
alter table matchupplevelse.team_members enable row level security;
alter table matchupplevelse.subteams     enable row level security;
alter table matchupplevelse.series       enable row level security;

-- teams
create policy teams_select on matchupplevelse.teams
  for select to authenticated
  using (matchupplevelse.in_team(id));

create policy teams_insert on matchupplevelse.teams
  for insert to authenticated
  with check (matchupplevelse.is_admin(club_id));

create policy teams_update on matchupplevelse.teams
  for update to authenticated
  using (matchupplevelse.is_admin(club_id))
  with check (matchupplevelse.is_admin(club_id));

create policy teams_delete on matchupplevelse.teams
  for delete to authenticated
  using (matchupplevelse.is_admin(club_id));

-- team_members
create policy team_members_select on matchupplevelse.team_members
  for select to authenticated
  using (user_id = auth.uid() or matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

create policy team_members_insert on matchupplevelse.team_members
  for insert to authenticated
  with check (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

create policy team_members_update on matchupplevelse.team_members
  for update to authenticated
  using (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)))
  with check (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

create policy team_members_delete on matchupplevelse.team_members
  for delete to authenticated
  using (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

-- subteams: alla i laget läser, bara admin skriver.
create policy subteams_select on matchupplevelse.subteams
  for select to authenticated
  using (matchupplevelse.in_team(team_id));

create policy subteams_insert on matchupplevelse.subteams
  for insert to authenticated
  with check (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

create policy subteams_update on matchupplevelse.subteams
  for update to authenticated
  using (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)))
  with check (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

create policy subteams_delete on matchupplevelse.subteams
  for delete to authenticated
  using (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

-- series: alla i laget läser, bara admin skriver.
create policy series_select on matchupplevelse.series
  for select to authenticated
  using (matchupplevelse.in_team(team_id));

create policy series_insert on matchupplevelse.series
  for insert to authenticated
  with check (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

create policy series_update on matchupplevelse.series
  for update to authenticated
  using (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)))
  with check (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));

create policy series_delete on matchupplevelse.series
  for delete to authenticated
  using (matchupplevelse.is_admin(matchupplevelse.team_club(team_id)));
