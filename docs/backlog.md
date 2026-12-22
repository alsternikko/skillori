# Backlog

Prioriterad i ordning inom varje etapp. Etapperna följer [produktbriefen §14](Skillori-produktbrief.md). Det som är levererat markeras ✅. Uppdaterad 16 november 2026. Appen läser inventeringen, kontrollerar källor och kan köra uppdateringar via `npx skills`. Version 0.1.0 (första betan) släpptes 14 november och laddas ner från skillori.app, som nu indexeras av sökmotorer.

## Etapp 0 — Verifiera integrationskontrakt

- ✅ Lokal inventering av skill-rötter och pluginmetadata ([rapport](research/lokal-inventering-2026-11-11.md))
- ✅ Verifiera att `skillFolderHash` = git-trädhash = GitHubs katalog-SHA
- ✅ Kompatibilitetsmatris från officiell dokumentation ([matris](research/kompatibilitetsmatris.md))
- ✅ Arkitekturbeslut 0001–0005 (0005: produktnamnet Skillori)
- ✅ Tre första visuella riktningar ([sammanfattning](design/visuella-riktningar-2026-11-11.md)). Underkända av produktägaren: når inte önskad nivå.
- ✅ Designbaseline från Mobbin ([baseline](design/mobbin-baseline-2026-11-11.md))
- ✅ Karaktärskälla: produktägaren lutar mest mot **instrument/precision** (2026-11-11, se [baseline §1](design/mobbin-baseline-2026-11-11.md))
- ✅ UI-grund utredd: native SwiftUI/AppKit med eget komponentlager `SkilloriUI` ([rapport](design/ui-bibliotek-utforskning.md))
- ✅ Visuell riktning Readout, omgång 1–4 ([riktning](design/visuell-riktning-readout-2026-11-12.md)). Den 14 november ersattes de platta accenterna av ljusblock (`LightField`, Spectral och Bloom), som produktägaren godkände.
- ✅ `skillori.app` är registrerad. DNS ligger hos GoDaddy och sajten på Vercel. Kvar: kontrollera varumärkesregister (produktägaren).
- ✅ **Teknisk spike**: menyradsapp, discovery mot riktiga rötter, signering och notarisering ([rapport](research/spike-2026-11-11.md)). Kvar: TCC för `~/Documents`, Claude Desktop-rötter, manuell kontroll av panelen.
- ✅ Grundläggande fixtures i tester (symlänkar, kopior, plugin-cache, föräldralös version, marketplace-klon, trasig länk, lockfil). Kvar: nästlade projektrötter, fler varianter av trasig front matter, symlänkloopar, fientliga fixtures (traversal, specialfiler).
- [ ] Läs `npx skills`-källkoden: exakt mappning agent → katalog för alla 15+ agenter, lockfilens schema per version.

## Etapp 1 — Läsande inventering

