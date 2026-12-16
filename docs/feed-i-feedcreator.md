# Feed i FeedCreator: dve aplikacije na jednoj grupi

Primer šta sve može App API. Dve male aplikacije prave news-feed sa uredništvom, a server za to ne zna ništa o vestima. Referenca API-ja je u [README-u](../README.md#app-api), a ovde je opisano kako se ti pozivi slažu u nešto korisno.

Kod je u projektima `potok-feed` i `potok-feed-creator`, oba napravljena po šablonu `potok-vite`.

## Ideja

Potok nema pojam objave, ali ima grupu, a grupa već ima sve što objavi treba:

| Objavi treba | Grupa ima |
|---|---|
| tekst | opis |
| naslov i sličica | ime i sliku |
| razgovor | chat |
| reakcije | reakcije na grupu |
| publika | članove i prekidač „Javna grupa“ |
| ko sme da menja | uloge |

Zato je objava obična grupa, a aplikacije samo dve strane istog stabla:

```
Vesti                     roditeljska grupa; njen opis je Feed
└── .feed                 opis ove grupe je FeedCreator
    ├── Most na potoku    jedna objava: opis je tekst, chat je razgovor
    └── Nema vode         druga objava
```

| | Feed | FeedCreator |
|---|---|---|
| Stoji u | opisu roditeljske grupe | opisu `.feed` |
| Radi za | svakog ko otvori grupu | onog ko sme da menja `.feed` |
| Čita | grupe ispod `.feed` | direktne podgrupe svoje grupe |
| Piše | reakcije gledaoca | objave |

Aplikacije ne razgovaraju jedna sa drugom i ne znaju jedna za drugu. Ceo ugovor između njih je ime `.feed` i to da je opis grupe tekst objave. Zato Feed prikazuje i vesti napravljene ručno, a FeedCreator uređuje i njih.

## Postavljanje

Najkraći put je preset: **Kreiraj podgrupu** pa **Feed**. On napravi obe grupe sa aplikacijama i sve što je navedeno niže, a tebe odvede u FeedCreator.

Preset uzima kopije iz `priv/apps`, koje `mix potok.sync_apps` osvežava iz build-ova oba projekta. Svaka grupa čuva kopiju sa kojom je napravljena, kao i kod lepljenja. Nova verzija stiže u stariji feed kad urednik u **Uredi grupu**, **Opis**, klikne **Osveži na najnoviju**: kod se menja, podaci ostaju, a osveži se i FeedCreator u `.feed` (`Social.refresh_app/3`). Potok prepoznaje kopiju po tagu `<meta name="potok-app" content="potok-feed">` u build-u, a starije build-ove, bez taga, po otisku iz `priv/apps/builds.json` (`mix potok.app_builds`, koji `mix potok.sync_apps` pokreće sam). Aplikaciju koju ne prepozna ne dira.

Ručno, na primer u postojećoj grupi:

1. U oba projekta pokreni `npm run build`. Svaki pravi jedan fajl, `dist/potok-build.html`.
2. Napravi roditeljsku grupu, ili otvori postojeću. U **Uredi grupu** uključi **Opis je aplikacija (API)**, pa na kartici **Opis** klikni **Otpremi ZIP** i izaberi build Feed-a.
3. U toj grupi napravi podgrupu tačnog imena `.feed`:
   - uključi **Nasleđuje članove**;
   - uključi **Javna grupa** ako je roditeljska grupa javna;
   - uključi **Opis je aplikacija (API)** i otpremi build FeedCreator-a (**Otpremi ZIP**).
4. U `.feed` otvori **Uloge**, klikni **Napravi sopstveni manifest** i za ulogu **Svi** isključi **Kreiranje podgrupa**. Bez toga svaki član može ručno da napravi javnu grupu u `.feed`, i ona odmah ulazi u feed.
5. Ako objavljuju i drugi, a ne samo admini, u istom manifestu napravi ulogu, na primer `urednik`, i daj joj **Kreiranje podgrupa** i **Uređivanje grupe**.

Tačka u imenu `.feed` nema posebno značenje za Potok, pa se ta grupa vidi u listi podgrupa kao svaka druga. Ako ima više podgrupa tog imena, važi najstarija.

FeedCreator proverava ove korake. Kad admin otvori aplikaciju, vidi šta u podešavanjima ne valja i kako se popravlja.

## Ko šta sme

Aplikacija radi za svakog ko je otvori, sa pravima tog gledaoca. Zato API ima jedno pravilo za sve što piše u grupe:

> Aplikacija čita izvor i piše u podgrupe samo za gledaoca koji sme da menja grupu u kojoj aplikacija stoji (dozvola `edit_group`).

To su oni koji mogu i da prepišu kod aplikacije, pa im aplikacija ne može ništa novo. Podrazumevano su to samo admini. Bez ovog pravila bi svaka aplikacija u svakoj grupi mogla tiho da pravi grupe u ime običnog člana koji je otvori, jer članovi podrazumevano smeju da prave podgrupe.

**Izuzetak je reakcija.** Reakciju ostavlja čitalac, a ne urednik, pa `toggleGroupReaction` traži samo ono što ista reakcija traži na strani grupe. Cena je jasna: kod aplikacije može tiho da doda reakciju u ime gledaoca, ali samo na grupe ispod sebe, uz limit upisa. Gledalac tu reakciju vidi kao svoju i može da je skloni.

Još ograničenja, koja važe i za onog ko prođe to pravilo:

- Doseg je samo direktna podgrupa grupe u kojoj aplikacija stoji.
- Pravljenje traži i **Kreiranje podgrupa**, a izmena traži i **Uređivanje grupe** u samoj podgrupi.
- Aplikacija ne može da postavi „Opis je aplikacija (API)“, pa ne može da napravi drugu aplikaciju.
- Grupu koja je aplikacija ne može da menja ni da čita njen izvor.
- Nema poziva za brisanje grupe. FeedCreator vodi na stranu grupe, gde je brisanje sa potvrdom.
- Upisi troše isti limit kao i ostali upisi aplikacije.

Manifest `.feed` se prenosi sam. Objava nema svoj manifest, pa koristi manifest prve grupe iznad sebe koja ga ima, a to je `.feed`. Uloge se prenose nasleđivanjem članova: admin `.feed` je admin i svake objave koja nasleđuje. Autor je admin svoje objave i bez toga.

Zato uloga koja objavljuje mora da ima **Uređivanje grupe** u `.feed`, što joj daje i izmenu same aplikacije. Da treba da objavljuje svaki član, ovo pravilo bi moralo da se olabavi.

## Stanja objave

Potok ne zna šta je nacrt. Stanje objave je samo ono što daju dva prekidača njene grupe:

| Stanje | Javna grupa | Nasleđuje članove | Ko vidi | Ko je u chatu |
|---|---|---|---|---|
| Nacrt | ne | ne | autor i oni koje pozove | isti |
| Članovi | ne | da | članovi `.feed` | isti, odmah |
| Javno | da | da | svi prijavljeni | članovi `.feed` |
| Javno, bez članova | da | ne | svi prijavljeni | samo oni koji dobiju pristup |

U javnoj objavi sa otvorenim razgovorom u chatu su i svi prijavljeni, bez članstva. Vidi [Lanac članstva](#lanac-članstva).

- **Sačuvaj** pravi zatvorenu grupu. Vidi je samo autor, i u svom Feed-u je vidi sa oznakom **Nacrt**.
- **Objavi** uključuje prekidače. Podrazumevana publika prati `.feed`: javna ako je `.feed` javna, inače članovi. Nasleđivanje je podrazumevano uključeno.
- **Povuci** vraća objavu u nacrt, a nasleđeni članovi izlaze iz grupe. Direktni članovi i chat ostaju. Onaj ko povlači ostaje kao direktan član, pa grupa ne ostane bez nikog.

Povuci je poseban poziv jer obično isključivanje nasleđivanja nikog ne izbacuje: nasleđeni članovi tada postaju direktni i dalje vide grupu. Zato FeedCreator posle objave zaključa prekidač za nasleđivanje.

**Red u feed-u.** Grupe idu od najnovije, a zatvorena grupa se računa od trenutka kad se otvorila (`published_at`). Nacrt napisan u ponedeljak i objavljen u petak izlazi na vrh, a ne iza svega što je objavljeno tog dana. Isto važi kad se povučena objava ponovo objavi.

**Link na objavu.** Dok čitalac ide kroz Feed, adresa strane prati objavu na ekranu: `/groups/<id>/group_home?at=<id objave>`. Takav link otvara Feed baš na toj objavi, ma koliko duboko u listi stajala, a iznad nje stoji do 20 novijih. Ako ih ima još, na vrhu se pojavi dugme **Novije vesti**. Ovu adresu deli i dugme za deljenje. Gost dobija karticu i pregled te objave, a posle prijave stiže u Feed na istoj objavi. Link na objavu koju gledalac ne vidi otvara Feed od najnovije.

**Filter po datumu.** Dugme sa datumom na objavi otvara izbor perioda, po istom vremenu po kome ide i red. Feed računa dane u zoni gledaoca i šalje ih kao trenutke, a server ih samo poredi. Nacrt ulazi u period po danu kad je napravljen. Filter traje dok se ne poništi: preživi odlazak u chat i povratak, a novo otvaranje aplikacije kreće od svih vesti.

## Lanac članstva

Članovi teku odozgo nadole, ali samo kroz grupe koje nasleđuju:

```
Vesti  ──  .feed  ──  objava
```

- Član roditelja ulazi u objavu samo ako nasleđuje i `.feed` i objava. Kad jedna karika ne nasleđuje, lanac tu staje.
- Novi član roditelja odmah ulazi u sve objave koje nasleđuju, a njihova istorija mu je već pročitana, pa ne dobija poplavu nepročitanih.
- Ko izađe iz roditelja, izlazi i iz objava u koje je ušao nasleđivanjem. Direktni članovi ostaju.

Vidljivost ide posebnim putem. Feed čita kroz `.feed`, pa gledalac mora da vidi i `.feed` i objavu:

| Podešavanje | Šta se dešava |
|---|---|
| Roditelj javan, `.feed` privatna | nečlan dobija `not_found`, a Feed mu kaže da `.feed` ne postoji |
| `.feed` javna, objava privatna | objavu vide samo njeni članovi, a to je način za objave samo za članove |
| `.feed` privatna, objava javna | u Feed-u je vide samo članovi `.feed`, ali svako sa linkom same objave (`/groups/<id>`) je vidi van Potoka; link iz Feed-a (`?at=`) tada pokazuje karticu Feed-a, jer gost do objave ne stiže kroz Feed |

Ovo važi za Potokov Feed. Ako mu promeniš kod, postaje tvoja aplikacija, a ona zatvorenu objavu dobija samo kad je vide i svi koji smeju da uređuju grupu u kojoj aplikacija stoji (README, „window.potok“).

Chat podrazumevano vide samo članovi grupe. Nečlan koji klikne Komentari vidi broj komentara, opis objave i dugme za pristup, ali ne i same komentare. Ko želi da razgovara o svim objavama, treba da uđe u roditeljsku grupu, a ne u pojedinačnu objavu.

Izuzetak je otvoren razgovor. Kad je u **Uredi grupu** uključeno **Nečlanovi mogu da pišu**, prijavljen nečlan javne grupe čita poruke i slike, piše i reaguje, bez učlanjenja. Fajlove ne šalje, a niti ostaju samo za članove. Nova objava preuzima prekidač od `.feed` u trenutku kad nastane, pa se za otvorene komentare pali na `.feed`. Postojeće objave ostaju kakve jesu dok im se prekidač ne promeni ručno. Povlačenje zatvara razgovor, ali prekidač ostaje, pa ponovno objavljivanje vraća otvorene komentare.

Reakcije idu šire od chata: prijavljen nečlan javne objave sme da reaguje dok uloga **Svi** ima dozvolu za reakcije. Admin ne može da ukloni reakciju pojedinca. Može samo da isključi reakcije svima tako što toj ulozi skine dozvolu.

## Format opisa

Opis objave mora sam da stoji, jer ga Feed prikazuje onakvog kakav stiže sa servera. FeedCreator zato piše HTML sa stilovima u samim tagovima, a u prvi red stavlja ono od čega je objava napravljena:

```html
<!--potok-post {"v":1,"template":"quote","fields":{"quote":"..."},"hash":"1a2b3c4d"}-->
<meta name="description" content="..."><blockquote style="background-color: #1e3a8a; color: #ffffff; ...">...</blockquote>
```

- Grupa čuva komentar u izvoru, a sanitizer ga briše iz svega što gledalac dobija, pa i iz teksta za deljeni link. Izvor dobija samo onaj ko sme da ga menja.
- `hash` je otisak HTML-a ispod komentara. Ako se ne slaže, neko je tekst promenio ručno, pa FeedCreator otvara objavu kao slobodan tekst i nudi povratak na šablon. Forma sa poljima bi inače pregazila tu izmenu.
- Grupa bez komentara otvara se kao slobodan tekst, sa svojim formatom.
- `<meta name="description">` je tekst kartice deljenog linka: uvod vesti, vreme i mesto događaja, autor citata. Potok ga čita umesto prvih redova opisa, koji bi spojili nadnaslov, potpis uz sliku i tekst, a sanitizer ga briše iz onoga što gledalac dobija. Slobodan tekst ga nema, a objava sačuvana pre njega dobija ga kad se ponovo sačuva.
- Pregled ide preko `previewDescription`, kroz isti sanitizer, pa autor vidi tačno ono što će Feed dobiti.

Isti format čita i piše **Uredi grupu**, za glavni i za alternativne opise. Objava napravljena u FeedCreatoru tamo se otvara u svojoj formi, i obrnuto. Tri razlike:

- Naslov iz forme na stranici Uredi grupu ne menja ime grupe. Ime grupe se tamo menja posebno, a FeedCreator ga pri sledećem čuvanju opet uzme iz naslova.
- Na strani grupe opis iz šablona stoji u koloni iste širine kao u Feed-u (`max-w-2xl`), a ostali opisi zauzimaju celu širinu. Promena širine u Feed-u traži istu promenu u `GroupDescriptionTab`.
- Šabloni postoje na dva mesta: `src/templates.ts` u FeedCreatoru i `PotokIdeWeb.PostTemplates` u Potoku. Izmena u jednom traži izmenu u drugom, inače se ista polja različito pretvaraju u HTML. `test/support/fixtures/feed_creator_posts.ts` pravi od šablona FeedCreatora primere, a `post_test.exs` proverava da Potok od istih polja pravi isti HTML. Posle izmene šablona skripta se pokreće ponovo.

Sanitizer određuje kako šablon sme da izgleda:

| Prolazi | Ne prolazi |
|---|---|
| `h1`-`h6`, `p`, `div`, `section`, `article`, `blockquote`, `figure`, `table`, `ul`, `ol`, `details` | `class`, `id`, `data-*` (osim jednog, ispod), `<style>`, `<script>`, `<iframe>`, `<audio>` |
| `<video>` sa `controls`, `playsinline`, `preload` (`none`, `metadata`), `src` i `poster` preko `http` i `https` | `autoplay`, `loop`, `muted` i `style` na `video` |
| `data-potok-gallery` na `div`, sa `slides`, `cards`, `cinema` ili `polaroid` | `data-potok-gallery` na drugom tagu ili sa drugom vrednošću |
| `style` na tim tagovima | `style` na `img` i `a` |
| `color`, `background-color`, `border`, `border-radius`, `padding`, `margin`, `font-size`, `font-weight`, `line-height`, `text-align`, `width`, `height` | `flex`, `grid`, `max-width`, `gap`, `box-shadow`, `opacity`, `transform`, `position`, `overflow: hidden` |
| `#ffffff` i `rgb(1,2,3)` | `#FFFFFF`, `rgba()`, `var()`, gradijenti |
| `http`, `https`, `mailto` i relativne adrese | `data:` u `img` |

Iz toga slede tri pravila za šablone:

- Stubovi se prave tabelom, kao u email-u. `.rich-content` tabeli daje `width: max-content`, pa joj treba `display: block; width: 100%`, inače dugačak tekst ne prelama.
- Tema stranice ne stiže do boje upisane u `style`. Površina u boji zato uvek postavlja i pozadinu i tekst, a par boja mora da radi i u svetloj i u tamnoj temi.
- Boja linka dolazi iz teme, pa na površini u boji nema linkova.

`src/sanitizer.test.ts` u projektu FeedCreator drži kopiju ovih pravila i proverava svaki šablon. Potok iste šablone proverava kroz pravi sanitizer.

Šabloni koje grupa napravi sama ne pišu se ovde dva puta: Potok ih ispisuje na serveru, a FeedCreator ih dobija preko `listTemplates` i `renderTemplate` ([feed-sabloni-po-meri.md](feed-sabloni-po-meri.md)).

### Galerija

Galerija je jedini šablon koji se ne crta sam: slike koje se listaju sa strane traže `scroll-snap` i dugmad, a to sanitizer ne pušta. Zato opis kaže samo koje slike i u kom izgledu, a ostalo radi Potok:

```html
<div data-potok-gallery="cards" style="margin: 14px 0 0;"><div>
  <figure><img src="https://..." alt="Jutro"><figcaption>Jutro</figcaption></figure>
  ...
</div></div>
```

- Izgledi su četiri: `slides` (Slajdovi, jedna slika preko cele širine), `cards` (Kartice, susedna viri), `cinema` (Bioskop, tamna pozornica i cela slika), `polaroid` (beli ram sa potpisom). Crta ih CSS Potoka (`assets/css/app.css`), koji okvir aplikacije učitava, pa Feed izgleda isto kao strana grupe.
- Posle sanitizera Potok galeriji dodaje traku do koje stiže tastatura, brojač „2 / 5“ na svakoj slici, slike koje se učitavaju kad se približe i dva dugmeta na jeziku gledaoca (`PotokIdeWeb.Galleries`). Ništa od toga nije u izvoru.
- Prevlačenje radi svuda samo od sebe. Dugmad pokazuje samo stranica koja ume da pomera traku: Potok (`assets/js/gallery.js`) i Feed od verzije sa galerijom (`src/gallery.ts`, iste linije). Feed pomera galeriju objave na ekranu i strelicama levo i desno, a bočni pokret dodirne table ide galeriji, ne vestima.
- Galeriju može da napiše i ruka, u slobodnom tekstu: `div` sa tim atributom, a u njemu `div` sa slikama (ili slike odmah u njemu).
- Najviše 20 slika. Slika sa lošom adresom ispada zajedno sa svojim potpisom, jer se slike i potpisi prvo spoje u parove.

## Pozivi koje par koristi

| Poziv | Ko ga zove | Čemu služi |
|---|---|---|
| `listSubgroups(".feed", {limit, beforeId, from, to, aroundId})` | Feed | vesti, stranu po stranu, sve ili iz izabranog perioda, ili oko jedne vesti |
| `openGroup(id, {tab})` | oba | chat, strana aplikacije, podešavanja, roditelj |
| `toggleGroupReaction(id, emoji)` | Feed | reakcija na objavu |
| `pickEmoji()` | Feed | svi emodžiji, u Potokovom biraču |
| `shareGroup(id, {inApp: true})` | Feed | deljenje linka na Feed otvoren na toj objavi |
| `linkGroup(id)`, `getLinkedGroup()` | Feed | objava na ekranu u adresi strane |
| `getGroup()` | FeedCreator | sme li gledalac da piše i da li je grupa dobro podešena |
| `listChildren({limit, beforeId})` | FeedCreator | lista objava |
| `getChild(id)` | FeedCreator | izvor objave za uređivanje |
| `createChild(attrs)` | FeedCreator | Sačuvaj i Objavi za novu objavu |
| `updateChild(id, attrs)` | FeedCreator | izmena, Objavi za nacrt |
| `withdrawChild(id)` | FeedCreator | Povuci |
| `previewDescription(text, options)` | FeedCreator | pregled |
| `getConfig()`, `saveConfig()`, `ensureFileGroups()` | FeedCreator | prazna konfiguracija i podgrupa „Fajlovi“, pre prve slike sa uređaja za galeriju |
| `uploadImage(file)` | FeedCreator | slika sa uređaja za galeriju, sa adresom koja ne traži prijavu |

## Ograničenja

- **Slike.** Opis ne sme da sadrži `data:` sliku. Slika sa uređaja u šablonima sa jednom slikom zato postaje slika grupe, do oko 1080 piksela, pa je objava ima jednu i ista je i avatar. Ruta `/avatar/group/:id` ne traži prijavu, pa je slika privatne objave dostupna svakome ko pogodi adresu. FeedCreator je briše iz grupe kad je autor ukloni. Slika je i avatar u svakoj listi grupa, pa lista sa mnogo objava učitava i te slike. Na stranici Uredi grupu slika sa uređaja ide drugim putem: postaje poruka sa fajlom u chatu grupe, pa ostaje među fajlovima grupe, a opis je prikazuje preko potpisane adrese koja ne traži prijavu. Avatar se ne dira, a grupa može da ima više takvih slika: slike izabrane zajedno idu kao jedna poruka, do 10 odjednom. Ako se ta poruka obriše, slike nestaju i iz opisa.
- **Slike galerije u FeedCreatoru.** Šalju se pozivom `uploadImage` čim se izaberu, pa idu u podgrupu „Fajlovi“ ispod `.feed`, koju Potok pravi pri prvoj slici (uz nju i „Privatni fajlovi“). Adresa `/pictures/...` ne traži prijavu, kao adresa slike objave. Feed i FeedCreator te podgrupe ne vide kao objave: `listSubgroups` i `listChildren` preskaču grupe koje konfiguracija aplikacije navodi kao svoje fajlove. Takve slike se nikad ne brišu same, ostaju kad se objava obriše i ulaze u 1 GB koji aplikacija ima za fajlove. Prva slika galerije sa uređaja postaje i slika objave, za liste i karticu linka.
- **Cena nasleđivanja.** Svaki član je red u članstvu svake objave: 100 članova i 500 objava je 50.000 redova, a svaki novi član dodaje 500. Svaka poruka člana u chatu objave ide kao push svim njenim članovima, a opcije za utišavanje grupe nema. Poruka nečlana ide samo onima koje pominje i autoru poruke na koju odgovara. Za veliku publiku i živ chat bolja je javna objava bez nasleđivanja, uz manje udobnosti pri ulasku u chat.
- **Objava ne šalje obaveštenje.** Pravljenje grupe nikog ne obaveštava. Članovi vide novu objavu kad otvore Feed.
- **Feed se ne osvežava uživo.** Vesti, broj komentara i reakcije učitavaju se kad se aplikacija otvori i posle povratka iz chata. Na strani grupe reakcije stižu uživo.
- **Komentari ne broje niti.** Broj je ono što čitalac vidi u chatu objave. Nit je sopstvena grupa.
- **Reakcija ne šalje obaveštenje.** Popularna objava bi autoru slala obaveštenja bez prestanka, a broj se ionako vidi na objavi.
- **Objava koja je aplikacija** nema red reakcija na svojoj strani, jer je tu ceo prostor njen. Reakcije dobija preko Feed-a.
- **Poslednji upis pobeđuje.** Ako dvoje istovremeno menja istu objavu, ostaje ono što je sačuvano poslednje.
- **Nacrt je lični.** Drugi urednik ga ne vidi dok ga autor ne pozove u grupu.
- **Bez zakazivanja.** Objava izlazi kad se klikne.
- **Gosti.** Neprijavljeni sa linkom vide pregled javne grupe. Kad Feed u **Uredi grupu**, **Pristup** uključi **Opis vidljiv i bez prijave**, vide i sam Feed, samo za čitanje: vesti, broj komentara i reakcije, a tekst vesti samo kad je i ona otvorena za goste. Ostale pokazuju naslov i dugme **Prijavi se**, a **Komentari** gosta vode na prijavu i posle nje nazad na istu vest (Feed od 2026-11-12; starije kopije pokazuju samo naslov). Nova vest taj izbor preuzima od `.feed` u trenutku kad nastane, kao i otvoren razgovor, pa se za goste pali i na `.feed`. Postojeće vesti ostaju kakve jesu dok im se prekidač ne promeni ručno. Gost ne reaguje, ne komentariše i ne otvara chat.

## Isti obrazac za druge stvari

Ništa ovde nije vezano za vesti. Isti raspored radi kad god sadržaj treba da ima svoj razgovor i svoju publiku:

| Primena | Roditeljska aplikacija prikazuje | Aplikacija u podgrupi pravi |
|---|---|---|
| Oglasna tabla | oglase u mreži | oglas sa cenom i kontaktom |
| Blog | listu tekstova | tekst sa naslovom i slikom |
| Katalog | proizvode | karticu proizvoda |
| Česta pitanja | pitanja na otvaranje | pitanje i odgovor |
| Događaji | program | događaj sa vremenom i mestom |

Šta menjaš: ime podgrupe, šablone i način prikaza. Šta dobijaš bez koda: razgovor uz svaku stavku, članstvo, uloge, nepročitano, datoteke i deljene linkove sa karticom.

Ako stavke nisu javne, pozovi u njih i sve koji smeju da uređuju aplikaciju. Bez njih ih tvoja aplikacija ne dobija, ni za gledaoca koji ih vidi.

Dobra provera da li je obrazac prikladan: ako stavci treba razgovor ili sopstvena publika, neka bude grupa. Ako je samo red podataka, dovoljna je data vrednost u jednoj aplikaciji (`insertValue`), koja je mnogo jeftinija.
