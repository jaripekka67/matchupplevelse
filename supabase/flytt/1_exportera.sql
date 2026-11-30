-- Flytt av Matchupplevelse_dev till schemat matchupplevelse i ledarportal_dev.
-- STEG 1: kör i SQL Editor i det GAMLA projektet (Matchupplevelse_dev). Skriver inget, bara läser.
-- Resultatet är ETT JSON-värde i en cell. Klicka på cellen, kopiera värdet och spara det som en fil
-- (till exempel flytt.json, ligger utanför git, innehåller lösenordshashar). Läggs in i steg 2.
-- Tomma tabeller ger tomma listor. Bara användare som tabellerna refererar till tas med.

with u as (
  select id from auth.users where id in (
    select user_id from public.club_members
    union select user_id from public.platform_admins
    union select user_id from public.team_members
    union select user_id from public.federation_reps
    union select invited_by from public.club_invites where invited_by is not null
    union select invited_by from public.team_invites where invited_by is not null
  )
)
select jsonb_build_object(
  'users', (select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'email', a.email, 'encrypted_password', a.encrypted_password,
      'email_confirmed_at', a.email_confirmed_at, 'created_at', a.created_at,
      'raw_user_meta_data', a.raw_user_meta_data)), '[]') from auth.users a join u using (id)),
  'clubs',            (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.clubs t),
  'platform_admins',  (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.platform_admins t),
  'club_members',     (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.club_members t),
  'teams',            (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.teams t),
  'team_members',     (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.team_members t),
  'subteams',         (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.subteams t),
  'series',           (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.series t),
  'fixtures',         (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.fixtures t),
  'match_evenness',   (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.match_evenness t),
  'federation_reps',  (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.federation_reps t),
  'club_invites',     (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.club_invites t),
  'team_invites',     (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.team_invites t)
) as flytt;
