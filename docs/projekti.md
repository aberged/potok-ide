# Projekti: tabla zadataka grupe na podacima aplikacije

Projekti drže tablu sa kolonom za svaki status, zadatke sa rokom, zaduženjem, ček-listom i komentarima, i projekte u koje se zadaci sabiraju; svaka izmena zadatka ostaje u njegovoj istoriji. Kod je u projektu `potok-projekti`, napravljenom po šablonu `potok-vite`. Referenca API-ja je u [README-u](../README.md#collections-and-rules), a ovde je opisano kako se ti pozivi slažu u tablu.

## Ideja

Sve što tabla ima su vrednosti grupe:

| Tabla ima | Gde to stoji |
|---|---|
| naziv, kolone, šta tabla ima (komentari, ček-liste, rokovi, bodovi, kalendar grupe, ko je tu) i ko upisuje i ko vidi | konfiguracija aplikacije: jedna vrednost kolekcije `config`, menja se u mestu |
| pravila kolekcija `zadaci`, `projekti` i `komentari` | `rules` u istoj konfiguraciji, koje Potok sprovodi pri svakom pozivu |
| zadatke | vrednosti kolekcije `zadaci`, po jedna za svaku izmenu |
| projekte | vrednosti kolekcije `projekti` |
| komentare | vrednosti kolekcije `komentari`, svaki nosi zadatak na koji se odnosi |
| rok zadatka u kalendaru grupe | događaj pod ključem aplikacije `zadatak:<ključ zadatka>` |

Server ne zna ništa o kolonama, zadacima ni projektima. Zna samo ko sme da upiše vrednost u koju kolekciju, ko sme da je pročita i da autor menja svoju (`edit_own`).

## Izmena je nova vrednost

Zadatak se ne menja u mestu: svaka izmena upisuje novu vrednost sa istim `key` i `rev + 1`, uz `by` i `byName`. Tabla čita najnoviju reviziju, a starije su istorija zadatka — razlika između dve revizije daje „premešten u …", „promenjen rok" i slično, a prvi upis je „napravljen". Komentar je vrednost za sebe: ima svoj `key` i `rev` i imenuje zadatak (`task`).

## Postavljanje

Najkraći put je preset: **Kreiraj podgrupu** pa **Projekti**. Grupa počinje zatvorena, za članove roditelja, sa aplikacijom u opisu. Tabla se pravi jednom: urednik u „Podesi tablu" izabere ko upisuje i ko vidi sve zadatke, i pritiskom na „Napravi tablu" aplikacija sačuva konfiguraciju sa pravilima kolekcija (`saveConfig`, `revision: 0`). Do tada članovi vide da urednik grupe još nije podesio tablu.

Preset uzima kopiju iz `priv/apps/projekti.html`, koju `mix potok.sync_apps` osvežava iz build-a projekta (skill `app-build`). Svaka tabla čuva kopiju sa kojom je napravljena, a „Osveži na najnoviju" menja samo kod, dok podaci ostaju.

## Kolone

Kolonu čine ključ (`s.` i slova), naziv do 40 znakova, boja i oznaka da je to završeno (`done`): zadatak premešten u takvu kolonu je gotov. Tabla počinje sa kolonama „Za rad", „U radu" i „Gotovo". Urednik dodaje, premešta i uklanja kolone u podešavanjima; tabla ne može bez ijedne. Nazivi su podaci grupe, pa ih aplikacija ne prevodi.

Zadatak iz uklonjene kolone se ne gubi: stoji u poslednjoj, bezimenoj koloni `—`, dok ga neko ne prebaci.

## Zadatak i projekat

Zadatak je `{v, key, rev, status, title, note, due, project, assignee, priority, points, checklist, deleted, by, byName}`. Naslov je do 120 znakova, opis do 2.000, stavka ček-liste do 200; prioritet je `low`, `normal` ili `high`, a `assignee` je profil grupe. Obrisan zadatak ostaje kao vrednost sa `deleted: true`, pa ga istorija još poznaje.

Projekat je `{key, rev, name, note, lead, leadName, start, due, archived}` i on je ono u šta se zadaci sabiraju: `archived` ga sklanja iz izbora, a zadaci ostaju.

## Ko šta sme

- **Urednici** (`edit_group`) uvek čitaju sve, jer bi pravila mogli da promene.
- **Ko upisuje** je uloga ili više njih; podrazumevano svi članovi. Autor menja svoje (`edit_own`), tuđe samo urednik.
- **Ko vidi sve** sme da bude i niko: tada član vidi samo svoje zadatke, a urednici sve, i tabla mu to kaže.

## Kalendar

Zadatak sa rokom može da stane u kalendar grupe (`saveEvent`, ključ `zadatak:<ključ>`): događaj je tog dana u 9 časova, sa naslovom, opisom do 500 znakova i podsetnikom dan ranije. Beleži se u ime onoga ko to traži, pa ko nema `create_events` dobija da kalendar nije promenjen.

## Ko je tu

Dok je tabla otvorena, prikazuje ko ju je otvorio (`onPresence`). To se isključuje u podešavanjima table, kao i komentari, ček-liste, rokovi, bodovi i kalendar.

## Granice

- Strana `listValues` je najviše 100 vrednosti (`AppData.max_page/0`), iako aplikacija traži 200; dalje se čita po `offset`.
- Vrednost je najviše 64 KB kao JSON, a konfiguracija 512 KB.
- Svaka izmena je nova vrednost, pa tabla koja se mnogo menja skuplja revizije: najnovija se prikazuje, starije ostaju kao istorija i ne brišu se.
- Upis ide na ograničenje `app_write`: 600 u minuti po profilu.
- Dva urednika koja sačuvaju konfiguraciju u isto vreme: drugi dobija `conflict` i ponovo učita tuđu, pa njegove izmene kolona treba ponovo da upiše.
