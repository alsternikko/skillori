# Vad frågorna till GitHub kostar (23 december 2026)

GitHub svarar på 60 frågor i timmen utan inloggning, per nätadress. Appen, varje testkörning och allt annat på samma nät som frågar utan inloggning delar på dem. Appen skickar aldrig användarens inloggning för publika repon, så gränsen går inte att höja den vägen.

## Vad som räknas

| Fråga | Räknas |
|---|---|
| `api.github.com`, nytt svar (200) eller "finns inte" (404) | ja |
| `api.github.com` med ETag, oförändrat (304) | **ja**, mätt 22 december: kvarvarande frågor gick från 3 till 2 |
| `raw.githubusercontent.com` (SKILL.md, filer i diffbladet, plugin-manifest) | nej, mätt 23 december: 60 kvar före och efter |
| Som användaren, för privata repon | mot användarens egen gräns, inte de 60 |

En ETag sparar alltså överföring, inte frågor. Det som sparar frågor är att inte ställa dem.

## Vad en dag kostar

Räknat ur koden, med källorna på utvecklarens Mac: 9 publika repon, 1 privat och 4 plugins från Grok Build i egna repon. Claude Code-pluginen jämförs på version, bara med råfiler.

| Händelse | Före | Nu |
|---|---|---|
| Hel kontroll (var 6:e timme, "Check now") | 13, och 14 första gången efter start | samma |
| Omstart, senaste svaret yngre än 6 timmar, ingen privat källa | 0 | 0 |
| Omstart, senaste svaret yngre än 6 timmar, med en privat källa | **14** | **1** |
| Skillens sida, inget skiljer | 0 | 0 |
| Skillens sida, länkad kopia som skiljer sig | upp till ett dussin första gången, 0 så länge appen kör, minst 1 efter omstart | samma |
| Skillens sida, borttagen i källan | 2 första gången efter varje start | 2 första gången, sedan 1 per start |
| "All details", när något skiljer | 1 varje gång | 1, eller 0 om källan svarat senaste minuten |
| Diffbladet | 1 varje gång | 1, eller 0 om källan svarat senaste minuten |
| Efter en uppdatering | 1 per berörd källa | samma |

Den extra frågan för en privat källa är den publika som får "finns inte". Den ställs en gång per start, för att inloggningen aldrig ska skickas till ett repo som är publikt.

En dag med appen igång hela dygnet är ungefär fyra kontroller, drygt 50 frågor, högst 14 i samma timme. Det ryms. Det som inte rymdes var omstarter: med en privat källa räckte det med fem på en timme (70 frågor).

## Där samma träd frågades om igen

1. **Omstart med en privat källa.** Listan från en privat källa sparas inte, så den måste hämtas vid start, men då frågades också alla andra om. *Åtgärdat:* bara de privata källorna frågas (`InventoryStore.checkSources`).
2. **Detaljsidan och diffbladet** direkt efter varandra, efter en kontroll, eller när man bläddrar mellan skills från samma källa. *Åtgärdat:* `fileChanges(for:)` tar ett svar som är yngre än en minut (`GitHubTrees.tree(of:reusing:)`).
3. **Vad en viss commit gjorde**, i `lastChange(of:in:)`. *Åtgärdat:* svaret ändras aldrig och tas ur det sparade.
4. **En skill och en plugin från samma repo**, i samma kontroll: repot frågas en gång för skills och en gång för plugins. Kvar. Inget sådant par finns på utvecklarens Mac.
5. **En kontroll som begärs medan en annan pågår**, till exempel efter en uppdatering. Då frågades alla källor om, också när begäran bara gällde en. *Åtgärdat:* bara de källor som begärdes frågas om (`CheckScope`). "Check now" under en pågående kontroll frågar fortfarande alla.
6. **När GitHub bett appen vänta** frågas alla om efteråt, också de som hann svara. Kvar. Då har oftast en ny timme börjat.

"Check now", kontrollen var 6:e timme och kontrollen efter en uppdatering återanvänder aldrig något. När ett svar kom sparas inte på disk, så efter en omstart frågar detaljsidan och diffbladet på nytt.