1. ✅ `SkilloriCore`: `SKILL.md`-parser (frontmatter, tolerant mot fel, ingen exekvering, högst 256 kB läses).
2. ✅ Git-trädhash i Swift + fil-manifest (testat mot `git write-tree` på fixtures).
3. Discovery-motor: rötter från adapterregler, gränser för djup/filer/storlek, symlänkupplösning med loopdetektion, fysisk deduplicering, undantag. **Delvis ✅:** rötter från adapterregler, symlänkupplösning och fysisk deduplicering. Kvar: gränser, loopdetektion, undantag.
4. ✅ Adapterregler v1: Claude Code, delad `~/.agents`, Cursor, Codex, Gemini CLI, OpenCode, Kiro och GitHub Copilot, samt Antigravity, Amp, Factory Droid, Devin och goose.
5. ✅ Proveniensadapter: `npx skills`-lockfil → källa + baseline-hash, `matchesBaseline`/`modified` lokalt.
6. Proveniensadaptrar läsande: Claude Code `installed_plugins.json`, Cursor plugin-cache, Codex `config.toml` → "Managed by …". **Delvis ✅:** "Managed by …" sätts i dag utifrån vilken rot en skill ligger i (plugin-cache, claude.ai, Cursor). Kvar: läsa `installed_plugins.json` och `config.toml`.
7. ✅ **Gruppera på distributionsenhet** (plugin) och visa egna skills först. Hanterat innehåll är 90 % av alla installationer (spikfynd 2). Biblioteket är ett träd med egna skills först och sedan "Managed by apps".
8. Begränsa agentmärken till agenter som finns installerade (spikfynd 3). Läs Codex `config.toml` för aktiverade plugins (spikfynd 4). **Delvis ✅ (16 november):** en skill visar bara agenter som har en app eller en inställningsmapp på datorn. Detaljvyn nämner de övriga som "Also read by …, if installed". ✅ Codex `config.toml` läses för `enabled` per plugin (16 november).
9. ✅ Markera "same name, different copy" med innehållsjämförelse (spikfynd 5). Klart 16 november: egna skills med samma namn hashas, och biblioteket skiljer "identical copies" från "versions". Panelen säger till när samma namn finns i olika versioner.
10. ✅ UI: menyradspanel (sammanfattning, senaste inventering), biblioteksfönster med sök/filter, detaljvy (sökväg, alias, agentkopplingar, källa, evidens), "Reveal in Finder", Coverage-vy (heter "Folders" i appen). **17 november:** biblioteket är omgjort ([omtag 2](design/plugin-uppdateringar-plan-2026-11-16.md)). Överst står det som behöver dig, med en mening och en knapp per sak. Under det finns två vägar in, dina skills och appernas. Detaljerna ligger på en sida per skill och en per app.
11. Inställningar: projektmappar, egna rötter, undantag. **Delvis ✅:** projektmappar, plus ett kort för appuppdateringar. Kvar: egna rötter, undantag.
12. ✅ Filbevakning (FSEvents) med debounce och periodisk avstämning. Klart 16 november: FSEvents bevakar mapparna med skills och lockfilens mapp, och appen läser om var 30:e minut och efter vila.

## Etapp 2 — Bevakning, diff och notiser (första kompletta MVP)

