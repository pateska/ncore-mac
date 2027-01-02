# nCore Mac

Natív macOS alkalmazás az [ncore.pro](https://ncore.pro) torrentjeinek böngészéséhez. A kiválasztott torrentet egy kattintással átadja a qBittorrentnek.

Elsősorban filmes extrákkal van megbolondítva: magyar leírások, előzetesek, hasonló filmek, várható megjelenések, feliratok és azok gépi fordítása. 😄 A többi kategória is böngészhető benne, csak kevesebb extrával.

> **Nem hivatalos alkalmazás.** Nem az nCore készítette, és nem áll kapcsolatban az nCore-ral, annak üzemeltetőivel, a TMDB-vel, az IMDb-vel, a SubDL-lel, a Jellyfinnel, a Trakttal vagy a qBittorrenttel. Saját nCore-fiók kell hozzá. Az oldal szabályzatának és a hatályos jogszabályoknak, köztük a szerzői jognak a betartása a felhasználó felelőssége.

![Lista jelvényekkel és egy lenyitott torrenttel](docs/lista.png)

A képeken látható filmek, borítók, pontszámok és adatok kitaláltak.

## Mit tud?

**Böngészés és keresés**
- Lista vagy borítórács, külön állítható nagyítással.
- A borítórácsban egy film csak egyszer szerepel, a sorozatok pedig évadonként összevonva. Rákattintva megnyílik a lapja, ahol egymás alatt látszik az összes kiadása.
- Keresés az nCore-on: megadható, hogy miben keressen, és hogyan legyenek rendezve a találatok.
- A release név helyett a magyar cím látszik, ha van. A nyelv, a felbontás, a HDR, a hang és a forrás kis jelvényként jelenik meg.
- A nem kívánt kategóriák elrejthetők, a képeik külön kikapcsolhatók.

**Részletek**
- A torrent alatt, oldalt vagy felugró ablakban nyílnak meg. A listához és a rácshoz külön beállítható. A felugró ablakban a fel és a le nyíllal lehet lépkedni.
- A film adatlapja (rendező, szereplők, linkek) a nagy borító mellett látszik, és kikapcsolható.
- Leírás, adatok, képek, NFO és az adott film további kiadásai.
- Az IMDb-pontszám a listában is látszik.

**Fiók**
- Az oldalsáv tetején látszik a neved, a profilképed, és hogy hány torrentet kell még seedelned.
- Rákattintva megnyílik a seedelésre váró torrentek listája a hátralévő idővel.

**Filmek** (saját TMDB-kulccsal)
- **Népszerű most:** a TMDB népszerű filmjei, kereséssel az nCore-on.
- **Hamarosan:** a várható digitális és lemezes megjelenések. Ha nincs magyar dátum, az amerikai látszik, „US” jelzéssel.
- **Felfedezés:** filmek és sorozatok keresése ország, műfaj, év, pontszám, nyelv és hossz szerint, vagy cím alapján.
- Hiányzó borítók pótlása, magyar filmleírás, hasonló filmek és előzetes. Az előzetes a böngészőben nyílik meg.

**Megnézettek**
- Pipa jelzi a listában, a rácsban és a TMDB lapjain, amit már láttál. Kikapcsolható.
- **Jellyfin:** az app beolvassa, mit néztél meg. Csak olvas, a Jellyfinben semmit nem módosít. A belépés gyors csatlakozással (Quick Connect) történik, jelszó csak akkor kell, ha a szerveren ez ki van kapcsolva.
  Ha egy részt a megnézése után rögtön törölsz a Jellyfinből, az app már nem látja, ezért azt kézzel kell megjelölnöd.
- **Trakt-előzmény:** a Trakt hivatalos exportja (zip fájl) egyszeri művelettel importálható, belépés nélkül. Az app nem kapcsolódik a Trakthoz, ezért az újabb megnézésekhez friss exportot kell importálni.
- **Megnéztem:** filmet és részt kézzel is megjelölhetsz, ez csak az appban látszik.
- **Folytatás:** a sorozataid következő része, a félbehagyott részek, és külön csoportban az, ami csak később folytatódik. Rákattintva megkeresi az adott rész és az évad kiadásait az nCore-on. Azokhoz a részekhez, amelyek még nincsenek a Jellyfinedben, TMDB-kulcs is kell.

**Feliratok** (saját SubDL-kulccsal)
- Magyar és angol feliratok keresése filmekhez és sorozatokhoz a [SubDL](https://subdl.com)-en, gombnyomásra. A torrenthez jól illő feliratok jelölést kapnak.
- **SubDL-kereső:** felirat keresése torrent nélkül, cím alapján, több nyelven.
- Letöltéskor az app kibontja a feliratot, és a választott mappába menti. Meglévő fájlt nem ír felül.
- Ha nincs magyar felirat, az angol gépi fordítása is kérhető. Ehhez fizetős SubDL-csomag kell (Plus vagy Pro).

**Kedvencek**
- Torrentek és filmek is menthetők.
- A mentett filmeket az app nagyjából 6 óránként megkeresi az nCore-on, és értesít, ha valamelyik felkerült. Csak addig figyel, amíg fut.

| Borítórács | Hamarosan |
| --- | --- |
| ![Borítórács sötét módban](docs/racs.png) | ![Hamarosan megjelenő filmek](docs/hamarosan.png) |

| Kedvencek | Folytatás |
| --- | --- |
| ![Kedvencek: mentett filmek és torrentek](docs/kedvencek.png) | ![Folytatás: a sorozatok következő részei](docs/folytatas.png) |

<img src="docs/beallitasok.png" width="500" alt="Beállítások: megnézettek, Jellyfin és Trakt-előzmény">

A változások listája: [CHANGELOG.md](CHANGELOG.md)

## Mi kell hozzá?

- macOS 14 vagy újabb
- Apple- vagy Intel-processzoros Mac. Intel Macen nem volt kipróbálva.
- Saját nCore-fiók
- Nem kötelező: [qBittorrent](https://www.qbittorrent.org). Nélküle az app a Finderben mutatja meg a letöltött torrent fájlt.
- Nem kötelező: ingyenes [TMDB API-kulcs](https://www.themoviedb.org/settings/api) a filmes funkciókhoz.
- Nem kötelező: [SubDL API-kulcs](https://subdl.com/panel/api) a feliratokhoz. A kereséshez az ingyenes is elég.

## Letöltés

A kész app a [kiadások oldaláról](https://github.com/pateska/ncore-mac/releases/latest) tölthető le. Csomagold ki a zip fájlt, és húzd az `nCore.app` fájlt az Alkalmazások mappába.

**Az első indítást a macOS letiltja.** Az app nincs Apple fejlesztői tanúsítvánnyal aláírva, és az Apple nem hitelesítette. Ezért a macOS nem tudja ellenőrizni, kitől származik. Csak akkor engedélyezd, ha megbízol a forrásában:

1. Próbáld meg megnyitni az appot, és zárd be a figyelmeztetést.
2. Nyisd meg a **Rendszerbeállítások > Adatvédelem és biztonság** részt, és görgess le a Biztonság szakaszhoz.
3. Az nCore mellett kattints a **Megnyitás mindenképp** gombra, és erősítsd meg. Ehhez a Maced jelszava kell.

Ezt csak egyszer kell megtenni, de egy új verzió letöltése után a macOS újra kérheti. A letöltött fájl SHA-256 ellenőrzőösszege a kiadás oldalán van, így ellenőrizheted:

```bash
shasum -a 256 ~/Downloads/nCore-*.zip
```

## Fordítás forrásból

A letöltés helyett a saját gépeden is lefordíthatod. Ehhez Swift fordító kell, például az Xcode Command Line Tools része. Swift 6.4.4-gyel próbáltam ki.

```bash
git clone https://github.com/pateska/ncore-mac.git
cd ncore-mac
./scripts/build-app.sh
open dist/nCore.app
```

A kész alkalmazás a `dist/nCore.app`, ezt áthúzhatod az Alkalmazások mappába. A saját gépeden fordított appot a macOS nem tiltja le.

A tesztek futtatása:

```bash
swift test
```

## Bejelentkezés

A bejelentkezés az nCore saját oldalán történik, az appon belül megnyíló ablakban. Az app nem olvassa ki és nem tárolja a jelszavadat. Az oldaltól kapott munkamenet-sütiket használja, ezeket a macOS szokásos sütitárolói őrzik. Kijelentkezéskor az app törli az nCore sütijeit.

## Milyen adat hová kerül?

Az app nem használ saját szervert, és nem gyűjt használati statisztikát. Ezekkel a kiszolgálókkal beszél:

| Hová | Mit kap |
| --- | --- |
| ncore.pro | A böngészéshez, kereséshez és letöltéshez szükséges kéréseket, a te munkameneteddel. Ide tartozik a mentett filmek rendszeres keresése, valamint induláskor, belépéskor és frissítéskor a profilod és a hit'n'run oldalad lekérése is. |
| TMDB | Csak ha megadtál kulcsot: a kulcsodat, a film IMDb- vagy TMDB-azonosítóját, ezek hiányában a címét és az évét. A Felfedezésben a beállított szűrőket vagy a beírt címet is. A megnézett sorozataidnál az azonosítót és az évad számát. Az XXX kategória címeit nem. |
| SubDL | Csak ha megadtál kulcsot, és rákattintasz a Feliratok gombra: a kulcsodat, a film vagy sorozat IMDb-azonosítóját, sorozatnál az évad és a rész számát. A SubDL-keresőben a beírt címet és a választott nyelveket is. Letöltéskor és fordításkor a kiválasztott felirat azonosítóját is. |
| Jellyfin | Csak ha csatlakoztatod: a saját szervered a belépési kulcsot, az app nevét és verzióját, és egy véletlen eszközazonosítót kap. Az app innen csak olvas. |
| IMDb | Semmit rólad vagy a keresésedről: az app naponta legfeljebb egyszer letölti a nyilvános pontszámfájlt, és abból helyben keres. |
| Képtárhelyek | A torrentek borítóit és képeit az a külső kiszolgáló adja, ahová a feltöltő tette őket. Az nCore sütijeit nem kapják meg. |

Mint minden letöltésnél, ezek a kiszolgálók látják az IP-címedet. Egyes külső képek csak titkosítatlan (http) címen érhetők el. Az ncore.pro, a TMDB, a SubDL és az IMDb felé az app csak https-t használ. A Jellyfin helyi címe lehet http is; ha a cím nem helyi, az app előbb figyelmeztet. A Traktnak az app semmit nem küld.

A gépeden marad:
- a TMDB- és a SubDL-kulcs, valamint a Jellyfin belépési kulcsa a macOS kulcskarikájában,
- a kedvencek, a megnézettek, az IMDb-pontszámok és a folyamatban lévő fordítások azonosítói itt: `~/Library/Application Support/nCore`,
- a képek és a TMDB válaszai itt: `~/Library/Caches/local.ncore.mac`,
- a letöltött torrent fájlok az ideiglenes mappában. **Ezeket ne add tovább,** mert a fiókodhoz kötött azonosítót tartalmazhatnak.

## Korlátok

- Az nCore-nak nincs nyilvános felülete külső alkalmazásokhoz, ezért az app az oldal HTML-jét olvassa. Ha az oldal szerkezete megváltozik, egyes részek elromolhatnak.
- A felület csak magyarul érhető el.
- A „Hamarosan” dátumai a TMDB-ről származnak. Hiányosak vagy pontatlanok lehetnek, és magyar dátum kevés filmhez van.
- Személyes használatra készült, támogatás és garancia nélkül.

## Források

**TMDB:** This product uses the TMDB API but is not endorsed or certified by TMDB.

**IMDb:** Information courtesy of IMDb (https://www.imdb.com). Used with permission. Az [IMDb nyilvános adatfájljai](https://data.imdb.com/non-commercial-datasets/) csak személyes, nem kereskedelmi célra használhatók, ez az app használatára is vonatkozik.

**SubDL:** a feliratok és a gépi fordítás a [SubDL](https://subdl.com) szolgáltatásából származnak.

**SwiftSoup:** a HTML feldolgozásához használt [külső csomag](https://github.com/scinfu/SwiftSoup).

## Licenc

A forráskód [MIT licenc](LICENSE) alatt használható. Ez nem vonatkozik az nCore-ról, a TMDB-ről, a SubDL-ről és az IMDb-ről származó adatokra és képekre, azokra a saját feltételeik érvényesek. A TMDB logója a TMDB védjegye, arra sem terjed ki.
