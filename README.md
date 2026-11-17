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
- **Widgets**: αρχική οθόνη (μικρό, μεσαίο) και οθόνη κλειδώματος, με play / pause / επόμενο από iOS 17 και μετά. Μοιράζονται δεδομένα με την εφαρμογή μέσω App Group (`group.space.usemuse.muse`).
- **Θέματα** (τα ίδια 12 με PC / Android, συγχρονίζονται με τον λογαριασμό), γλώσσα, ρυθμίσεις λήψεων και βιβλιοθήκης.
- **Ενημερώσεις**: η εφαρμογή ελέγχει το `ios.json` στον server και δείχνει «Νέα έκδοση». Με την πηγή AltStore (`https://api.usemuse.space/app/download/altstore.json`) οι νέες εκδόσεις εγκαθίστανται μόνες τους.

Δεν έχει ακόμα: equalizer, CarPlay.

## Νέα έκδοση

1. Άλλαξε το `MARKETING_VERSION` στο `project.yml` και κάνε push: το GitHub φτιάχνει το .ipa.
2. Στο PC: `publish-ios.ps1 -Version x.y.z -Notes "..."` → φάκελος `release/ios/x.y.z` (Muse-x.y.z.ipa, Muse.ipa, ios.json, altstore.json).
3. Ανέβασε τα τέσσερα αρχεία στο `data/updates/` του server.

## Build

Το .ipa φτιάχνεται από το GitHub Actions σε Mac (`.github/workflows/ios.yml`): σε κάθε push στο `main` ή χειροκίνητα από το Actions → "Build iOS app" → Run workflow. Το αρχείο βγαίνει στο τέλος του run, στο **Artifacts → Muse-ipa**.

Το project δημιουργείται με [XcodeGen](https://github.com/yonaskolb/XcodeGen) από το `project.yml` (το `Muse.xcodeproj` δεν μπαίνει στο git). Σε Mac:

```
brew install xcodegen
xcodegen generate
open Muse.xcodeproj
```

## Εγκατάσταση στο iPhone

Το .ipa βγαίνει **χωρίς υπογραφή**. Η Apple επιτρέπει εγκατάσταση μόνο υπογεγραμμένων εφαρμογών, οπότε:

**Δωρεάν (μόνο για τις δικές σου συσκευές):** [Sideloadly](https://sideloadly.io) ή [AltStore](https://altstore.io) στο PC. Συνδέεις το iPhone με καλώδιο, διαλέγεις το `Muse.ipa`, βάζεις ένα Apple ID και το πρόγραμμα το υπογράφει και το εγκαθιστά. Στο iPhone: Ρυθμίσεις → Γενικά → VPN και διαχείριση συσκευής → εμπιστεύσου τον developer. Με δωρεάν Apple ID η εφαρμογή θέλει ξανά υπογραφή κάθε 7 ημέρες (το AltStore το κάνει μόνο του). Από iOS 16 και μετά πρέπει να ανοίξεις και το **Developer Mode** (Ρυθμίσεις → Απόρρητο και ασφάλεια).

**Με Apple Developer ($99 τον χρόνο):** TestFlight για έως 10.000 άτομα και αργότερα App Store. Χρειάζεται υπογραφή στο workflow (πιστοποιητικό + provisioning profile ως GitHub secrets).