1. GitHub-källadapter: katalog-SHA via REST, ETag-cache, rate limit/backoff, offline/stale-status. **Delvis ✅ (13 november):** en fråga per källa utan konto (`UpstreamCheck.swift`), svar "not found", "asked to wait" och "no contact" hålls isär, och ett gammalt svar behålls med sitt eget datum när källan inte svarar. **✅ 16 november:** frågor skickas med ETag (det sparar överföring, men också ett 304-svar räknas mot gränsen, rättat 23 december), högst fyra går samtidigt, och appen väntar den tid GitHub anger efter en rate limit. Kvar: token för privata källor.
2. Uppdateringskontroll för lockfil-skills (R vs B) och plugin-commit-SHA:er där möjligt. **✅ för lockfil-skills (13 november):** statusarna Up to date, Update available, Held back, Changed here, Can't check, Not checked, No source och Managed visas i bibliotek, detaljvy, panel och menyikon. "Hold back" och "Release" finns, liksom "Copy update command" (`npx skills update <namn>`). Kontrollen var avstängd tills användaren slog på den, enligt briefen §5. **Ändrat 24 november:** den är på från start i nya installationer och väljs bort i stället, se Beslut under "Kvar efter 0.1.0". **✅ Claude Code-plugins (16 november):** jämförs per plugin mot marketplacen, mappvis mot den installerade commiten eller mot marketplacens låsta commit, och visas som "Plugin update". **✅ Cursor och Codex (16 november):** varje plugin jämförs med versionen i sitt manifest i källans repo, där källan är git-utcheckningens fjärradress (Cursor) eller manifestets `repository`. Codex lokala marketplaces följer med Codex och frågas inte. Codex `config.toml` läses för vilka plugins som är påslagna. **Omtag (18 november):** Cursor och Codex har ingen uppdateringsknapp för plugins: Cursor skickar ut sina plugins från sin server, och `codex plugin` saknar `update`. En nyare version i källan står därför som information på appens sida ("Newer at source"), inte i listan över det som behöver dig. Skillori frågar Codex själv (`codex plugin list --json`, verktyget i ChatGPT.app eller `codex` i skalet) vilka plugins Codex läser. Mappar som Codex lämnat kvar efter bytet av katalog (`openai-curated` → `openai-curated-remote`) får statusen "Not read". Finns pluginen i den nya katalogen får raden knappen "▶ Add again", som kör `codex plugin add <namn@katalog>`. Codex lägger till pluginen utan att fråga och ber om inloggning hos tjänsten först när pluginen används. En gammal mapp vars plugin Codex redan har lagt till igen står som "Left over". Codex tillfrågas på nytt när mapparna i dess cache ändras, eftersom en plugin från fjärrkatalogen kan sakna skill-filer på disken. `codex://plugins/<id>` provades först, men ChatGPT 26.1111 tar emot länken utan att visa pluginen. Plugins från Codex fjärrkatalog jämförs inte längre mot GitHub. En knapp som bara leder till sidan man redan står på visas inte.
3. "Link source…" för okända skills: repo-URL, underkatalog, ref/policy. Försök innehållsmatchning mot historik. **Delvis ✅ (13 november):** dialogen tar `owner/repo` eller en GitHub-adress, också till en mapp. Appen rangordnar källans skill-mappar: samma innehåll, samma namn, övriga. En länkad skill får status Up to date eller Differs from source, kan hållas tillbaka och kan länkas av. Länkar sparas i `sources.json`. **Matchning mot källans historik ✅ (22 december, inte släppt):** när sidan för en länkad kopia som skiljer sig öppnas jämförs den med de senaste versionerna i källans historik, högst 10. Är kopian en av dem står det att den är äldre och från vilken dag. Är hela historiken sedd utan träff står det att kopian inte finns i källans historik och troligen är ändrad här eller kommer någon annanstans ifrån. Det säkra beskedet uteblir när skillnaden kan ha en annan orsak: filer som äldre versioner av installeraren lät bli att ta med, länkar som kopierats som filer, en flytt gjord på en gren eller en mapp som kopierats innan den gamla togs bort. Uppslaget följer med när mappen bytt namn eller flyttats, och klarar en skill överst i repot, en länkad gren och privata repon. Annars står den neutrala texten kvar: längre historik, inget svar, GitHubs gräns nådd, en mapp som försvunnit och kommit tillbaka, eller en skillnad ingen behöver ha gjort för hand (körbarhet, Codex omskrivning). Det kostar upp till ett dussintal av de 60 frågor i timmen GitHub svarar på utan inloggning, därför aldrig i bakgrundskollen, och svar om en viss commit frågas bara en gång. Uppslaget ligger i kärnan (`GitHubTrees.history(of:at:in:isPrivate:)`), tar också bara mappens git-id och ger versionen och de commits den saknar, så att det kan användas för vanliga uppdateringar. Provas med `SKILLORI_ORIGIN_PROBE` (`App/Skillori/DebugOriginProbe.swift`). Kvar: andra källor än GitHub; grenar med snedstreck i namnet; historik längre än 10 versioner.
4. Diffvy (filnivå + textdiff, markering av scripts/exekveringsbit). **Delvis ✅ (16 november):** detaljvyn listar tillagda, ändrade och borttagna filer utifrån fil-id:n, med körbara filer först. **Textdiff ✅ (släppt i 0.2.44):** se "Vad en uppdatering ändrar" nedan.
5. SQLite/GRDB-lagring: policy, kandidater, notishistorik, check runs. Tills vidare ligger källsvar och "held back" i en JSON-fil (`~/Library/Application Support/Skillori/sources.json`).
6. Schemaläggning (var 6:e timme, paus, efter sömn), deduplicerade notiser, sekretessläge. **Delvis ✅:** var 6:e timme medan appen körs och vid "Check now". **✅ 16 november:** notiser för nya uppdateringar (en per kontroll, aldrig samma revision två gånger) och för körningar som slutar när inget fönster är framme. Appen kontrollerar efter sömn, och visar "No contact" när källorna inte svarar. Kvar: paus, sekretessläge.
7. Sparkle + DMG-pipeline + promosida (kan gå parallellt). **✅ byggt (14 november):** Sparkle 2.10.1 med egen användardriver, feed på `skillori.app/appcast.xml` och publik nyckel i `project.yml`. `scripts/release.sh` sköter version, bygge, notarisering, DMG, Dropbox, changelog och appcast. Sajten skillori.app har `/download` med nedladdningsräknare och `/changelog/`. Koncept B ("Three lights") är valt för promosidan, och detaljerna godkändes 15 november. ✅ Release 0.1.0 är notariserad och ligger i Dropbox, appcast och changelog är publicerade, och `noindex` är borttaget (14 november). Sajten har också sitemap och `robots.txt` (sitemapen byggs om av `release.sh`), share-bild (`site/og.jpg`) med og-taggar, och README beskriver release, nedladdningar och sitemap. Kvar: backup av den privata Sparkle-nyckeln, och att prova hela uppdateringsflödet i appen när nästa version finns.

