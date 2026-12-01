# Flytt av Matchupplevelse_dev till schemat `matchupplevelse` i ledarportal_dev

Syftet är att spara kostnad: ett Supabase-projekt mindre. Appens tabeller och funktioner ligger efter flytten i schemat
`matchupplevelse` (inte `public`) i ledarportalens projekt. Allt kördes förut i `public`, och `public.clubs`, `teams`,
`club_members` m.fl. finns även i ledarportalen, därför skulle de ha krockat.

Ändringarna ligger på grenen `schema-matchupplevelse`: migreringar, seed och tester med schemat omskrivet, `db: { schema }` i
klienten och i Edge Function `fogis-api`. Kör som i övriga delade projekt: migreringar för hand i SQL Editor, aldrig `supabase db push`.

## Före flytten
1. Ta en säkerhetskopia av Matchupplevelse_dev (Database → Backups, eller steg 1 nedan sparar all data som JSON).
2. Anteckna Netlify-variablerna (`VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`) och Auth-inställningarna i gamla projektet:
   Site URL, Redirect URLs, e-postmallar, inloggningsleverantörer. De ska läggas till i ledarportal_dev (de gäller hela projektet).
3. Anteckna secrets i gamla projektet: `FOGIS_API_KEY`.

## Flytten
1. **Schema:** i ledarportal_dev, kör migreringarna `supabase/migrations/20261015100100_…` till `…101000_…` i SQL Editor, i ordning.
   Den första skapar schemat och ger rättigheter. Lägg sedan `matchupplevelse` under Project Settings → API → Exposed schemas.
2. **Data:** kör `supabase/flytt/1_exportera.sql` i gamla projektet, spara JSON-värdet. Klistra in det i
   `supabase/flytt/2_importera.sql` och kör i ledarportal_dev. Användare med samma e-post som redan finns där behåller sitt konto,
   övriga skapas med samma id och lösenord. Kontrollraden (NOTICE) visar antal rader. Jämför med gamla projektet.
3. **Edge Function:** `supabase functions deploy fogis-api --project-ref <ledarportal_dev>` och
   `supabase secrets set FOGIS_API_KEY=… --project-ref <ledarportal_dev>`.
4. **Auth:** lägg Site URL och Redirect URLs för appen i ledarportal_dev (utan att ta bort ledarportalens egna).
5. **Netlify:** byt `VITE_SUPABASE_URL` och `VITE_SUPABASE_ANON_KEY` till ledarportal_dev och bygg om.
6. **Prova:** logga in, öppna förening, lag och serie, spara en matchupplevelse, förbundsvyn, FOGIS-import och en inbjudan.

## Avsluta gamla projektet
Projekt på betald plan går inte att pausa (Supabase: de körs alltid), så besparingen kommer först när projektet raderas.
Radering kan inte ångras. Gör därför så här, i ordning:

1. Spara `flytt.json` (all tabelldata och användarna, med lösenordshashar) på en säker plats, aldrig i git.
2. Ladda ner en backup under Database → Backups i gamla projektet.
3. Kontrollera att Storage är tomt (appen använder ingen storage) och att `fogis-api` är deployad i det nya projektet.
4. Använd appen mot ledarportal_dev i några dagar (inloggning, matcher, FOGIS-import) för att se om något saknas.
5. Radera under Project Settings → General → Delete project.

## Att känna till
- `auth.users` är gemensam. Inloggningen i appen fungerar nu med alla konton i ledarportal_dev, men åtkomst till data styrs som förut av
  `matchupplevelse.club_members` m.fl. Ett ledarportalkonto utan medlemskap ser alltså inget.
- Triggern `claim_invites_for_new_user` på `auth.users` körs för nya konton i hela projektet. Den gör bara något om e-posten har en inbjudan i
  `matchupplevelse`. Ledarportalens egen trigger heter `on_auth_user_created`, så de krockar inte.
- Lokalt: `supabase start` + `supabase db reset` fungerar som förut (kräver Docker). Testerna i `supabase/tests/` är omskrivna men inte körda ännu.
