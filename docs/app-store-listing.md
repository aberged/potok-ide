# App Store: šta se upisuje u App Store Connect

Za prvu verziju iOS aplikacije (1.0). Tekstovi za prepisivanje su na engleskom: srpskog nema među jezicima App Store-a, a prodavnica za Srbiju prikazuje engleski (U.K.), uz hrvatski kao jedini dodatni jezik. Zato je glavni jezik **English (U.K.)**. Spisak jezika je na Apple-ovoj stranici [App Store localizations](https://developer.apple.com/help/app-store-connect/reference/app-information/app-store-localizations).

Lozinka demo naloga ne ide ovde, jer je ovaj repozitorijum javan. Upisuje se samo u App Store Connect.

## Redosled

1. **Novi build.** `PrivacyInfo.xcprivacy` od 30. novembra navodi i telefon, poruke, zvuk i token uređaja za obaveštenja (vidi App Privacy niže). Build 18 ih još nema. Gurni `dev` pa pokreni `ios-build-publish.yml` ([ios-secrets-and-checklist.md](ios-secrets-and-checklist.md)).
2. **App Information** i **Pricing and Availability**.
3. **App Privacy**: odgovori moraju da se slažu sa `PrivacyInfo.xcprivacy`.
4. **Age Rating**.
5. **Verzija 1.0**: tekstovi, screenshotovi, build, demo nalog i napomene za recenziju.
6. **Trader status** po EU DSA (Business ili Agreements, pre slanja).
7. Pročitaj „Rizici na recenziji“ na kraju i odluči o grupnim aplikacijama pre slanja.

## App Information

| Polje | Vrednost |
|---|---|
| Name | `Potok` (ako je zauzeto: `Potok: Groups & Assemblies`) |
| Subtitle | `Groups that talk and decide` |
| Primary Language | English (U.K.) |
| Category | Social Networking, druga: Productivity |
| Content Rights | Yes, it contains third-party content, and yes, you have the rights. To su sadržaj korisnika (uslovi korišćenja) i OpenStreetMap pločice, čiji je potpis na mapi. |
| Price | Free, bez kupovina u aplikaciji |

Prijava je imejlom (link ili lozinka). Potok nema prijavu preko Google-a ili Facebook-a, pa „Sign in with Apple“ (4.8) nije potreban. Šifrovanje je već odgovoreno u `Info.plist` (`ITSAppUsesNonExemptEncryption = false`).

## Verzija 1.0

**Promotional Text** (do 170 znakova):

```
Chat, polls, events, maps and apps for your local community, co-op, residents or club: groups and sub-groups, with roles you decide on together.
```

**Description**:

```
Potok is a place for groups that organise themselves: a local community assembly, a buying co-op, a residents' association, a club or a team.

Every group has its chat, files, calendar, polls and sub-groups, as deep as your organisation is: working groups, committees, a thread on a single message. Roles say who may do what, and a sub-group can take its members from the group above.

TALK
• Group chats with replies, threads, reactions, mentions and search
• Pictures, videos, audio and documents, shown in place
• Scheduled messages and drafts
• One-to-one conversations

DECIDE
• Polls in the chat, with a quorum and the result for everyone to see
• A vote can grant or take away a role, so a group can elect its admins
• Requests to join and to take a role, decided by admins or by a vote

ORGANISE
• A calendar of events with reminders, and public events on the map
• A map of groups: points, areas and routes
• Notices to everyone who follows a public group
• Processes you draw: steps, forms and approvals that run by themselves

APPS IN GROUPS
• A news feed, a site, forms, a map and voting, ready to give a group
• Each sees only what the group's roles allow

SAFE BY DESIGN
• Report a message to the group's admins, and block a profile
• A group's history keeps every change: who did what, and when
• Delete your account in the app at any time

Potok speaks Serbian, in Latin and Cyrillic, and English.
```

**Keywords** (94 od 100 znakova):

```
community,assembly,co-op,residents,neighbours,polls,voting,group chat,events,map,organise,club
```

| Polje | Vrednost |
|---|---|
| Support URL | `https://potok.rs/pomoc` |
| Marketing URL | `https://potok.rs` |
| Privacy Policy URL | `https://potok.rs/privacy-policy` |
| License Agreement | Custom: `https://potok.rs/terms` (ili Apple-ov standardni EULA; uslovi već imaju deo o Apple-u) |
| Copyright | `2026 ABERGED` |

## Screenshotovi

Prave se iz istog izmišljenog sveta kao slike pomoći (`help_shots/`, vidi njegov README):

```sh
MIX_ENV=test PGPORT=15432 mix do assets.build + run --no-start help_shots/make.exs --store ../potok-ide-apple/app-store-screenshots
```

To daje `iphone/` (6,9″, 1320 × 2868) i `ipad/` (13″, 2064 × 2752), po osam PNG slika bez providnosti, redom: razgovor, grupe, glasanje, događaj, mapa, proces, sajt, forma. Spisak je u `help_shots/store.json`. Svaka slika je jedna slika pomoći snimljena cela, pa se menja tamo. Interfejs je na srpskom, kao što ga vide oni za koje je Potok. Pošto aplikacija ima i iPad (`TARGETED_DEVICE_FAMILY = 1,2`), traže se oba kompleta.

## App Privacy

Data collection: **Yes**. Za svaki tip ispod: **Linked to the user: Yes**, **Used for tracking: No**, svrha samo **App Functionality**.

| Grupa | Tip | Šta je to u Potoku |
|---|---|---|
| Contact Info | Name | ime profila, ime i prezime u detaljima profila |
| Contact Info | Email Address | adresa naloga, imejl u detaljima profila |
| Contact Info | Phone Number | telefon u detaljima profila, ako ga neko upiše |
| User Content | Emails or Text Messages | poruke u grupama i razgovorima u četiri oka |
| User Content | Photos or Videos | slike i video u porukama, slike profila i grupa |
| User Content | Audio Data | audio fajlovi i zvuk videa |
| User Content | Other User Content | opisi, glasanja, događaji, obaveštenja, zapisi aplikacija |
| Identifiers | User ID | id naloga i profila |
| Identifiers | Device ID | token uređaja za obaveštenja, čuva se uz nalog |
| Location | Precise Location | samo kad neko pritisne „Moja lokacija“, za mesto grupe ili događaja |

Ne prikuplja se: Health, Financial, Contacts, Browsing ili Search History, Usage Data, Diagnostics, Purchases, Sensitive Info. Tracking: **No**. Isti spisak je u `assets/ios/App/App/PrivacyInfo.xcprivacy`.

Firebase Cloud Messaging donosi svoj manifest. Pre slanja pogledaj šta Firebase za Cloud Messaging kaže na stranici [App Store data collection](https://firebase.google.com/docs/ios/app-store-data-collection). Device ID je gore već naveden, a ako tamo stoji još nešto, dodaj i to.

## Age Rating

| Pitanje | Odgovor | Zašto |
|---|---|---|
| Social media capabilities | **Yes** | Apple to definiše kao „redistribute, amplify, or interact with user-generated content through a social feed or similar discovery method“. Potok ima javne grupe, Vesti, reakcije i obaveštenja pratiocima. Posledica: najmanje 13+ i oznaka Social Media. |
| User-generated content, Messaging and chat | **Yes** | |
| Shared Location | **Yes** | „Moja lokacija“ stavlja mesto na kome stojiš na mapu grupe. U većini zemalja ne menja ocenu, a u Brazilu daje 16+. |
| Unrestricted web access | **No** | Linkovi se otvaraju u pregledaču telefona, a aplikacija nije pregledač. |
| Advertising, gambling, contests, medical | **No** | |
| Parental controls, age assurance | **No** | |
| Nasilje, seksualni sadržaj, psovke i ostale teme | **None** | To pitanje je o sadržaju same aplikacije. Sadržaj korisnika pokrivaju pitanja iznad. |

Očekivani rezultat je 13+, a App Store Connect ga sam izračuna.

## App Review Information

**Demo nalog.** Nalozi nastaju samo pozivom (`/accounts/register` je zatvoren), pa ga praviš ti:

1. Napravi primer grupu sa malo sadržaja: razgovor, jedno glasanje, događaj i podgrupu. Ne koristi grupu sa stvarnim ljudima, jer recenzent vidi sve što demo nalog vidi.
2. Pozovi u nju adresu koju čitaš (na primer svoju sa `+apple`) i prihvati poziv sa te adrese.
3. U Podešavanjima tog naloga postavi lozinku.
4. U App Store Connect: Sign-in required **Yes**, User name je ta adresa, a Password ta lozinka.

Nalog postoji u produkciji sa profilom `apple`, kao vlasnik privatne grupe **„Primer grupe“** (razgovor, glasanje, događaj i podgrupa); adresa i lozinka se upisuju samo u App Store Connect (Test Information). Ako nalog nestane, koraci iznad ga prave ponovo.

**Notes** (prepisati):

```
Potok is a platform for groups that organise themselves: local community assemblies, buying co-ops, residents' associations.

SIGNING IN
On the start page tap "Prijavi se" (Log in), then "Umesto toga koristi imejl i lozinku" (Use email and password instead), and use the demo account. Accounts are created by an invitation from a group; the demo account is a member of an example group with content.
The interface is in Serbian. To switch to English: open the menu (☰, top left) and choose "English" at the bottom; on the log-in page the same switch is at the bottom of the page.

NATIVE FEATURES
- Push notifications with a Notification Service Extension: messages arrive as communication notifications with the sender's and the group's pictures, with badge counts.
- Share Extension: "Potok" in the system share sheet sends text, links, photos and files into any of your groups.
- Camera and photo library for messages and profile pictures; location only when "Moja lokacija" (My location) is tapped, to put a group or an event on the map.
- Universal Links: links to potok.rs open in the app. Swipe back closes dialogs and goes back.

USER-GENERATED CONTENT (1.2)
- Everyone accepts the Terms of Use (https://potok.rs/terms) when they create a profile. They allow no objectionable content or abusive behaviour.
- Report: long-press any message and tap "Prijavi adminima" (Report to admins). Reports reach the group's admins on the Requests page, where they delete the message or dismiss the report. Content can also be reported to us by email (in the Terms); we review it within 24 hours.
- Block: tap a profile's name or picture and tap "Blokiraj" (Block). Admins also remove members and block profiles from their groups.
- Contact: aber.ged@gmail.com, also in the Terms and the Privacy Policy.

GROUP APPS (4.7)
Some groups open on an interactive page: a news feed, a site, a form, a map or voting. The apps offered when a group is created are made by us. Each runs in a sandboxed frame with no access to native APIs, the camera, location or the device; it reads and writes only its group's data, through our server, with the permissions of the viewer's roles in that group. Every group, and so every app, has its own universal link: https://potok.rs/groups/<id>.

ACCOUNT DELETION
Menu (☰) → "Podešavanja" (Settings) → "Obriši nalog" (Delete account).
```

## Trader status (EU DSA)

App Store Connect pita da li si trgovac (trader). Ako jesi, EU prodavnice javno prikazuju adresu, telefon i imejl. Ako nisi, ne prikazuje se ništa, a korisnici u EU vide da se na tebe ne primenjuju potrošačka prava. Potok je besplatan i ne zarađuje, pa „not a trader“ ima smisla, osim ako je `ABERGED` registrovana delatnost preko koje Potok radiš. To odlučuješ ti.

## Rizici na recenziji

**Grupne aplikacije (4.7).** Od novembra 2025. pravilo 4.7 izričito pokriva HTML5 i JavaScript mini aplikacije. Aplikacije koje Potok nudi pri pravljenju grupe pravimo mi, pa su deo same aplikacije. Ali administrator može da napiše i svoju (opis sa uključenim API-jem), i za takve Apple traži:

- 4.7.3: aplikacija ne dobija podatke korisnika bez njegovog pristanka svaki put. Grupna aplikacija sada vidi ime i id profila onoga ko je otvori.
- 4.7.4: spisak svih aplikacija sa universal linkovima. Takvog spiska nema, a privatne grupe ne mogu u javni spisak.
- 4.7.5: način da se prepozna aplikacija iznad uzrasta aplikacije i ograničenje po uzrastu. Potok ne pita za uzrast.

Ako recenzent to primeti, ima tri izlaza. Prvi je da na iOS-u rade samo naše aplikacije, a ostale se otvaraju u pregledaču. Drugi je da se gore navedeno doda. Treći je da se objasni da su takve aplikacije opisi grupa koje pišu njeni administratori, kao stranice. Napomene iznad ih opisuju trećim putem i ne kriju ih.

**Filtriranje (1.2).** Pravilo traži „a method for filtering objectionable material from being posted“. Potok ima prijave, brisanje, blokiranje i uslove, ali nema automatski filter reči. Recenzenti to često prihvate kao moderaciju, a ako ne prihvate, treba dodati filter.