## Publikt repo

- ✅ MIT-licens, README på engelska, CONTRIBUTING, SECURITY, dokumentindex och en GitHub Action som kör kärntesterna (14 november).
- ✅ Signeringen fungerar utan Apple-konto: ad hoc som standard, Developer ID läses från `Config/Signing.local.xcconfig`.
- ✅ Repot är publikt sedan 14 november, med historiken som den var. Kvar: `icomoon.ttf` saknar licenstext; lägg till en om produktägaren har en.
- ✅ Beskrivning, webbplats och topics på GitHub (14 november).
- ✅ Private vulnerability reporting är påslaget och social förhandsbild uppladdad. Sajten har GitHub-knappar i stället för "What's new", versionsetiketten länkar till changelogen och startsidans footer har raden "made with ♥" (14 november).

## Kvar efter 0.1.0

Att göra (produktägaren):
- [x] Flytta den privata Sparkle-nyckeln från `~/skillori-sparkle-private-key` till en lösenordshanterare och radera filen. Klart 22 december: kopian ligger i Lösenord, filen är raderad, och `release.sh` signerar med nyckeln i inloggningsnyckelringen som förut.

Att prova:
- [ ] Hela uppdateringsflödet i appen: en installerad 0.1.0 ska hitta och installera 0.1.1.
- [ ] Sitemap-steget i `release.sh` i en riktig release (det är bara provat på en kopia av sajten).
- [ ] En riktig `npx skills update` via körknappen.
- [ ] Klickflödet för Link source.
- [ ] Grok Build (f.d. Cursor, bytte namn 30 november): bevaka om `Cursor.app` byter namn på disken (Skillori letar redan efter båda namnen), om `~/.cursor` eller `.cursor-plugin/plugin.json` flyttar (då behövs nya rotregler, de gamla behålls) och om pluginkatalogen på cursor.com/marketplace flyttar. Se `docs/grok-build-namnbyte-plan-2026-12-02.md`.
- ✅ Att ändra bibliotekets storlek (15 november): fungerar, och fönstret stannar nu vid 900×520 när man drar det mindre (det krympte förbi gränsen i 0.1.0).

