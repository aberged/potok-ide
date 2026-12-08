# Budžet: prihodi i troškovi grupe na podacima aplikacije

Budžet vodi prihode i troškove po kategorijama, sa planom za period, računima, ciljevima štednje, stavkama koje se ponavljaju i CSV izvodom iz banke. Pravljen je prvo za kućni budžet, a šablon pri postavljanju ga prilagođava udruženju, projektu, zgradi ili maloj firmi. Kod je u projektu `potok-budzet`, napravljenom po šablonu `potok-vite`. Referenca API-ja je u [README-u](../README.md#collections-and-rules), a ovde je opisano kako se ti pozivi slažu u budžet.

## Ideja

Sve što budžet ima su vrednosti grupe:

| Budžet ima | Gde to stoji |
|---|---|
| vrstu budžeta, naziv, valutu, period, kategorije, planove, račune i ciljeve, strane, ponavljanja | konfiguracija aplikacije: jedna vrednost kolekcije `config`, menja se u mestu |
| ko upisuje, ko vidi sve unose | `roles` i `rules.tx` u konfiguraciji, koje Potok sprovodi pri svakom pozivu |
| prihode, troškove i prenose | vrednosti kolekcije `tx`, po jedna za svaki unos |
| sledeći put svakog ponavljanja | događaj u kalendaru grupe pod ključem aplikacije `rec.<id>` |
| izbor kolona izvoda iz banke | lična memorija aplikacije (`csv-mapping`), za svakog posebno |
| obaveštenja o novim unosima | pretplate čitalaca, koje vodi Potok |

Server ne zna ništa o kategorijama ni planu. Zna samo ko sme da upiše vrednost u `tx`, ko sme da je pročita i da autor sme da menja svoju (`edit_own`). Iznose sabira kad aplikacija pita (`aggregateValues`), i to samo za one koji čitaju celu kolekciju.

## Postavljanje

Najkraći put je preset: **Kreiraj podgrupu** pa **Budžet**. Grupa počinje zatvorena, za članove roditelja, sa aplikacijom u opisu. Prvi urednik koji je otvori bira vrstu budžeta, naziv, valutu i uloge, i tada aplikacija sačuva konfiguraciju sa pravilima (`saveConfig`, `revision: 0`). Do tada ostali članovi vide da se budžet priprema.

Preset uzima kopiju iz `priv/apps/budzet.html`, koju `mix potok.sync_apps` osvežava iz build-a projekta (skill `app-build`). Svaki budžet čuva kopiju sa kojom je napravljen, a „Osveži na najnoviju“ menja samo kod, dok podaci ostaju.

## Šabloni

| Šablon | Period | Uključeno | Upisuju / vide sve |
|---|---|---|---|
| Kućni budžet | mesec | računi, cilj štednje, ponavljanja | svi / svi |
| Udruženje ili klub | godina | računi, članovi sa članarinom, primalac | admin / svi |
| Projekat ili događaj | ceo projekat | izvori i budžetske linije, primalac | admin / svi |
| Zgrada | mesec | računi, stanovi sa uplatom, rezervni fond, ponavljanja | admin / svi |
| Mala firma ili zadruga | mesec | računi, kupci i dobavljači, primalac, ponavljanja | admin / admin |

Šablon upisuje nazive na jeziku urednika. Od tada su to podaci grupe: aplikacija ih ne prevodi, a urednik ih menja u podešavanjima. Ponavljanja iz šablona stoje u arhivi bez iznosa, dok im domaćinstvo ne upiše svoje.

## Ko šta sme

- **Urednici** su oni koji smeju da uređuju grupu. Menjaju podešavanja i plan, vide sve unose i brišu ih.
- **Ko upisuje** je uloga ili više njih: upisuju unose i menjaju svoje. Svoj unos ne mogu da obrišu, jer brišu samo urednici, pa ga poništavaju: unos ostaje, ali bez polja koja se sabiraju.
- **Ko vidi sve unose** sme da bude i niko: tada svako vidi samo svoje, a urednici sve. Ko ne vidi sve, ne dobija ni zbirove od Potoka, pa mu aplikacija sabira samo njegove unose i to kaže.

## Unosi i zbirovi

Unos je `{kind, amount, date, month, year, category, account, to, party, payee, note, rec, due, ik}`. Iznos je ceo broj u parama. Uz njega idu polja koja Potok sabira: `inc` i `exp` za prihod i trošak, `flow` za dejstvo na račun (prihod +, trošak i prenos −) i `tin` za prenos na drugi račun. Potok nema opseg datuma u `match`, pa period aplikacija čita po `month` ili `year`.

Zbirove perioda aplikacija računa iz učitanih unosa. Od Potoka traži samo ono što ide preko svih perioda: stanja računa (`flow` po `account`, `tin` po `to`) i mesece godine (`inc` i `exp` po `month`).

## Kalendar

Ponavljanje sa uključenim „U kalendar grupe“ drži svoj sledeći nepotvrđeni put u kalendaru grupe (`saveEvent`), u 9 časova, sa podsetnikom dan ranije. Potvrda tog puta pomera događaj na sledeći, a isključeno, arhivirano ili obrisano ponavljanje otkazuje svoj događaj. Upis ide u ime onoga ko čuva, pa ko nema `create_events` vidi da kalendar nije promenjen.

## CSV

Izvoz je period ili sve, sa `;` i decimalnim zarezom na srpskom. Izvod iz banke aplikacija čita u okviru (UTF-8 ili Windows-1250) i ništa ne šalje dok se redovi ne upišu. Svaki red nosi ključ od dana, iznosa i opisa (`ik`), pa ponovo uvezen izvod ne dodaje ništa. Upis ide red po red, jer Potok prima 30 upisa zaredom, a posle `rate_limited` aplikacija čeka i nastavlja.

## Granice

- `aggregateValues` vraća najviše 50 grupa, pa budžet sa više od 50 računa ne bi video stanje svih.
- Period se učitava ceo, do 3.000 unosa; preko toga se vide najnoviji, uz napomenu.
- Konfiguracija ima najviše 512 KB: planovi za 240 perioda, 80 kategorija, 30 računa, 500 strana i 100 ponavljanja.
