# Muse για iPhone

Native εφαρμογή (SwiftUI) για iOS 16 και νεότερα: iPhone 8 / SE (2ης γενιάς) και μετά.

## Τι κάνει

- Σύνδεση με email / κωδικό, Google ή Discord (ο ίδιος λογαριασμός με PC, Android και web).
- Αρχική, Αναζήτηση (τραγούδια, καλλιτέχνες, albums, δημόσια playlists, είδη), Βιβλιοθήκη με φίλτρα.
- Albums, καλλιτέχνες (ακολούθηση, δισκογραφία, βιογραφία), playlists (δημιουργία, μετονομασία, δημόσιο / ιδιωτικό, διαγραφή, αφαίρεση τραγουδιών, κοινοποίηση), Αγαπημένα.
- Player πλήρους οθόνης με χρώμα από το εξώφυλλο, συγχρονισμένους στίχους, ουρά (σύρσιμο / διαγραφή), χρονοδιακόπτη ύπνου, AirPlay.
- Τυχαία σειρά και Smart Shuffle με τους ίδιους κανόνες με τις άλλες εφαρμογές. Repeat όλα / ένα.
- **Οθόνη κλειδώματος, Control Center, Dynamic Island, StandBy, Apple Watch Now Playing, ακουστικά και αυτοκίνητο (Bluetooth):** το iOS τα δείχνει όλα αυτόματα από το Now Playing της εφαρμογής (MPNowPlayingInfoCenter + MPRemoteCommandCenter): εξώφυλλο, τίτλος, μπάρα, play / pause, επόμενο / προηγούμενο, αναζήτηση στη μπάρα.
- Παίζει στο παρασκήνιο, σταματά σε κλήση και συνεχίζει μετά, σταματά όταν βγουν τα ακουστικά.
- Οι ακροάσεις μετράνε όπως στις άλλες εφαρμογές (30 δευτερόλεπτα ή το μισό τραγούδι) και στέλνονται στον server, και offline όταν ξαναβρεί σύνδεση.
- Συγχρονισμός με τις άλλες συσκευές κάθε 20 δευτερόλεπτα. Η βιβλιοθήκη κρατιέται στη συσκευή, οπότε ανοίγει αμέσως.
- Ελληνικά, English, Русский, Shqip (οι ίδιοι πίνακες μετάφρασης με τις άλλες εφαρμογές).

- **Λήψεις για offline ακρόαση** (albums, playlists, Αγαπημένα, μεμονωμένα τραγούδια) με τους ίδιους κανόνες με PC / Android.
- **Θέματα** (τα ίδια 12 με PC / Android, συγχρονίζονται με τον λογαριασμό), γλώσσα, ρυθμίσεις λήψεων και βιβλιοθήκης.
- **Αυτόματη ανανέωση και ενημερώσεις χωρίς PC** (Ρυθμίσεις → Αυτόματη ανανέωση): μέσω του LocalDevVPN το Muse ξαναϋπογράφει τον εαυτό του πριν λήξουν οι 7 ημέρες και βάζει μόνο του τις νέες εκδόσεις από το `ios.json` (κώδικας στο `MuseRefresh/`, Rust + isideload). Ελέγχει πρώτα ότι το LocalDevVPN είναι ανοιχτό, ειδοποιεί 2 μέρες και 1 μέρα πριν τη λήξη, και σε κάθε σφάλμα δείχνει βήματα και κουμπί υποστήριξης στο Discord.
- Με SideStore / AltStore (πηγή `https://api.usemuse.space/app/download/altstore.json`) συνεχίζει να ανανεώνεται από εκεί.

Δεν έχει ακόμα: widgets (αφαιρέθηκαν στην 1.1.1 γιατί εμπόδιζαν την εγκατάσταση με Sideloadly), equalizer, CarPlay.

## Νέα έκδοση

1. Άλλαξε το `MARKETING_VERSION` στο `project.yml` και κάνε push: το GitHub φτιάχνει το .ipa.
2. Στο PC: `publish-ios.ps1 -Version x.y.z -Notes "..."` → φάκελος `release/ios/x.y.z` (Muse-x.y.z.ipa, Muse.ipa, ios.json, altstore.json).
3. Ανέβασε τα τέσσερα αρχεία στο `data/updates/` του server.

## Build

Το Discord Social SDK δεν είναι σε αυτό το (public) repo: το CI το παίρνει από το private `real69xaros/muse-ios-sdk` με deploy key (secret `MUSE_SDK_DEPLOY_KEY`) και το βάζει στο `Frameworks/`. Για τοπικό build βάλε εσύ το `discord_partner_sdk.xcframework` στο `Frameworks/`. Το CI ελέγχει επίσης ότι κάθε `tr("…")` έχει μετάφραση (`scripts/check-translations.mjs`).

Το .ipa φτιάχνεται από το GitHub Actions σε Mac (`.github/workflows/ios.yml`): σε κάθε push στο `main` ή χειροκίνητα από το Actions → "Build iOS app" → Run workflow. Το αρχείο βγαίνει στο τέλος του run, στο **Artifacts → Muse-ipa**.

Το project δημιουργείται με [XcodeGen](https://github.com/yonaskolb/XcodeGen) από το `project.yml` (το `Muse.xcodeproj` δεν μπαίνει στο git). Σε Mac:

```
brew install xcodegen
xcodegen generate
open Muse.xcodeproj
```

## Εγκατάσταση στο iPhone

Το .ipa βγαίνει **χωρίς υπογραφή**. Η Apple επιτρέπει εγκατάσταση μόνο υπογεγραμμένων εφαρμογών, οπότε:

**Ο εύκολος τρόπος:** το **Muse Installer** για Windows (οδηγός: [usemuse.space/iphone](https://usemuse.space/iphone)). Με καλώδιο μία φορά υπογράφει και βάζει το Muse, μαζί με το pairing file και το κλειδί υπογραφής, ώστε μετά το Muse να ανανεώνεται και να ενημερώνεται μόνο του από το κινητό. Στο iPhone: εμπιστεύσου τον developer (Ρυθμίσεις → Γενικά → VPN και διαχείριση συσκευής) και άνοιξε το **Developer Mode**.

**Εναλλακτικά:** SideStore / AltStore / Sideloadly με το `Muse.ipa`.

**Με Apple Developer ($99 τον χρόνο):** TestFlight για έως 10.000 άτομα και αργότερα App Store. Χρειάζεται υπογραφή στο workflow (πιστοποιητικό + provisioning profile ως GitHub secrets).