Beslut:
- ✅ Sparkles standardval (15 november): den dagliga kontrollen är påslagen från start och kan stängas av i inställningarna; Install startar om appen direkt. Inget ändras i koden.
- ✅ Påståendet "no tracking" (15 november): står kvar, eftersom appen inte har identifierare, cookies eller analys och räknaren bara sparar siffror. Privacy-rutan, footern och README nämner nu den dagliga frågan till skillori.app och räknaren.
- ✅ Detaljerna i promosidans koncept B (15 november): Orchid-rutan, texterna under rutorna, trädkortet och åtgärdsfältet behålls som de är.
- ✅ Panelens skillrad (15 november): visar bara den nya revisionen (`→ 6a0393c`), så att platsen går till namnet. Gammal → ny finns i biblioteket.
- ✅ Källkontrollerna är på från start (24 november, produktägarens beslut, avviker från briefen §5 där användaren slår på dem): appens löfte är att menyraden säger till när en källa ändrats, och den som hoppade över sista steget i första start fick aldrig se det. Så här gäller det:
  - Ny installation (varken `asksSources` eller `didFinishFirstStart` sparad): kontrollerna är på. Inget frågas på eget initiativ medan första start är uppe, varken macOS om notiser eller någon källa. Båda frågorna kommer när första start stängs, det vill säga efter att sista steget har visat vad som skickas. En kontroll som användaren själv ber om (Check now) körs ändå.
  - Sista steget i första start säger att kontrollerna är på och har knappen "Turn off checks". Ett nej sparas som `asksSources = false` direkt, och steget står kvar så att valet syns.
  - Stängs första start i förtid (Escape, eller Open Library på steg 3) räknas det inte som ett nej: kontrollerna börjar då. Avslutas appen med första start uppe sparas inget, och första start visas igen nästa gång.
  - Befintlig installation utan sparat val (första start avklarad före 0.2.25, där "Not now" inte sparade något) förblir av: där kan tystnaden betyda nej. Panelens rad "Update checks are off · Turn on" och inställningarna finns kvar för den.
  - Notisfrågan ställs också varje gång appen öppnas med kontrollerna på (24 november, efter produktägarens "Ja, bygg det"). macOS visar den bara om den aldrig har visats. Förut ställdes den bara när kontrollerna eller "Notify me" slogs på, så den som slog på kontrollerna före notiserna (0.2.0) fick aldrig frågan och därmed aldrig en notis. Det gällde produktägarens egen installation.
  - Efter granskning samma dag (0.2.27): väntan gäller varje installation som inte har gjort klart första start, även när ett val redan är sparat (den som slog av och på i sista steget och avslutade appen utan Done fick annars frågorna vid nästa start). Notiser räknas inte som berättade så länge macOS inte visar dem; när användaren har sagt ja berättar nästa kontroll om allt som väntar. Texterna i sista steget, inställningarna, sidfoten, README och CONTRIBUTING säger nu också att plugins frågas, att Codex tillfrågas om sina plugins (`codex plugin list`) och att det man själv har länkat frågas där man pekade.
  - Känt och lämnat: lämnas första start öppen körs inga kontroller på eget initiativ, och inget säger det.
  - Provas med `SKILLORI_FIRST_START_PROBE` (App/Skillori/DebugFirstStartProbe.swift) på en kopia av appen med eget bundle-id, så att de sparade valen inte är användarens.

## Etapp 3 — Begränsade säkra uppdateringar

**Påbörjat 13 november, på produktägarens begäran:** uppdateringen kan köras från appen. Kommandot visas i en kodruta med körknapp (panelen, detaljvyn) och som knappen "Update" i bibliotekets fasta rad. Appen startar `npx --yes skills update <namn> -g -y` genom användarens inloggningsskal, visar utskriften, och läser sedan om datorn och frågar källan igen. Det är installationsverktyget som skriver filerna; Skillori gör det inte själv. Namn skickas som argument, aldrig som skalsträng, och bara enkla mappnamn godtas. Inte provat mot en riktig uppdatering av den som byggde det. Kvar: backup och återställning, och uppdatering av skills som är länkade för hand. **16 november:** versionen av verktyget är fäst (`skills@1.7.6`), körningen kan stoppas, och ett hängande skal kan inte längre stoppa bakgrundskontrollerna.

Enligt briefen §10. Första kandidat: skills som ägs av `npx skills`. Antingen delegera till `npx skills update`, vilket kräver capability-verifiering och Node, eller ersätta katalogen själva med transaktion, backup och rollback.

## Dela skills

**✅ byggt (23 november, inte släppt):** Share-arket (`App/Skillori/ShareSheet.swift`) öppnas från "Share skills…" ovanför Your skills och från "Share…" på en skills sida, där bara den skillen är ikryssad. Man kryssar skills per källa (All, None, eller källans egen ruta) och får ett kommando som lägger till dem från sina källor med `npx skills`. Mottagaren behöver Node.js men inte Skillori.

