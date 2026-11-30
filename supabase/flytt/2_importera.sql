-- STEG 2: kör i SQL Editor i NYA projektet (ledarportal_dev), EFTER att alla migreringar i
-- supabase/migrations/ har körts (schemat matchupplevelse ska finnas och vara tomt).
-- Klistra in JSON-värdet från steg 1 där det står KLISTRA_IN_JSON_HÄR (mellan $json$ och $json$) och kör.
--
-- Användare: finns e-posten redan i ledarportal_dev används det kontot, och alla kopplingar flyttas
-- till det. Annars skapas användaren med samma id och lösenordshash (samma inloggning som förut).
-- Allt sker i en transaktion, så vid fel rullas allt tillbaka. Kör bara en gång mot ett tomt schema.

do $flytt$
declare
  d jsonb := $json$KLISTRA_IN_JSON_HÄR$json$;
  n int;
begin
  if (select count(*) from matchupplevelse.clubs) > 0 then
    raise exception 'Schemat matchupplevelse är inte tomt. Avbryter.';
  end if;

  -- Triggrar och främmande nycklar av under inläsningen (rader kommer redan konsekventa).
  set local session_replication_role = replica;

  -- Användare: gammalt id -> id i det nya projektet.
  create temp table umap (old_id uuid primary key, new_id uuid not null) on commit drop;
  insert into umap
  select (x->>'id')::uuid, coalesce(e.id, (x->>'id')::uuid)
  from jsonb_array_elements(d->'users') x
  left join auth.users e on lower(e.email) = lower(x->>'email');

  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          created_at, updated_at, raw_app_meta_data, raw_user_meta_data,
                          confirmation_token, recovery_token, email_change_token_new, email_change)
  select '00000000-0000-0000-0000-000000000000', (x->>'id')::uuid, 'authenticated', 'authenticated',
         x->>'email', x->>'encrypted_password', (x->>'email_confirmed_at')::timestamptz,
         (x->>'created_at')::timestamptz, now(), '{"provider":"email","providers":["email"]}',
         coalesce(x->'raw_user_meta_data', '{}'), '', '', '', ''
  from jsonb_array_elements(d->'users') x
  where not exists (select 1 from auth.users e where lower(e.email) = lower(x->>'email'));
  get diagnostics n = row_count;
  raise notice 'Nya användare: %', n;

  -- Tabeller utan användarkolumn.
  insert into matchupplevelse.clubs select * from jsonb_populate_recordset(null::matchupplevelse.clubs, d->'clubs');
  insert into matchupplevelse.teams select * from jsonb_populate_recordset(null::matchupplevelse.teams, d->'teams');
  insert into matchupplevelse.subteams select * from jsonb_populate_recordset(null::matchupplevelse.subteams, d->'subteams');
  insert into matchupplevelse.series select * from jsonb_populate_recordset(null::matchupplevelse.series, d->'series');
  insert into matchupplevelse.fixtures select * from jsonb_populate_recordset(null::matchupplevelse.fixtures, d->'fixtures');
  insert into matchupplevelse.match_evenness select * from jsonb_populate_recordset(null::matchupplevelse.match_evenness, d->'match_evenness');

  -- Tabeller med användarkolumn: id byts mot kontots id i nya projektet i JSON:en innan inläsning.
  -- Dubbletter (två gamla användare som blivit samma konto) hoppas över.
  insert into matchupplevelse.platform_admins
  select * from jsonb_populate_recordset(null::matchupplevelse.platform_admins, (
    select coalesce(jsonb_agg(jsonb_set(x, '{user_id}', to_jsonb(m.new_id))), '[]')
    from jsonb_array_elements(d->'platform_admins') x join umap m on m.old_id = (x->>'user_id')::uuid)) on conflict do nothing;

  insert into matchupplevelse.club_members
  select * from jsonb_populate_recordset(null::matchupplevelse.club_members, (
    select coalesce(jsonb_agg(jsonb_set(x, '{user_id}', to_jsonb(m.new_id))), '[]')
    from jsonb_array_elements(d->'club_members') x join umap m on m.old_id = (x->>'user_id')::uuid)) on conflict do nothing;

  insert into matchupplevelse.team_members
  select * from jsonb_populate_recordset(null::matchupplevelse.team_members, (
    select coalesce(jsonb_agg(jsonb_set(x, '{user_id}', to_jsonb(m.new_id))), '[]')
    from jsonb_array_elements(d->'team_members') x join umap m on m.old_id = (x->>'user_id')::uuid)) on conflict do nothing;

  insert into matchupplevelse.federation_reps
  select * from jsonb_populate_recordset(null::matchupplevelse.federation_reps, (
    select coalesce(jsonb_agg(jsonb_set(x, '{user_id}', to_jsonb(m.new_id))), '[]')
    from jsonb_array_elements(d->'federation_reps') x join umap m on m.old_id = (x->>'user_id')::uuid)) on conflict do nothing;

  -- Inbjudningar: invited_by pekar på en användare (eller är tom).
  insert into matchupplevelse.club_invites
  select * from jsonb_populate_recordset(null::matchupplevelse.club_invites, (
    select coalesce(jsonb_agg(jsonb_set(x, '{invited_by}', coalesce(to_jsonb(m.new_id), 'null'::jsonb))), '[]')
    from jsonb_array_elements(d->'club_invites') x left join umap m on m.old_id = (x->>'invited_by')::uuid)) on conflict do nothing;

  insert into matchupplevelse.team_invites
  select * from jsonb_populate_recordset(null::matchupplevelse.team_invites, (
    select coalesce(jsonb_agg(jsonb_set(x, '{invited_by}', coalesce(to_jsonb(m.new_id), 'null'::jsonb))), '[]')
    from jsonb_array_elements(d->'team_invites') x left join umap m on m.old_id = (x->>'invited_by')::uuid)) on conflict do nothing;

  -- Kontroll: antal rader per tabell. Jämför med steg 1 (eller med antalet i gamla projektet).
  raise notice 'clubs %, teams %, subteams %, series %, fixtures %, verdicts %, club_members %, team_members %',
    (select count(*) from matchupplevelse.clubs), (select count(*) from matchupplevelse.teams),
    (select count(*) from matchupplevelse.subteams), (select count(*) from matchupplevelse.series),
    (select count(*) from matchupplevelse.fixtures), (select count(*) from matchupplevelse.match_evenness),
    (select count(*) from matchupplevelse.club_members), (select count(*) from matchupplevelse.team_members);
end $flytt$;
