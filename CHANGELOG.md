# Changelog

Tutte le modifiche rilevanti a questo progetto sono documentate qui. Il formato
segue [Keep a Changelog](https://keepachangelog.com/it/1.0.0/).

## [Non rilasciato]

### Aggiunte
- **Interrompi** — le scansioni di File Duplicati ed Esplora Disco si possono interrompere, e si fermano da sole quando si cambia cartella o sezione.

### Modificate
- **File Duplicati più veloce** — i file della stessa dimensione vengono confrontati prima sui primi 64 KB e letti per intero solo se questi coincidono.
- **Scansioni più leggere** — duplicati, Esplora Disco, app, cache e allegati Mail analizzano pochi elementi alla volta e con priorità più bassa, per non rallentare l'interfaccia.

### Corrette
- **Hardlink e cloni APFS nei duplicati** — più hardlink allo stesso file risultavano copie da eliminare, gonfiando lo spazio recuperabile. Ora contano come un file solo; i cloni APFS restano in elenco, segnalati, ma non sono più contati come spazio recuperabile.
- **File duplicato di sé stesso** — scegliendo una cartella e una sua sottocartella, ogni file in comune risultava duplicato. Anche i file con errori di lettura potevano risultare uguali tra loro: ora vengono ignorati.
- **Blocchi con i comandi esterni** — un comando con molto output (es. un aggiornamento Homebrew) poteva restare bloccato per sempre. I comandi di sola lettura ora hanno anche un tempo massimo.
- **Esplora Disco** — cambiando cartella durante un'analisi, potevano comparire le voci della cartella precedente.
- **Dimensioni dei pacchetti** — il calcolo delle dimensioni delle cartelle ignorava il contenuto dei pacchetti (`.app`, `.xcarchive`, `.photoslibrary`…), che risultavano di 0 byte: cache, Cestino, Archivi Xcode e file residui apparivano più piccoli del reale.
- **Svuota Cestino** — selezionando la voce "Cestino" in Pulizia Automatica o Cache e File Temporanei, `~/.Trash` veniva "spostato nel Cestino" (senza svuotarlo) ma contato comunque come spazio liberato. Ora il Cestino viene davvero svuotato (eliminazione permanente, con avviso nella conferma) e lo spazio liberato conta solo i byte effettivamente eliminati.

## [1.6.0] - 2026-10-15

### Aggiunte
- **Memoria** — nuova sezione: panoramica della RAM (wired/attiva/compressa/inattiva/libera) e azione "Libera memoria inattiva" (`purge`, con privilegi di amministratore).
- **Browser** — nuova sezione: cache di Safari, Chrome, Brave, Firefox ed Edge (solo le cartelle ricreabili dal browser stesso, mai cronologia/cookie/password/preferiti).

## [1.5.0] - 2026-09-09

### Aggiunte
- **Dati di Sistema** — nuova sezione: snapshot locali APFS (Time Machine) con eliminazione immediata, cache anteprime QuickLook e CoreSimulator, ricostruzione dell'indice di Spotlight.
- **Salute SSD** — nuova sezione: stato dell'unità interna con semaforo verde/giallo/rosso basato su SMART, modello, TRIM e spazio disponibile; temperatura, TBW e ore di accensione se `smartctl` (smartmontools) è installato.

## [1.4.0] - 2026-09-02

### Aggiunte
- **Informazioni di sistema** (Panoramica) — nuova sezione con processore (modello e core Performance/Efficienza), memoria, capacità di archiviazione, batteria e rete.

### Corrette
- "Apri PuliziaMac" dalla barra dei menù apriva una seconda finestra invece di riportare in primo piano quella già aperta, quando l'icona Dock era nascosta.
- Il pannello della barra dei menù non mostrava alcuna evidenziazione al passaggio del mouse sulle voci.

## [1.3.0] - 2026-09-02

### Aggiunte
- **Anteprima Quick Look** — pulsante di anteprima (occhio) accanto ai file in Allegati Mail, File di Grandi Dimensioni, File Duplicati ed Esplora Disco: apre il pannello Quick Look nativo di macOS per vedere il contenuto del file prima di deciderne l'eliminazione.

## [1.2.0] - 2026-09-02

### Aggiunte
- **Ricerca nella sidebar** — trova rapidamente una sezione digitando il nome o un sinonimo (es. "duplicati", "copie").
- **Esporta report PDF** (Panoramica) — anteprima del PDF prima del salvataggio, con logo, spazio disco, totale liberato e info di sistema (modello Mac, versione macOS); notifica in-app al termine dell'esportazione.
- **Ricerca in App Intel su ARM** — filtra l'elenco delle app per nome.

### Modificate
- **Esplora Disco** — la vista Grafica ora mostra un anello proporzionale con estremità arrotondate e legenda interattiva (selezione/navigazione), al posto del treemap a rettangoli.

## [1.1.0] - 2026-09-02

### Aggiunte
- **Esplora Disco** — navigazione del disco cartella per cartella, vista Elenco o Grafica (treemap: rettangoli con area proporzionale alla dimensione).
- **Allegati Mail** — sezione dedicata (prima categoria dentro Cache) per la cache degli allegati Mail.app.
- **Barra dei menù** — spazio libero/liberato a colpo d'occhio, accesso rapido alla finestra principale o a Pulizia Automatica.
- **Nascondi icona dal Dock** (Impostazioni) — l'app resta accessibile dalla barra dei menù.
- **Scorciatoie da tastiera** — ⌘1–⌘9 per le sezioni, ⌘, per Impostazioni.

## [1.0.3] - 2026-08-31

### Aggiunte
- **Panoramica** — spazio su disco (usato/libero), spazio totale liberato da PuliziaMac nel tempo, accesso rapido a tutte le sezioni.
- **Pulizia Automatica** — la stessa scansione sicura della Cache (più il flush della cache DNS di sistema), con tutto già selezionato tranne il Cestino: basta controllare e confermare una volta.
- **File di Grandi Dimensioni** — trova i file più pesanti in cartelle a scelta, con soglia minima selezionabile (100MB–5GB).
- **Elementi di Avvio** — elenca e disattiva gli agenti di avvio (LaunchAgents utente e sistema).
- **Cartelle escluse** (in Impostazioni) — cartelle che cache/duplicati/file grandi non toccano mai.

### Corrette
- Il Disinstallatore falliva silenziosamente sulle app di proprietà di root (comuni tra quelle scaricate dal Mac App Store), senza errore visibile e senza un modo per completare l'operazione. Ora, se lo spostamento normale fallisce per permessi, ritenta con privilegi di amministratore — e il messaggio d'errore resta visibile invece di sparire subito.
- Diverse sezioni (Aggiornamenti, Cache, Duplicati, File Grandi, App Intel, Elementi di Avvio) centravano l'intero contenuto — inclusa la barra dei pulsanti in alto — invece di ancorare i pulsanti in alto e centrare solo il contenuto sottostante.
- La larghezza della sidebar è ora vincolata esplicitamente, così una sezione con un layout interno largo (es. il Disinstallatore) non può più schiacciarla sotto una larghezza leggibile.
- Il controllo aggiornamenti mostra una percentuale reale di avanzamento (controlli completati/totali), non un'animazione indeterminata.

## [1.0.2] - 2026-08-31

### Corrette
- L'aspetto (Sistema/Chiaro/Scuro) restava bloccato sull'ultimo valore forzato quando si tornava su "Sistema", per un conflitto tra `.preferredColorScheme()` (SwiftUI) e `NSApp.appearance` (AppKit) che gestivano entrambi lo stesso stato.

## [1.0.1] - 2026-08-31

### Corrette
- Cambiare l'aspetto (Sistema/Chiaro/Scuro) dalle Impostazioni non applicava davvero il tema: ora viene impostato a livello di sistema (`NSApp.appearance`).
- Il colore d'accento scelto non si rifletteva nella selezione della sidebar, che restava sempre blu (colore di sistema).

## [1.0.0] - 2026-08-31

### Aggiunte
- Prima release: app nativa macOS (SwiftUI, Apple Silicon) per liberare spazio e mantenere pulito il Mac.
- **Cache e file temporanei** — cache per-app, log, Cestino, DerivedData/Archives Xcode, cache npm/pip, installer scaricati.
- **App Intel su ARM** — trova le app senza slice `arm64` e permette di rimuovere la parte Intel dalle app universali per risparmiare spazio.
- **File duplicati** — rilevamento tramite hash SHA256 in cartelle a scelta.
- **Disinstallatore** — rimuove un'app e i suoi file residui noti.
- **Aggiornamenti** — controllo/applicazione per pacchetti Homebrew e app Mac App Store (via `mas-cli`).
- **Impostazioni** — lingua (Italiano/English) e tema (Sistema/Chiaro/Scuro + colore d'accento).
- Nessuna cancellazione permanente automatica: ogni pulizia sposta gli elementi nel Cestino.

[1.6.0]: https://github.com/m4nifest0-tech/MacCleaner/releases/tag/v1.6.0
[1.5.0]: https://github.com/m4nifest0-tech/MacCleaner/releases/tag/v1.5.0
[1.4.0]: https://github.com/m4nifest0-tech/MacCleaner/releases/tag/v1.4.0
[1.3.0]: https://github.com/m4nifest0-tech/PuliziaMac/releases/tag/v1.3.0
[1.2.0]: https://github.com/m4nifest0-tech/PuliziaMac/releases/tag/v1.2.0
[1.1.0]: https://github.com/m4nifest0-tech/PuliziaMac/releases/tag/v1.1.0
[1.0.3]: https://github.com/m4nifest0-tech/PuliziaMac/releases/tag/v1.0.3
[1.0.2]: https://github.com/m4nifest0-tech/PuliziaMac/releases/tag/v1.0.2
[1.0.1]: https://github.com/m4nifest0-tech/PuliziaMac/releases/tag/v1.0.1
[1.0.0]: https://github.com/m4nifest0-tech/PuliziaMac/releases/tag/v1.0.0
