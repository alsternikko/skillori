# Cursor heter Grok Build: plan (2 december 2026)

## Vad som har hänt

Källor: [grok.com: Cursor is now Grok Build](https://grok.com/news/cursor-is-now-grok-build) (30 november), [docs.grok.com: What's new](https://docs.grok.com/build/whats-new), [WinBuzzer](https://winbuzzer.com/2026/12/01/cursor-becomes-grok-build-with-a-rebuilt-ai-coding-workspace-xcxwbn/), [Engadget](https://www.engadget.com/2331630/cursor-has-been-officially-grok-ified/).

- Cursors skrivbordsapp heter **Grok Build** sedan 30 november. Ägare är SpaceXSI (SpaceX Super Intelligence), som köpte Anysphere i augusti.
- Den tidigare terminalprodukten Grok Build (TUI, kommandot `grok`, konfiguration i `~/.grok/`) blir skrivbordsappens följeslagare och kör nu Cursors agentmotor.
- **Logotypen behålls.** WinBuzzer citerar @build: Grok Build behåller Cursors logotyp.
- Från 7 december taggar man `@Build` i stället för `@Cursor` i Slack, GitHub, Linear och Jira. Det rör inte Skillori.
- Kommandot `agent` fungerar som förut.
- **Inte nämnt någonstans:** om appen byter namn på disken (`Cursor.app`), om `~/.cursor` flyttar, om `.cursor/skills`, `.cursor/plugins` och manifestet `.cursor-plugin/plugin.json` ändras, eller om terminalverktyget läser skills.

På den här datorn i dag: `/Applications/Cursor.app` 3.32.24 heter fortfarande Cursor (bundle-id `com.todesktop.230313mzl4w4u92`), `~/.cursor` används (ändrad 1 december) och `~/.grok` finns inte. (`Grok Bot.app` och `~/.grokbot` är en annan Anysphere-produkt och ingår inte här.)

## Princip

Byt det människor läser. Behåll det maskinen läser. Agentens id `cursor`, plugin-id:n med prefixet `cursor:`, mappvägarna, manifestvägen och allt som är sparat i inställningar (`ShareSheet.agentKey`, `notifiedUpdates`) ligger kvar. Då följer inget sparat tillstånd med i bytet och inget behöver flyttas.

Logotypen kräver inget arbete: Skillori visar ikonen ur den installerade appen, och den är oförändrad.

## Steg

### 1. Appen (en release, 0.2.31)

| Fil | Ändring |
|---|---|
| `Packages/SkilloriCore/Sources/SkilloriCore/AdapterRules.swift` | `Agent("cursor", "Cursor")` → `Agent("cursor", "Grok Build")`. Anteckningarna ("Cursor personal skills", "Built into Cursor", "Installed Cursor plugins") och ägarna `.managed(by: "Cursor")` / `"Cursor plugin"` → Grok Build. Rotvägarna rörs inte. |
| `Packages/SkilloriCore/Sources/SkilloriCore/AppPlugins.swift` | `App(name: "Cursor", …)` → `name: "Grok Build"`. `idPrefix`, `folder` och `manifestPath` rörs inte. |
| `App/Skillori/AgentMark.swift` | `appNames["cursor"]` → `["Grok Build", "Cursor"]`, så att appen och dess ikon hittas både före och efter ett eventuellt namnbyte på disken. |
| `App/Skillori/LibraryParts.swift` | `case "Cursor": .cursor` → `"Grok Build"` (eller ta bort raden, reservfallet på `displayName` täcker den). |
| `App/Skillori/LibraryView.swift` | Ögonblicksbilden `library-app-cursor` → `library-app-grok-build`, `.app("Grok Build")`. |
| Kodkommentarer | "Cursor and Codex bring theirs" m.fl. i `InventoryStore`, `LibraryParts`, `SkillStatus`, `ClaudePlugins`, `AppPlugins` → Grok Build. |
| Tester | `PluginTests` (`app == "Grok Build"`), `DiscoveryTests`, `ShareCommandTests`, `InstallerScriptTests`: förväntade visningsnamn och anteckningar. |
| "Formerly Cursor" | Under en övergångstid: appens sida i biblioteket visar "Grok Build · formerly Cursor", och en sökning på "cursor" hittar den. Se öppen fråga nedan. |

`FirstStart.swift` visar `~/.cursor` som exempel. Det är fortfarande mappens riktiga namn och står kvar.

`ShareCommand` skickar agent-id:t `cursor` till `npx skills`. Det står kvar tills `skills`-CLI:t själv har ett nytt id (se steg 3).

Kontroll: `swift test`, ögonblicksbilderna, och en körning mot den riktiga `~/.cursor` (med `SKILLORI_TEST_HOME`, se minnet om testkörningar). Granskning före `release.sh`.

### 2. Webbplatsen (repot `skillori-site`)

- `site/index.html`: meta-beskrivningen ("Claude Code, Codex, Cursor and more") och agentraden ("Claude Code, Cursor, Codex …") → "Grok Build (formerly Cursor)" i agentraden, "Grok Build" i meta-beskrivningen.
- `site/changelog/index.html`: gamla poster står kvar som de skrevs. Posten för 0.2.31 berättar om namnbytet.

### 3. Undersökt 2 december

1. **Terminalen läser egna mappar.** Enligt [docs.grok.com: skills, plugins](https://docs.grok.com/build/features/skills-plugins-marketplaces) läser `grok` från `~/.grok/skills/`, `.grok/skills/` (upp till repo-roten), `~/.agents/skills/` och Claude Codes skills och plugins. Skrivbordsappen läser `.cursor/skills/`, `.agents/skills/`, `.claude/skills/` och `.codex/skills/` ([agents-window/skills](https://docs.grok.com/build/agents-window/skills)), och pluginmanifestet heter fortfarande `.cursor-plugin/plugin.json` ([agents-window/plugins](https://docs.grok.com/build/agents-window/plugins)). Bara `~/.agents/skills/` läses av båda.
   - Skillori hade redan terminalen som agenten `grok` med namnet "Grok Build", från agenttabellen i `npx skills`. Den hade bara krockat med skrivbordsappens nya namn. Den blir en egen agent, **Grok Build Terminal** (id `grok`), med reglerna ovan.
2. **`npx skills`** har kvar `cursor` (`~/.cursor/skills`) och har `grok` för terminalen (`~/.grok/skills`). `ShareCommand` och installatörens mapptabell får `grok`.
3. **Varumärkesregler (kvar att göra):** `docs/design/agentlogotyper-riktlinjer-2026-11-13.md` hänvisar till cursor.com/brand. Kolla om grok.com har en varumärkessida och om namnregeln ("Cursor", inte "Cursor AI") har en motsvarighet. Uppdatera dokumentet med datum.

### 4. Dokument i repot

- `README.md` rad 11–12: Cursor → Grok Build (formerly Cursor).
- `docs/research/kompatibilitetsmatris.md`: raden byter namn till Grok Build, med en anteckning om bytet och källorna. Vägarna står kvar.
- `docs/backlog.md`: en post för bevakningen i steg 5.
- Daterade design- och researchdokument (`docs/design/*-2026-11-*`, produktbriefen, besluten) är historik och rörs inte.

### 5. Bevaka

- `Cursor.app` → `Grok Build.app` på disken. Täcks redan av steg 1.
- `~/.cursor` eller `.cursor-plugin/plugin.json` byter namn. Kräver nya rotregler när det händer; de gamla behålls för de som inte har uppdaterat.
- Pluginkatalogen byter namn eller adress. Påverkar uppdateringskontrollen för plugins.

### Utanför repot

- LinkedIn-filmen i `~/Documents/Skillori/linkedin-demo-2026-11-24/` kan nämna Cursor. Den är publicerad material och ändras bara om du vill.
- Minnet om "Things for you" nämner Cursors pluginrader och uppdateras när appen har bytt namn.

## Beslut

Namnet visas som "Grok Build · formerly Cursor" på appens sida och på webbplatsen. En sökning på "cursor" (eller "grok") leder till appens sida. I övrigt står bara "Grok Build" (produktägaren, 2 december).

## Status 2 december

Steg 1, 2 och 4 är gjorda men inte committade eller släppta. 124 tester gröna, appen bygger. Kvar: varumärkesreglerna (steg 3.3), release 0.2.31 efter granskning, och push av webbplatsen.