- **Tre former av samma sak** (`SkilloriCore/ShareCommand.swift`): en rad för terminalen, samma rad med en begäran runt för en agent, och en skriptfil (`skills.sh`) via Save as file…. Valen "Paste into" och "Install for" kommer ihåg det senaste valet.
- **En rad, med `;` emellan.** Flera rader som klistras in tappas: installeraren läser resten av inmatningen, så bara första raden körs. En rad läses hel innan något körs. Skriptet stänger inmatningen för varje körning.
- **Namn väljs bara inom en mapp.** Skills som ligger i samma mapp i ett repo läggs till med `owner/repo/<mapp> -s namn…`, övriga med sin egen mapp. `-s` över ett helt repo tar första träffen, och ett repo kan ha samma namn två gånger (materic-inc/plugins).
- **Bara säkra tecken.** Texten byggs av repo-, mapp- och skillnamn med bokstäver, siffror, `.`, `_` och `-`. En skill som kräver annat lämnas utanför, och beskrivningar tas aldrig med: texten klistras in i skal och agenter av folk som inte skrev den.
- **Install for.** Utan vald agent tar installeraren de agenter den hittar, och alla den känner till (ett femtiotal mappar i hemkatalogen) om den inte hittar någon. En vald agent ger `-a <id>`.
- **Det som inte erbjuds** står som en mening under listan: skills utan källa, med försvunnen källa, från installationsskript, bakom egen nyckel, eller från annat än GitHub. Appars plugins finns inte med alls.

Provat: kommandot och skriptet för alla 25 skills på utvecklarens Mac i ett tillfälligt HOME (25 av 25 tillagda, samma mappar som här), och klick i arket med `SKILLORI_SHARE_PROBE` (utanför skärmen, med eget urklipp). Inte provat: Save as file… genom spardialogen, att dra filen till en annan app, en vända genom Slack, och PowerShell.

Kvar som idéer: att ta emot ett sådant kommando i Skillori (klistra in, kryssa, installera), plugins som marketplace-kommandon, en delningssida på skillori.app, och att följa en lista på en adress.

## Nya skills hos en källa

**✅ släppt i 0.2.39:** Skillori säger till när en källa du redan har skills från får en ny. Förut jämfördes bara det som redan var installerat, så `ui-research` hos `emilkowalski/skills` märktes inte.

- **Vad som är nytt:** listan över källans filer hämtas redan vid varje kontroll. Den första fullständiga listan är utgångsläget och ger ingen nyhet. Därefter är en skill ny om dess mappnamn inte har setts i källan förut. En flyttad skill, eller en som försvinner och kommer tillbaka, räknas inte, och inte heller det som dyker upp för att källan bytt gren eller flyttat sina mappar. Listor som GitHub kapar (`antigravity-awesome-skills`, över 11 000 `SKILL.md`) ger aldrig nyheter.
- **Vilka skills en källa har** läses med samma regel som `discoverSkills` i `npx skills` 1.7.6 (`SkillListing`), utom att agenters egna mappar (`.claude/skills`) bara räknas när källan inte har några skills på annat håll. Känt och lämnat: mappar som bara pekas ut av ett plugin-manifest i källan missas om den också har en `skills`-mapp.
- **I appen:** en rad per källa i "Things for you". En ny skill läggs till med "▶ Add" direkt på raden, flera leder till källans sida. "Skip" tar bort raden. Panelen har en rad och notisen nämner namnen. Menyikonen räknar fortfarande bara uppdateringar.
- **Källans sida** är ny: det som inte finns på datorn med beskrivning, "Read" och "▶ Add", och under det dina egna. Den nås från källans utfällda rad i Your skills, från "More from here" på en skills sida och från panelen.
- **Att lägga till** kör `add <owner/repo/mapp> -s <namn>` för de agenter som minst hälften av dina skills från källan finns i. Installeraren tömmer mappen den skriver till, och mappen får sitt namn av `SKILL.md`. Därför läses filen på nytt vid trycket, och finns något redan under det namnet läggs den inte till. Namnet skickas med så att installeraren stannar om den läser ett annat än det som kontrollerades.
- **Privata källor:** namnen på deras skills sparas inte på disken, bara märken (hashar) av det som setts.
- `SKILL.md` för en ny skill, och för dem som visas på källans sida, läses hos GitHub för att visa vad den är till för.

**Hur mycket du hör per källa (✅ byggt 21 december, inte släppt).** Alla källor är inte samlingar man följer. Hos Anthropic eller coreyhaines31 har man oftast plockat en skill av många, och de lägger till nya som inte har med dem att göra. Därför har varje källa ett av tre lägen, som väljs på källans sida:

- **Notify:** notis, rad i "Things for you" och rad i panelen, som i 0.2.39.
- **Quiet:** bara en markering på källans sida (New) och i biblioteket ("1 new"). Ingen notis, och det som kom medan källan var tyst räknas som berättat, så den ger ingen notis senare om den sätts till Notify.
- **Off:** nya skills räknas inte alls, och det som kommer medan källan är av räknas inte heller senare. Uppdateringar av dina egna skills därifrån kontrolleras som vanligt.

Tills du väljer sätts läget av hur stor del av källan du har: minst hälften ger Notify, annars Quiet (`SourceWatch.usual`). Det som är nytt just nu räknas inte in, annars skulle en nyhet själv kunna tysta sin källa, och läget visas inte förrän källan har gett en hel lista. Ditt val sparas i källans katalog och gäller sedan, vad du än lägger till eller tar bort. Sidan säger varför läget sattes när du inte valt själv. Idé för senare: räkna en ny skill som nära dina om den ligger i samma grupp i källans marketplace-fil.

Provas med `SKILLORI_NEWS_PROBE` (`App/Skillori/DebugNewsProbe.swift`) i ett tillfälligt HOME, med riktiga GitHub och riktiga installeraren.

## Skills som källan har tagit bort

**✅ släppt i 0.2.42 (22 december).** Tobbe tog bort `alster-case-page` ur alsterverse/alster-look. Skillori sa bara "It may have moved", och det fanns inget sätt att följa källan och ta bort sin kopia.

- **Borttagen eller flyttad:** källan svarar, mappen är borta, och varken mappnamnet, skillens namn eller namnet på mappen i källan finns någonstans i källans fullständiga lista (`SourceCatalog.offers`). Då är den borttagen. Commiten som tog bort den hämtas från GitHubs historik (ett anrop när sidan öppnas) och visas med datum och rubrik, och "Open change" leder dit. Är listan inte inne än (privat källa efter omstart) gäller den gamla texten om att den kan ha flyttat.
- **Två val:** "Remove…" och "Keep as local", på skillens sida och som rad bland det du har att göra (Keep vid sidan av). "Link…" finns kvar på sidan, för en skill som källan döpt om. Panelen och en notis säger att den är borttagen.
- **Remove** frågar först och säger var skillen ligger. Installerarens `remove -g` raderar `<mapp>/<namn>` för gott i ungefär 65 globala mappar, vad som än ligger där. Därför tittar Skillori först i alla de mapparna (`Removal.installerFolders`) och tar inte bort något om där finns något annat med namnet. Annars flyttar Skillori själv skillens mapp och dess länkar till Papperskorgen (där "Lägg tillbaka" fungerar), och kör sedan `npx skills remove <namn> -g -y`, som då bara stryker sin post i registret. Står posten kvar efteråt kan kommandot kopieras.
- **Efter granskningen:** mapparna letas upp under alla miljöer installeraren kan få: standardplatserna, appens egen och inloggningsskalets (både `zsh -lc` och `-lic`). Svarar inte skalet för alla variabler tas inget bort. Skillens mapp måste vara en riktig mapp i en av installerarens mappar, inte en länk till en egen kopia, och installerarens register måste gå att läsa och nämna den. Ett namn som liknar skillens hos källan (`foo` och `foo-skill`) räknas inte som borttaget, och historiken tillfrågas om ändringen flyttade mappen. Det görs innan något säger "removed", även i notisen.

Provas med `SKILLORI_REMOVE_PROBE` (`App/Skillori/DebugRemoveProbe.swift`) i ett tillfälligt HOME.

## Vad en uppdatering ändrar

**✅ släppt i 0.2.44 (22 december).** Innan man trycker Update ska man kunna läsa vad som byts ut, rad för rad, särskilt i filer som kan köras.

- **Var:** "See what changes" i uppdateringsrutan på skillens sida, för skills med en GitHub-källa (andra källor behåller "See what changed", som öppnar historiken). Ett blad listar filerna som ändras, körbara först med RUNS, och raderna under varje fil: tillagda i lila, borttagna i grått, tre rader runt varje ställe. Över 300 rader i en fil visas efter "Show all". Update finns i bladet.
- **Hämtning:** källans fil hämtas först när bladet öppnas, på samma väg som SKILL.md hämtas: raw.githubusercontent.com för öppna källor, inloggad bara för privata. Filen används bara om dess git-id är samma som i trädet den senaste kollen jämförde. Har källan ändrat filen sedan dess står det så, i stället för att visa en nyare fil än den som jämfördes.
- **Det som inte visas rad för rad:** filer som inte är text (bilder), bara andra radslut, bara ändrad körbarhet, och filer över 20 000 rader sammanlagt. Bladet säger vilket det är.
- **Diffen:** Myers algoritm i kärnan (`TextDiff`, `FileDiff`), utan beroenden.
- **Också för "differs from source" ✅ (släppt i 0.2.45):** en kopia som du länkat till GitHub men som installeraren inte kan ta över (den ligger i en mapp installeraren inte skriver) får "See how it differs". Samma blad, utan Update: − är rader bara i din kopia, + bara hos källan, och Close, Open source och Open history. Provas med samma probe i ett HOME där break-ui ligger länkad i `.codex/skills`.

**Sammanfattning i ord ✅ byggd 22 december, inte släppt.** Raderna säger lite till den som inte läser kod. Bladet börjar därför med en sammanfattning, gjord utan AI, och raderna ligger hopfällda under.

- **"What the author says":** commit-meddelandena för ändringarna din kopia saknar, med författarens ord. Versionen hittas i källans historik på innehållet, inte på datum (`GitHubTrees.history`), eftersom en commit kan vara skriven före installationen men nå källan efter. Hittas den inte visas de senaste ändringarna, och bladet säger att du kan ha några av dem redan. Rader för verktyg (co-authors, ärendenummer) tas bort. Commits som bara är märkta som underhåll nämns med titel. Kostar upp till ett dussin av GitHubs 60 frågor i timmen, bara när bladet öppnas.
- **"When your agent uses it":** `description` före och efter.
- **"What the files show":** instruktionernas längd, inställningar överst i SKILL.md (till exempel `allowed-tools`), avsnitt, filer som kommer, går eller kan köras, och webbadresser som din kopia inte nämner.
- **Regler:** bara det som setts sägs. En ändrad SKILL.md nämns alltid, en fil som inte lästs räknas upp, och inget kallas säkert. Text ur filer och meddelanden är opålitlig: den rensas, kapas, står inom citattecken eller med ett streck i kanten, och läses på en tid som växer rakt med längden.
- **Kod:** `SkillFacts.swift` (kärnan, med tester) och `App/Skillori/UpdateSummary.swift`.

Provas med `SKILLORI_DIFF_PROBE` (`App/Skillori/DebugDiffProbe.swift`) i ett tillfälligt HOME där break-ui gjorts äldre, eller med find-references från commit 5c2395f i ibelick/skills.

## Senare / idéer

- "Find more…": sök `SKILL.md` i vald katalog och föreslå nya rötter.
- Fler marketplaces (skills.sh-katalog, Claude Desktop-plugins).
- Visa vilka agenter en skill *saknas* i ("Install for Codex too?"), endast som information.
- Export/import av bevakningskonfiguration.
